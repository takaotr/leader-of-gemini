# Claude Code SessionStart hook: asks for leader-of-gemini opt-in at the start of each new chat.
# Emits a single-line, ASCII-only JSON object (exit 0).
$ErrorActionPreference = 'Stop'

$promptText = [regex]::Unescape(
    'leader-of-gemini is installed. Before answering the user''s first message in this chat, use AskUserQuestion, in the user''s language, to ask: "Use leader-of-gemini in this project? (Claude manages, Gemini writes the code)" Options: Yes / No. Yes \u2192 invoke the leader-of-gemini skill and handle the request in that mode. No \u2192 do not use leader-of-gemini or mention Gemini for the rest of this chat; use it only if the user later asks for it explicitly. Exception: if the first message is /add-google-account, /remove-google-account or /change-gemini-model, do not ask.'
)

$outputObj = [pscustomobject]@{
    hookSpecificOutput = [pscustomobject]@{
        hookEventName     = 'SessionStart'
        additionalContext = $promptText
    }
}

$json = $outputObj | ConvertTo-Json -Depth 4 -Compress
$asciiJson = [regex]::Replace($json, '[^\x00-\x7F]', {
    param($m)
    '\u' + ([int][char]$m.Value[0]).ToString('x4')
})

[Console]::Out.WriteLine($asciiJson)
exit 0
