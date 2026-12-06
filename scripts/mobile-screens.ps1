# Usage: mobile-screens.ps1 -Package <package.name> -Output <folder> [-Languages en,tr,...] [-WaitSec 12] [-Suffix home] [-Adb <adb.exe>]
# Sets the per-app locale (Android 13+), restarts the app and takes a screenshot for each language.
param(
    [Parameter(Mandatory = $true)][string]$Package,
    [Parameter(Mandatory = $true)][string]$Output,
    [string[]]$Languages = @('en'),
    [int]$WaitSec = 12,
    [string]$Suffix = 'home',
    [string]$Adb = ''
)

function Find-Adb([string]$Given) {
    if ($Given) {
        if (Test-Path $Given) { return (Resolve-Path $Given).Path }
        $cmd = Get-Command $Given -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { return $cmd.Source }
        return $null
    }
    foreach ($sdk in @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT)) {
        if (-not $sdk) { continue }
        $candidate = Join-Path $sdk 'platform-tools\adb.exe'
        if (Test-Path $candidate) { return $candidate }
    }
    $cmd = Get-Command adb -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

$adbPath = Find-Adb $Adb
if (-not $adbPath) {
    Write-Output 'BLOCKED: adb.exe not found (pass -Adb or set ANDROID_HOME / ANDROID_SDK_ROOT / PATH).'
    exit 1
}

New-Item -ItemType Directory -Force $Output | Out-Null
foreach ($lang in $Languages) {
    & $adbPath shell cmd locale set-app-locales $Package --locales $lang | Out-Null
    & $adbPath shell am force-stop $Package | Out-Null
    & $adbPath shell monkey -p $Package -c android.intent.category.LAUNCHER 1 2>$null | Out-Null
    Start-Sleep -Seconds $WaitSec
    $file = Join-Path $Output "$Suffix-$lang.png"
    & $adbPath shell screencap -p /sdcard/log-screen.png | Out-Null
    & $adbPath pull /sdcard/log-screen.png $file 2>$null | Out-Null
    Write-Output "$lang -> $file"
}
