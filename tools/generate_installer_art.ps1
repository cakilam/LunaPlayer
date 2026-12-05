param(
    [string]$Version = "1.1.2"
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$outputDirectory = Join-Path $root "tools\installer\assets"
New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null

$fontPath = Join-Path $root "assets\fonts\Manrope-Variable.ttf"
$fonts = New-Object System.Drawing.Text.PrivateFontCollection
$fonts.AddFontFile($fontPath)
$fontFamily = $fonts.Families[0]

function New-RoundedPath {
    param(
        [System.Drawing.RectangleF]$Rectangle,
        [float]$Radius
    )
    $diameter = $Radius * 2
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc($Rectangle.X, $Rectangle.Y, $diameter, $diameter, 180, 90)
    $path.AddArc(
        $Rectangle.Right - $diameter,
        $Rectangle.Y,
        $diameter,
        $diameter,
        270,
        90
    )
    $path.AddArc(
        $Rectangle.Right - $diameter,
        $Rectangle.Bottom - $diameter,
        $diameter,
        $diameter,
        0,
        90
    )
    $path.AddArc(
        $Rectangle.X,
        $Rectangle.Bottom - $diameter,
        $diameter,
        $diameter,
        90,
        90
    )
    $path.CloseFigure()
    return $path
}

function Fill-RoundedRectangle {
    param(
        [System.Drawing.Graphics]$Graphics,
        [System.Drawing.Brush]$Brush,
        [System.Drawing.RectangleF]$Rectangle,
        [float]$Radius
    )
    $path = New-RoundedPath -Rectangle $Rectangle -Radius $Radius
    try {
        $Graphics.FillPath($Brush, $path)
    }
    finally {
        $path.Dispose()
    }
}

function Draw-RoundedRectangle {
    param(
        [System.Drawing.Graphics]$Graphics,
        [System.Drawing.Pen]$Pen,
        [System.Drawing.RectangleF]$Rectangle,
        [float]$Radius
    )
    $path = New-RoundedPath -Rectangle $Rectangle -Radius $Radius
    try {
        $Graphics.DrawPath($Pen, $path)
    }
    finally {
        $path.Dispose()
    }
}

function New-LunaWizardImage {
    $width = 164
    $height = 314
    $bitmap = New-Object System.Drawing.Bitmap(
        $width,
        $height,
        [System.Drawing.Imaging.PixelFormat]::Format32bppArgb
    )
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.TextRenderingHint =
        [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $graphics.InterpolationMode =
        [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic

    $background = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        (New-Object System.Drawing.Rectangle(0, 0, $width, $height)),
        [System.Drawing.Color]::FromArgb(255, 7, 14, 18),
        [System.Drawing.Color]::FromArgb(255, 11, 45, 43),
        58
    )
    $graphics.FillRectangle($background, 0, 0, $width, $height)
    $background.Dispose()

    $glow = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(26, 107, 231, 197)
    )
    $graphics.FillEllipse($glow, 72, -46, 128, 128)
    $glow.Dispose()

    $gridPen = New-Object System.Drawing.Pen(
        [System.Drawing.Color]::FromArgb(14, 255, 255, 255),
        1
    )
    foreach ($x in 12, 36, 60, 84, 108, 132, 156) {
        $graphics.DrawLine($gridPen, $x, 0, $x, $height)
    }
    foreach ($y in 14, 38, 62, 86, 110, 134, 158, 182, 206, 230, 254, 278, 302) {
        $graphics.DrawLine($gridPen, 0, $y, $width, $y)
    }
    $gridPen.Dispose()

    $markBackground = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, 107, 231, 197)
    )
    Fill-RoundedRectangle `
        -Graphics $graphics `
        -Brush $markBackground `
        -Rectangle (New-Object System.Drawing.RectangleF(18, 24, 38, 38)) `
        -Radius 10
    $markBackground.Dispose()

    $playPoints = @(
        (New-Object System.Drawing.PointF(33, 34)),
        (New-Object System.Drawing.PointF(33, 52)),
        (New-Object System.Drawing.PointF(49, 43))
    )
    $playBrush = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, 7, 18, 20)
    )
    $graphics.FillPolygon($playBrush, $playPoints)
    $playBrush.Dispose()

    $accentBrush = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, 255, 198, 109)
    )
    $graphics.FillEllipse($accentBrush, 47, 28, 5, 5)
    $accentBrush.Dispose()

    $titleFont = New-Object System.Drawing.Font(
        $fontFamily,
        14,
        [System.Drawing.FontStyle]::Bold,
        [System.Drawing.GraphicsUnit]::Pixel
    )
    $labelFont = New-Object System.Drawing.Font(
        $fontFamily,
        7,
        [System.Drawing.FontStyle]::Bold,
        [System.Drawing.GraphicsUnit]::Pixel
    )
    $microFont = New-Object System.Drawing.Font(
        $fontFamily,
        6,
        [System.Drawing.FontStyle]::Regular,
        [System.Drawing.GraphicsUnit]::Pixel
    )
    $whiteBrush = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, 242, 248, 249)
    )
    $mutedBrush = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(210, 143, 165, 169)
    )
    $mintBrush = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, 107, 231, 197)
    )

    $graphics.DrawString("LUNA", $titleFont, $whiteBrush, 65, 29)
    $graphics.DrawString("PLAYER", $labelFont, $mintBrush, 66, 46)
    $graphics.DrawString("MEDIA WORKSPACE", $microFont, $mutedBrush, 18, 76)

    $screenRect = New-Object System.Drawing.RectangleF(18, 104, 128, 132)
    $screenBrush = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(205, 6, 15, 19)
    )
    Fill-RoundedRectangle `
        -Graphics $graphics `
        -Brush $screenBrush `
        -Rectangle $screenRect `
        -Radius 14
    $screenBrush.Dispose()
    $screenBorder = New-Object System.Drawing.Pen(
        [System.Drawing.Color]::FromArgb(52, 107, 231, 197),
        1
    )
    Draw-RoundedRectangle `
        -Graphics $graphics `
        -Pen $screenBorder `
        -Rectangle $screenRect `
        -Radius 14
    $screenBorder.Dispose()

    $ringPen = New-Object System.Drawing.Pen(
        [System.Drawing.Color]::FromArgb(30, 107, 231, 197),
        1
    )
    $graphics.DrawEllipse($ringPen, 38, 119, 88, 88)
    $graphics.DrawEllipse($ringPen, 53, 134, 58, 58)
    $ringPen.Dispose()

    $centerBrush = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(245, 107, 231, 197)
    )
    $graphics.FillEllipse($centerBrush, 70, 148, 24, 24)
    $centerBrush.Dispose()
    $centerPlay = @(
        (New-Object System.Drawing.PointF(79, 154)),
        (New-Object System.Drawing.PointF(79, 166)),
        (New-Object System.Drawing.PointF(88, 160))
    )
    $centerPlayBrush = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, 7, 18, 20)
    )
    $graphics.FillPolygon($centerPlayBrush, $centerPlay)
    $centerPlayBrush.Dispose()

    $trailPen = New-Object System.Drawing.Pen(
        [System.Drawing.Color]::FromArgb(70, 255, 255, 255),
        2
    )
    $graphics.DrawLine($trailPen, 32, 218, 132, 218)
    $trailPen.Dispose()
    $progressPen = New-Object System.Drawing.Pen(
        [System.Drawing.Color]::FromArgb(255, 107, 231, 197),
        2
    )
    $graphics.DrawLine($progressPen, 32, 218, 106, 218)
    $progressPen.Dispose()
    $progressDot = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, 255, 255, 255)
    )
    $graphics.FillEllipse($progressDot, 102, 214, 8, 8)
    $progressDot.Dispose()

    $graphics.DrawString("WINDOWS MEDIA", $microFont, $mutedBrush, 18, 258)
    $graphics.DrawString("FAST / CLEAN / FOCUSED", $microFont, $mintBrush, 18, 270)
    $versionText = "VERSION $Version"
    $graphics.DrawString($versionText, $microFont, $mutedBrush, 18, 292)

    $outputPath = Join-Path $outputDirectory "wizard-large.png"
    $bitmap.Save($outputPath, [System.Drawing.Imaging.ImageFormat]::Png)

    $titleFont.Dispose()
    $labelFont.Dispose()
    $microFont.Dispose()
    $whiteBrush.Dispose()
    $mutedBrush.Dispose()
    $mintBrush.Dispose()
    $graphics.Dispose()
    $bitmap.Dispose()
}

