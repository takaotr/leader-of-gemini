# Short project status report and automated risk scan (Claude's review tool).
# Steps and rules are read from .ai\check.json (generated as a draft by detect-project.ps1 and tailored by Claude).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File .ai\check.ps1 [-Base <commit>] [-Url http://127.0.0.1:8000/,...] [-SkipTests]
param(
    [string]$Base = '',        # if given, prints Base..HEAD diff summary
    [string[]]$Url = @(),      # if given, checks HTTP status codes
    [switch]$SkipTests         # runs only steps marked 'fast'
)

$configFile = Join-Path $PSScriptRoot 'check.json'
if (-not (Test-Path $configFile)) { Write-Output 'check.json not found: run detect-project.ps1 -Write first and review the file.'; exit 1 }
$cfg = Get-Content $configFile -Raw -Encoding UTF8 | ConvertFrom-Json
$projectDir = Join-Path (Split-Path -Parent $PSScriptRoot) $cfg.dir
if (-not (Test-Path $projectDir)) { Write-Output "$($cfg.dir)/ not found"; exit 1 }
Push-Location $projectDir
$ansi = [char]27 + '\[[0-9;]*[A-Za-z]'

function Truncate-Line([string]$s, [int]$n = 140) { if ($s.Length -gt $n) { $s.Substring(0, $n) + '...' } else { $s } }

try {
    Write-Output "== PROJECT: $($cfg.type)"
    Write-Output '== GIT'
    git log --oneline -12
    $changed = @(git status --short)
    if ($changed.Count) { Write-Output "Uncommitted: $($changed.Count) file(s)"; $changed | Select-Object -First 10 } else { Write-Output 'Working tree clean' }
    if ($Base) { Write-Output "-- $Base..HEAD"; git diff --shortstat "$Base..HEAD"; git diff --stat=120 "$Base..HEAD" | Select-Object -SkipLast 1 | Select-Object -First 60 }

    # Sensitive files must stay out of git and remain valid UTF-8
    foreach ($sec in @($cfg.secrets)) {
        if (git ls-files $sec 2>$null) { Write-Output "== $sec is in git [CRITICAL]" }
        if (Test-Path $sec) {
            $utfOk = try { (New-Object System.Text.UTF8Encoding($false, $true)).GetString([System.IO.File]::ReadAllBytes((Resolve-Path $sec))) | Out-Null; $true } catch { $false }
            if (-not $utfOk) { Write-Output "== $sec invalid UTF-8 [CRITICAL]" }
        }
    }

    foreach ($step in @($cfg.steps)) {
        if ($SkipTests -and -not $step.fast) { continue }
        if ($step.requires -and -not (Test-Path $step.requires)) { continue }
        Write-Output "== $($step.name)"
        $output = (cmd.exe /c "$($step.command) 2>&1" | Out-String) -replace $ansi, ''
        $code = $LASTEXITCODE
        $lines = $output -split "`r?`n" | Where-Object { $_.Trim() }
        if ($code -ne 0) { Write-Output "FAILED (exit $code)"; $lines | Select-Object -Last 40; continue }
        $summary = if ($step.summary) { @($lines | Where-Object { $_ -match $step.summary } | Select-Object -Last 3) } else { @() }
        if ($summary.Count) { $summary } else { 'PASS' }
    }

    Write-Output '== RISK SCAN (file:line)'
    $extensions = '*.php', '*.js', '*.jsx', '*.ts', '*.tsx', '*.vue', '*.svelte', '*.css', '*.dart', '*.swift', '*.py', '*.go', '*.rs', '*.cs', '*.kt', '*.java'
    foreach ($r in @($cfg.risk)) {
        $paths = $r.paths -split ',' | Where-Object { Test-Path $_ }
        if (-not $paths) { continue }
        $hits = @(Get-ChildItem -Recurse -File -Path $paths -Include $extensions |
            Where-Object { $_.FullName -notmatch '\\(node_modules|vendor|\.git|build|dist|\.dart_tool|Pods)\\' } |
            Select-String -Pattern $r.pattern)
        if ($hits.Count) {
            Write-Output "-- $($r.name) ($($hits.Count))"
            $hits | Select-Object -First 15 | ForEach-Object { Truncate-Line ("{0}:{1}: {2}" -f (Resolve-Path -Relative $_.Path), $_.LineNumber, $_.Line.Trim()) }
        }
    }

    if ($cfg.assets -and (Test-Path $cfg.assets)) {
        Write-Output '== ASSET SIZES (raw / gzip KB)'
        Get-ChildItem $cfg.assets -File -Include *.css, *.js -Recurse | Sort-Object Length -Descending | Select-Object -First 15 | ForEach-Object {
            $bytes = [System.IO.File]::ReadAllBytes($_.FullName)
            $ms = New-Object System.IO.MemoryStream
            $gz = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionLevel]::Optimal)
            $gz.Write($bytes, 0, $bytes.Length); $gz.Close()
            '{0,-45} {1,8:N1} {2,8:N1}' -f $_.Name, ($bytes.Length / 1KB), ($ms.ToArray().Length / 1KB)
        }
    }

    if ($Url.Count) {
        Write-Output '== HTTP'
        foreach ($u in ($Url -split ',' | Where-Object { $_ })) {
            $resp = curl.exe -s -o NUL -w '%{http_code} %{redirect_url}' $u
            "{0}  {1}" -f $resp, $u
        }
    }
} finally {
    Pop-Location
}
