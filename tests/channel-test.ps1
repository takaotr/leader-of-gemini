# End-to-end channel test: init-project.ps1 -> send.ps1 -> wait.ps1 -> send.ps1 -> check.ps1
$ErrorActionPreference = 'Stop'
$site = Split-Path -Parent $PSScriptRoot
$initScript = Join-Path $site 'scripts\init-project.ps1'
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Invoke-Script([string]$File, [string[]]$Arguments) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & powershell -NoProfile -ExecutionPolicy Bypass -File $File @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    return [pscustomobject]@{
        Code  = $code
        Lines = @($output | ForEach-Object { "$_" })
        Text  = ($output | ForEach-Object { "$_" }) -join "`n"
    }
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("log-channel-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $tmp | Out-Null

$failures = @()
function Assert-Case([string]$name, [bool]$cond, [string]$detail = '') {
    if (-not $cond) {
        $script:failures += if ($detail) { "$name ($detail)" } else { $name }
    }
}

try {
    # 1. init-project.ps1 creates expected project layout
    $initRes = Invoke-Script $initScript @('-Target', $tmp, '-Name', 'SampleApp')
    $channelFile = Join-Path $tmp 'CHANNEL.md'
    $projectFile = Join-Path $tmp 'PROJECT.md'
    $geminiFile = Join-Path $tmp 'GEMINI.md'
    $sendScript = Join-Path $tmp '.ai\send.ps1'
    $waitScript = Join-Path $tmp '.ai\wait.ps1'
    $checkScript = Join-Path $tmp '.ai\check.ps1'

    Assert-Case 'init-project creates layout' (
        $initRes.Code -eq 0 -and
        (Test-Path $channelFile) -and
        (Test-Path $projectFile) -and
        (Test-Path $geminiFile) -and
        (Test-Path $sendScript) -and
        (Test-Path $waitScript) -and
        (Test-Path $checkScript) -and
        (Test-Path (Join-Path $tmp '.ai\tasks')) -and
        (Test-Path (Join-Path $tmp '.ai\research')) -and
        (Test-Path (Join-Path $tmp '.ai\logs'))
    ) $initRes.Text

    # 2. send.ps1 TASK -> #001, TURN: GEMINI, LAST_MESSAGE: #001, PHASE: F1
    $taskBody = Join-Path $tmp '.ai\task-body.md'
    [System.IO.File]::WriteAllText($taskBody, 'Implement F1 baseline.', $utf8)
    $s1 = Invoke-Script $sendScript @('-From', 'CLAUDE', '-Type', 'TASK', '-File', $taskBody, '-Phase', 'F1', '-Turn', 'GEMINI')
    $ch1 = [System.IO.File]::ReadAllText($channelFile, [System.Text.Encoding]::UTF8)

    $dot = [char]0x00B7
    $arrow = [char]0x2192
    $expectedHeader1 = "### #001 $dot CLAUDE $arrow GEMINI $dot TASK"

    Assert-Case 'send.ps1 appends #001 TASK and updates STATUS' (
        $s1.Code -eq 0 -and
        $ch1.Contains($expectedHeader1) -and
        ($ch1 -match '(?m)^TURN:\s*GEMINI\s*$') -and
        ($ch1 -match '(?m)^LAST_MESSAGE:\s*#001\s*$') -and
        ($ch1 -match '(?m)^PHASE:\s*F1\s*$')
    ) "$($s1.Text)`n$ch1"

    # 3. wait.ps1 -Who GEMINI -TimeoutMin 1 returns immediately with exit 0
    $w1 = Invoke-Script $waitScript @('-Who', 'GEMINI', '-TimeoutMin', '1')
    Assert-Case 'wait.ps1 returns exit 0 for GEMINI' (
        $w1.Code -eq 0 -and
        ($w1.Text -match 'YOUR TURN \(GEMINI\)') -and
        ($w1.Text -match 'Implement F1 baseline\.')
    ) "$($w1.Code): $($w1.Text)"

    # 4. second send.ps1 (GEMINI REPORT, -ReplyTo 1, -Turn CLAUDE) -> #002
    $repBody = Join-Path $tmp '.ai\draft.md'
    [System.IO.File]::WriteAllText($repBody, 'F1 done and tested.', $utf8)
    $s2 = Invoke-Script $sendScript @('-From', 'GEMINI', '-Type', 'REPORT', '-ReplyTo', '1', '-Turn', 'CLAUDE', '-File', $repBody)
    $ch2 = [System.IO.File]::ReadAllText($channelFile, [System.Text.Encoding]::UTF8)
    $expectedHeader2 = "### #002 $dot GEMINI $arrow CLAUDE $dot REPORT"

    Assert-Case 'send.ps1 appends #002 REPORT with reply to #001' (
        $s2.Code -eq 0 -and
        $ch2.Contains($expectedHeader2) -and
        ($ch2 -match 'reply to: #001') -and
        ($ch2 -match '(?m)^TURN:\s*CLAUDE\s*$') -and
        ($ch2 -match '(?m)^LAST_MESSAGE:\s*#002\s*$')
    ) "$($s2.Text)`n$ch2"

    # 5. check.ps1 runs against a tiny .ai/check.json with one passing step
    $siteDir = Join-Path $tmp 'site'
    New-Item -ItemType Directory -Force $siteDir | Out-Null
    & git -C $siteDir init -q
    & git -C $siteDir config user.email 'test@example.com'
    & git -C $siteDir config user.name 'Test'
    [System.IO.File]::WriteAllText((Join-Path $siteDir 'README.md'), "sample`n", $utf8)
    & git -C $siteDir add README.md
    & git -C $siteDir commit -q -m 'init'

    $checkCfg = @'
{
  "type": "sample",
  "dir": "site",
  "steps": [
    {
      "name": "SMOKE",
      "command": "cmd /c echo PASS",
      "summary": "PASS",
      "fast": true
    }
  ],
  "risk": [],
  "secrets": [],
  "assets": ""
}
'@
    [System.IO.File]::WriteAllText((Join-Path $tmp '.ai\check.json'), $checkCfg, $utf8)
    $chk = Invoke-Script $checkScript @()
    Assert-Case 'check.ps1 passes with tiny check.json' (
        $chk.Code -eq 0 -and
        ($chk.Text -match '== PROJECT: sample') -and
        ($chk.Text -match 'Working tree clean') -and
        ($chk.Text -match '== SMOKE') -and
        ($chk.Text -match 'PASS')
    ) "$($chk.Code): $($chk.Text)"
} finally {
    if (Test-Path $tmp) {
        Remove-Item -Path $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($failures.Count -gt 0) {
    Write-Output "CHANNEL TEST FAILED ($($failures.Count) case(s)):"
    $failures | ForEach-Object { Write-Output "  - $_" }
    exit 1
}

Write-Output 'CHANNEL TEST PASS: all scenarios verified.'
