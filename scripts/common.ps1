# Shared helper functions used by model.ps1, run-gemini.ps1, and account.ps1.
# Loaded via dot-source; must NOT contain a param() block (would override caller parameters).

# agy lookup order: test override (test mode only) -> %LOCALAPPDATA%\agy\bin\agy.exe -> Claude package path -> PATH (Get-Command)
function Get-AgyPath {
    if ((Test-ModelTestMode) -and -not [string]::IsNullOrWhiteSpace($env:LEADER_OF_GEMINI_TEST_AGY_PATH)) {
        if (Test-Path $env:LEADER_OF_GEMINI_TEST_AGY_PATH) { return $env:LEADER_OF_GEMINI_TEST_AGY_PATH }
        return $null
    }
    $candidates = @(Join-Path $env:LOCALAPPDATA 'agy\bin\agy.exe') +
        @(Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Packages\Claude_*\LocalCache\Local\agy\bin\agy.exe') -ErrorAction SilentlyContinue | ForEach-Object FullName)
    $found = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if ($found) { return $found }
    $cmdInfo = Get-Command agy -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmdInfo) { return $cmdInfo.Source }
    return $null
}

function Test-ModelTestMode {
    return (-not [string]::IsNullOrWhiteSpace($env:LEADER_OF_GEMINI_TEST_ROOT))
}

# True if the Google API host answers (any HTTP status counts as reachable).
# Test mode never touches the network: net-down.txt in the test root holds the number of failing probes left.
function Test-GoogleApi {
    if (Test-ModelTestMode) {
        $downFile = Join-Path $env:LEADER_OF_GEMINI_TEST_ROOT 'net-down.txt'
        if (-not (Test-Path $downFile)) { return $true }
        $left = [int](Get-Content $downFile -Raw)
        if ($left -le 0) { return $true }
        Set-Content -Path $downFile -Value ($left - 1)
        return $false
    }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $null = Invoke-WebRequest 'https://daily-cloudcode-pa.googleapis.com' -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
        return $true
    } catch {
        return ($null -ne $_.Exception.Response)
    }
}

function Get-ConfigFilePath {
    if (Test-ModelTestMode) {
        return (Join-Path $env:LEADER_OF_GEMINI_TEST_ROOT 'config.json')
    }
    return (Join-Path $env:LOCALAPPDATA 'leader-of-gemini\config.json')
}

function Read-ConfigModel {
    $path = Get-ConfigFilePath
    $result = [pscustomobject]@{ Model = ''; Data = $null; Warning = ''; Path = $path }
    if (-not (Test-Path $path)) { return $result }
    try {
        $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($raw)) { return $result }
        $data = $raw | ConvertFrom-Json -ErrorAction Stop
        $result.Data = $data
        if ($data -and $data.PSObject.Properties['model']) {
            $result.Model = "$($data.model)".Trim()
        }
    } catch {
        $result.Warning = "WARNING: config.json is malformed and was ignored ($path)"
    }
    return $result
}

# Priority order: -Model > $env:LEADER_OF_GEMINI_MODEL > config.json > none (agy default)
function Resolve-Model {
    param([string]$ParamModel = '')

    $cfg = Read-ConfigModel
    $cleanParam = "$ParamModel".Trim()
    if ($cleanParam) {
        return [pscustomobject]@{ Model = $cleanParam; Source = '-Model'; ConfigModel = $cfg.Model; Warning = $cfg.Warning }
    }

    $cleanEnv = "$env:LEADER_OF_GEMINI_MODEL".Trim()
    if ($cleanEnv) {
        return [pscustomobject]@{ Model = $cleanEnv; Source = 'env'; ConfigModel = $cfg.Model; Warning = $cfg.Warning }
    }

    if ($cfg.Model) {
        return [pscustomobject]@{ Model = $cfg.Model; Source = 'config'; ConfigModel = $cfg.Model; Warning = $cfg.Warning }
    }

    return [pscustomobject]@{ Model = ''; Source = 'default'; ConfigModel = ''; Warning = $cfg.Warning }
}

# Model IDs the active account can use (parsed from `agy models`); empty array when it cannot tell.
function Get-AccountModelIds([string]$AgyPath) {
    if ((Test-ModelTestMode) -and -not [string]::IsNullOrWhiteSpace($env:LEADER_OF_GEMINI_TEST_ACCOUNT_MODELS)) {
        return @("$env:LEADER_OF_GEMINI_TEST_ACCOUNT_MODELS" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }
    if ((Test-ModelTestMode) -or -not $AgyPath) { return @() }
    try { $out = & $AgyPath models 2>&1 | Out-String } catch { return @() }
    return @([regex]::Matches($out, '\b(gemini-[a-z0-9][a-z0-9.\-]*)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
}

# Returns $Wanted if the account has it; otherwise the closest available model: next family (neon > carbon > hydrogen),
# same effort tier first. Returns $Wanted unchanged when the list is unknown, '' (agy default) when nothing fits.
function Select-UsableModel([string]$Wanted, [string[]]$Available) {
    if (-not $Wanted -or -not $Available -or -not $Available.Count) { return $Wanted }
    if ($Available -contains $Wanted) { return $Wanted }
    $families = @('neon', 'carbon', 'hydrogen')
    $tiers = @('xhigh', 'high', 'medium', 'low')
    $m = [regex]::Match($Wanted, '^(gemini-[\d.]+)-([a-z]+)-([a-z]+)$')
    $prefix = if ($m.Success) { $m.Groups[1].Value } else { 'gemini-4' }
    $tier = if ($m.Success -and $tiers -contains $m.Groups[3].Value) { $m.Groups[3].Value } else { 'xhigh' }
    $next = if ($m.Success) { [array]::IndexOf($families, $m.Groups[2].Value) + 1 } else { 0 }
    $familyOrder = @($families | Select-Object -Skip $next) + @($families | Select-Object -First $next)
    $tierOrder = @($tier) + @($tiers | Where-Object { $_ -ne $tier })
    foreach ($f in $familyOrder) {
        foreach ($t in $tierOrder) {
            $id = "$prefix-$f-$t"
            if ($Available -contains $id) { return $id }
        }
    }
    return ''
}

function Write-ConfigModel([string]$ModelId) {
    $cfg = Read-ConfigModel
    $path = $cfg.Path
    $dir = Split-Path -Parent $path
    New-Item -ItemType Directory -Force $dir | Out-Null

    $obj = if ($cfg.Data -is [System.Management.Automation.PSCustomObject]) {
        $cfg.Data
    } else {
        [pscustomobject]@{}
    }
    if ($obj.PSObject.Properties['model']) {
        $obj.model = $ModelId
    } else {
        $obj | Add-Member -MemberType NoteProperty -Name 'model' -Value $ModelId
    }

    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $json = $obj | ConvertTo-Json -Depth 4
    [System.IO.File]::WriteAllText($path, $json + "`n", $utf8)
}

function Remove-ConfigModel {
    $cfg = Read-ConfigModel
    $path = $cfg.Path
    if (-not (Test-Path $path)) { return }

    if ($cfg.Data -is [System.Management.Automation.PSCustomObject]) {
        $otherProps = @($cfg.Data.PSObject.Properties | Where-Object { $_.Name -ne 'model' })
        if ($otherProps.Count -gt 0) {
            $cfg.Data.PSObject.Properties.Remove('model')
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($path, ($cfg.Data | ConvertTo-Json -Depth 4) + "`n", $utf8)
            return
        }
    }
    Remove-Item -Path $path -Force -ErrorAction SilentlyContinue
}
