# model.ps1, common.ps1, run-gemini.ps1 -ShowModel, and init-project.ps1 test-mode scenarios; never touches real config.json or agy.exe.
$ErrorActionPreference = 'Stop'
$site = Split-Path -Parent $PSScriptRoot
$modelScript = Join-Path $site 'scripts\model.ps1'
$commonScript = Join-Path $site 'scripts\common.ps1'
$geminiScript = Join-Path $site 'scripts\run-gemini.ps1'
$initScript = Join-Path $site 'scripts\init-project.ps1'

function Invoke-Script([string]$File, [string[]]$Arguments) {
    $output = & powershell -NoProfile -ExecutionPolicy Bypass -File $File @Arguments 2>&1
    return [pscustomobject]@{
        Code  = $LASTEXITCODE
        Lines = @($output | ForEach-Object { "$_" })
        Text  = ($output | ForEach-Object { "$_" }) -join "`n"
    }
}

function Invoke-Model([string[]]$Arguments) {
    return Invoke-Script $modelScript $Arguments
}

$prevTestRoot = $env:LEADER_OF_GEMINI_TEST_ROOT
$prevTestModels = $env:LEADER_OF_GEMINI_TEST_MODELS
$prevEnvModel = $env:LEADER_OF_GEMINI_MODEL
$prevAccountModels = $env:LEADER_OF_GEMINI_TEST_ACCOUNT_MODELS

