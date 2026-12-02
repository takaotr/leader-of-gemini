# install.ps1 and session-prompt.ps1 test scenarios; never touches real ~/.claude, ~/.gemini, or Credential Manager entries.
$ErrorActionPreference = 'Stop'
$site = Split-Path -Parent $PSScriptRoot
$installScript = Join-Path $site 'scripts\install.ps1'
$hookScript = Join-Path $site 'scripts\session-prompt.ps1'
$accountScript = Join-Path $site 'scripts\account.ps1'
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

function Get-FileStateMap([string]$Root) {
    if (-not (Test-Path $Root)) { return @{} }
    $map = @{}
    foreach ($f in @(Get-ChildItem -Path $Root -Recurse -File | Sort-Object FullName)) {
        $h = (Get-FileHash -Path $f.FullName -Algorithm SHA256).Hash
        $map[$f.FullName] = "$($f.LastWriteTimeUtc.Ticks)|$h"
    }
    return $map
}

function Test-MapsEqual($A, $B) {
    if ($A.Count -ne $B.Count) { return $false }
    foreach ($k in $A.Keys) {
        if (-not $B.ContainsKey($k)) { return $false }
        if ($A[$k] -ne $B[$k]) { return $false }
    }
    return $true
}

$prevTestRoot = $env:LEADER_OF_GEMINI_TEST_ROOT
$prevTestAgy = $env:LEADER_OF_GEMINI_TEST_AGY
$prevTestModels = $env:LEADER_OF_GEMINI_TEST_MODELS
$prevEnvModel = $env:LEADER_OF_GEMINI_MODEL

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("log-install-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $tempRoot | Out-Null

$failures = @()
function Assert-Case([string]$name, [bool]$cond, [string]$detail = '') {
    if (-not $cond) {
        $script:failures += if ($detail) { "$name ($detail)" } else { $name }
    }
}

try {
    $testRoot = Join-Path $tempRoot 'test-root'
    New-Item -ItemType Directory -Force $testRoot | Out-Null
    $env:LEADER_OF_GEMINI_TEST_ROOT = $testRoot
    $env:LEADER_OF_GEMINI_TEST_AGY = '0'
    $env:LEADER_OF_GEMINI_TEST_MODELS = ''
    $env:LEADER_OF_GEMINI_MODEL = ''

    # 1. Empty dirs -> install
    $c1 = Join-Path $tempRoot 's1\.claude'
    $g1 = Join-Path $tempRoot 's1\.gemini\antigravity-cli'
    New-Item -ItemType Directory -Force $c1, $g1 | Out-Null

    $r1 = Invoke-Script $installScript @('-ClaudeDir', $c1, '-GeminiDir', $g1)
    $c1SettingsPath = Join-Path $c1 'settings.json'
    $g1SettingsPath = Join-Path $g1 'settings.json'
    $c1Settings = if (Test-Path $c1SettingsPath) { ([System.IO.File]::ReadAllText($c1SettingsPath, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json } else { $null }
    $g1Settings = if (Test-Path $g1SettingsPath) { ([System.IO.File]::ReadAllText($g1SettingsPath, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json } else { $null }
    $expectedHookPath = ([System.IO.Path]::GetFullPath((Join-Path $c1 'skills\leader-of-gemini\scripts\session-prompt.ps1'))).Replace('\', '/')

    Assert-Case 'empty dirs install files' (
        (Test-Path $c1SettingsPath) -and
        (Test-Path $g1SettingsPath) -and
        (Test-Path (Join-Path $c1 'skills\leader-of-gemini\SKILL.md')) -and
        -not (Test-Path (Join-Path $c1 'skills\leader-of-gemini\.git')) -and
        (Test-Path (Join-Path $c1 'skills\add-google-account\SKILL.md')) -and
        (Test-Path (Join-Path $c1 'skills\remove-google-account\SKILL.md')) -and
        (Test-Path (Join-Path $c1 'skills\change-gemini-model\SKILL.md'))
    ) $r1.Text

    Assert-Case 'empty dirs 12 rules and single hook' (
        $null -ne $c1Settings -and
        @($c1Settings.permissions.allow).Count -eq 12 -and
        @($c1Settings.hooks.SessionStart).Count -eq 1 -and
        ($c1Settings.hooks.SessionStart[0].hooks[0].command -eq "powershell -NoProfile -ExecutionPolicy Bypass -File `"$expectedHookPath`"") -and
        ($c1Settings.hooks.SessionStart[0].hooks[0].command -notmatch '\\')
    ) $c1SettingsPath

    Assert-Case 'empty dirs agy settings and MODEL/ACCOUNTS steps' (
        $null -ne $g1Settings -and
        $g1Settings.toolPermission -eq 'always-proceed' -and
        @($g1Settings.permissions.allow).Count -ge 10 -and
        @($g1Settings.permissions.deny).Count -ge 10 -and
        ($r1.Text -match '\[OK\] MODEL') -and
        ($r1.Text -match '\[MISSING\] ACCOUNTS')
    ) $r1.Text

    # 2. Pre-populated Claude settings.json + single-item arrays + run twice (idempotent)
    $c2 = Join-Path $tempRoot 's2\.claude'
    $g2 = Join-Path $tempRoot 's2\.gemini\antigravity-cli'
    New-Item -ItemType Directory -Force $c2, $g2 | Out-Null

    $populatedClaudeJson = @'
{
  "model": "claude-sonnet-4-5",
  "extraList": [
    "single-item"
  ],
  "permissions": {
    "allow": [
      "Bash(git status*)"
    ],
    "deny": [
      "Bash(rm -rf*)"
    ]
  },
  "hooks": {
    "SessionStart": [
      {
        "matcher": "startup",
        "hooks": [
          {
            "type": "command",
            "command": "echo other-hook"
          }
        ]
      }
    ]
  }
}
'@
    $c2SettingsPath = Join-Path $c2 'settings.json'
    [System.IO.File]::WriteAllText($c2SettingsPath, $populatedClaudeJson, $utf8)

    $r2a = Invoke-Script $installScript @('-ClaudeDir', $c2, '-GeminiDir', $g2)
    $r2b = Invoke-Script $installScript @('-ClaudeDir', $c2, '-GeminiDir', $g2)

    $c2Raw = [System.IO.File]::ReadAllText($c2SettingsPath, [System.Text.Encoding]::UTF8)
    $c2Settings = $c2Raw | ConvertFrom-Json
    $backupsC2 = @(Get-ChildItem -Path $c2 -Filter 'settings.json.backup-*')
    $ourHooks = @($c2Settings.hooks.SessionStart | Where-Object {
        @($_.hooks | Where-Object { $_.command -match 'session-prompt\.ps1' }).Count -gt 0
    })

    Assert-Case 'populated settings 2 runs idempotent' (
        $c2Settings.model -eq 'claude-sonnet-4-5' -and
        ($c2Settings.extraList -is [System.Array]) -and @($c2Settings.extraList).Count -eq 1 -and
        ($c2Settings.permissions.deny -is [System.Array]) -and @($c2Settings.permissions.deny).Count -eq 1 -and
        ($c2Raw -match '"deny"\s*:\s*\[') -and
        ($c2Raw -match '"extraList"\s*:\s*\[') -and
        @($c2Settings.permissions.allow).Count -eq 13 -and
        ($c2Settings.permissions.allow -contains 'Bash(git status*)') -and
        @($c2Settings.hooks.SessionStart).Count -eq 2 -and
        $ourHooks.Count -eq 1 -and
        $backupsC2.Count -ge 1 -and
        ($r2b.Text -match '\[OK\] SKILL') -and
        ($r2b.Text -match '\[OK\] CLAUDE_PERMISSIONS') -and
        ($r2b.Text -match '\[OK\] HOOK') -and
        ($r2b.Text -match '\[OK\] AGY_SETTINGS') -and
        ($r2b.Text -match '\[OK\] COMMANDS')
    ) "$($r2a.Text) ||| $($r2b.Text)"

    # 3. Merging existing agy settings (custom allow + single-item deny + custom key)
    $c3 = Join-Path $tempRoot 's3\.claude'
    $g3 = Join-Path $tempRoot 's3\.gemini\antigravity-cli'
    New-Item -ItemType Directory -Force $c3, $g3 | Out-Null
    $populatedAgyJson = @'
{
  "customKey": "keep-me",
  "permissions": {
    "allow": [
      "command(custom-tool)"
    ],
    "deny": [
      "command(custom-deny)"
    ]
  },
  "toolPermission": "ask"
}
'@
    $g3SettingsPath = Join-Path $g3 'settings.json'
    [System.IO.File]::WriteAllText($g3SettingsPath, $populatedAgyJson, $utf8)
    $r3 = Invoke-Script $installScript @('-ClaudeDir', $c3, '-GeminiDir', $g3)
    $g3Settings = ([System.IO.File]::ReadAllText($g3SettingsPath, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json
    $backupsG3 = @(Get-ChildItem -Path $g3 -Filter 'settings.json.backup-*')

    Assert-Case 'agy settings merge' (
        ($r3.Text -match '\[CHANGED\] AGY_SETTINGS') -and
        $backupsG3.Count -ge 1 -and
        $g3Settings.customKey -eq 'keep-me' -and
        $g3Settings.toolPermission -eq 'always-proceed' -and
        ($g3Settings.permissions.allow -contains 'command(custom-tool)') -and
        ($g3Settings.permissions.allow -contains 'command(git)') -and
        ($g3Settings.permissions.deny -contains 'command(custom-deny)') -and
        ($g3Settings.permissions.deny -contains 'command(taskkill)')
    ) $r3.Text

    # 4. Invalid JSON in agy settings -> untouched, [WARN]
    $c4 = Join-Path $tempRoot 's4\.claude'
    $g4 = Join-Path $tempRoot 's4\.gemini\antigravity-cli'
    New-Item -ItemType Directory -Force $c4, $g4 | Out-Null
    $g4SettingsPath = Join-Path $g4 'settings.json'
    [System.IO.File]::WriteAllText($g4SettingsPath, '{broken', $utf8)
    $r4 = Invoke-Script $installScript @('-ClaudeDir', $c4, '-GeminiDir', $g4)
    $g4After = [System.IO.File]::ReadAllText($g4SettingsPath, [System.Text.Encoding]::UTF8)

    Assert-Case 'invalid json agy settings untouched' (
        ($r4.Text -match '\[WARN\] AGY_SETTINGS') -and
        $g4After -eq '{broken'
    ) $r4.Text

    # 5. -Check modifies nothing; reads test account/model
    & cmdkey /generic:test-gemini:antigravity /user:install-test@example.com /pass:x | Out-Null
    $null = Invoke-Script $accountScript @('save', '-Name', 'install-test@example.com')
    [System.IO.File]::WriteAllText((Join-Path $testRoot 'config.json'), '{"model":"test-model-x"}', $utf8)

    $c5 = Join-Path $tempRoot 's5\.claude'
    $g5 = Join-Path $tempRoot 's5\.gemini\antigravity-cli'
    New-Item -ItemType Directory -Force $c5, $g5 | Out-Null
    $beforeC5 = Get-FileStateMap $c5
    $beforeG5 = Get-FileStateMap $g5
    $r5Empty = Invoke-Script $installScript @('-Check', '-ClaudeDir', $c5, '-GeminiDir', $g5)
    $afterC5 = Get-FileStateMap $c5
    $afterG5 = Get-FileStateMap $g5

    $beforeC2 = Get-FileStateMap $c2
    $beforeG2 = Get-FileStateMap $g2
    $r5Full = Invoke-Script $installScript @('-Check', '-ClaudeDir', $c2, '-GeminiDir', $g2)
    $afterC2 = Get-FileStateMap $c2
    $afterG2 = Get-FileStateMap $g2

    Assert-Case '-Check modifies nothing' (
        $r5Empty.Code -eq 20 -and
        ($r5Empty.Text -match '\[MISSING\] CLAUDE_PERMISSIONS') -and
        ($r5Empty.Text -match '\[MISSING\] HOOK') -and
        (Test-MapsEqual $beforeC5 $afterC5) -and
        (Test-MapsEqual $beforeG5 $afterG5) -and
        (Test-MapsEqual $beforeC2 $afterC2) -and
        (Test-MapsEqual $beforeG2 $afterG2) -and
        ($r5Full.Text -match '\[OK\] MODEL test-model-x \(config\)') -and
        ($r5Full.Text -match '\[OK\] ACCOUNTS 1 profile')
    ) "$($r5Empty.Text) ||| $($r5Full.Text)"

    # 6. -Uninstall removes only ours
    $g2BeforeHash = (Get-FileHash -Path (Join-Path $g2 'settings.json') -Algorithm SHA256).Hash
    $r6 = Invoke-Script $installScript @('-Uninstall', '-ClaudeDir', $c2, '-GeminiDir', $g2)
    $c2UninstRaw = [System.IO.File]::ReadAllText($c2SettingsPath, [System.Text.Encoding]::UTF8)
    $c2Uninst = $c2UninstRaw | ConvertFrom-Json
    $g2AfterHash = (Get-FileHash -Path (Join-Path $g2 'settings.json') -Algorithm SHA256).Hash

    Assert-Case '-Uninstall removes only ours' (
        $r6.Code -eq 0 -and
        $c2Uninst.model -eq 'claude-sonnet-4-5' -and
        ($c2Uninst.permissions.allow -is [System.Array]) -and
        @($c2Uninst.permissions.allow).Count -eq 1 -and
        $c2Uninst.permissions.allow[0] -eq 'Bash(git status*)' -and
        ($c2UninstRaw -match '"allow"\s*:\s*\[') -and
        ($c2Uninst.permissions.deny -is [System.Array]) -and
        @($c2Uninst.permissions.deny).Count -eq 1 -and
        ($c2Uninst.hooks.SessionStart -is [System.Array]) -and
        @($c2Uninst.hooks.SessionStart).Count -eq 1 -and
        $c2Uninst.hooks.SessionStart[0].hooks[0].command -eq 'echo other-hook' -and
        -not (Test-Path (Join-Path $c2 'skills\add-google-account')) -and
        -not (Test-Path (Join-Path $c2 'skills\remove-google-account')) -and
        -not (Test-Path (Join-Path $c2 'skills\change-gemini-model')) -and
        (Test-Path (Join-Path $c2 'skills\leader-of-gemini\SKILL.md')) -and
        $g2BeforeHash -eq $g2AfterHash -and
        ($r6.Text -match 'account\.ps1 remove')
    ) "$($r6.Text)`n$c2UninstRaw"

    # 7. session-prompt.ps1 emits valid single-line ASCII JSON
    $r7 = Invoke-Script $hookScript @()
    $hasNonAscii = $false
    foreach ($ch in $r7.Text.ToCharArray()) {
        if ([int]$ch -gt 127) { $hasNonAscii = $true; break }
    }
    $hookObj = $null
    try { $hookObj = $r7.Text | ConvertFrom-Json -ErrorAction Stop } catch { $hookObj = $null }
    $ctx = if ($hookObj -and $hookObj.hookSpecificOutput) { "$($hookObj.hookSpecificOutput.additionalContext)" } else { '' }

    Assert-Case 'session-prompt.ps1 single-line ASCII JSON' (
        $r7.Code -eq 0 -and
        $r7.Lines.Count -eq 1 -and
        -not $hasNonAscii -and
        $null -ne $hookObj -and
        $hookObj.hookSpecificOutput.hookEventName -eq 'SessionStart' -and
        ($ctx -match 'leader-of-gemini') -and
        ($ctx -match 'AskUserQuestion') -and
        ($ctx -match '/add-google-account') -and
        ($ctx -match '/remove-google-account') -and
        ($ctx -match '/change-gemini-model')
    ) $r7.Text

    # 8. Invalid legacy hesaplar.json emits [WARN] ACCOUNTS and install continues normally
    $badMigRoot = Join-Path $tempRoot 's8-root'
    $c8 = Join-Path $tempRoot 's8\.claude'
    $g8 = Join-Path $tempRoot 's8\.gemini\antigravity-cli'
    New-Item -ItemType Directory -Force $badMigRoot, $c8, $g8 | Out-Null
    $badLegacyFile = Join-Path $badMigRoot 'hesaplar.json'
    [System.IO.File]::WriteAllText($badLegacyFile, '{broken', $utf8)
    $env:LEADER_OF_GEMINI_TEST_ROOT = $badMigRoot
    try {
        $r8 = Invoke-Script $installScript @('-ClaudeDir', $c8, '-GeminiDir', $g8)
    } finally {
        $env:LEADER_OF_GEMINI_TEST_ROOT = $testRoot
    }

    Assert-Case 'invalid legacy hesaplar.json warns and continues' (
        ($r8.Text -match '\[WARN\] ACCOUNTS legacy migration failed: .+') -and
        ($r8.Text -match '\[MISSING\] ACCOUNTS no saved profiles') -and
        ($r8.Text -match 'RESULT: INCOMPLETE\b') -and
        ($r8.Text -notmatch 'MIGRATED:') -and
        (Test-Path $badLegacyFile) -and
        (-not (Test-Path (Join-Path $badMigRoot 'accounts.json')))
    ) $r8.Text
} finally {
    $env:LEADER_OF_GEMINI_TEST_ROOT = $prevTestRoot
    $env:LEADER_OF_GEMINI_TEST_AGY = $prevTestAgy
    $env:LEADER_OF_GEMINI_TEST_MODELS = $prevTestModels
    $env:LEADER_OF_GEMINI_MODEL = $prevEnvModel

    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using FILETIME = System.Runtime.InteropServices.ComTypes.FILETIME;
public static class InstallTestCred {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct CREDENTIAL {
        public int Flags; public int Type; public string TargetName; public string Comment; public FILETIME LastWritten;
        public int CredentialBlobSize; public IntPtr CredentialBlob; public int Persist;
        public int AttributeCount; public IntPtr Attributes; public string TargetAlias; public string UserName;
    }
    const int GENERIC = 1;
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredDelete(string target, int type, int flags);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredEnumerate(string filter, int flags, out int count, out IntPtr credentials);
    [DllImport("advapi32.dll")] static extern void CredFree(IntPtr cred);
    public static void DeleteAll(string filter) {
        int count; IntPtr ptr;
        if (!CredEnumerate(filter, 0, out count, out ptr)) return;
        List<string> names = new List<string>(count);
        try {
            for (int i = 0; i < count; i++) {
                CREDENTIAL c = (CREDENTIAL)Marshal.PtrToStructure(Marshal.ReadIntPtr(ptr, i * IntPtr.Size), typeof(CREDENTIAL));
                if (c.Type == GENERIC && !string.IsNullOrEmpty(c.TargetName)) names.Add(c.TargetName);
            }
        } finally { CredFree(ptr); }
        foreach (string n in names) CredDelete(n, GENERIC, 0);
    }
}
'@
    [InstallTestCred]::DeleteAll('test-gemini:antigravity')
    [InstallTestCred]::DeleteAll('test-agy-account:*')
    [InstallTestCred]::DeleteAll('test-agy-hesap:*') # legacy

    if (Test-Path $tempRoot) {
        Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($failures.Count -gt 0) {
    Write-Output "INSTALL TEST FAILED ($($failures.Count) case(s)):"
    $failures | ForEach-Object { Write-Output "  - $_" }
    exit 1
}

Write-Output 'INSTALL TEST PASS: all scenarios verified.'
