# Model selection and resolution tool for agy (Antigravity CLI).
# Persistent config: %LOCALAPPDATA%\leader-of-gemini\config.json -> {"model": "<id>"}
# Test mode: when $env:LEADER_OF_GEMINI_TEST_ROOT is set, config is <TEST_ROOT>\config.json,
#            and model list is read from $env:LEADER_OF_GEMINI_TEST_MODELS (comma-separated IDs).
#
# Usage:
#   model.ps1 list
#   model.ps1 set -Name <id|number>
#   model.ps1 reset
#   model.ps1 show [-Model <id>]
param(
    [Parameter(Position = 0)][string]$Command = '',
    [string]$Name = '',
    [string]$Model = ''
)

. (Join-Path $PSScriptRoot 'common.ps1')

function Get-AvailableModels {
    if (Test-ModelTestMode) {
        $raw = "$env:LEADER_OF_GEMINI_TEST_MODELS"
        $models = @($raw -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } |
            ForEach-Object { [pscustomobject]@{ Id = $_; Label = '' } })
        if (-not $models.Count) {
            Write-Output 'LEADER_OF_GEMINI_TEST_MODELS is empty in test mode; could not read model list.'
            exit 1
        }
        return $models
    }

    $agy = Get-AgyPath
    if (-not $agy) {
        Write-Output 'agy.exe not found.'
        exit 1
    }

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $agy models 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    $lines = @($output | ForEach-Object { "$_" } | Where-Object {
        $_.Trim() -and
        $_ -notmatch 'logging before google\.Init' -and
        $_ -notmatch '^\s*Fetching available models'
    })
    if ($code -ne 0) {
        Write-Output "agy models failed (exit $code)."
        $lines | ForEach-Object { Write-Output $_ }
        exit 1
    }

    $models = @()
    foreach ($line in $lines) {
        $t = $line.Trim()
        if ($t -match '^([^\s]+)(?:\s+(.+))?$') {
            $models += [pscustomobject]@{
                Id    = $Matches[1].Trim()
                Label = if ($Matches[2]) { $Matches[2].Trim() } else { '' }
            }
        }
    }
    if (-not $models.Count) {
        Write-Output 'agy models did not return a valid model list.'
        exit 1
    }
    return $models
}

function Write-ModelList($Models, [string]$SelectedId = '') {
    for ($i = 0; $i -lt $Models.Count; $i++) {
        $m = $Models[$i]
        $no = $i + 1
        $marker = if ($SelectedId -and $m.Id -eq $SelectedId) { '*' } else { ' ' }
        $labelPart = if ($m.Label) { " ($($m.Label))" } else { '' }
        Write-Output "$no. $marker $($m.Id)$labelPart"
    }
}

$ErrorActionPreference = 'Stop'
if (-not $Command) {
    Write-Output 'Usage: model.ps1 <list|set|reset|show>'
    exit 1
}
if ($Command -notin @('list', 'set', 'reset', 'show')) {
    Write-Output "Invalid command: $Command (expected: list, set, reset, show)"
    exit 1
}

switch ($Command) {
    'list' {
        $models = @(Get-AvailableModels)
        $cfg = Read-ConfigModel
        if ($cfg.Warning) { Write-Output $cfg.Warning }
        Write-ModelList $models $cfg.Model
        $selectedText = if ($cfg.Model) { $cfg.Model } else { 'agy default' }
        Write-Output "selected: $selectedText"
    }
    'set' {
        $targetInput = "$Name".Trim()
        if (-not $targetInput) { Write-Output '-Name is required.'; exit 1 }
        $models = @(Get-AvailableModels)
        $chosen = $models | Where-Object { $_.Id -eq $targetInput } | Select-Object -First 1
        if (-not $chosen -and $targetInput -match '^\d+$') {
            $idx = [int]$targetInput
            if ($idx -ge 1 -and $idx -le $models.Count) {
                $chosen = $models[$idx - 1]
            }
        }
        if (-not $chosen) {
            Write-Output "Invalid model: $targetInput"
            Write-ModelList $models ''
            exit 1
        }
        Write-ConfigModel $chosen.Id
        Write-Output "MODEL: $($chosen.Id)"
    }
    'reset' {
        Remove-ConfigModel
        Write-Output 'MODEL: agy default'
    }
    'show' {
        $resolved = Resolve-Model -ParamModel $Model
        if ($resolved.Warning) { Write-Output $resolved.Warning }
        $effective = if ($resolved.Model) { $resolved.Model } else { 'agy default' }
        Write-Output "MODEL: $effective ($($resolved.Source))"
    }
}