$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("log-model-test-" + [guid]::NewGuid().ToString('N'))
$initTarget = Join-Path ([System.IO.Path]::GetTempPath()) ("log-init-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $testRoot | Out-Null

$failures = @()
function Assert-Case([string]$name, [bool]$cond, [string]$detail = '') {
    if (-not $cond) {
        $script:failures += if ($detail) { "$name ($detail)" } else { $name }
    }
}

try {
    $env:LEADER_OF_GEMINI_TEST_ROOT = $testRoot
    $env:LEADER_OF_GEMINI_TEST_MODELS = 'model-a,model-b,model-c'
    $env:LEADER_OF_GEMINI_MODEL = ''

    # Load Resolve-Model via dot-source (common.ps1 has no param block)
    . $commonScript

    # 1. numbered list and agy default when none selected
    $l1 = Invoke-Model @('list')
    Assert-Case 'numbered list and default' (
        $l1.Code -eq 0 -and
        ($l1.Text -match '(?m)^1\.\s+model-a$') -and
        ($l1.Text -match '(?m)^2\.\s+model-b$') -and
        ($l1.Text -match '(?m)^3\.\s+model-c$') -and
        $l1.Lines[-1] -eq 'selected: agy default'
    ) $l1.Text

    # 2. set by id
    $s1 = Invoke-Model @('set', '-Name', 'model-b')
    $l2 = Invoke-Model @('list')
    Assert-Case 'set by id' (
        $s1.Code -eq 0 -and
        $s1.Lines[-1] -eq 'MODEL: model-b' -and
        ($l2.Text -match '(?m)^2\. \* model-b$') -and
        $l2.Lines[-1] -eq 'selected: model-b'
    ) "$($s1.Text) | $($l2.Text)"

    # 3. set by number
    $s2 = Invoke-Model @('set', '-Name', '3')
    Assert-Case 'set by number' ($s2.Code -eq 0 -and $s2.Lines[-1] -eq 'MODEL: model-c') $s2.Text

    # 4. invalid id and number rejected
    $sBad = Invoke-Model @('set', '-Name', 'nonexistent-model')
    $sBadNum = Invoke-Model @('set', '-Name', '99')
    Assert-Case 'invalid id rejected' (
        $sBad.Code -eq 1 -and
        ($sBad.Text -match 'model-a') -and
        $sBadNum.Code -eq 1
    ) $sBad.Text

    # 5. show, Resolve-Model, and run-gemini.ps1 -ShowModel priority: -Model > LEADER_OF_GEMINI_MODEL > config.json > default
    $rCfg = Resolve-Model
    $sCfg = Invoke-Model @('show')
    $gCfg = Invoke-Script $geminiScript @('-ShowModel')
    Assert-Case 'priority config.json' (
        $rCfg.Model -eq 'model-c' -and $rCfg.Source -eq 'config' -and
        $sCfg.Code -eq 0 -and $sCfg.Lines[-1] -eq 'MODEL: model-c (config)' -and
        $gCfg.Code -eq 0 -and $gCfg.Lines[-1] -eq 'model: model-c (config)'
    ) "$($sCfg.Text) | $($gCfg.Text)"

    $env:LEADER_OF_GEMINI_MODEL = 'model-env'
    $rEnv = Resolve-Model
    $sEnv = Invoke-Model @('show')
    $gEnv = Invoke-Script $geminiScript @('-ShowModel')
    Assert-Case 'priority env overrides config' (
        $rEnv.Model -eq 'model-env' -and $rEnv.Source -eq 'env' -and
        $sEnv.Code -eq 0 -and $sEnv.Lines[-1] -eq 'MODEL: model-env (env)' -and
        $gEnv.Code -eq 0 -and $gEnv.Lines[-1] -eq 'model: model-env (env)'
    ) "$($sEnv.Text) | $($gEnv.Text)"

    $rParam = Resolve-Model -ParamModel 'model-param'
    $sParam = Invoke-Model @('show', '-Model', 'model-param')
    $gParam = Invoke-Script $geminiScript @('-Model', 'x', '-ShowModel')
    Assert-Case 'priority -Model overrides env' (
        $rParam.Model -eq 'model-param' -and $rParam.Source -eq '-Model' -and
        $sParam.Code -eq 0 -and $sParam.Lines[-1] -eq 'MODEL: model-param (-Model)' -and
        $gParam.Code -eq 0 -and $gParam.Lines[-1] -eq 'model: x (-Model)'
    ) "$($sParam.Text) | $($gParam.Text)"

    # 6. reset
    $env:LEADER_OF_GEMINI_MODEL = ''
    $resReset = Invoke-Model @('reset')
    $rDef = Resolve-Model
    $sDef = Invoke-Model @('show')
    $gDef = Invoke-Script $geminiScript @('-ShowModel')
    Assert-Case 'reset returns to default' (
        $resReset.Code -eq 0 -and
        $resReset.Lines[-1] -eq 'MODEL: agy default' -and
        $rDef.Model -eq '' -and $rDef.Source -eq 'default' -and
        $sDef.Lines[-1] -eq 'MODEL: agy default (default)' -and
        $gDef.Code -eq 0 -and $gDef.Lines[-1] -eq 'model: agy default (default)'
    ) "$($resReset.Text) | $($sDef.Text) | $($gDef.Text)"

    # 7. malformed config.json ignored with warning
    [System.IO.File]::WriteAllText((Join-Path $testRoot 'config.json'), '{broken', (New-Object System.Text.UTF8Encoding($false)))
    $rBroken = Resolve-Model
    Assert-Case 'malformed config.json ignored with warning' (
        $rBroken.Model -eq '' -and
        $rBroken.Source -eq 'default' -and
        [bool]$rBroken.Warning
    ) "$($rBroken.Warning)"

    # 8. init-project.ps1 copies all dot-sourced files under .ai and -ShowModel exits 0
    Remove-Item -Path (Join-Path $testRoot 'config.json') -Force -ErrorAction SilentlyContinue
    $initRes = Invoke-Script $initScript @('-Target', $initTarget)
    $initGemini = Join-Path $initTarget '.ai\run-gemini.ps1'
    $dotFiles = @()
    if (Test-Path $initGemini) {
        $text = [System.IO.File]::ReadAllText($initGemini, [System.Text.Encoding]::UTF8)
        $dotFiles = @([regex]::Matches($text, "\.\s+\(Join-Path\s+\`$PSScriptRoot\s+'([^']+)'\)") | ForEach-Object { $_.Groups[1].Value })
    }
    $missingDot = @($dotFiles | Where-Object { -not (Test-Path (Join-Path $initTarget ".ai\$_")) })
    $initModel = if (Test-Path $initGemini) { Invoke-Script $initGemini @('-ShowModel') } else { [pscustomobject]@{ Code = 1; Text = 'run-gemini.ps1 missing' } }
    Assert-Case 'init-project.ps1 copies dot-source files and -ShowModel runs' (
        $initRes.Code -eq 0 -and
        (Test-Path (Join-Path $initTarget '.ai\model.ps1')) -and
        (Test-Path (Join-Path $initTarget '.ai\common.ps1')) -and
        $dotFiles.Count -ge 1 -and
        $missingDot.Count -eq 0 -and
        $initModel.Code -eq 0 -and
        ($initModel.Text -match 'model: agy default \(default\)')
    ) "init=$($initRes.Code) missing=$($missingDot -join ',') show=$($initModel.Code) $($initModel.Text)"

    # 9. per-account fallback: same tier in the next family, unchanged when the list is unknown, agy default when nothing fits
    $hyd = @('gemini-4-hydrogen-xhigh', 'gemini-4-hydrogen-medium')
    Assert-Case 'fallback keeps an available model' ((Select-UsableModel 'gemini-4-hydrogen-medium' $hyd) -eq 'gemini-4-hydrogen-medium')
    Assert-Case 'fallback picks the same tier in the next family' ((Select-UsableModel 'gemini-4-neon-xhigh' $hyd) -eq 'gemini-4-hydrogen-xhigh')
    Assert-Case 'fallback keeps the medium tier' ((Select-UsableModel 'gemini-4-neon-medium' $hyd) -eq 'gemini-4-hydrogen-medium')
    Assert-Case 'fallback prefers carbon before hydrogen' ((Select-UsableModel 'gemini-4-neon-high' @('gemini-4-hydrogen-high', 'gemini-4-carbon-high')) -eq 'gemini-4-carbon-high')
    Assert-Case 'fallback leaves the model alone when the list is unknown' ((Select-UsableModel 'gemini-4-neon-xhigh' @()) -eq 'gemini-4-neon-xhigh')
    Assert-Case 'fallback returns agy default when nothing fits' ((Select-UsableModel 'gemini-4-neon-xhigh' @('other-model')) -eq '')
    $env:LEADER_OF_GEMINI_TEST_ACCOUNT_MODELS = 'gemini-4-hydrogen-xhigh, gemini-4-hydrogen-medium'
    $ids = @(Get-AccountModelIds 'unused')
    $env:LEADER_OF_GEMINI_TEST_ACCOUNT_MODELS = ''
    $noIds = @(Get-AccountModelIds 'unused')
    Assert-Case 'account model list in test mode' ($ids.Count -eq 2 -and $ids[1] -eq 'gemini-4-hydrogen-medium' -and $noIds.Count -eq 0) "ids=$($ids -join ',') none=$($noIds -join ',')"
} finally {
    $env:LEADER_OF_GEMINI_TEST_ROOT = $prevTestRoot
    $env:LEADER_OF_GEMINI_TEST_MODELS = $prevTestModels
    $env:LEADER_OF_GEMINI_MODEL = $prevEnvModel
    $env:LEADER_OF_GEMINI_TEST_ACCOUNT_MODELS = $prevAccountModels

    if (Test-Path $testRoot) {
        Remove-Item -Path $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path $initTarget) {
        Remove-Item -Path $initTarget -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($failures.Count -gt 0) {
    Write-Output "MODEL TEST FAILED ($($failures.Count) case(s)):"
    $failures | ForEach-Object { Write-Output "  - $_" }
    exit 1
}

Write-Output 'MODEL TEST PASS: all scenarios verified.'
