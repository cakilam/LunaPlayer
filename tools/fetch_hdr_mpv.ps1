param()

$ErrorActionPreference = "Stop"
$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$nativeRoot = Join-Path $root ".build\native"
$archiveName = "mpv-dev-x86_64-v3-20261108-git-55d3feb45c.7z"
$archiveUrl = (
    "https://sourceforge.net/projects/mpv-player-windows/files/libmpv/" +
    "$archiveName/download"
)
$archiveSha256 = "821A0B08B2424C8BB5972F3A5FC3BE42C377A8646F815B55F42F1F0B125AD821"
$runtimeSha256 = "00428C236BF68A26CD1A88B2E63A4F7A5D6DD51B4BA4D9F4B664828195F3845B"
$archivePath = Join-Path $nativeRoot $archiveName
$extractRoot = Join-Path $nativeRoot "mpv-20261108-v3"
$runtimeRoot = Join-Path $nativeRoot "mpv"
$runtimeDll = Join-Path $runtimeRoot "libmpv-2.dll"
$extractedDll = Join-Path $extractRoot "libmpv-2.dll"

New-Item -ItemType Directory -Path $nativeRoot -Force | Out-Null
New-Item -ItemType Directory -Path $runtimeRoot -Force | Out-Null

$runtimeIsCurrent = $false
if (Test-Path -LiteralPath $runtimeDll) {
    $actualRuntimeSha256 = (
        Get-FileHash -LiteralPath $runtimeDll -Algorithm SHA256
    ).Hash.ToUpperInvariant()
    $runtimeIsCurrent = $actualRuntimeSha256 -eq $runtimeSha256
}

if (-not $runtimeIsCurrent) {
    if (-not (Test-Path -LiteralPath $archivePath)) {
        $partialPath = "$archivePath.part"
        if (Test-Path -LiteralPath $partialPath) {
            Remove-Item -LiteralPath $partialPath -Force
        }
        & curl.exe `
            --fail `
            --location `
            --retry 5 `
            --retry-delay 2 `
            --connect-timeout 20 `
            --max-time 600 `
            --output $partialPath `
            $archiveUrl
        if ($LASTEXITCODE -ne 0) {
            throw "Unable to download the HDR-capable libmpv runtime."
        }
        Move-Item -LiteralPath $partialPath -Destination $archivePath -Force
    }

    $actualSha256 = (
        Get-FileHash -LiteralPath $archivePath -Algorithm SHA256
    ).Hash.ToUpperInvariant()
    if ($actualSha256 -ne $archiveSha256) {
        Remove-Item -LiteralPath $archivePath -Force
        throw "libmpv archive SHA256 mismatch."
    }

    if (-not (Test-Path -LiteralPath $extractedDll)) {
        New-Item -ItemType Directory -Path $extractRoot -Force | Out-Null
        & tar.exe -xf $archivePath -C $extractRoot
        if ($LASTEXITCODE -ne 0) {
            throw "Unable to extract the HDR-capable libmpv runtime."
        }
    }
    Copy-Item -LiteralPath $extractedDll -Destination $runtimeDll -Force
}

Write-Output "HDR libmpv runtime: $runtimeDll"
