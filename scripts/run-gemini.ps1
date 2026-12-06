# Runs Gemini headlessly via Antigravity CLI (agy) in one-shot mode.
# Gemini fetches the latest message from CHANNEL.md, completes the task, sends a report via send.ps1, and exits.
# Permissions: ~/.gemini/antigravity-cli/settings.json (allow/deny lists). File edits run with --mode accept-edits.
# Model priority: -Model > $env:LEADER_OF_GEMINI_MODEL > config.json > agy default (--model omitted).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File .ai\run-gemini.ps1 [-Model <id>] [-ShowModel] [-Continue] [-TimeoutMin 45] [-Extra "extra instruction"]
# Exit codes: agy exit code; 10 = not Gemini's turn, 11 = another agy run is active, 12 = agy.exe not found, 13 = all quotas exhausted and reset too far, 14 = invalid model, 15 = no eligible account, 16 = network still down
# Quota / eligibility: if output matches Google's quota or eligibility error, marks the profile, switches via account.ps1 (or waits for reset), and resumes with --continue.
# Network: if agy stops on a connection error, waits until the Google API host answers again and resumes with --continue.
param(
    [string]$Model = '',
    [int]$TimeoutMin = 45,
    [switch]$Continue,            # continue the same conversation (--continue)
    [string]$Extra = '',
    [string]$Prompt = '',         # if given, overrides standard prompt and skips TURN check (tests/custom tasks)
    [double]$QuotaWaitHours = 6,  # max hours to wait if all profiles are exhausted; exits 13 if longer
    [double]$NetworkWaitHours = 6, # max hours to wait for one network outage; exits 16 if longer
    [int]$NetworkRetrySec = 60,   # seconds between reachability probes
    [int]$NetworkMaxRetries = 10, # max network resumes per run; exits 16 if exceeded
    [switch]$ShowModel            # prints resolved model and source, exits without checking TURN or running agy
)

. (Join-Path $PSScriptRoot 'common.ps1')

$resolvedModel = Resolve-Model -ParamModel $Model
if ($resolvedModel.Warning) { Write-Output $resolvedModel.Warning }
$Model = $resolvedModel.Model
$modelLabel = if ($Model) { $Model } else { 'agy default' }
Write-Output "model: $modelLabel ($($resolvedModel.Source))"
if ($ShowModel) { exit 0 }

$root = Split-Path -Parent $PSScriptRoot
$channel = Join-Path $root 'CHANNEL.md'
$agy = Get-AgyPath
if (-not $agy) { Write-Output 'BLOCKED: agy.exe not found (LOCALAPPDATA\agy, Claude package folder, or PATH).'; exit 12 }
$logDir = Join-Path $PSScriptRoot 'logs'
New-Item -ItemType Directory -Force $logDir | Out-Null

$content = [System.IO.File]::ReadAllText($channel, [System.Text.Encoding]::UTF8)
if (-not $Prompt -and $content -notmatch '(?m)^TURN:\s*GEMINI\s*$') { Write-Output 'Not Gemini''s turn; skipped.'; exit 10 }

# Single run at a time
$lockFile = Join-Path $PSScriptRoot 'agy.lock'
if (Test-Path $lockFile) {
    $oldPid = [int](Get-Content $lockFile -ErrorAction SilentlyContinue)
    if ($oldPid -and (Get-Process -Id $oldPid -ErrorAction SilentlyContinue)) { Write-Output "Another agy run is active (PID $oldPid)."; exit 11 }
}
Set-Content -Path $lockFile -Value $PID

$taskPrompt = @"
You are the developer in this workspace; your reviewer is Claude. First read GEMINI.md and follow its rules (especially the 'agy mode' section).
1) Fetch incoming messages: powershell -NoProfile -ExecutionPolicy Bypass -File .ai\wait.ps1 -Who GEMINI
2) Implement the task or fixes from the latest message. Check git status for any unfinished work and complete it.
3) Make sure tests and lint checks pass, then commit.
4) Write and send your report: powershell -NoProfile -ExecutionPolicy Bypass -File .ai\send.ps1 -From GEMINI -Type REPORT -ReplyTo <Claude's message no> -File .ai\draft.md
5) After sending the report, DO NOT wait or run wait.ps1 again; exit immediately.
If a disallowed command is rejected, try another approach (file tools, allowed commands); if blocked, explain in the report.
Your final response must be a single line: 'REPORT #NNN sent' or 'BLOCKED: <short reason>'.
$Extra
"@

