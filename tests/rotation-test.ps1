# run-gemini.ps1 account rotation test-mode scenarios (quota + eligibility) and network resume; never touches real credentials or agy.exe.
$ErrorActionPreference = 'Stop'
$site = Split-Path -Parent $PSScriptRoot
$initScript = Join-Path $site 'scripts\init-project.ps1'
$commonScript = Join-Path $site 'scripts\common.ps1'
$utf8 = New-Object System.Text.UTF8Encoding($false)

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using FILETIME = System.Runtime.InteropServices.ComTypes.FILETIME;

public static class RotTestCred {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct CREDENTIAL {
        public int Flags; public int Type; public string TargetName; public string Comment; public FILETIME LastWritten;
        public int CredentialBlobSize; public IntPtr CredentialBlob; public int Persist;
        public int AttributeCount; public IntPtr Attributes; public string TargetAlias; public string UserName;
    }
    const int GENERIC = 1;
    const int ERROR_NOT_FOUND = 1168;
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredRead(string target, int type, int flags, out IntPtr cred);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredDelete(string target, int type, int flags);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredEnumerate(string filter, int flags, out int count, out IntPtr credentials);
    [DllImport("advapi32.dll")] static extern void CredFree(IntPtr cred);

    public static bool Exists(string target) {
        IntPtr p;
        if (!CredRead(target, GENERIC, 0, out p)) return false;
        CredFree(p);
        return true;
    }

    public static string GetUser(string target) {
        IntPtr p;
        if (!CredRead(target, GENERIC, 0, out p)) return null;
        try {
            CREDENTIAL c = (CREDENTIAL)Marshal.PtrToStructure(p, typeof(CREDENTIAL));
            return c.UserName ?? string.Empty;
        } finally {
            CredFree(p);
        }
    }

    public static void DeleteAll(string filter) {
        int count;
        IntPtr credsPtr;
        if (!CredEnumerate(filter, 0, out count, out credsPtr)) {
            int err = Marshal.GetLastWin32Error();
            if (err == ERROR_NOT_FOUND) return;
            return;
        }
        List<string> targets = new List<string>(count);
        try {
            for (int i = 0; i < count; i++) {
                IntPtr entryPtr = Marshal.ReadIntPtr(credsPtr, i * IntPtr.Size);
                CREDENTIAL c = (CREDENTIAL)Marshal.PtrToStructure(entryPtr, typeof(CREDENTIAL));
                if (c.Type == GENERIC && !string.IsNullOrEmpty(c.TargetName)) targets.Add(c.TargetName);
            }
        } finally {
            CredFree(credsPtr);
        }
        foreach (string t in targets) CredDelete(t, GENERIC, 0);
    }
}
'@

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

function Set-FakeMainLogin([string]$user) {
    & cmdkey /generic:test-gemini:antigravity /user:$user /pass:x | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "cmdkey /generic failed: $user" }
}

$prevRealState = [RotTestCred]::Exists('gemini:antigravity')
$prevTestRoot = $env:LEADER_OF_GEMINI_TEST_ROOT
$prevTestAgy = $env:LEADER_OF_GEMINI_TEST_AGY
$prevTestAgyPath = $env:LEADER_OF_GEMINI_TEST_AGY_PATH
$prevAccountModels = $env:LEADER_OF_GEMINI_TEST_ACCOUNT_MODELS

