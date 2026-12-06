# leader-of-gemini global installer, status checker, and uninstaller (idempotent).
# Usage:
#   install.ps1 [-ClaudeDir <path>] [-GeminiDir <path>]
#   install.ps1 -Check [-ClaudeDir <path>] [-GeminiDir <path>]
#   install.ps1 -Uninstall [-ClaudeDir <path>] [-GeminiDir <path>]
param(
    [switch]$Check,
    [switch]$Uninstall,
    [string]$ClaudeDir = '',
    [string]$GeminiDir = ''
)

$ErrorActionPreference = 'Stop'

if ($Check -and $Uninstall) {
    Write-Output '[MISSING] PARAM -Check and -Uninstall cannot be used together'
    Write-Output 'RESULT: INCOMPLETE PARAM'
    exit 20
}

$homeDir = if ($HOME) { $HOME } else { $env:USERPROFILE }
if (-not $ClaudeDir) { $ClaudeDir = Join-Path $homeDir '.claude' }
if (-not $GeminiDir) { $GeminiDir = Join-Path $homeDir '.gemini\antigravity-cli' }

$kit = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'common.ps1')

$utf8 = New-Object System.Text.UTF8Encoding($false)
$skillTarget = Join-Path $ClaudeDir 'skills\leader-of-gemini'

$claudePermissionRules = @(
    'PowerShell(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\run-gemini.ps1*)',
    'PowerShell(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\wait.ps1*)',
    'PowerShell(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\send.ps1*)',
    'PowerShell(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\check.ps1*)',
    'PowerShell(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\detect-project.ps1*)',
    'PowerShell(powershell -NoProfile -ExecutionPolicy Bypass -File *leader-of-gemini\scripts\*)',
    'Bash(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\run-gemini.ps1*)',
    'Bash(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\wait.ps1*)',
    'Bash(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\send.ps1*)',
    'Bash(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\check.ps1*)',
    'Bash(powershell -NoProfile -ExecutionPolicy Bypass -File *\.ai\detect-project.ps1*)',
    'Bash(powershell -NoProfile -ExecutionPolicy Bypass -File *leader-of-gemini\scripts\*)'
)

function Normalize-Path([string]$Path) {
    return [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
}

function Test-FilesEqual([string]$A, [string]$B) {
    if (-not (Test-Path $A) -or -not (Test-Path $B)) { return $false }
    $ba = [System.IO.File]::ReadAllBytes($A)
    $bb = [System.IO.File]::ReadAllBytes($B)
    if ($ba.Length -ne $bb.Length) { return $false }
    for ($i = 0; $i -lt $ba.Length; $i++) {
        if ($ba[$i] -ne $bb[$i]) { return $false }
    }
    return $true
}

function Backup-File([string]$Path) {
    if (-not (Test-Path $Path)) { return }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backup = "$Path.backup-$stamp"
    $counter = 1
    while (Test-Path $backup) {
        $backup = "$Path.backup-$stamp-$counter"
        $counter++
    }
    Copy-Item -Path $Path -Destination $backup -Force
}

function Read-JsonObject([string]$Path) {
    if (-not (Test-Path $Path)) {
        return [pscustomobject]@{ Exists = $false; Valid = $true; Obj = [pscustomobject]@{} }
    }
    try {
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($raw)) {
            return [pscustomobject]@{ Exists = $true; Valid = $false; Obj = $null }
        }
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($obj -isnot [System.Management.Automation.PSCustomObject]) {
            return [pscustomobject]@{ Exists = $true; Valid = $false; Obj = $null }
        }
        return [pscustomobject]@{ Exists = $true; Valid = $true; Obj = $obj }
    } catch {
        return [pscustomobject]@{ Exists = $true; Valid = $false; Obj = $null }
    }
}

function Write-JsonObject([pscustomobject]$Obj, [string]$Path, [switch]$Backup) {
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path $dir)) {
        New-Item -ItemType Directory -Force $dir | Out-Null
    }
    if ($Backup -and (Test-Path $Path)) {
        Backup-File $Path
    }
    $json = $Obj | ConvertTo-Json -Depth 64
    [System.IO.File]::WriteAllText($Path, $json + "`n", $script:utf8)
    $verify = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    $null = $verify | ConvertFrom-Json -ErrorAction Stop
}