if ($Prompt) { $taskPrompt = $Prompt }

$accountScript = Join-Path $PSScriptRoot 'account.ps1'
# Google quota & eligibility error patterns. Generic phrases count only on agy's own error lines, so Gemini's prose cannot trigger a rotation.
$quotaPattern = '(?m)Individual quota reached|RESOURCE_EXHAUSTED|^(error|AGY_ERROR):.*(weekly quota|5.hour|one.week|Resets? in)'
$eligibilityPattern = 'Eligibility check failed'
# Connection errors only: quota errors also carry "retryable":true, so that flag cannot identify a network problem
$networkPattern = 'There was a network issue connecting to the server|AGY_ERROR:.*(dial tcp|no such host|connectex|connection reset|connection refused|i/o timeout|TLS handshake timeout)'
$accountErrorPattern = 'RESOURCE_EXHAUSTED|Individual quota reached|Eligibility check failed'
$networkRetries = 0

$initialPrompt = $taskPrompt
$startTime = Get-Date
# The configured model may be missing on some accounts (e.g. Neon); each run uses the closest one the active account has.
$preferredModel = $Model
$modelFallbackTried = $false
Push-Location $root
try {
    while ($true) {
        if ($preferredModel) {
            $usable = Select-UsableModel $preferredModel (Get-AccountModelIds $agy)
            if ($usable -ne $Model) {
                $usableLabel = if ($usable) { $usable } else { 'agy default' }
                Write-Output "MODEL: $usableLabel on this account (preferred: $preferredModel)"
            }
            $Model = $usable
        }
        $log = Join-Path $logDir ("agy-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        $agyArgs = @('-p', $taskPrompt)
        if ($Model) { $agyArgs += @('--model', $Model) }
        $agyArgs += @('--mode', 'accept-edits', '--print-timeout', "$($TimeoutMin)m")
        if ($Continue) { $agyArgs += '--continue' }
        $cmd = if ($agy -like '*.ps1') { 'powershell' } else { $agy }
        $cmdArgs = if ($agy -like '*.ps1') { @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $agy) + $agyArgs } else { $agyArgs }
        & $cmd @cmdArgs 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -notmatch 'logging before google\.Init' } | Out-File -FilePath $log -Encoding utf8
        $code = $LASTEXITCODE

        $output = Get-Content $log -Raw -Encoding UTF8
        if (-not $output) { $output = '' }
        if ($output -match 'invalid model selection') {
            # Model list could not be read in advance: retry once with agy's default model instead of stopping
            if ($Model -and -not $modelFallbackTried) {
                $modelFallbackTried = $true
                Write-Output "MODEL: $Model rejected on this account; retrying with agy default"
                $preferredModel = ''
                $Model = ''
                continue
            }
            $code = 14
            break
        }
        if ($output -match 'REPORT #\d+ sent') { break }

        if ($code -ne 0 -and $output -match $networkPattern -and $output -notmatch $accountErrorPattern) {
            # The report may already be in the channel if the connection dropped right after send.ps1
            if (-not $Prompt -and [System.IO.File]::ReadAllText($channel, [System.Text.Encoding]::UTF8) -notmatch '(?m)^TURN:\s*GEMINI\s*$') {
                Write-Output 'NETWORK: connection lost after the report was sent; nothing to resume.'
                $code = 0
                break
            }
            $networkRetries++
            if ($networkRetries -gt $NetworkMaxRetries) { Write-Output "NETWORK: still failing after $NetworkMaxRetries retries."; $code = 16; break }
            Write-Output "NETWORK: connection lost at $(Get-Date -Format 'HH:mm'); waiting up to $NetworkWaitHours h (retry $networkRetries/$NetworkMaxRetries)"
            $lostAt = Get-Date
            do {
                Start-Sleep -Seconds $NetworkRetrySec
                $online = Test-GoogleApi
            } until ($online -or ((Get-Date) - $lostAt).TotalHours -ge $NetworkWaitHours)
            if (-not $online) { $code = 16; break }
            Write-Output ("NETWORK: back after {0:N0} min; resuming" -f ((Get-Date) - $lostAt).TotalMinutes)
            $Continue = $true
            $taskPrompt = "Run interrupted by a network error. Continue from where you left off; do not discard changes in the working tree.`n" + $initialPrompt
            continue
        }

        $isEligibility = $output -match $eligibilityPattern
        $isQuota = (-not $isEligibility) -and ($output -match $quotaPattern)
        if (-not $isEligibility -and -not $isQuota) { break }

        if ($isEligibility) {
            $marked = & powershell -NoProfile -ExecutionPolicy Bypass -File $accountScript ineligible
            Write-Output $marked
        } else {
            # Quota hit: mark current profile exhausted, switch to an open one, or wait for reset. Then resume.
            $resetsIn = [regex]::Match($output, 'Resets? in\s+([\dwdhms ]+)').Groups[1].Value
            # PowerShell 5.1 drops empty arguments: omit -ResetsIn when the message has no duration (account.ps1 then uses its default)
            $markArgs = @('exhausted')
            if ($resetsIn.Trim()) { $markArgs += @('-ResetsIn', $resetsIn.Trim()) }
            $marked = & powershell -NoProfile -ExecutionPolicy Bypass -File $accountScript @markArgs
            Write-Output $marked
        }

        $switched = & powershell -NoProfile -ExecutionPolicy Bypass -File $accountScript switch
        $switchCode = $LASTEXITCODE
        Write-Output $switched
        if ($switchCode -ne 0) {
            if ($switchCode -eq 15 -or ($isEligibility -and $switchCode -ne 13)) {
                $code = 15
                break
            }
            $msgText = if ($switchCode -eq 13) { "$switched" } else { "$marked" }
            $resetMatch = [regex]::Match($msgText, '\d{4}-\d\d-\d\dT[\d:]+')
            if (-not $resetMatch.Success) {
                $code = if ($isEligibility) { 15 } else { 13 }
                break
            }
            $resetAt = [datetime]$resetMatch.Value
            $waitSec = ($resetAt - (Get-Date)).TotalSeconds + 60
            if ($waitSec -gt $QuotaWaitHours * 3600) { Write-Output "QUOTA: reset at $resetAt exceeds $QuotaWaitHours hours; not waiting."; $code = 13; break }
            Write-Output "QUOTA: waiting for reset ($resetAt)"
            Start-Sleep -Seconds ([math]::Max(60, $waitSec))
            if ($switchCode -eq 13) { & powershell -NoProfile -ExecutionPolicy Bypass -File $accountScript switch | Write-Output }
        }
        $Continue = $true
        $reason = if ($isEligibility) { 'account verification required' } else { 'quota limit' }
        $taskPrompt = "Run interrupted by $reason; account switched. Continue from where you left off; do not discard changes in the working tree.`n" + $initialPrompt
    }
} finally {
    Pop-Location
    Remove-Item $lockFile -Force -ErrorAction SilentlyContinue
}

Write-Output ("agy finished: exit {0}, elapsed {1:N0} min, log: {2}" -f $code, ((Get-Date) - $startTime).TotalMinutes, $log)
Get-Content $log -Encoding UTF8 | Where-Object { $_.Trim() } | Select-Object -Last 12
[System.IO.File]::ReadAllText($channel, [System.Text.Encoding]::UTF8) -split "`r?`n" | Where-Object { $_ -match '^(TURN|LAST_MESSAGE|UPDATED):' }
if ($code -eq 14) {
    & $agy models 2>&1 | ForEach-Object { "$_" } | Write-Output
    $modelName = if ($Model) { $Model } else { 'default' }
    Write-Output "BLOCKED: invalid model '$modelName' (fix with /change-gemini-model, model.ps1 set, LEADER_OF_GEMINI_MODEL, or -Model)"
}
if ($code -eq 15) {
    Write-Output 'BLOCKED: no eligible account - verify the account in the browser, then run /add-google-account'
}
if ($code -eq 16) {
    Write-Output 'BLOCKED: network still down - check the internet connection, then re-run with -Continue'
}
exit $code