function New-LunaWizardSmallImage {
    $size = 55
    $bitmap = New-Object System.Drawing.Bitmap(
        $size,
        $size,
        [System.Drawing.Imaging.PixelFormat]::Format32bppArgb
    )
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias

    $background = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        (New-Object System.Drawing.Rectangle(0, 0, $size, $size)),
        [System.Drawing.Color]::FromArgb(255, 7, 15, 18),
        [System.Drawing.Color]::FromArgb(255, 14, 54, 51),
        45
    )
    Fill-RoundedRectangle `
        -Graphics $graphics `
        -Brush $background `
        -Rectangle (New-Object System.Drawing.RectangleF(1, 1, 53, 53)) `
        -Radius 12
    $background.Dispose()

    $mark = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, 107, 231, 197)
    )
    Fill-RoundedRectangle `
        -Graphics $graphics `
        -Brush $mark `
        -Rectangle (New-Object System.Drawing.RectangleF(10, 10, 35, 35)) `
        -Radius 9
    $mark.Dispose()

    $playPoints = @(
        (New-Object System.Drawing.PointF(24, 18)),
        (New-Object System.Drawing.PointF(24, 37)),
        (New-Object System.Drawing.PointF(39, 27.5))
    )
    $playBrush = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, 7, 18, 20)
    )
    $graphics.FillPolygon($playBrush, $playPoints)
    $playBrush.Dispose()
    $accent = New-Object System.Drawing.SolidBrush(
        [System.Drawing.Color]::FromArgb(255, 255, 198, 109)
    )
    $graphics.FillEllipse($accent, 38, 14, 6, 6)
    $accent.Dispose()

    $outputPath = Join-Path $outputDirectory "wizard-small.png"
    $bitmap.Save($outputPath, [System.Drawing.Imaging.ImageFormat]::Png)
    $graphics.Dispose()
    $bitmap.Dispose()
}

New-LunaWizardImage
New-LunaWizardSmallImage
$fonts.Dispose()

Write-Output "Installer artwork generated in $outputDirectory"
