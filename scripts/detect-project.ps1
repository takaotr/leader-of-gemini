# Detects project stack (language, framework, package manager) and generates a draft .ai\check.json.
# Claude reviews the draft, adds project-specific risk rules, and saves it; check.ps1 executes it.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File .ai\detect-project.ps1 [-Dir site] [-Write]
#   Without -Write, prints the draft to stdout; with -Write, creates .ai\check.json if it does not exist.
param(
    [string]$Dir = 'site',
    [switch]$Write
)

$root = Split-Path -Parent $PSScriptRoot
$projectDir = Join-Path $root $Dir
if (-not (Test-Path $projectDir)) { Write-Output "$Dir not found"; exit 1 }

function Test-GlobExists([string]$pattern) { [bool](Get-ChildItem -Path $projectDir -Filter $pattern -Depth 1 -ErrorAction SilentlyContinue | Select-Object -First 1) }
function Test-FileExists([string]$name) { Test-Path (Join-Path $projectDir $name) }
function New-Step([string]$name, [string]$command, [string]$summary = '', [string]$requires = '', [bool]$fast = $false) {
    $s = [ordered]@{ name = $name; command = $command }
    if ($summary) { $s.summary = $summary }
    if ($requires) { $s.requires = $requires }
    if ($fast) { $s.fast = $true }
    $s
}

$types = @()
$steps = @()
$risk = @()
$secrets = @('.env', '.env.production', '.env.local')
$assets = ''

# PHP / Laravel
if ((Test-FileExists 'artisan') -and (Test-FileExists 'composer.json')) {
    $types += 'laravel'
    $steps += New-Step 'TEST' 'php artisan test' 'Tests:|Duration:'
    $steps += New-Step 'PINT' 'php vendor/bin/pint --test' '' 'vendor/bin/pint'
    $steps += New-Step 'PHPSTAN' 'php vendor/bin/phpstan analyse --no-progress --memory-limit=1G' '' 'vendor/bin/phpstan'
    $steps += New-Step 'MIGRATE' 'php artisan migrate:status' 'Pending' '' $true
    $risk += [ordered]@{ name = 'Unescaped Blade {!! !!}'; paths = 'resources/views'; pattern = '\{!!' }
    $risk += [ordered]@{ name = 'Raw SQL'; paths = 'app,routes,database'; pattern = 'DB::raw|whereRaw|selectRaw|orderByRaw|havingRaw|DB::statement' }
    $risk += [ordered]@{ name = 'env() outside config'; paths = 'app,routes,resources,database'; pattern = '\benv\(' }
    $risk += [ordered]@{ name = 'Debug leftover'; paths = 'app,routes,resources'; pattern = '\b(dd|dump|var_dump|ray)\(|console\.log' }
    $assets = 'public/build/assets'
} elseif (Test-FileExists 'composer.json') {
    $types += 'php'
    $steps += New-Step 'TEST' 'php vendor/bin/phpunit' 'OK|Tests:' 'vendor/bin/phpunit'
}

