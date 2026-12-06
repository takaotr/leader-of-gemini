# Installs the leader-of-gemini kit into a project.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\init-project.ps1" -Target C:\project [-Name "Project Name"]
# Does not overwrite existing CHANNEL.md / GEMINI.md / PROJECT.md; always updates scripts.
param(
    [Parameter(Mandatory = $true)][string]$Target,
    [string]$Name = ''
)

$ErrorActionPreference = 'Stop'
$kit = Split-Path -Parent $PSScriptRoot
if (-not $Name) { $Name = Split-Path -Leaf $Target }
$utf8 = New-Object System.Text.UTF8Encoding($false)

New-Item -ItemType Directory -Force (Join-Path $Target '.ai\tasks'), (Join-Path $Target '.ai\research'), (Join-Path $Target '.ai\logs') | Out-Null
foreach ($s in 'wait.ps1', 'send.ps1', 'check.ps1', 'run-gemini.ps1', 'account.ps1', 'model.ps1', 'common.ps1', 'responsive-check.mjs', 'detect-project.ps1', 'schema-diff.php', 'text-compare.mjs') {
    Copy-Item (Join-Path $PSScriptRoot $s) (Join-Path $Target ".ai\$s") -Force
    Write-Output "script: .ai\$s"
}

foreach ($tpl in 'CHANNEL.md', 'GEMINI.md', 'PROJECT.md') {
    $targetFile = Join-Path $Target $tpl
    if (Test-Path $targetFile) { Write-Output "skipped (already exists): $tpl"; continue }
    $text = [System.IO.File]::ReadAllText((Join-Path $kit "templates\$tpl"), [System.Text.Encoding]::UTF8)
    $text = $text.Replace('{{PROJECT_NAME}}', $Name).Replace('{{DATE}}', (Get-Date -Format 'yyyy-MM-dd HH:mm'))
    [System.IO.File]::WriteAllText($targetFile, $text, $utf8)
    Write-Output "template: $tpl"
}

# Working files that must stay out of git
$ignoreFile = Join-Path $Target '.ai\.gitignore'
if (-not (Test-Path $ignoreFile)) { [System.IO.File]::WriteAllText($ignoreFile, "logs/`nagy.lock`ndraft.md`n", $utf8) }

Write-Output "Setup complete: $Target (next: PROJECT.md, GEMINI.md section 5, and .ai\tasks\F*.md)"
