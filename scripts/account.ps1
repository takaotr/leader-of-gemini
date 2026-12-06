# Local account profiles for agy (Antigravity CLI): each account's login lives in its own Windows Credential Manager entry.
# agy reads from a single entry (gemini:antigravity). This script swaps that entry with saved profiles; secrets never
# touch disk, stdout, or the network -- they are only copied between Credential Manager entries.
# State file (contains no secrets): %LOCALAPPDATA%\leader-of-gemini\accounts.json
# Test mode: when $env:LEADER_OF_GEMINI_TEST_ROOT is set, state is <TEST_ROOT>\accounts.json, main entry is test-gemini:antigravity,
#            profile prefix is test-agy-account:, and agy running state is controlled by $env:LEADER_OF_GEMINI_TEST_AGY -eq '1'.
#
# Usage:
#   account.ps1 add [-Count 1 | -Total 10]       opens agy login windows for new accounts; user signs in with a different account each time
#   account.ps1 save [-Name label]               saves the currently signed-in agy session as a profile (defaults to last login email)
#   account.ps1 list                             lists numbered profiles, the active one, and quota status
#   account.ps1 switch [-Name label]             switches to the given profile or the next profile with open quota
#   account.ps1 exhausted [-ResetsIn '4h 23m']   marks the active profile exhausted; resetsAt = now + ResetsIn (default 5 hours)
#   account.ps1 ineligible                       marks the active profile ineligible (needs browser verification)
#   account.ps1 remove -Name <label|number>      removes a profile from this machine (revoke Google access at https://myaccount.google.com/permissions)
#   account.ps1 migrate                          migrates legacy Credential Manager entries and legacy state file if present
# Exit codes: 0 ok, 1 error, 13 all eligible profiles exhausted (output: 'QUOTA: all profiles exhausted, earliest yyyy-MM-ddTHH:mm:ss'), 15 all profiles ineligible
param(
    [Parameter(Mandatory = $true, Position = 0)][ValidateSet('add', 'save', 'list', 'switch', 'exhausted', 'ineligible', 'remove', 'migrate')][string]$Command,
    [string]$Name = '',
    [int]$Total = 0,
    [int]$Count = 0,
    [int]$LoginTimeoutMin = 10,
    [string]$ResetsIn = ''   # duration part of Google's 'Resets in 1w 2d 4h 23m 10s' message
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
$testMode = Test-ModelTestMode
$mainTarget = if ($testMode) { 'test-gemini:antigravity' } else { 'gemini:antigravity' }
$prefix = if ($testMode) { 'test-agy-account:' } else { 'agy-account:' }
$legacyPrefix = if ($testMode) { 'test-agy-hesap:' } else { 'agy-hesap:' } # legacy
$stateFile = if ($testMode) {
    Join-Path $env:LEADER_OF_GEMINI_TEST_ROOT 'accounts.json'
} else {
    Join-Path $env:LOCALAPPDATA 'leader-of-gemini\accounts.json'
}
$legacyStateFile = if ($testMode) {
    Join-Path $env:LEADER_OF_GEMINI_TEST_ROOT 'hesaplar.json' # legacy
} else {
    Join-Path $env:LOCALAPPDATA 'leader-of-gemini\hesaplar.json' # legacy
}

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using FILETIME = System.Runtime.InteropServices.ComTypes.FILETIME;

public static class AgyCredential {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct CREDENTIAL {
        public int Flags; public int Type; public string TargetName; public string Comment; public FILETIME LastWritten;
        public int CredentialBlobSize; public IntPtr CredentialBlob; public int Persist;
        public int AttributeCount; public IntPtr Attributes; public string TargetAlias; public string UserName;
    }
    const int GENERIC = 1;
    const int ERROR_NOT_FOUND = 1168;
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredRead(string target, int type, int flags, out IntPtr cred);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredWrite(ref CREDENTIAL cred, int flags);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredDelete(string target, int type, int flags);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredEnumerate(string filter, int flags, out int count, out IntPtr credentials);
    [DllImport("advapi32.dll")] static extern void CredFree(IntPtr cred);

    public static bool Exists(string target) {
        IntPtr p;
        if (!CredRead(target, GENERIC, 0, out p)) return false;
        CredFree(p);
        return true;
    }

    // Copies credential blob, user name, and persistence type to another target.
    public static void Copy(string source, string target) {
        IntPtr p;
        if (!CredRead(source, GENERIC, 0, out p)) throw new InvalidOperationException("Credential not found: " + source);
        try {
            CREDENTIAL c = (CREDENTIAL)Marshal.PtrToStructure(p, typeof(CREDENTIAL));
            CREDENTIAL next = new CREDENTIAL {
                Type = GENERIC, TargetName = target, UserName = c.UserName, Persist = c.Persist,
                CredentialBlobSize = c.CredentialBlobSize, CredentialBlob = c.CredentialBlob
            };
            if (!CredWrite(ref next, 0)) throw new Win32Exception(Marshal.GetLastWin32Error());
        } finally {
            CredFree(p);
        }
    }

    // Copies source to target, reads target back to verify identical UserName and blob bytes, and deletes source only on match.
    public static void CopyVerifyAndDelete(string source, string target) {
        IntPtr pSrc = IntPtr.Zero;
        IntPtr pDst = IntPtr.Zero;
        if (!CredRead(source, GENERIC, 0, out pSrc)) throw new InvalidOperationException("Credential not found: " + source);
        try {
            CREDENTIAL src = (CREDENTIAL)Marshal.PtrToStructure(pSrc, typeof(CREDENTIAL));
            CREDENTIAL next = new CREDENTIAL {
                Type = GENERIC, TargetName = target, UserName = src.UserName, Persist = src.Persist,
                CredentialBlobSize = src.CredentialBlobSize, CredentialBlob = src.CredentialBlob
            };
            if (!CredWrite(ref next, 0)) throw new Win32Exception(Marshal.GetLastWin32Error());

            if (!CredRead(target, GENERIC, 0, out pDst)) throw new InvalidOperationException("Copied credential could not be read back: " + target);
            CREDENTIAL dst = (CREDENTIAL)Marshal.PtrToStructure(pDst, typeof(CREDENTIAL));
            if ((src.UserName ?? string.Empty) != (dst.UserName ?? string.Empty)) {
                throw new InvalidOperationException("UserName mismatch after migration for " + target);
            }
            if (src.CredentialBlobSize != dst.CredentialBlobSize) {
                throw new InvalidOperationException("Blob size mismatch after migration for " + target);
            }
            if (src.CredentialBlobSize > 0) {
                byte[] bSrc = new byte[src.CredentialBlobSize];
                byte[] bDst = new byte[dst.CredentialBlobSize];
                Marshal.Copy(src.CredentialBlob, bSrc, 0, src.CredentialBlobSize);
                Marshal.Copy(dst.CredentialBlob, bDst, 0, dst.CredentialBlobSize);
                for (int i = 0; i < bSrc.Length; i++) {
                    if (bSrc[i] != bDst[i]) throw new InvalidOperationException("Blob content mismatch after migration for " + target);
                }
            }
        } finally {
            if (pDst != IntPtr.Zero) CredFree(pDst);
            CredFree(pSrc);
        }
        CredDelete(source, GENERIC, 0);
    }

    public static string[] ListTargets(string filter) {
        int count;
        IntPtr credsPtr;
        if (!CredEnumerate(filter, 0, out count, out credsPtr)) {
            int err = Marshal.GetLastWin32Error();
            if (err == ERROR_NOT_FOUND) return new string[0];
            throw new Win32Exception(err);
        }
        try {
            List<string> targets = new List<string>(count);
            for (int i = 0; i < count; i++) {
                IntPtr entryPtr = Marshal.ReadIntPtr(credsPtr, i * IntPtr.Size);
                CREDENTIAL c = (CREDENTIAL)Marshal.PtrToStructure(entryPtr, typeof(CREDENTIAL));
                if (c.Type == GENERIC && !string.IsNullOrEmpty(c.TargetName)) {
                    targets.Add(c.TargetName);
                }
            }
            return targets.ToArray();
        } finally {
            CredFree(credsPtr);
        }
    }

    public static void Delete(string target) { CredDelete(target, GENERIC, 0); }
}
'@

function Read-State {
    if (Test-Path $stateFile) {
        $d = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $d.accounts) { $d.accounts = @() }
        return $d
    }
    return [pscustomobject]@{ active = ''; accounts = @() }
}

