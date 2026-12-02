# Checks PowerShell syntax and ASCII-only encoding for all .ps1 files under site/,
# and validates YAML frontmatter (name, description) in SKILL.md files.
$ErrorActionPreference = 'Stop'
$site = Split-Path -Parent $PSScriptRoot
$errors = @()

$ps1Files = @(Get-ChildItem -Path $site -Filter '*.ps1' -Recurse -File | Sort-Object FullName)
foreach ($f in $ps1Files) {
    $rel = $f.FullName.Substring($site.Length + 1)

    $parseErrors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$parseErrors)
    foreach ($e in $parseErrors) {
        $errors += "${rel}:$($e.Extent.StartLineNumber): syntax error - $($e.Message)"
    }

    $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
    for ($i = 0; $i -lt $bytes.Length; $i++) {
        if ($bytes[$i] -gt 127) {
            $errors += "${rel}: byte $i is non-ASCII (0x$($bytes[$i].ToString('X2')))"
            break
        }
    }
}

$skillFiles = @()
$mainSkill = Join-Path $site 'SKILL.md'
if (Test-Path $mainSkill) {
    $skillFiles += Get-Item $mainSkill
} else {
    $errors += 'SKILL.md not found'
}
$cmdSkillPattern = Join-Path $site 'commands\*\SKILL.md'
$skillFiles += @(Get-ChildItem -Path $cmdSkillPattern -File -ErrorAction SilentlyContinue | Sort-Object FullName)

foreach ($s in $skillFiles) {
    $rel = $s.FullName.Substring($site.Length + 1)
    $content = [System.IO.File]::ReadAllText($s.FullName, [System.Text.Encoding]::UTF8)
    if ($content -notmatch '(?s)^---\r?\n(.*?)\r?\n---(?:\r?\n|$)') {
        $errors += "${rel}: missing valid YAML frontmatter starting with '---'"
        continue
    }
    $fm = $Matches[1]
    if ($fm -notmatch '(?m)^name:\s*\S+') { $errors += "${rel}: missing 'name:' in frontmatter" }
    if ($fm -notmatch '(?m)^description:\s*\S+') { $errors += "${rel}: missing 'description:' in frontmatter" }
}

if ($errors.Count -gt 0) {
    Write-Output "SYNTAX FAILED ($($errors.Count) error(s)):"
    $errors | ForEach-Object { Write-Output "  - $_" }
    exit 1
}

Write-Output "SYNTAX PASS: $($ps1Files.Count) .ps1, $($skillFiles.Count) SKILL.md verified."
