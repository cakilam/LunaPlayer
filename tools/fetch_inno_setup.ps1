param(
    [switch]$Force
)

$ErrorActionPreference = "Stop"
$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$version = "6.7.3"
$downloadUrl = "https://github.com/jrsoftware/issrc/releases/download/is-6_7_3/innosetup-6.7.3.exe"
$expectedHash = "9c73c3bae7ed48d44112a0f48e66742c00090bdb5bef71d9d3c056c66e97b732"
$cacheDirectory = Join-Path $root ".build\inno-setup-cache"
$installerPath = Join-Path $cacheDirectory "innosetup-$version.exe"
$installDirectory = Join-Path $root ".build\inno-setup"

function Find-Iscc {
    if (-not (Test-Path -LiteralPath $installDirectory)) {
        return $null
    }
    return Get-ChildItem -LiteralPath $installDirectory -Filter ISCC.exe -Recurse |
        Select-Object -First 1
}

$iscc = Find-Iscc
if ($iscc -and -not $Force) {
    Write-Output "Inno Setup compiler is ready: $($iscc.FullName)"
    exit 0
}

New-Item -ItemType Directory -Path $cacheDirectory -Force | Out-Null
if (-not (Test-Path -LiteralPath $installerPath) -or $Force) {
    Write-Host "Downloading Inno Setup $version..."
    Invoke-WebRequest -Uri $downloadUrl -OutFile $installerPath
}

$actualHash = (Get-FileHash -LiteralPath $installerPath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actualHash -ne $expectedHash) {
    Remove-Item -LiteralPath $installerPath -Force
    throw "Inno Setup download failed integrity verification."
}

if (Test-Path -LiteralPath $installDirectory) {
    $resolvedInstallDirectory = [System.IO.Path]::GetFullPath($installDirectory)
    $buildRoot = [System.IO.Path]::GetFullPath((Join-Path $root ".build")) +
        [System.IO.Path]::DirectorySeparatorChar
    if (-not $resolvedInstallDirectory.StartsWith(
            $buildRoot,
            [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Inno Setup directory resolved outside the build workspace."
    }
    Remove-Item -LiteralPath $resolvedInstallDirectory -Recurse -Force
}

New-Item -ItemType Directory -Path $installDirectory -Force | Out-Null
$argumentLine = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /PORTABLE=1 " +
    "/DIR=`"$installDirectory`""
$process = Start-Process -FilePath $installerPath -ArgumentList $argumentLine `
    -Wait -PassThru -WindowStyle Hidden
if ($process.ExitCode -ne 0) {
    throw "Inno Setup installation failed with exit code $($process.ExitCode)."
}

$iscc = Find-Iscc
if (-not $iscc) {
    throw "ISCC.exe was not found after installing Inno Setup."
}

Write-Output "Inno Setup compiler is ready: $($iscc.FullName)"
