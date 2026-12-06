# Waits until the "TURN:" line in CHANNEL.md switches to the given side.
# Once it is this side's turn, prints the peer's messages since this side's last message (no need to read the whole file).
# Watchdog (-Watchdog): exits early if the peer appears stuck while working.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File .ai\wait.ps1 -Who CLAUDE -Watchdog
# Exit codes: 0 = your turn, 2 = timeout, 3 = TURN: STOPPED, 4 = idle (no progress), 5 = stuck process
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('CLAUDE', 'GEMINI')]
    [string]$Who,
    [int]$IntervalSec = 10,
    [int]$TimeoutMin = 0,       # 0 = unlimited
    [int]$SettleSec = 5,        # file must remain unchanged this long (avoid reading mid-write)
    [int]$MaxLines = 300,       # max lines printed for new messages
    [switch]$Quiet,             # do not print messages, only status line
    [switch]$Watchdog,          # stuck-run watchdog
    [int]$IdleMin = 20,         # watchdog: exit if site/ and CHANNEL.md have not changed this long
    [int]$StuckProcessMin = 10, # watchdog: exit if a single command has been running this long
    [string]$SitePath = ''
)

$root = Split-Path -Parent $PSScriptRoot
$file = Join-Path $root 'CHANNEL.md'
if (-not $SitePath) { $SitePath = Join-Path $root 'site' }
$startTime = Get-Date
$lastWatchdogScan = [datetime]::MinValue

function Read-Status {
    try {
        $content = [System.IO.File]::ReadAllText($file, [System.Text.Encoding]::UTF8)
    } catch {
        return $null
    }
    $status = @{}
    foreach ($key in 'TURN', 'LAST_MESSAGE', 'PHASE', 'UPDATED') {
        if ($content -match "(?m)^$($key):\s*(.+?)\s*$") { $status[$key] = $Matches[1] }
    }
    return $status
}

function Write-NewMessages {
    $lines = [System.IO.File]::ReadAllLines($file, [System.Text.Encoding]::UTF8)
    $myLast = -1
    for ($i = $lines.Length - 1; $i -ge 0; $i--) {
        if ($lines[$i] -match "^### #\d+ \S+ $Who ") { $myLast = $i; break }
    }
    $startIdx = -1
    for ($i = $myLast + 1; $i -lt $lines.Length; $i++) {
        if ($lines[$i] -match '^### #\d+') { $startIdx = $i; break }
    }
    if ($startIdx -lt 0) {
        for ($i = $lines.Length - 1; $i -ge 0; $i--) { if ($lines[$i] -match '^### #\d+') { $startIdx = $i; break } }
    }
    if ($startIdx -ge 0) {
        $endIdx = [Math]::Min($lines.Length - 1, $startIdx + $MaxLines - 1)
        Write-Output "----- NEW MESSAGES (lines $($startIdx + 1)-$($endIdx + 1) / $($lines.Length)) -----"
        $lines[$startIdx..$endIdx]
        if ($endIdx -lt $lines.Length - 1) { Write-Output "... ($($lines.Length - 1 - $endIdx) more lines; read file if needed)" }
    }
}

# Last progress timestamp across CHANNEL.md, site/ source files, and git HEAD/index (excluding vendor, node_modules, storage)
function Get-LastProgress {
    $latest = (Get-Item $file).LastWriteTime
    if (Test-Path $SitePath) {
        $candidate = Get-ChildItem -Path $SitePath -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch '\\(vendor|node_modules|storage)\\' -and ($_.FullName -notmatch '\\\.git\\' -or $_.Name -eq 'HEAD' -or $_.Name -eq 'index') } |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($candidate -and $candidate.LastWriteTime -gt $latest) { $latest = $candidate.LastWriteTime }
    }
    return $latest
}

# Long-running one-shot commands (excluding dev servers and helper scripts)
function Get-StuckProcesses {
    $cutoff = (Get-Date).AddMinutes(-$StuckProcessMin)
    Get-CimInstance Win32_Process -Filter "Name='php.exe' OR Name='node.exe' OR Name='cmd.exe'" -ErrorAction SilentlyContinue |
        Where-Object {
            $cmdLine = [string]$_.CommandLine
            $_.CreationDate -lt $cutoff -and
            ($cmdLine -match 'artisan|composer|vendor[\\/]bin|lighthouse|npm-cli\.js"?\s+(run build|install|i\b|ci\b|audit|update)') -and
            ($cmdLine -notmatch 'artisan"? serve|server\.php|queue:(work|listen)|schedule:work|horizon|reverb|octane|pail|run dev|concurrently|mcp')
        } |
        ForEach-Object {
            $shortCmd = ($_.CommandLine -replace '\s+', ' ') -replace '://[^@\s/]+@', '://***@'
            '{0} | {1} min | {2}' -f $_.ProcessId, [int]((Get-Date) - $_.CreationDate).TotalMinutes, $shortCmd.Substring(0, [Math]::Min(160, $shortCmd.Length))
        }
}

Write-Output "[$(Get-Date -Format 'HH:mm:ss')] Waiting for turn ($Who)$(if ($Watchdog) { " (watchdog: idle $IdleMin min, process $StuckProcessMin min)" }): $file"

while ($true) {
    $status = Read-Status
    if ($status -and $status['TURN']) {
        $turn = $status['TURN'].ToUpperInvariant()
        $settled = ((Get-Date) - (Get-Item $file).LastWriteTime).TotalSeconds -ge $SettleSec

        if ($turn -eq 'STOPPED' -and $settled) {
            Write-Output "[$(Get-Date -Format 'HH:mm:ss')] TURN: STOPPED - workflow stopped by user."
            exit 3
        }
        if ($turn -eq $Who -and $settled) {
            Write-Output "[$(Get-Date -Format 'HH:mm:ss')] YOUR TURN ($Who) | LAST_MESSAGE: $($status['LAST_MESSAGE']) | PHASE: $($status['PHASE']) | UPDATED: $($status['UPDATED'])"
            if (-not $Quiet) { Write-NewMessages }
            exit 0
        }

        # Watchdog: check once a minute while the peer is working
        if ($Watchdog -and $turn -ne $Who -and ((Get-Date) - $lastWatchdogScan).TotalSeconds -ge 60) {
            $lastWatchdogScan = Get-Date
            $stuck = @(Get-StuckProcesses)
            if ($stuck.Count) {
                Write-Output "[$(Get-Date -Format 'HH:mm:ss')] WATCHDOG: command(s) running longer than $StuckProcessMin min (turn: $turn, last message: $($status['LAST_MESSAGE'])):"
                $stuck
                exit 5
            }
            $lastProg = Get-LastProgress
            $idleMins = ((Get-Date) - $lastProg).TotalMinutes
            if ($idleMins -ge $IdleMin -and ((Get-Date) - $startTime).TotalMinutes -ge $IdleMin) {
                Write-Output ("[{0}] WATCHDOG: no progress for {1:N0} min (last change {2}, turn: {3}, last message: {4})." -f (Get-Date -Format 'HH:mm:ss'), $idleMins, $lastProg.ToString('HH:mm:ss'), $turn, $status['LAST_MESSAGE'])
                exit 4
            }
        }
    }

    if ($TimeoutMin -gt 0 -and ((Get-Date) - $startTime).TotalMinutes -ge $TimeoutMin) {
        Write-Output "[$(Get-Date -Format 'HH:mm:ss')] TIMEOUT ($TimeoutMin min) - turn is still $($status['TURN'])."
        exit 2
    }

    Start-Sleep -Seconds $IntervalSec
}
