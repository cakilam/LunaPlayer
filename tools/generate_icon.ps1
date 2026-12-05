param(
    [string]$OutputPath = "windows\runner\resources\app_icon.ico"
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;

public static class IconHandleNative
{
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool DestroyIcon(IntPtr handle);
}
"@

function New-RoundedRectanglePath {
    param(
        [System.Drawing.RectangleF]$Rect,
        [float]$Radius
    )

    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $diameter = $Radius * 2
    $arc = [System.Drawing.RectangleF]::new(
        [float]$Rect.X,
        [float]$Rect.Y,
        [float]$diameter,
        [float]$diameter
    )
    $path.AddArc($arc, 180, 90)
    $arc.X = $Rect.Right - $diameter
    $path.AddArc($arc, 270, 90)
    $arc.Y = $Rect.Bottom - $diameter
    $path.AddArc($arc, 0, 90)
    $arc.X = $Rect.X
    $path.AddArc($arc, 90, 90)
    $path.CloseFigure()
    return $path
}

function New-IconImage {
    param([int]$Size)

    $bitmap = [System.Drawing.Bitmap]::new(
        [int]$Size,
        [int]$Size,
        [System.Drawing.Imaging.PixelFormat]::Format32bppArgb
    )
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $graphics.Clear([System.Drawing.Color]::Transparent)

    $inset = [math]::Max(1.0, $Size * 0.035)
    $side = $Size - ($inset * 2)
    $rect = [System.Drawing.RectangleF]::new(
        [float]$inset,
        [float]$inset,
        [float]$side,
        [float]$side
    )
    $path = New-RoundedRectanglePath -Rect $rect -Radius ($Size * 0.22)
    $mint = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 107, 231, 197))
    $graphics.FillPath($mint, $path)

    $ink = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 9, 11, 14))
    $points = [System.Drawing.PointF[]]@(
        [System.Drawing.PointF]::new([float]($Size * 0.39), [float]($Size * 0.29)),
        [System.Drawing.PointF]::new([float]($Size * 0.39), [float]($Size * 0.71)),
        [System.Drawing.PointF]::new([float]($Size * 0.72), [float]($Size * 0.50))
    )
    $graphics.FillPolygon($ink, $points)

    $amber = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 255, 198, 109))
    $dotSize = [math]::Max(2.0, $Size * 0.105)
    $graphics.FillEllipse(
        $amber,
        $Size - ($dotSize * 2.0),
        $Size * 0.13,
        $dotSize,
        $dotSize
    )

    $handle = $bitmap.GetHicon()
    $icon = [System.Drawing.Icon]::FromHandle($handle)
    $stream = [System.IO.MemoryStream]::new()
    $icon.Save($stream)
    $iconBytes = $stream.ToArray()

    $imageCount = [System.BitConverter]::ToUInt16($iconBytes, 4)
    if ($imageCount -ne 1) {
        throw "Expected one icon image, found $imageCount."
    }
    $imageSize = [System.BitConverter]::ToUInt32($iconBytes, 14)
    $imageOffset = [System.BitConverter]::ToUInt32($iconBytes, 18)
    $imageBytes = [byte[]]::new([int]$imageSize)
    [System.Array]::Copy($iconBytes, [int]$imageOffset, $imageBytes, 0, [int]$imageSize)

    $stream.Dispose()
    [IconHandleNative]::DestroyIcon($handle) | Out-Null
    $amber.Dispose()
    $ink.Dispose()
    $mint.Dispose()
    $path.Dispose()
    $graphics.Dispose()
    $bitmap.Dispose()

    return ,$imageBytes
}

$sizes = @(16, 24, 32, 48, 64, 128, 256)
$images = foreach ($size in $sizes) {
    [pscustomobject]@{
        Size = $size
        Bytes = New-IconImage -Size $size
    }
}

$resolvedOutput = [System.IO.Path]::GetFullPath($OutputPath)
$directory = [System.IO.Path]::GetDirectoryName($resolvedOutput)
New-Item -ItemType Directory -Path $directory -Force | Out-Null

$file = [System.IO.File]::Open(
    $resolvedOutput,
    [System.IO.FileMode]::Create,
    [System.IO.FileAccess]::Write
)
$writer = New-Object System.IO.BinaryWriter($file)
$writer.Write([uint16]0)
$writer.Write([uint16]1)
$writer.Write([uint16]$images.Count)

$offset = 6 + (16 * $images.Count)
foreach ($image in $images) {
    $dimension = if ($image.Size -ge 256) { 0 } else { $image.Size }
    $writer.Write([byte]$dimension)
    $writer.Write([byte]$dimension)
    $writer.Write([byte]0)
    $writer.Write([byte]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]32)
    $writer.Write([uint32]$image.Bytes.Length)
    $writer.Write([uint32]$offset)
    $offset += $image.Bytes.Length
}

foreach ($image in $images) {
    $writer.Write($image.Bytes)
}

$writer.Dispose()
$file.Dispose()

Write-Output "Wrote $($images.Count) icon sizes to $resolvedOutput"
