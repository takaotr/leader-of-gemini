# account.ps1 test-mode scenarios; never touches real gemini:antigravity, agy-account:*, or agy-hesap:* entries. # legacy
$ErrorActionPreference = 'Stop'
$site = Split-Path -Parent $PSScriptRoot
$accountScript = Join-Path $site 'scripts\account.ps1'

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using FILETIME = System.Runtime.InteropServices.ComTypes.FILETIME;

public static class TestCred {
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

    public static string GetSecretUtf8(string target) {
        IntPtr p;
        if (!CredRead(target, GENERIC, 0, out p)) return null;
        try {
            CREDENTIAL c = (CREDENTIAL)Marshal.PtrToStructure(p, typeof(CREDENTIAL));
            if (c.CredentialBlobSize <= 0) return string.Empty;
            byte[] buf = new byte[c.CredentialBlobSize];
            Marshal.Copy(c.CredentialBlob, buf, 0, c.CredentialBlobSize);
            return System.Text.Encoding.Unicode.GetString(buf);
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

function Test-RealEntryExists {
    return [TestCred]::Exists('gemini:antigravity')
}

function Get-TestMainUser {
    return [TestCred]::GetUser('test-gemini:antigravity')
}

function Test-CredExists([string]$target) {
    return [TestCred]::Exists($target)
}

function Set-FakeMainLogin([string]$user) {
    & cmdkey /generic:test-gemini:antigravity /user:$user /pass:x | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "cmdkey /generic failed: $user" }
}

function Invoke-Account([string[]]$Arguments) {
    $output = & powershell -NoProfile -ExecutionPolicy Bypass -File $accountScript @Arguments 2>&1
    return [pscustomobject]@{
        Code  = $LASTEXITCODE
        Lines = @($output | ForEach-Object { "$_" })
        Text  = ($output | ForEach-Object { "$_" }) -join "`n"
    }
}

$prevRealState = Test-RealEntryExists
$prevTestRoot = $env:LEADER_OF_GEMINI_TEST_ROOT
$prevTestAgy = $env:LEADER_OF_GEMINI_TEST_AGY

$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("log-account-test-" + [guid]::NewGuid().ToString('N'))
$migRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("log-migrate-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $testRoot, $migRoot | Out-Null

$failures = @()
function Assert-Case([string]$name, [bool]$cond, [string]$detail = '') {
    if (-not $cond) {
        $script:failures += if ($detail) { "$name ($detail)" } else { $name }
    }
}

try {
    $env:LEADER_OF_GEMINI_TEST_ROOT = $testRoot
    $env:LEADER_OF_GEMINI_TEST_AGY = '0'

    # 1. save -Name a, b, c and numbered list
    Set-FakeMainLogin 'a'
    $r1 = Invoke-Account @('save', '-Name', 'a')
    Set-FakeMainLogin 'b'
    $r2 = Invoke-Account @('save', '-Name', 'b')
    Set-FakeMainLogin 'c'
    $r3 = Invoke-Account @('save', '-Name', 'c')
    $listR = Invoke-Account @('list')

    Assert-Case 'save a/b/c ok' ($r1.Code -eq 0 -and $r2.Code -eq 0 -and $r3.Code -eq 0)
    Assert-Case 'list 3 numbered lines' (
        $listR.Code -eq 0 -and
        ($listR.Text -match '(?m)^1\.\s+a - quota open') -and
        ($listR.Text -match '(?m)^2\.\s+b - quota open') -and
        ($listR.Text -match '(?m)^3\. \* c - quota open')
    ) $listR.Text
    Assert-Case 'list total line' ($listR.Lines[-1] -eq 'Total: 3 profiles, active: c') $listR.Lines[-1]

    # 2. switch -> active changes and main credential user matches target profile
    $swR = Invoke-Account @('switch')
    Assert-Case 'switch updates active' ($swR.Code -eq 0 -and $swR.Text -match 'SWITCHED: a' -and (Get-TestMainUser) -eq 'a') $swR.Text

    # 3. exhausted -ResetsIn '2h' -> switch skips exhausted profile; exit 13 when all exhausted
    $null = Invoke-Account @('switch', '-Name', 'b')
    $exB = Invoke-Account @('exhausted', '-ResetsIn', '2h')
    $null = Invoke-Account @('switch', '-Name', 'a')
    $skipR = Invoke-Account @('switch')
    Assert-Case 'switch skips exhausted profile' ($exB.Code -eq 0 -and $skipR.Code -eq 0 -and $skipR.Text -match 'SWITCHED: c' -and (Get-TestMainUser) -eq 'c') $skipR.Text

    $null = Invoke-Account @('exhausted', '-ResetsIn', '2h')
    $swA = Invoke-Account @('switch')
    Assert-Case 'switch returns to single open profile' ($swA.Code -eq 0 -and $swA.Text -match 'SWITCHED: a') $swA.Text

    $null = Invoke-Account @('exhausted', '-ResetsIn', '2h')
    $allEx = Invoke-Account @('switch')
    Assert-Case 'exit 13 when all exhausted' ($allEx.Code -eq 13 -and $allEx.Text -match 'QUOTA:') "$($allEx.Code) $($allEx.Text)"

    # 3b. ineligible -> list shows 'needs verification', switch skips, exit 15 when all ineligible, save clears flag
    Set-FakeMainLogin 'a'
    $null = Invoke-Account @('save', '-Name', 'a')
    Set-FakeMainLogin 'b'
    $null = Invoke-Account @('save', '-Name', 'b')
    Set-FakeMainLogin 'c'
    $null = Invoke-Account @('save', '-Name', 'c')

    $inelC = Invoke-Account @('ineligible')
    $listInel = Invoke-Account @('list')
    $swSkipInel = Invoke-Account @('switch')
    Assert-Case 'ineligible marks active and list shows needs verification' (
        $inelC.Code -eq 0 -and
        $inelC.Text -match 'INELIGIBLE: c' -and
        ($listInel.Text -match '(?m)^3\. \* c - needs verification$') -and
        $swSkipInel.Code -eq 0 -and
        $swSkipInel.Text -match 'SWITCHED: a' -and
        (Get-TestMainUser) -eq 'a'
    ) "$($inelC.Text) | $($listInel.Text) | $($swSkipInel.Text)"

    $null = Invoke-Account @('ineligible')
    $swToB = Invoke-Account @('switch')
    Assert-Case 'switch skips both ineligible profiles' ($swToB.Code -eq 0 -and $swToB.Text -match 'SWITCHED: b' -and (Get-TestMainUser) -eq 'b') $swToB.Text

    $null = Invoke-Account @('ineligible')
    $allInel = Invoke-Account @('switch')
    Assert-Case 'exit 15 when all ineligible' ($allInel.Code -eq 15 -and $allInel.Text -match 'INELIGIBLE:') "$($allInel.Code) $($allInel.Text)"

    Set-FakeMainLogin 'a'
    $null = Invoke-Account @('save', '-Name', 'a')
    Set-FakeMainLogin 'b'
    $null = Invoke-Account @('save', '-Name', 'b')
    Set-FakeMainLogin 'c'
    $reSaveC = Invoke-Account @('save', '-Name', 'c')
    $listCleared = Invoke-Account @('list')
    $swToA = Invoke-Account @('switch', '-Name', 'a')
    Assert-Case 're-saving clears ineligible flag' (
        $reSaveC.Code -eq 0 -and
        ($listCleared.Text -match '(?m)^3\. \* c - quota open$') -and
        $swToA.Code -eq 0
    ) "$($reSaveC.Text) | $($listCleared.Text)"

    # 4. remove -Name 2 (inactive b, by number) -> remaining 2
    $rem2 = Invoke-Account @('remove', '-Name', '2')
    Assert-Case 'remove inactive by number' (
        $rem2.Code -eq 0 -and
        $rem2.Lines[-1] -eq 'REMOVED: b | active: a | remaining: 2' -and
        -not (Test-CredExists 'test-agy-account:b')
    ) $rem2.Text

    # 5. TEST_AGY=1 -> removing active profile rejected, nothing changed
    $env:LEADER_OF_GEMINI_TEST_AGY = '1'
    $remBusy = Invoke-Account @('remove', '-Name', 'a')
    $listBusy = Invoke-Account @('list')
    Assert-Case 'TEST_AGY=1 active remove rejected' (
        $remBusy.Code -eq 1 -and
        (Get-TestMainUser) -eq 'a' -and
        (Test-CredExists 'test-agy-account:a') -and
        $listBusy.Lines[-1] -eq 'Total: 2 profiles, active: a'
    ) $remBusy.Text

    # 6. TEST_AGY=0 -> removing active profile switches to next profile
    $env:LEADER_OF_GEMINI_TEST_AGY = '0'
    $remAct = Invoke-Account @('remove', '-Name', 'a')
    Assert-Case 'TEST_AGY=0 active remove switches' (
        $remAct.Code -eq 0 -and
        $remAct.Lines[-1] -eq 'REMOVED: a | active: c | remaining: 1' -and
        (Get-TestMainUser) -eq 'c' -and
        -not (Test-CredExists 'test-agy-account:a')
    ) $remAct.Text

    # 7. Remove last profile -> main entry deleted, WARNING printed, remaining: 0
    $remLast = Invoke-Account @('remove', '-Name', 'c')
    Assert-Case 'remove last profile' (
        $remLast.Code -eq 0 -and
        $remLast.Text -match 'WARNING: agy signed out; run /add-google-account to sign in again' -and
        $remLast.Lines[-1] -eq 'REMOVED: c | active: none | remaining: 0' -and
        -not (Test-CredExists 'test-gemini:antigravity') -and
        -not (Test-CredExists 'test-agy-account:c')
    ) $remLast.Text

    # 8. add rejected in test mode
    $addTest = Invoke-Account @('add', '-Count', '1')
    Assert-Case 'add rejected in test mode' ($addTest.Code -eq 1) $addTest.Text

    # 9. migrate legacy credentials and legacy state file
    $env:LEADER_OF_GEMINI_TEST_ROOT = $migRoot
    & cmdkey /generic:test-agy-hesap:a@example.com /user:user-a /pass:secret-alpha | Out-Null # legacy
    & cmdkey /generic:test-agy-hesap:b@example.com /user:user-b /pass:secret-beta | Out-Null  # legacy
    $legacyJson = '{"aktif":"a@example.com","hesaplar":[{"ad":"a@example.com","acilis":null},{"ad":"b@example.com","acilis":"2026-12-01T18:00:00"}]}' # legacy
    $legacyStatePath = Join-Path $migRoot 'hesaplar.json' # legacy
    [System.IO.File]::WriteAllText($legacyStatePath, $legacyJson, (New-Object System.Text.UTF8Encoding($false)))

    $mig1 = Invoke-Account @('migrate')
    $newStatePath = Join-Path $migRoot 'accounts.json'
    $newState = if (Test-Path $newStatePath) { Get-Content $newStatePath -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
    $mig2 = Invoke-Account @('migrate')

    # Verify migrated credentials switch cleanly and preserve user name and secret
    $swMig = Invoke-Account @('switch', '-Name', 'b@example.com')
    $swMigUser = Get-TestMainUser
    $secretA = [TestCred]::GetSecretUtf8('test-agy-account:a@example.com')
    $secretB = [TestCred]::GetSecretUtf8('test-agy-account:b@example.com')

    Assert-Case 'migrate legacy entries and state' (
        $mig1.Code -eq 0 -and
        ($mig1.Text -match 'MIGRATED: 2 profiles') -and
        (Test-CredExists 'test-agy-account:a@example.com') -and
        (Test-CredExists 'test-agy-account:b@example.com') -and
        $secretA -eq 'secret-alpha' -and
        $secretB -eq 'secret-beta' -and
        -not (Test-CredExists 'test-agy-hesap:a@example.com') -and # legacy
        -not (Test-CredExists 'test-agy-hesap:b@example.com') -and # legacy
        $null -ne $newState -and
        $newState.active -eq 'a@example.com' -and
        @($newState.accounts).Count -eq 2 -and
        $newState.accounts[0].name -eq 'a@example.com' -and
        $null -eq $newState.accounts[0].resetsAt -and
        $newState.accounts[1].name -eq 'b@example.com' -and
        $newState.accounts[1].resetsAt -eq '2026-12-01T18:00:00' -and
        -not (Test-Path $legacyStatePath) -and
        (Test-Path "$legacyStatePath.migrated") -and # legacy
        $mig2.Code -eq 0 -and
        ($mig2.Text -match 'MIGRATED: 0 profiles') -and
        $swMig.Code -eq 0 -and
        $swMigUser -eq 'user-b'
    ) "mig1=$($mig1.Text) | mig2=$($mig2.Text) | sw=$swMigUser"
} finally {
    $env:LEADER_OF_GEMINI_TEST_ROOT = $prevTestRoot
    $env:LEADER_OF_GEMINI_TEST_AGY = $prevTestAgy

    # Clean up all test Credential Manager entries
    [TestCred]::DeleteAll('test-gemini:antigravity')
    [TestCred]::DeleteAll('test-agy-account:*')
    [TestCred]::DeleteAll('test-agy-hesap:*') # legacy

    foreach ($dir in $testRoot, $migRoot) {
        if (Test-Path $dir) {
            Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

$afterRealState = Test-RealEntryExists
Assert-Case 'real gemini:antigravity untouched' ($prevRealState -eq $afterRealState)

if ($failures.Count -gt 0) {
    Write-Output "ACCOUNT TEST FAILED ($($failures.Count) case(s)):"
    $failures | ForEach-Object { Write-Output "  - $_" }
    exit 1
}

Write-Output 'ACCOUNT TEST PASS: all scenarios verified.'