function Get-ChildObject([pscustomobject]$Parent, [string]$Name) {
    $prop = $Parent.PSObject.Properties[$Name]
    if ($prop -and ($prop.Value -is [System.Management.Automation.PSCustomObject])) {
        return $prop.Value
    }
    $child = [pscustomobject]@{}
    if ($prop) {
        $prop.Value = $child
    } else {
        $Parent | Add-Member -MemberType NoteProperty -Name $Name -Value $child
    }
    return $child
}

function Get-ArrayProperty([pscustomobject]$Parent, [string]$Name) {
    $prop = $Parent.PSObject.Properties[$Name]
    if (-not $prop -or $null -eq $prop.Value) { return [object[]]@() }
    return [object[]]@($prop.Value)
}

function Set-ObjectProperty([pscustomobject]$Obj, [string]$Name, $Value) {
    $prop = $Obj.PSObject.Properties[$Name]
    if ($prop) {
        $prop.Value = $Value
    } else {
        $Obj | Add-Member -MemberType NoteProperty -Name $Name -Value $Value
    }
}

function Get-CommandFolders {
    $root = Join-Path $kit 'commands'
    if (-not (Test-Path $root)) { return @() }
    return @(Get-ChildItem -Path $root -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName 'SKILL.md') } |
        Sort-Object Name)
}

function Test-HookMatches([pscustomobject]$Entry) {
    if (-not $Entry.PSObject.Properties['hooks'] -or $null -eq $Entry.hooks) { return $false }
    foreach ($h in @($Entry.hooks)) {
        if ($h -and $h.PSObject.Properties['command'] -and ("$($h.command)" -match 'session-prompt\.ps1')) {
            return $true
        }
    }
    return $false
}

