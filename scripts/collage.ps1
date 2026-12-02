# Usage: collage.ps1 -Folder <dir> -Pattern 'home-*.png' -Output <out.png> [-Columns 4] [-Width 360] [-Order en,tr]
# Combines screenshots into one grid image (scaled) for quick review.
param(
    [Parameter(Mandatory = $true)][string]$Folder,
    [string]$Pattern = 'home-*.png',
    [Parameter(Mandatory = $true)][string]$Output,
    [int]$Columns = 4,
    [int]$Width = 360,
    [string[]]$Order = @()
)

if (-not (Test-Path $Folder)) {
    Write-Output "Folder not found: $Folder"
    exit 1
}

$files = if ($Order.Count -gt 0) {
    @(foreach ($s in $Order) { Get-ChildItem $Folder -Filter ($Pattern.Replace('*', $s)) -File -ErrorAction SilentlyContinue })
} else {
    @(Get-ChildItem $Folder -Filter $Pattern -File -ErrorAction SilentlyContinue | Sort-Object Name)
}

if (-not $files.Count) {
    Write-Output "No matching files found: $Folder ($Pattern)"
    exit 1
}

$labelRegex = if ($Pattern.Contains('*')) { '^' + [regex]::Escape($Pattern).Replace('\*', '(.*)') + '$' } else { '' }

Add-Type -AssemblyName System.Drawing
$first = [System.Drawing.Image]::FromFile($files[0].FullName)
$h = [int]($first.Height * $Width / $first.Width); $first.Dispose()
$rows = [Math]::Ceiling($files.Count / $Columns)
$bmp = New-Object System.Drawing.Bitmap ($Width * $Columns), ($h * $rows)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.InterpolationMode = 'HighQualityBicubic'
$font = New-Object System.Drawing.Font 'Arial', 16, ([System.Drawing.FontStyle]::Bold)
for ($i = 0; $i -lt $files.Count; $i++) {
    $img = [System.Drawing.Image]::FromFile($files[$i].FullName)
    $x = ($i % $Columns) * $Width; $y = [Math]::Floor($i / $Columns) * $h
    $g.DrawImage($img, $x, $y, $Width, $h)
    $label = if ($labelRegex -and ($files[$i].Name -match $labelRegex)) { $Matches[1] } else { $files[$i].BaseName }
    $g.FillRectangle([System.Drawing.Brushes]::Yellow, $x, $y, 90, 26)
    $g.DrawString($label, $font, [System.Drawing.Brushes]::Black, $x + 4, $y + 2)
    $img.Dispose()
}
$outputDir = Split-Path -Parent $Output
if ($outputDir) { New-Item -ItemType Directory -Force $outputDir | Out-Null }
$bmp.Save($Output, [System.Drawing.Imaging.ImageFormat]::Png)
$font.Dispose(); $g.Dispose(); $bmp.Dispose()
Write-Output $Output
