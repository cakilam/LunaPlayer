param(
    [Parameter(Mandatory = $true)]
    [string]$ReleaseDirectory
)

$ErrorActionPreference = "Stop"
$release = [System.IO.Path]::GetFullPath($ReleaseDirectory)
if (-not (Test-Path -LiteralPath (Join-Path $release "luna_player.exe"))) {
    throw "Windows release directory is invalid: $release"
}

$unusedFiles = @(
    "data\flutter_assets\assets\fonts\NotoSansSC-Variable.ttf"
    "models\realesr-animevideov3-x3.bin"
    "models\realesr-animevideov3-x3.param"
    "models\realesr-animevideov3-x4.bin"
    "models\realesr-animevideov3-x4.param"
    "models\realesrgan-x4plus.bin"
    "models\realesrgan-x4plus.param"
    "models\realesrgan-x4plus-anime.bin"
    "models\realesrgan-x4plus-anime.param"
)

foreach ($relativePath in $unusedFiles) {
    $path = Join-Path $release $relativePath
    if (Test-Path -LiteralPath $path) {
        Remove-Item -LiteralPath $path -Force
    }
}

$requiredModels = @(
    "realesr-animevideov3-x2.bin"
    "realesr-animevideov3-x2.param"
)
$modelDirectory = Join-Path $release "models"
foreach ($required in $requiredModels) {
    if (-not (Test-Path -LiteralPath (Join-Path $modelDirectory $required))) {
        throw "Required AI model is missing: $required"
    }
}

Write-Output "Release directory pruned for lightweight packaging."