function Invoke-ChildScript([string]$Name, [string[]]$Arguments) {
    $path = Join-Path $PSScriptRoot $Name
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & powershell -NoProfile -ExecutionPolicy Bypass -File $path @Arguments 2>&1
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

if ($Uninstall) {
    $claudeSettingsPath = Join-Path $ClaudeDir 'settings.json'
    $claudeRead = Read-JsonObject $claudeSettingsPath
    if (-not $claudeRead.Exists) {
        Write-Output "[OK] CLAUDE_PERMISSIONS settings file absent ($claudeSettingsPath)"
        Write-Output "[OK] HOOK settings file absent ($claudeSettingsPath)"
    } elseif (-not $claudeRead.Valid) {
        Write-Output "[WARN] CLAUDE_PERMISSIONS invalid JSON, untouched ($claudeSettingsPath)"
        Write-Output "[WARN] HOOK invalid JSON, untouched ($claudeSettingsPath)"
    } else {
        $obj = $claudeRead.Obj
        $permChanged = $false
        $hookChanged = $false

        if ($obj.PSObject.Properties['permissions'] -and ($obj.permissions -is [System.Management.Automation.PSCustomObject])) {
            if ($obj.permissions.PSObject.Properties['allow']) {
                $oldAllow = Get-ArrayProperty $obj.permissions 'allow'
                $newAllow = [object[]]@($oldAllow | Where-Object { $claudePermissionRules -notcontains "$_" })
                if ($newAllow.Count -ne $oldAllow.Count) {
                    Set-ObjectProperty $obj.permissions 'allow' $newAllow
                    $permChanged = $true
                }
            }
        }

        if ($obj.PSObject.Properties['hooks'] -and ($obj.hooks -is [System.Management.Automation.PSCustomObject])) {
            if ($obj.hooks.PSObject.Properties['SessionStart']) {
                $oldSession = Get-ArrayProperty $obj.hooks 'SessionStart'
                $newSessionList = New-Object System.Collections.Generic.List[object]
                foreach ($entry in $oldSession) {
                    if ($entry -and $entry.PSObject.Properties['hooks'] -and $null -ne $entry.hooks) {
                        $oldSub = @($entry.hooks)
                        $keptSub = [object[]]@($oldSub | Where-Object {
                            -not ($_ -and $_.PSObject.Properties['command'] -and ("$($_.command)" -match 'session-prompt\.ps1'))
                        })
                        if ($keptSub.Count -ne $oldSub.Count) {
                            $hookChanged = $true
                        }
                        if ($keptSub.Count -gt 0) {
                            Set-ObjectProperty $entry 'hooks' $keptSub
                            $newSessionList.Add($entry)
                        }
                    } else {
                        $newSessionList.Add($entry)
                    }
                }
                if ($hookChanged) {
                    Set-ObjectProperty $obj.hooks 'SessionStart' ([object[]]$newSessionList.ToArray())
                }
            }
        }

        if ($permChanged -or $hookChanged) {
            Write-JsonObject -Obj $obj -Path $claudeSettingsPath -Backup
        }
        if ($permChanged) {
            Write-Output "[CHANGED] CLAUDE_PERMISSIONS rules removed ($claudeSettingsPath)"
        } else {
            Write-Output "[OK] CLAUDE_PERMISSIONS no rules to remove ($claudeSettingsPath)"
        }
        if ($hookChanged) {
            Write-Output "[CHANGED] HOOK SessionStart entry removed ($claudeSettingsPath)"
        } else {
            Write-Output "[OK] HOOK no entry to remove ($claudeSettingsPath)"
        }
    }

    $cmdFolders = @(Get-CommandFolders)
    $removedCmds = @()
    foreach ($c in $cmdFolders) {
        $targetFolder = Join-Path $ClaudeDir ("skills\" + $c.Name)
        if (Test-Path $targetFolder) {
            Remove-Item -Path $targetFolder -Recurse -Force
            $removedCmds += $c.Name
        }
    }
    if ($removedCmds.Count -gt 0) {
        Write-Output "[CHANGED] COMMANDS removed: $($removedCmds -join ', ')"
    } else {
        Write-Output '[OK] COMMANDS no command folders to remove'
    }

    Write-Output "RESULT: UNINSTALLED | Manual steps: for accounts run 'account.ps1 remove -Name <label>', for the skill delete '$skillTarget'."
    exit 0
}

$missing = New-Object System.Collections.Generic.List[string]

# 1. PLATFORM
$isWindowsPlatform = ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT)
$psVer = $PSVersionTable.PSVersion
if (-not $isWindowsPlatform) {
    Write-Output "[MISSING] PLATFORM Windows 10/11 required (current: $([System.Environment]::OSVersion.Platform))"
    Write-Output 'RESULT: INCOMPLETE PLATFORM'
    exit 20
}
if ($psVer.Major -lt 5) {
    Write-Output "[MISSING] PLATFORM PowerShell 5.1+ required (current: $psVer)"
    $missing.Add('PLATFORM')
} else {
    Write-Output "[OK] PLATFORM Windows (PowerShell $psVer)"
}

# 2. SKILL
$kitNorm = Normalize-Path $kit
$skillNorm = Normalize-Path $skillTarget
if ($kitNorm -ieq $skillNorm) {
    Write-Output "[OK] SKILL in place ($skillTarget)"
} else {
    $kitRootSlash = $kitNorm.TrimEnd('\') + '\'
    $sourceFiles = @(Get-ChildItem -Path $kitNorm -Recurse -File -Force | Where-Object {
        $rel = $_.FullName.Substring($kitRootSlash.Length)
        ($rel -ne '.git') -and (-not $rel.StartsWith('.git\', [System.StringComparison]::OrdinalIgnoreCase)) -and
        (-not $rel.StartsWith('.tmp\', [System.StringComparison]::OrdinalIgnoreCase))
    })
    $hasDiff = $false
    foreach ($sf in $sourceFiles) {
        $rel = $sf.FullName.Substring($kitRootSlash.Length)
        $tf = Join-Path $skillTarget $rel
        if (-not (Test-FilesEqual $sf.FullName $tf)) {
            $hasDiff = $true
            break
        }
    }
    if (-not $hasDiff) {
        Write-Output "[OK] SKILL up to date ($skillTarget)"
    } elseif ($Check) {
        Write-Output "[MISSING] SKILL not installed or out of date ($skillTarget)"
        $missing.Add('SKILL')
    } else {
        foreach ($sf in $sourceFiles) {
            $rel = $sf.FullName.Substring($kitRootSlash.Length)
            $tf = Join-Path $skillTarget $rel
            $tfDir = Split-Path -Parent $tf
            if (-not (Test-Path $tfDir)) { New-Item -ItemType Directory -Force $tfDir | Out-Null }
            if (-not (Test-FilesEqual $sf.FullName $tf)) {
                Copy-Item -Path $sf.FullName -Destination $tf -Force
            }
        }
        Write-Output "[CHANGED] SKILL copied ($skillTarget)"
    }
}

# 3. AGY
$agyPath = Get-AgyPath
if ($agyPath) {
    Write-Output "[OK] AGY $agyPath"
} else {
    Write-Output '[MISSING] AGY agy.exe not found'
    $missing.Add('AGY')
}

# 4. AGY_SETTINGS
$agySettingsPath = Join-Path $GeminiDir 'settings.json'
$agyTemplatePath = Join-Path $kit 'templates\agy-settings.json'
$agyTemplate = ([System.IO.File]::ReadAllText($agyTemplatePath, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json
$templateAllow = @($agyTemplate.permissions.allow | ForEach-Object { "$_" })
$templateDeny = @($agyTemplate.permissions.deny | ForEach-Object { "$_" })
$templateToolPerm = "$($agyTemplate.toolPermission)"

$agyRead = Read-JsonObject $agySettingsPath
if (-not $agyRead.Exists) {
    if ($Check) {
        Write-Output "[MISSING] AGY_SETTINGS file absent ($agySettingsPath)"
        $missing.Add('AGY_SETTINGS')
    } else {
        $agyDir = Split-Path -Parent $agySettingsPath
        if (-not (Test-Path $agyDir)) { New-Item -ItemType Directory -Force $agyDir | Out-Null }
        Copy-Item -Path $agyTemplatePath -Destination $agySettingsPath -Force
        $null = ([System.IO.File]::ReadAllText($agySettingsPath, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json -ErrorAction Stop
        Write-Output "[CHANGED] AGY_SETTINGS created ($agySettingsPath)"
    }
} elseif (-not $agyRead.Valid) {
    Write-Output "[WARN] AGY_SETTINGS invalid JSON, untouched ($agySettingsPath)"
} else {
    $agyObj = $agyRead.Obj
    $curAllow = @()
    $curDeny = @()
    $curPerm = $null
    if ($agyObj.PSObject.Properties['permissions'] -and ($agyObj.permissions -is [System.Management.Automation.PSCustomObject])) {
        $curAllow = Get-ArrayProperty $agyObj.permissions 'allow'
        $curDeny = Get-ArrayProperty $agyObj.permissions 'deny'
        $curPerm = $agyObj.permissions
    }
    $missingAllow = @($templateAllow | Where-Object { $curAllow -notcontains $_ })
    $missingDeny = @($templateDeny | Where-Object { $curDeny -notcontains $_ })
    $curToolPerm = if ($agyObj.PSObject.Properties['toolPermission']) { "$($agyObj.toolPermission)" } else { '' }
    $willChange = ($missingAllow.Count -gt 0) -or ($missingDeny.Count -gt 0) -or ($curToolPerm -ne $templateToolPerm) -or ($null -eq $curPerm)

    if (-not $willChange) {
        Write-Output "[OK] AGY_SETTINGS up to date ($agySettingsPath)"
    } elseif ($Check) {
        Write-Output "[MISSING] AGY_SETTINGS missing rules or toolPermission ($agySettingsPath)"
        $missing.Add('AGY_SETTINGS')
    } else {
        $perm = Get-ChildObject $agyObj 'permissions'
        $newAllow = [object[]](@($curAllow) + @($missingAllow))
        $newDeny = [object[]](@($curDeny) + @($missingDeny))
        Set-ObjectProperty $perm 'allow' $newAllow
        Set-ObjectProperty $perm 'deny' $newDeny
        Set-ObjectProperty $agyObj 'toolPermission' $templateToolPerm
        Write-JsonObject -Obj $agyObj -Path $agySettingsPath -Backup
        Write-Output "[CHANGED] AGY_SETTINGS merged ($agySettingsPath)"
    }
}

# 5. CLAUDE_PERMISSIONS and HOOK
$claudeSettingsPath = Join-Path $ClaudeDir 'settings.json'
$hookScriptPath = ([System.IO.Path]::GetFullPath((Join-Path $skillTarget 'scripts\session-prompt.ps1'))).Replace('\', '/')
$expectedHookCmd = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$hookScriptPath`""

$claudeRead = Read-JsonObject $claudeSettingsPath
if ($claudeRead.Exists -and (-not $claudeRead.Valid)) {
    Write-Output "[WARN] CLAUDE_PERMISSIONS invalid JSON, untouched ($claudeSettingsPath)"
    Write-Output "[WARN] HOOK invalid JSON, untouched ($claudeSettingsPath)"
} else {
    $claudeObj = $claudeRead.Obj
    $curClaudeAllow = @()
    if ($claudeObj.PSObject.Properties['permissions'] -and ($claudeObj.permissions -is [System.Management.Automation.PSCustomObject])) {
        $curClaudeAllow = Get-ArrayProperty $claudeObj.permissions 'allow'
    }
    $missingClaudeAllow = @($claudePermissionRules | Where-Object { $curClaudeAllow -notcontains $_ })
    $permMissing = ($missingClaudeAllow.Count -gt 0) -or (-not $claudeRead.Exists)

    $curSession = @()
    if ($claudeObj.PSObject.Properties['hooks'] -and ($claudeObj.hooks -is [System.Management.Automation.PSCustomObject])) {
        $curSession = Get-ArrayProperty $claudeObj.hooks 'SessionStart'
    }
    $matchedEntries = @($curSession | Where-Object { $_ -and (Test-HookMatches $_) })
    $hookCurrent = $false
    if ($matchedEntries.Count -eq 1) {
        $g = $matchedEntries[0]
        $subHooks = @($g.hooks)
        if (("$($g.matcher)" -eq 'startup|clear') -and ($subHooks.Count -eq 1) -and
            ("$($subHooks[0].type)" -eq 'command') -and ("$($subHooks[0].command)" -eq $expectedHookCmd)) {
            $hookCurrent = $true
        }
    }

    if ($Check) {
        if ($permMissing) {
            Write-Output "[MISSING] CLAUDE_PERMISSIONS missing permission rules ($($missingClaudeAllow.Count))"
            $missing.Add('CLAUDE_PERMISSIONS')
        } else {
            Write-Output "[OK] CLAUDE_PERMISSIONS 12 rules present ($claudeSettingsPath)"
        }
        if (-not $hookCurrent) {
            Write-Output "[MISSING] HOOK SessionStart entry missing or outdated ($claudeSettingsPath)"
            $missing.Add('HOOK')
        } else {
            Write-Output "[OK] HOOK SessionStart active ($claudeSettingsPath)"
        }
    } else {
        $permChanged = ($missingClaudeAllow.Count -gt 0) -or (-not $claudeRead.Exists)
        $hookChanged = (-not $hookCurrent) -or (-not $claudeRead.Exists)

        if ($permChanged) {
            $cPerm = Get-ChildObject $claudeObj 'permissions'
            $newCAllow = [object[]](@($curClaudeAllow) + @($missingClaudeAllow))
            Set-ObjectProperty $cPerm 'allow' $newCAllow
        }

        if ($hookChanged) {
            $cHooks = Get-ChildObject $claudeObj 'hooks'
            $newEntry = [pscustomobject]@{
                matcher = 'startup|clear'
                hooks   = [object[]]@([pscustomobject]@{
                    type    = 'command'
                    command = $expectedHookCmd
                })
            }
            $newSession = New-Object System.Collections.Generic.List[object]
            $inserted = $false
            foreach ($sg in $curSession) {
                if ($sg -and (Test-HookMatches $sg)) {
                    if (-not $inserted) {
                        $newSession.Add($newEntry)
                        $inserted = $true
                    }
                } else {
                    $newSession.Add($sg)
                }
            }
            if (-not $inserted) {
                $newSession.Add($newEntry)
            }
            Set-ObjectProperty $cHooks 'SessionStart' ([object[]]$newSession.ToArray())
        }

        if ($permChanged -or $hookChanged) {
            Write-JsonObject -Obj $claudeObj -Path $claudeSettingsPath -Backup:$claudeRead.Exists
        }

        if (-not $claudeRead.Exists) {
            Write-Output "[CHANGED] CLAUDE_PERMISSIONS created ($claudeSettingsPath)"
            Write-Output "[CHANGED] HOOK SessionStart added ($claudeSettingsPath)"
        } else {
            if ($permChanged) {
                Write-Output "[CHANGED] CLAUDE_PERMISSIONS added $($missingClaudeAllow.Count) rule(s) ($claudeSettingsPath)"
            } else {
                Write-Output "[OK] CLAUDE_PERMISSIONS 12 rules present ($claudeSettingsPath)"
            }
            if ($hookChanged) {
                Write-Output "[CHANGED] HOOK SessionStart updated ($claudeSettingsPath)"
            } else {
                Write-Output "[OK] HOOK SessionStart active ($claudeSettingsPath)"
            }
        }
    }
}

# 6. COMMANDS
$commands = @(Get-CommandFolders)
$cmdNames = @($commands | ForEach-Object { $_.Name })
$changedCmds = @()
foreach ($c in $commands) {
    $srcSkill = Join-Path $c.FullName 'SKILL.md'
    $dstSkill = Join-Path $ClaudeDir ("skills\" + $c.Name + "\SKILL.md")
    if (-not (Test-FilesEqual $srcSkill $dstSkill)) {
        $changedCmds += $c.Name
    }
}
if ($changedCmds.Count -eq 0) {
    Write-Output "[OK] COMMANDS ($($cmdNames -join ', '))"
} elseif ($Check) {
    Write-Output "[MISSING] COMMANDS missing or out of date: $($changedCmds -join ', ')"
    $missing.Add('COMMANDS')
} else {
    foreach ($c in $commands) {
        $srcSkill = Join-Path $c.FullName 'SKILL.md'
        $dstSkill = Join-Path $ClaudeDir ("skills\" + $c.Name + "\SKILL.md")
        $dstDir = Split-Path -Parent $dstSkill
        if (-not (Test-Path $dstDir)) { New-Item -ItemType Directory -Force $dstDir | Out-Null }
        Copy-Item -Path $srcSkill -Destination $dstSkill -Force
    }
    Write-Output "[CHANGED] COMMANDS copied ($($cmdNames -join ', '))"
}

# 7. MODEL
$modelRes = Invoke-ChildScript 'model.ps1' @('show')
$modelLine = $modelRes.Lines | Where-Object { $_ -match '^MODEL:\s*(.+)$' } | Select-Object -Last 1
if ($modelLine -match '^MODEL:\s*(.+)$') {
    Write-Output "[OK] MODEL $($Matches[1].Trim())"
} else {
    Write-Output '[WARN] MODEL could not be read'
}

# 8. GIT, NODE, PLAYWRIGHT
$gitCmd = Get-Command git -ErrorAction SilentlyContinue | Select-Object -First 1
if ($gitCmd) {
    $gitVer = (& $gitCmd.Source --version 2>&1 | Out-String).Trim()
    Write-Output "[OK] GIT $gitVer"
} else {
    Write-Output '[MISSING] GIT git not found'
    $missing.Add('GIT')
}

$nodeCmd = Get-Command node -ErrorAction SilentlyContinue | Select-Object -First 1
if ($nodeCmd) {
    $nodeVer = (& $nodeCmd.Source --version 2>&1 | Out-String).Trim()
    Write-Output "[OK] NODE $nodeVer"
} else {
    Write-Output '[WARN] NODE node not found (optional)'
}

$pwFound = $null
$pwCandidateRoots = @(
    (Join-Path $env:LOCALAPPDATA 'npm-cache\_npx'),
    (Join-Path $env:APPDATA 'npm-cache\_npx')
) | Where-Object { $_ -and (Test-Path $_) }
foreach ($pwRoot in $pwCandidateRoots) {
    $pwFound = Get-ChildItem -Path (Join-Path $pwRoot '*\node_modules\playwright-core') -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pwFound) { break }
}
if ($pwFound) {
    Write-Output '[OK] PLAYWRIGHT playwright-core cached'
} else {
    Write-Output '[WARN] PLAYWRIGHT not cached (optional; install with: npx -y playwright install chromium)'
}

# 9. ACCOUNTS
if (-not $Check) {
    $migRes = Invoke-ChildScript 'account.ps1' @('migrate')
    if (($migRes.Code -eq 0) -and ($migRes.Text -match 'MIGRATED:\s*(\d+)\s*profiles')) {
        $migCount = [int]$Matches[1]
        if ($migCount -gt 0) {
            Write-Output "[CHANGED] ACCOUNTS migrated $migCount legacy profile(s)"
        }
    } else {
        $firstLine = @($migRes.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ }) | Select-Object -First 1
        if (-not $firstLine) { $firstLine = "exit $($migRes.Code)" }
        Write-Output "[WARN] ACCOUNTS legacy migration failed: $firstLine"
    }
}

$acctRes = Invoke-ChildScript 'account.ps1' @('list')
if ($acctRes.Text -match 'No saved profiles') {
    Write-Output '[MISSING] ACCOUNTS no saved profiles (run account.ps1 add)'
    $missing.Add('ACCOUNTS')
} elseif ($acctRes.Text -match 'Total:\s*(\d+)\s*profiles,\s*active:\s*(.+)') {
    $count = $Matches[1]
    $activeName = $Matches[2].Trim()
    Write-Output "[OK] ACCOUNTS $count profile(s) (active: $activeName)"
} else {
    Write-Output '[MISSING] ACCOUNTS status could not be read'
    $missing.Add('ACCOUNTS')
}

if ($missing.Count -eq 0) {
    Write-Output 'RESULT: OK'
    exit 0
}

Write-Output "RESULT: INCOMPLETE $($missing -join ' ')"
exit 20
