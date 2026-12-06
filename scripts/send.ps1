# Appends a message body to CHANNEL.md, generates its number and header automatically,
# and atomically updates the STATUS block (LAST_MESSAGE, PHASE, UPDATED, TURN).
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File .ai\send.ps1 -From GEMINI -Type REPORT -ReplyTo 4 -File .ai\draft.md
#   -Archive : moves all prior messages to .ai\archive\messages.md (at phase close, to keep CHANNEL.md short)
param(
    [Parameter(Mandatory = $true)][ValidateSet('CLAUDE', 'GEMINI')][string]$From,
    [Parameter(Mandatory = $true)][ValidateSet('TASK', 'REPORT', 'REVIEW', 'QUESTION', 'ANSWER', 'NOTE')][string]$Type,
    [Parameter(Mandatory = $true)][string]$File,   # UTF-8 markdown, without header line
    [int]$ReplyTo = 0,
    [string]$Phase = '',
    [ValidateSet('', 'CLAUDE', 'GEMINI', 'STOPPED')][string]$Turn = '',
    [switch]$Archive
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$channel = Join-Path $root 'CHANNEL.md'
$utf8 = New-Object System.Text.UTF8Encoding($false)

$content = [System.IO.File]::ReadAllText($channel, [System.Text.Encoding]::UTF8)
$body = [System.IO.File]::ReadAllText((Resolve-Path $File), [System.Text.Encoding]::UTF8).Trim()
$nl = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
$body = ($body -replace "`r?`n", $nl)

if ($content -notmatch '(?m)^LAST_MESSAGE:\s*#(\d+)') { throw 'LAST_MESSAGE not found in STATUS block.' }
$no = '{0:D3}' -f ([int]$Matches[1] + 1)
$peer = if ($From -eq 'CLAUDE') { 'GEMINI' } else { 'CLAUDE' }
if (-not $Turn) { $Turn = $peer }

$dot = [char]0x00B7
$arrow = [char]0x2192
$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm'
$header = "### #$no $dot $From $arrow $peer $dot $Type $dot $stamp"
if ($ReplyTo -gt 0) { $header += " $dot reply to: #{0:D3}" -f $ReplyTo }

if ($Archive) {
    $marker = '# MESSAGES'
    $pos = $content.IndexOf($nl + $marker + $nl)
    if ($pos -lt 0) { throw '"# MESSAGES" line not found.' }
    $top = $content.Substring(0, $pos + $nl.Length + $marker.Length)
    $old = $content.Substring($pos + $nl.Length + $marker.Length).Trim()
    $archiveDir = Join-Path $PSScriptRoot 'archive'
    New-Item -ItemType Directory -Force $archiveDir | Out-Null
    $archiveFile = Join-Path $archiveDir 'messages.md'
    if ($old) { [System.IO.File]::AppendAllText($archiveFile, $nl + $old + $nl, $utf8) }
    $content = $top + $nl + $nl + '> Previous messages: `.ai/archive/messages.md`' + $nl
}

$content = $content.TrimEnd() + $nl + $nl + '---' + $nl + $nl + $header + $nl + $body + $nl
$content = $content -replace '(?m)^LAST_MESSAGE:.*$', "LAST_MESSAGE: #$no"
$content = $content -replace '(?m)^UPDATED:.*$', "UPDATED: $stamp $dot $From"
if ($Phase) { $content = $content -replace '(?m)^PHASE:.*$', "PHASE: $Phase" }
$content = $content -replace '(?m)^TURN:.*$', "TURN: $Turn"

# Single atomic write so the peer never sees a half-written file
$tmp = "$channel.tmp"
[System.IO.File]::WriteAllText($tmp, $content, $utf8)
Move-Item -Force $tmp $channel
Write-Output "Sent: #$no ($Type) -> TURN: $Turn$(if ($Archive) { ' | old messages archived' })"