# Node / web (React, Vue, Next, Vite ...)
if (Test-FileExists 'package.json') {
    $pkg = Get-Content (Join-Path $projectDir 'package.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $pm = if (Test-FileExists 'pnpm-lock.yaml') { 'pnpm' } elseif (Test-FileExists 'yarn.lock') { 'yarn' } elseif (Test-FileExists 'bun.lockb') { 'bun' } else { 'npm.cmd' }
    $deps = @($pkg.dependencies.PSObject.Properties.Name) + @($pkg.devDependencies.PSObject.Properties.Name)
    $fw = @('next', 'react', 'vue', 'svelte', 'astro', 'nuxt', 'express', 'electron', 'react-native') | Where-Object { $deps -contains $_ }
    $types += 'node' + $(if ($fw) { '(' + ($fw -join ',') + ')' } else { '' })
    $pkgScripts = @($pkg.scripts.PSObject.Properties.Name)
    foreach ($s in 'lint', 'typecheck', 'test', 'build') {
        if ($pkgScripts -notcontains $s) { continue }
        $cmd = "$pm run $s"
        if ($s -eq 'test' -and $deps -contains 'vitest') { $cmd += ' -- --run' }   # avoid hanging in watch mode
        $steps += New-Step $s.ToUpper() $cmd
    }
    if (-not $assets) { $assets = @('dist', 'build', '.next/static') | Where-Object { Test-FileExists $_ } | Select-Object -First 1 }
    $risk += [ordered]@{ name = 'console.log leftover'; paths = 'src'; pattern = 'console\.log\(' }
    $risk += [ordered]@{ name = 'dangerouslySetInnerHTML / v-html'; paths = 'src'; pattern = 'dangerouslySetInnerHTML|v-html' }
}

# Flutter / Dart
if (Test-FileExists 'pubspec.yaml') {
    $flutter = (Get-Content (Join-Path $projectDir 'pubspec.yaml') -Raw) -match '(?m)^\s*flutter:'
    $tool = if ($flutter) { 'flutter' } else { 'dart' }
    $types += $tool
    $steps += New-Step 'ANALYZE' "$tool analyze"
    $steps += New-Step 'TEST' "$tool test" 'All tests passed|Some tests failed'
    $risk += [ordered]@{ name = 'print leftover'; paths = 'lib'; pattern = '\bprint\(' }
}

# Swift / iOS
if ((Test-FileExists 'Package.swift') -or (Test-GlobExists '*.xcodeproj') -or (Test-GlobExists '*.xcworkspace')) {
    $types += 'swift'
    if ($IsWindows -or $env:OS -eq 'Windows_NT') {
        $steps += New-Step 'NOTE' "echo Swift/Xcode builds do not run on Windows; test on macOS or CI"
    } elseif (Test-FileExists 'Package.swift') {
        $steps += New-Step 'BUILD' 'swift build'
        $steps += New-Step 'TEST' 'swift test'
    } else {
        $steps += New-Step 'TEST' "xcodebuild test -scheme <SCHEME> -destination 'platform=iOS Simulator,name=iPhone 16'"
    }
    $risk += [ordered]@{ name = 'Force unwrap (!) and try!'; paths = '.'; pattern = 'try!|as!' }
}

# Python
if ((Test-FileExists 'pyproject.toml') -or (Test-FileExists 'requirements.txt') -or (Test-FileExists 'setup.py')) {
    $types += 'python'
    $pyproject = if (Test-FileExists 'pyproject.toml') { Get-Content (Join-Path $projectDir 'pyproject.toml') -Raw } else { '' }
    if ($pyproject -match 'ruff' -or (Test-FileExists 'ruff.toml')) { $steps += New-Step 'RUFF' 'ruff check .' }
    if ($pyproject -match 'mypy' -or (Test-FileExists 'mypy.ini')) { $steps += New-Step 'MYPY' 'mypy .' }
    $steps += New-Step 'TEST' 'python -m pytest -q' 'passed|failed'
    $risk += [ordered]@{ name = 'print / breakpoint leftover'; paths = '.'; pattern = '\bbreakpoint\(\)|\bpdb\.set_trace' }
}

# Go, Rust, .NET, Android
if (Test-FileExists 'go.mod') { $types += 'go'; $steps += New-Step 'VET' 'go vet ./...'; $steps += New-Step 'TEST' 'go test ./...' 'ok|FAIL' }
if (Test-FileExists 'Cargo.toml') { $types += 'rust'; $steps += New-Step 'CLIPPY' 'cargo clippy -- -D warnings'; $steps += New-Step 'TEST' 'cargo test' 'test result' }
if ((Test-GlobExists '*.sln') -or (Test-GlobExists '*.csproj')) { $types += 'dotnet'; $steps += New-Step 'BUILD' 'dotnet build --nologo -v q'; $steps += New-Step 'TEST' 'dotnet test --nologo -v q' 'Passed!|Failed!' }
if ((Test-FileExists 'gradlew.bat') -and -not (Test-FileExists 'pubspec.yaml')) { $types += 'android/gradle'; $steps += New-Step 'TEST' '.\gradlew.bat test --quiet' }

if (-not $types) { $types = @('unknown'); Write-Output 'Project type could not be detected; Claude should write check.json manually.' }

$draft = [ordered]@{
    type    = $types -join ' + '
    dir     = $Dir
    steps   = $steps
    risk    = $risk
    secrets = $secrets
    assets  = $assets
}
$json = $draft | ConvertTo-Json -Depth 5

$target = Join-Path $PSScriptRoot 'check.json'
if ($Write -and -not (Test-Path $target)) {
    [System.IO.File]::WriteAllText($target, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Output "Written: $target (type: $($draft.type)). Claude should review and add project-specific risk rules."
} else {
    $json
}