$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("log-rotation-root-" + [guid]::NewGuid().ToString('N'))
$projDir = Join-Path ([System.IO.Path]::GetTempPath()) ("log-rotation-proj-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $testRoot, $projDir | Out-Null

$failures = @()
function Assert-Case([string]$name, [bool]$cond, [string]$detail = '') {
    if (-not $cond) {
        $script:failures += if ($detail) { "$name ($detail)" } else { $name }
    }
}

try {
    # Initialize isolated project with .ai scripts
    $initRes = Invoke-Script $initScript @('-Target', $projDir, '-Name', 'RotSample')
    Assert-Case 'init-project ok' ($initRes.Code -eq 0) $initRes.Text

    $accountScript = Join-Path $projDir '.ai\account.ps1'
    $geminiScript = Join-Path $projDir '.ai\run-gemini.ps1'

    # Create fake agy script + .cmd wrapper inside $testRoot
    $fakePs1 = Join-Path $testRoot 'fake-agy.ps1'
    $fakeCmd = Join-Path $testRoot 'fake-agy.cmd'
    $callsFile = Join-Path $testRoot 'calls.txt'
    $modeFile = Join-Path $testRoot 'mode.txt'
    $stateFile = Join-Path $testRoot 'accounts.json'

    $fakePs1Body = @'
$root = $env:LEADER_OF_GEMINI_TEST_ROOT
$callsFile = Join-Path $root 'calls.txt'
$modeFile = Join-Path $root 'mode.txt'
$stateFile = Join-Path $root 'accounts.json'

$activeName = ''
if (Test-Path $stateFile) {
    $st = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $activeName = "$($st.active)"
}
$prevCalls = @()
if (Test-Path $callsFile) {
    $prevCalls = @(Get-Content $callsFile -Encoding UTF8 | Where-Object { $_ })
}
$callNo = $prevCalls.Count + 1
Add-Content -Path $callsFile -Value "$callNo`:$activeName" -Encoding UTF8

Add-Content -Path (Join-Path $root 'args.txt') -Value (($args -join ' ') -replace '\s+', ' ') -Encoding UTF8

$mode = if (Test-Path $modeFile) { (Get-Content $modeFile -Raw -Encoding UTF8).Trim() } else { 'all-ineligible' }
if ($mode -eq 'mixed') {
    if ($callNo -eq 1) {
        Write-Output 'Individual quota reached for model X. Resets in 2h'
        Write-Output 'AGY_ERROR: {"short_error":"RESOURCE_EXHAUSTED (code 429): Individual quota reached. Resets in 2h.","status":"RESOURCE_EXHAUSTED","error_code":429,"retryable":true}'
        exit 1
    }
    if ($callNo -eq 2) {
        Write-Output 'Eligibility check failed: Your current account is not eligible for Antigravity. Verify your account to continue.'
        exit 1
    }
    Write-Output 'REPORT #001 sent'
    exit 0
}
if ($mode -eq 'report') {
    Write-Output 'REPORT #003 sent'
    exit 0
}
if ($mode -eq 'invalid-model') {
    if ($args -contains '--model') { Write-Output 'Error: invalid model selection'; exit 1 }
    Write-Output 'REPORT #004 sent'
    exit 0
}
if ($mode -eq 'quota-no-reset') {
    Write-Output 'AGY_ERROR: {"short_error":"RESOURCE_EXHAUSTED (code 429)","status":"RESOURCE_EXHAUSTED","error_code":429,"retryable":true}'
    if ($callNo -gt 5) { Write-Output 'REPORT #999 sent' }
    exit 1
}
if ($mode -eq 'quota-prose') {
    Write-Output 'The weekly quota screen resets in one week.'
    Write-Output 'BLOCKED: need a decision about the 5-hour limit text'
    if ($callNo -gt 5) { Write-Output 'REPORT #999 sent' }
    exit 0
}
if ($mode -eq 'network-after-report') {
    $channelFile = Join-Path (Get-Location).Path 'CHANNEL.md'
    $text = [System.IO.File]::ReadAllText($channelFile)
    [System.IO.File]::WriteAllText($channelFile, ($text -replace '(?m)^TURN:\s*GEMINI', 'TURN: CLAUDE'))
    $mode = 'network-always'
}
if ($mode -eq 'network-always' -or ($mode -eq 'network-once' -and $callNo -eq 1)) {
    Write-Output 'Adding the weekly quota screen.'
    Write-Output 'error: There was a network issue connecting to the server, please try again. (response may be truncated)'
    Write-Output 'AGY_ERROR: {"short_error":"request failed: dial tcp: lookup example.invalid: no such host","status":"UNKNOWN","error_code":2,"retryable":true}'
    exit 3
}
if ($mode -eq 'network-once') {
    Write-Output 'REPORT #002 sent'
    exit 0
}
Write-Output 'Eligibility check failed: Your current account is not eligible for Antigravity. Verify your account to continue.'
exit 1
'@
    [System.IO.File]::WriteAllText($fakePs1, $fakePs1Body, $utf8)
    [System.IO.File]::WriteAllText($fakeCmd, "@echo off`r`npowershell -NoProfile -ExecutionPolicy Bypass -File `"$fakePs1`" %*`r`n", $utf8)

    # Verify LEADER_OF_GEMINI_TEST_AGY_PATH is ignored outside test mode
    . $commonScript
    $env:LEADER_OF_GEMINI_TEST_ROOT = ''
    $env:LEADER_OF_GEMINI_TEST_AGY_PATH = $fakeCmd
    $nonTestPath = Get-AgyPath
    Assert-Case 'test agy path ignored outside test mode' ($nonTestPath -ne $fakeCmd) "got=$nonTestPath"

    # Enable test mode
    $env:LEADER_OF_GEMINI_TEST_ROOT = $testRoot
    $env:LEADER_OF_GEMINI_TEST_AGY = '0'
    $env:LEADER_OF_GEMINI_TEST_AGY_PATH = $fakeCmd

    $testModePath = Get-AgyPath
    Assert-Case 'test agy path used in test mode' ($testModePath -eq $fakeCmd) "got=$testModePath"

    # Seed 3 profiles (p1 active, p2, p3)
    foreach ($p in 'p1', 'p2', 'p3') {
        Set-FakeMainLogin $p
        $sv = Invoke-Script $accountScript @('save', '-Name', $p)
        Assert-Case "save $p" ($sv.Code -eq 0) $sv.Text
    }
    $swInit = Invoke-Script $accountScript @('switch', '-Name', 'p1')
    Assert-Case 'initial switch p1' ($swInit.Code -eq 0) $swInit.Text

    # Scenario 1: call 1 quota -> call 2 eligibility -> call 3 success -> exit 0
    [System.IO.File]::WriteAllText($modeFile, 'mixed', $utf8)
    Remove-Item $callsFile -Force -ErrorAction SilentlyContinue

    $run1 = Invoke-Script $geminiScript @('-Prompt', 'run scenario 1')
    $st1 = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $p1State = $st1.accounts | Where-Object { $_.name -eq 'p1' } | Select-Object -First 1
    $p2State = $st1.accounts | Where-Object { $_.name -eq 'p2' } | Select-Object -First 1
    $p3State = $st1.accounts | Where-Object { $_.name -eq 'p3' } | Select-Object -First 1
    $calls1 = @(Get-Content $callsFile -Encoding UTF8 | Where-Object { $_ })

    Assert-Case 'scenario 1 exits 0 after quota + eligibility rotation' (
        $run1.Code -eq 0 -and
        $calls1.Count -eq 3 -and
        $calls1[0] -eq '1:p1' -and
        $calls1[1] -eq '2:p2' -and
        $calls1[2] -eq '3:p3' -and
        [bool]$p1State.resetsAt -and
        -not ($p1State.PSObject.Properties['ineligible'] -and $p1State.ineligible) -and
        ($p2State.PSObject.Properties['ineligible'] -and $p2State.ineligible -eq $true) -and
        -not $p3State.resetsAt -and
        -not ($p3State.PSObject.Properties['ineligible'] -and $p3State.ineligible) -and
        $st1.active -eq 'p3' -and
        ([RotTestCred]::GetUser('test-gemini:antigravity') -eq 'p3')
    ) "code=$($run1.Code) calls=$($calls1 -join ',') active=$($st1.active)`n$($run1.Text)"

    # Scenario 2: all 3 profiles fail eligibility -> exit 15 and BLOCKED: line
    foreach ($p in 'p1', 'p2', 'p3') {
        Set-FakeMainLogin $p
        $null = Invoke-Script $accountScript @('save', '-Name', $p)
    }
    $null = Invoke-Script $accountScript @('switch', '-Name', 'p1')
    [System.IO.File]::WriteAllText($modeFile, 'all-ineligible', $utf8)
    Remove-Item $callsFile -Force -ErrorAction SilentlyContinue

    $run2 = Invoke-Script $geminiScript @('-Prompt', 'run scenario 2')
    $st2 = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $calls2 = @(Get-Content $callsFile -Encoding UTF8 | Where-Object { $_ })
    $allMarkedIneligible = @($st2.accounts | Where-Object { $_.PSObject.Properties['ineligible'] -and $_.ineligible -eq $true }).Count -eq 3

    Assert-Case 'scenario 2 exits 15 with BLOCKED when all profiles ineligible' (
        $run2.Code -eq 15 -and
        $calls2.Count -eq 3 -and
        $allMarkedIneligible -and
        ($run2.Text -match 'BLOCKED: no eligible account - verify the account in the browser, then run /add-google-account') -and
        ($run2.Lines[-1] -match '^BLOCKED:')
    ) "code=$($run2.Code) calls=$($calls2 -join ',') last=$($run2.Lines[-1])`n$($run2.Text)"

    # Scenario 3: no profiles saved + eligibility error -> exit 15 and BLOCKED: line
    foreach ($p in 'p1', 'p2', 'p3') {
        $null = Invoke-Script $accountScript @('remove', '-Name', $p)
    }
    Remove-Item $callsFile -Force -ErrorAction SilentlyContinue
    $run3 = Invoke-Script $geminiScript @('-Prompt', 'run scenario 3')
    Assert-Case 'scenario 3 exits 15 with BLOCKED when no profiles saved' (
        $run3.Code -eq 15 -and
        ($run3.Lines[-1] -match '^BLOCKED: no eligible account')
    ) "code=$($run3.Code) last=$($run3.Lines[-1])`n$($run3.Text)"

    # Network scenarios use the .ps1 fake directly: cmd.exe would cut the multi-line resume prompt
    $env:LEADER_OF_GEMINI_TEST_AGY_PATH = $fakePs1
    $argsFile = Join-Path $testRoot 'args.txt'
    $netFile = Join-Path $testRoot 'net-down.txt'
    foreach ($p in 'p1', 'p2') {
        Set-FakeMainLogin $p
        $null = Invoke-Script $accountScript @('save', '-Name', $p)
    }
    $null = Invoke-Script $accountScript @('switch', '-Name', 'p1')

    # Scenario 4: connection lost, two failed probes, back -> resumes with --continue on the same account
    [System.IO.File]::WriteAllText($modeFile, 'network-once', $utf8)
    Set-Content -Path $netFile -Value 2
    Remove-Item $callsFile, $argsFile -Force -ErrorAction SilentlyContinue
    $run4 = Invoke-Script $geminiScript @('-Prompt', 'run scenario 4', '-NetworkRetrySec', '1')
    $st4 = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $calls4 = @(Get-Content $callsFile -Encoding UTF8 | Where-Object { $_ })
    $args4 = @(Get-Content $argsFile -Encoding UTF8 | Where-Object { $_ })
    $marked4 = @($st4.accounts | Where-Object { $_.resetsAt -or ($_.PSObject.Properties['ineligible'] -and $_.ineligible) })
    Assert-Case 'scenario 4 resumes after the network returns' (
        $run4.Code -eq 0 -and
        ($calls4 -join ',') -eq '1:p1,2:p1' -and
        $args4[0] -notmatch '--continue' -and
        $args4[1] -match '--continue' -and
        $args4[1] -match 'interrupted by a network error.*run scenario 4' -and
        $run4.Text -match 'NETWORK: back after' -and
        (Get-Content $netFile -Raw).Trim() -eq '0' -and
        $st4.active -eq 'p1' -and
        $marked4.Count -eq 0
    ) "code=$($run4.Code) calls=$($calls4 -join ',') args=$($args4 -join ' | ')`n$($run4.Text)"

    # Scenario 5: the network does not return in time -> exit 16
    [System.IO.File]::WriteAllText($modeFile, 'network-always', $utf8)
    Set-Content -Path $netFile -Value 99
    Remove-Item $callsFile -Force -ErrorAction SilentlyContinue
    $run5 = Invoke-Script $geminiScript @('-Prompt', 'run scenario 5', '-NetworkRetrySec', '1', '-NetworkWaitHours', '0')
    Assert-Case 'scenario 5 exits 16 when the network stays down' (
        $run5.Code -eq 16 -and
        @(Get-Content $callsFile | Where-Object { $_ }).Count -eq 1 -and
        $run5.Lines[-1] -match '^BLOCKED: network still down'
    ) "code=$($run5.Code)`n$($run5.Text)"

    # Scenario 6: host reachable but agy keeps failing -> stops after the retry limit
    Remove-Item $callsFile, $netFile -Force -ErrorAction SilentlyContinue
    $run6 = Invoke-Script $geminiScript @('-Prompt', 'run scenario 6', '-NetworkRetrySec', '1', '-NetworkMaxRetries', '2')
    Assert-Case 'scenario 6 exits 16 after the retry limit' (
        $run6.Code -eq 16 -and
        @(Get-Content $callsFile | Where-Object { $_ }).Count -eq 3
    ) "code=$($run6.Code)`n$($run6.Text)"

    # Scenario 7: connection lost after the report reached the channel -> no second run
    $channelFile = Join-Path $projDir 'CHANNEL.md'
    $channelText = [System.IO.File]::ReadAllText($channelFile) -replace '(?m)^TURN:[^\r\n]*', 'TURN: GEMINI'
    [System.IO.File]::WriteAllText($channelFile, $channelText, $utf8)
    [System.IO.File]::WriteAllText($modeFile, 'network-after-report', $utf8)
    Remove-Item $callsFile -Force -ErrorAction SilentlyContinue
    $run7 = Invoke-Script $geminiScript @('-NetworkRetrySec', '1', '-NetworkMaxRetries', '1')
    Assert-Case 'scenario 7 does not rerun when the report was already sent' (
        $run7.Code -eq 0 -and
        @(Get-Content $callsFile | Where-Object { $_ }).Count -eq 1 -and
        $run7.Text -match 'nothing to resume'
    ) "code=$($run7.Code)`n$($run7.Text)"

    # Scenario 8: prose about quotas is not a quota error -> no rotation, no account marked
    [System.IO.File]::WriteAllText($modeFile, 'quota-prose', $utf8)
    Remove-Item $callsFile -Force -ErrorAction SilentlyContinue
    $run8 = Invoke-Script $geminiScript @('-Prompt', 'run scenario 8')
    $st8 = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Case 'scenario 8 ignores quota words in prose' (
        $run8.Code -eq 0 -and
        @(Get-Content $callsFile | Where-Object { $_ }).Count -eq 1 -and
        @($st8.accounts | Where-Object { $_.resetsAt }).Count -eq 0
    ) "code=$($run8.Code)`n$($run8.Text)"

    # Scenario 9: quota error without a reset time -> every account marked once, then exit 13 (no endless switching)
    [System.IO.File]::WriteAllText($modeFile, 'quota-no-reset', $utf8)
    Remove-Item $callsFile -Force -ErrorAction SilentlyContinue
    $run9 = Invoke-Script $geminiScript @('-Prompt', 'run scenario 9', '-QuotaWaitHours', '1')
    $st9 = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Case 'scenario 9 marks accounts when the quota error has no reset time' (
        $run9.Code -eq 13 -and
        @(Get-Content $callsFile | Where-Object { $_ }).Count -eq 2 -and
        @($st9.accounts | Where-Object { $_.resetsAt }).Count -eq 2
    ) "code=$($run9.Code)`n$($run9.Text)"

    # Scenario 10: account without the chosen model -> closest model on that account, MODEL: line logged
    $env:LEADER_OF_GEMINI_TEST_ACCOUNT_MODELS = 'gemini-4-hydrogen-xhigh,gemini-4-hydrogen-medium'
    [System.IO.File]::WriteAllText($modeFile, 'report', $utf8)
    Remove-Item $callsFile, $argsFile -Force -ErrorAction SilentlyContinue
    $run10 = Invoke-Script $geminiScript @('-Prompt', 'run scenario 10', '-Model', 'gemini-4-neon-xhigh')
    $args10 = @(Get-Content $argsFile -Encoding UTF8 | Where-Object { $_ })
    Assert-Case 'scenario 10 falls back to the closest model on the account' (
        $run10.Code -eq 0 -and
        $args10.Count -eq 1 -and
        $args10[0] -match '--model gemini-4-hydrogen-xhigh' -and
        $run10.Text -match 'MODEL: gemini-4-hydrogen-xhigh on this account \(preferred: gemini-4-neon-xhigh\)'
    ) "code=$($run10.Code) args=$($args10 -join ' | ')`n$($run10.Text)"

    # Scenario 11: model list unknown and agy rejects the model -> one retry with the agy default
    $env:LEADER_OF_GEMINI_TEST_ACCOUNT_MODELS = ''
    [System.IO.File]::WriteAllText($modeFile, 'invalid-model', $utf8)
    Remove-Item $callsFile, $argsFile -Force -ErrorAction SilentlyContinue
    $run11 = Invoke-Script $geminiScript @('-Prompt', 'run scenario 11', '-Model', 'gemini-4-neon-xhigh')
    $args11 = @(Get-Content $argsFile -Encoding UTF8 | Where-Object { $_ })
    Assert-Case 'scenario 11 retries once with the agy default' (
        $run11.Code -eq 0 -and
        $args11.Count -eq 2 -and
        $args11[0] -match '--model gemini-4-neon-xhigh' -and
        $args11[1] -notmatch '--model' -and
        $run11.Text -match 'rejected on this account; retrying with agy default'
    ) "code=$($run11.Code) args=$($args11 -join ' | ')`n$($run11.Text)"
} finally {
    $env:LEADER_OF_GEMINI_TEST_ROOT = $prevTestRoot
    $env:LEADER_OF_GEMINI_TEST_AGY = $prevTestAgy
    $env:LEADER_OF_GEMINI_TEST_AGY_PATH = $prevTestAgyPath
    $env:LEADER_OF_GEMINI_TEST_ACCOUNT_MODELS = $prevAccountModels

    [RotTestCred]::DeleteAll('test-gemini:antigravity')
    [RotTestCred]::DeleteAll('test-agy-account:*')

    foreach ($dir in $testRoot, $projDir) {
        if (Test-Path $dir) {
            Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

$afterRealState = [RotTestCred]::Exists('gemini:antigravity')
Assert-Case 'real gemini:antigravity untouched' ($prevRealState -eq $afterRealState)

if ($failures.Count -gt 0) {
    Write-Output "ROTATION TEST FAILED ($($failures.Count) case(s)):"
    $failures | ForEach-Object { Write-Output "  - $_" }
    exit 1
}

Write-Output 'ROTATION TEST PASS: all scenarios verified.'