function Write-State($d) {
    New-Item -ItemType Directory -Force (Split-Path $stateFile) | Out-Null
    $d | ConvertTo-Json -Depth 4 | Set-Content -Path $stateFile -Encoding UTF8
}

function Test-QuotaOpen($acct) {
    -not $acct.resetsAt -or [datetime]$acct.resetsAt -le (Get-Date)
}

function Test-Ineligible($acct) {
    [bool]($acct -and $acct.PSObject.Properties['ineligible'] -and $acct.ineligible)
}

function Test-AccountUsable($acct) {
    (Test-QuotaOpen $acct) -and -not (Test-Ineligible $acct)
}

function Set-AccountProperty($acct, [string]$propName, $value) {
    if ($acct.PSObject.Properties[$propName]) {
        $acct.$propName = $value
    } else {
        $acct | Add-Member -MemberType NoteProperty -Name $propName -Value $value
    }
}

# '1w 2d 4h 23m 10s' -> TimeSpan; defaults to 5 hours if unparseable
function Resolve-Duration([string]$text) {
    $m = [regex]::Match($text, '(?:(\d+)w)?\s*(?:(\d+)d)?\s*(?:(\d+)h)?\s*(?:(\d+)m)?\s*(?:(\d+)s)?')
    $g = 1..5 | ForEach-Object { if ($m.Groups[$_].Success) { [int]$m.Groups[$_].Value } else { 0 } }
    $span = New-TimeSpan -Days ($g[0] * 7 + $g[1]) -Hours $g[2] -Minutes $g[3] -Seconds $g[4]
    if ($span.TotalSeconds -eq 0) { return New-TimeSpan -Hours 5 }
    if ($span.TotalSeconds -lt 60) { return New-TimeSpan -Seconds 60 }
    return $span
}

function Test-AgyRunning {
    if ($testMode) { return ($env:LEADER_OF_GEMINI_TEST_AGY -eq '1') }
    [bool](Get-Process agy -ErrorAction SilentlyContinue)
}

# Last signed-in email from agy logs ('applyAuthResult: email=...'); if -After is given, only logs newer than that
function Get-LastEmail([datetime]$After = [datetime]::MinValue) {
    if ($testMode) { return '' }
    $logDir = Join-Path $env:USERPROFILE '.gemini\antigravity-cli\log'
    $line = Get-ChildItem $logDir -Filter 'cli-*.log' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $After } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 5 |
        Select-String -Pattern 'applyAuthResult: email=([^,\s]+)' | Select-Object -Last 1
    if ($line) { return $line.Matches[0].Groups[1].Value }
    return ''
}

function Save-Profile($d, [string]$label) {
    [AgyCredential]::Copy($mainTarget, $prefix + $label)
    $d.accounts = @($d.accounts | Where-Object { $_.name -ne $label }) + [pscustomobject]@{ name = $label; resetsAt = $null; ineligible = $false }
    $d.active = $label
    Write-State $d
}

function Invoke-Migrate {
    $migratedLabels = New-Object System.Collections.Generic.HashSet[string] ([System.StringComparer]::OrdinalIgnoreCase)

    $legacyTargets = [AgyCredential]::ListTargets($legacyPrefix + '*') # legacy
    foreach ($oldTarget in $legacyTargets) {
        if (-not $oldTarget.StartsWith($legacyPrefix, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $label = $oldTarget.Substring($legacyPrefix.Length)
        if (-not $label) { continue }
        $newTarget = $prefix + $label
        if ([AgyCredential]::Exists($newTarget)) {
            [AgyCredential]::Delete($oldTarget)
        } else {
            [AgyCredential]::CopyVerifyAndDelete($oldTarget, $newTarget)
        }
        $null = $migratedLabels.Add($label)
    }

    $stateDirty = $false
    $currentState = if (Test-Path $stateFile) { Read-State } else { $null }

    if ((Test-Path $legacyStateFile) -and (-not (Test-Path $stateFile))) { # legacy
        $legacyRaw = Get-Content $legacyStateFile -Raw -Encoding UTF8 | ConvertFrom-Json # legacy
        $newAccounts = @()
        $legacyList = if ($legacyRaw -and $legacyRaw.PSObject.Properties['hesaplar'] -and $legacyRaw.hesaplar) { @($legacyRaw.hesaplar) } else { @() } # legacy
        foreach ($entry in $legacyList) {
            if (-not $entry -or -not $entry.PSObject.Properties['ad']) { continue } # legacy
            $entryName = "$($entry.ad)" # legacy
            if (-not $entryName) { continue }
            $entryResets = if ($entry.PSObject.Properties['acilis']) { $entry.acilis } else { $null } # legacy
            $newAccounts += [pscustomobject]@{ name = $entryName; resetsAt = $entryResets }
            $null = $migratedLabels.Add($entryName)
        }
        $legacyActive = if ($legacyRaw -and $legacyRaw.PSObject.Properties['aktif'] -and $legacyRaw.aktif) { "$($legacyRaw.aktif)" } else { '' } # legacy
        $currentState = [pscustomobject]@{ active = $legacyActive; accounts = $newAccounts }
        $stateDirty = $true
        $migratedPath = "$legacyStateFile.migrated" # legacy
        if (Test-Path $migratedPath) { Remove-Item -Path $migratedPath -Force }
        Move-Item -Path $legacyStateFile -Destination $migratedPath -Force # legacy
    }

    if ($migratedLabels.Count -gt 0) {
        if ($null -eq $currentState) {
            $currentState = [pscustomobject]@{ active = ''; accounts = @() }
        }
        $existingNames = @($currentState.accounts | ForEach-Object { $_.name })
        foreach ($lbl in $migratedLabels) {
            if ($existingNames -notcontains $lbl) {
                $currentState.accounts = @($currentState.accounts) + [pscustomobject]@{ name = $lbl; resetsAt = $null }
                $existingNames += $lbl
                $stateDirty = $true
            }
        }
    }

    if ($stateDirty -and $null -ne $currentState) {
        Write-State $currentState
    }

    Write-Output "MIGRATED: $($migratedLabels.Count) profiles"
}

if ($Command -eq 'migrate') {
    Invoke-Migrate
    exit 0
}

$state = Read-State

switch ($Command) {
    'save' {
        if (-not [AgyCredential]::Exists($mainTarget)) { Write-Output 'No active agy login found. Sign in to agy first.'; exit 1 }
        if (-not $Name) { $Name = Get-LastEmail }
        if (-not $Name) { Write-Output 'Could not determine label; pass -Name.'; exit 1 }
        Save-Profile $state $Name
        Write-Output "Saved: $Name (active). Total profiles: $(@($state.accounts).Count)"
    }
    'add' {
        if ($testMode) { Write-Output 'add command is disabled in test mode.'; exit 1 }
        $totalGiven = $PSBoundParameters.ContainsKey('Total')
        $countGiven = $PSBoundParameters.ContainsKey('Count')
        if ($totalGiven -and $countGiven) { Write-Output '-Total and -Count cannot be used together.'; exit 1 }
        if (-not $totalGiven -and -not $countGiven) { $Count = 1; $countGiven = $true }
        if ($countGiven -and $Count -lt 1) { Write-Output '-Count must be at least 1.'; exit 1 }
        if ($totalGiven -and $Total -lt 1) { Write-Output '-Total must be at least 1.'; exit 1 }

        if (Test-AgyRunning) { Write-Output 'agy is running; wait for it to finish, then try again.'; exit 1 }
        $agy = Get-AgyPath
        if (-not $agy) { Write-Output 'agy.exe not found.'; exit 1 }

        # If a session is currently signed in and not yet saved, save it before clearing mainTarget
        if ([AgyCredential]::Exists($mainTarget) -and -not $state.active) {
            $currentEmail = Get-LastEmail
            if (-not $currentEmail) { $currentEmail = 'account1' }
            Save-Profile $state $currentEmail
            Write-Output "Saved existing session: $currentEmail"
        } elseif ($state.active -and [AgyCredential]::Exists($mainTarget)) {
            [AgyCredential]::Copy($mainTarget, $prefix + $state.active)
        }

        $targetCount = if ($totalGiven) { $Total } else { @($state.accounts).Count + $Count }
        $toAdd = [math]::Max(0, $targetCount - @($state.accounts).Count)
        $maxAttempts = $toAdd * 2
        $attempt = 0
        while (@($state.accounts).Count -lt $targetCount -and $attempt -lt $maxAttempts) {
            $attempt++
            $index = @($state.accounts).Count + 1
            [AgyCredential]::Delete($mainTarget)
            $startedAt = Get-Date
            Write-Output "[$index/$targetCount] Opening agy login window. Sign in with an account not yet added."
            $proc = Start-Process -FilePath $agy -PassThru
            $deadline = $startedAt.AddMinutes($LoginTimeoutMin)
            while (-not [AgyCredential]::Exists($mainTarget) -and -not $proc.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 2 }
            Start-Sleep -Seconds 5   # allow agy to finish writing credential and log
            if (-not $proc.HasExited) { & taskkill.exe /PID $proc.Id /T /F | Out-Null }

            if (-not [AgyCredential]::Exists($mainTarget)) { Write-Output "[$index/$targetCount] no login completed (window closed or timed out)."; continue }
            $email = Get-LastEmail -After $startedAt
            if (-not $email) { $email = "account$index" }
            $existing = $state.accounts | Where-Object { $_.name -eq $email } | Select-Object -First 1
            if ($existing -and -not (Test-Ineligible $existing)) {
                Write-Output "[$index/$targetCount] $email is already saved; retrying with another account."
                continue
            }
            $wasIneligible = [bool]($existing -and (Test-Ineligible $existing))
            Save-Profile $state $email
            if ($wasIneligible) {
                Write-Output "[$index/$targetCount] verified and refreshed: $email"
                if ($countGiven) { $targetCount-- }
            } else {
                Write-Output "[$index/$targetCount] added: $email"
            }
        }
        # Do not leave agy signed out if the last attempt failed
        if (-not [AgyCredential]::Exists($mainTarget) -and $state.active) { [AgyCredential]::Copy($prefix + $state.active, $mainTarget) }
        Write-Output "Ready: $(@($state.accounts).Count) profiles, active $($state.active)"
    }
    'list' {
        $list = @($state.accounts)
        if (-not $list.Count) { Write-Output 'No saved profiles. Example: account.ps1 save'; break }
        for ($i = 0; $i -lt $list.Count; $i++) {
            $acct = $list[$i]
            $no = $i + 1
            $marker = if ($acct.name -eq $state.active) { '*' } else { ' ' }
            $status = if (Test-Ineligible $acct) {
                'needs verification'
            } elseif (Test-QuotaOpen $acct) {
                'quota open'
            } else {
                'quota exhausted, resets ' + ([datetime]$acct.resetsAt).ToString('MM-dd HH:mm')
            }
            $credNote = if ([AgyCredential]::Exists($prefix + $acct.name)) { '' } else { ' (MISSING in Credential Manager)' }
            Write-Output "$no. $marker $($acct.name) - $status$credNote"
        }
        $activeName = if ($state.active) { $state.active } else { 'none' }
        Write-Output "Total: $($list.Count) profiles, active: $activeName"
    }
    'exhausted' {
        $resetsAt = (Get-Date).Add((Resolve-Duration $ResetsIn)).ToString('s')
        $acct = $state.accounts | Where-Object { $_.name -eq $state.active } | Select-Object -First 1
        if ($acct) { Set-AccountProperty $acct 'resetsAt' $resetsAt; Write-State $state }
        $label = if ($acct) { $acct.name } else { 'unregistered account' }
        Write-Output "Quota exhausted: $label, resets $resetsAt"
    }
    'ineligible' {
        $acct = $state.accounts | Where-Object { $_.name -eq $state.active } | Select-Object -First 1
        if ($acct) { Set-AccountProperty $acct 'ineligible' $true; Write-State $state }
        $label = if ($acct) { $acct.name } else { 'unregistered account' }
        Write-Output "INELIGIBLE: $label"
    }
    'switch' {
        if (Test-AgyRunning) { Write-Output 'agy is running; cannot switch profiles until it finishes.'; exit 1 }
        $list = @($state.accounts)
        if (-not $list.Count) { Write-Output 'No saved profiles.'; exit 1 }
        if ($Name) {
            $target = $list | Where-Object { $_.name -eq $Name }
            if (-not $target) { Write-Output "Profile not found: $Name"; exit 1 }
        } else {
            $eligible = @($list | Where-Object { -not (Test-Ineligible $_) })
            if (-not $eligible.Count) {
                Write-Output 'INELIGIBLE: all profiles need verification'
                exit 15
            }
            # First usable profile after active; wraps around so active is tried last
            $idx = [array]::IndexOf(@($list.name), $state.active)
            $target = 1..$list.Count | ForEach-Object { $list[($idx + $_) % $list.Count] } |
                Where-Object { Test-AccountUsable $_ } | Select-Object -First 1
            if (-not $target) {
                $earliest = $eligible | ForEach-Object { if ($_.resetsAt) { [datetime]$_.resetsAt } else { Get-Date } } | Sort-Object | Select-Object -First 1
                Write-Output ("QUOTA: all profiles exhausted, earliest {0:s}" -f $earliest)
                exit 13
            }
        }
        if ($target.name -eq $state.active) { Write-Output "SWITCHED: $($target.name) (same profile, quota open)"; break }
        # Save active credential back to its profile before loading target, in case agy refreshed the token
        if ($state.active -and [AgyCredential]::Exists($mainTarget)) { [AgyCredential]::Copy($mainTarget, $prefix + $state.active) }
        [AgyCredential]::Copy($prefix + $target.name, $mainTarget)
        $state.active = $target.name
        Write-State $state
        Write-Output "SWITCHED: $($target.name)"
    }
    'remove' {
        if (-not $Name) { Write-Output '-Name is required.'; exit 1 }
        $list = @($state.accounts)
        $target = $list | Where-Object { $_.name -eq $Name } | Select-Object -First 1
        if (-not $target -and $Name -match '^\d+$') {
            $idx = [int]$Name
            if ($idx -ge 1 -and $idx -le $list.Count) { $target = $list[$idx - 1] }
        }
        if (-not $target) { Write-Output "Profile not found: $Name"; exit 1 }

        $removeName = $target.name
        $removingActive = ($removeName -eq $state.active)
        if ($removingActive -and (Test-AgyRunning)) {
            Write-Output 'agy is running; cannot remove the active profile.'
            exit 1
        }

        $pos = [array]::IndexOf(@($list.name), $removeName)
        $remainingOrdered = @(1..$list.Count | ForEach-Object { $list[($pos + $_) % $list.Count] } | Where-Object { $_.name -ne $removeName })

        if ($removingActive) {
            if ($remainingOrdered.Count -gt 0) {
                $next = $remainingOrdered | Where-Object { Test-AccountUsable $_ } | Select-Object -First 1
                if (-not $next) { $next = $remainingOrdered | Where-Object { -not (Test-Ineligible $_) } | Select-Object -First 1 }
                if (-not $next) { $next = $remainingOrdered[0] }
                [AgyCredential]::Copy($prefix + $next.name, $mainTarget)
                [AgyCredential]::Delete($prefix + $removeName)
                $state.accounts = @($list | Where-Object { $_.name -ne $removeName })
                $state.active = $next.name
                Write-State $state
            } else {
                [AgyCredential]::Delete($prefix + $removeName)
                [AgyCredential]::Delete($mainTarget)
                $state.accounts = @()
                $state.active = ''
                Write-State $state
                Write-Output 'WARNING: agy signed out; run /add-google-account to sign in again'
            }
        } else {
            [AgyCredential]::Delete($prefix + $removeName)
            $state.accounts = @($list | Where-Object { $_.name -ne $removeName })
            Write-State $state
        }

        $activeAfter = if ($state.active) { $state.active } else { 'none' }
        Write-Output "REMOVED: $removeName | active: $activeAfter | remaining: $(@($state.accounts).Count)"
    }
}
