param(
    [string]$Version = "",
    [string]$Notes = ""
)

$ErrorActionPreference = "Stop"
$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
if ([string]::IsNullOrWhiteSpace($Version)) {
    $versionSource = Get-Content `
        -LiteralPath (Join-Path $root "lib\core\app_version.dart") `
        -Raw -Encoding UTF8
    $versionMatch = [regex]::Match(
        $versionSource,
        "lunaPlayerVersion\s*=\s*'([^']+)'"
    )
    if (-not $versionMatch.Success) {
        throw "Unable to read lunaPlayerVersion from app_version.dart."
    }
    $Version = $versionMatch.Groups[1].Value
}
$artifacts = @(
    @{
        FileName = "LunaPlayer-Portable.zip"
        ManifestName = "downloadUrl"
        HashName = "sha256"
        SizeName = "archiveSize"
    },
    @{
        FileName = "LunaPlayer-Single.exe"
        ManifestName = "singleDownloadUrl"
        HashName = "singleSha256"
        SizeName = "singleSize"
    },
    @{
        FileName = "LunaPlayer-Setup.exe"
        ManifestName = "installerDownloadUrl"
        HashName = "installerSha256"
        SizeName = "installerSize"
    }
)

$releaseSite = Join-Path $root "release-site"
New-Item -ItemType Directory -Path $releaseSite -Force | Out-Null
$staticAssets = @(
    "index.html"
    "styles.css"
    "app.js"
    "favicon.svg"
    "Caddyfile"
    "robots.txt"
    "sitemap.xml"
    "fonts\Manrope-Variable.ttf"
    "screenshots\luna-player-dark.png"
    "screenshots\luna-player-light.png"
    "screenshots\luna-player-compact.png"
    "screenshots\luna-player-setup.png"
    "version-history.json"
)
foreach ($asset in $staticAssets) {
    if (-not (Test-Path -LiteralPath (Join-Path $releaseSite $asset))) {
        throw "Release site asset is missing: $asset"
    }
}
if ([string]::IsNullOrWhiteSpace($Notes)) {
    $historyPath = Join-Path $releaseSite "version-history.json"
    $history = Get-Content -LiteralPath $historyPath -Raw -Encoding UTF8 |
        ConvertFrom-Json
    $releaseRecord = $history.versions |
        Where-Object { $_.version -eq $Version } |
        Select-Object -First 1
    if ($releaseRecord -and -not [string]::IsNullOrWhiteSpace($releaseRecord.notes)) {
        $Notes = [string]$releaseRecord.notes
    }
}
if ([string]::IsNullOrWhiteSpace($Notes)) {
    $Notes = "Luna Player $Version update."
}
$manifest = [ordered]@{
    version = $Version
    publishedAt = [DateTime]::UtcNow.ToString("O")
    notes = $Notes
}

foreach ($artifact in $artifacts) {
    $sourcePath = Join-Path $root "dist\$($artifact.FileName)"
    if (-not (Test-Path -LiteralPath $sourcePath)) {
        throw "$($artifact.FileName) was not found in dist."
    }
    Copy-Item -LiteralPath $sourcePath `
        -Destination (Join-Path $releaseSite $artifact.FileName) -Force
    $manifest[$artifact.ManifestName] = $artifact.FileName
    $manifest[$artifact.HashName] = (Get-FileHash `
        -LiteralPath $sourcePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $manifest[$artifact.SizeName] = (Get-Item -LiteralPath $sourcePath).Length
}

$manifestPath = Join-Path $releaseSite "latest.json"
$json = $manifest | ConvertTo-Json -Depth 4
[System.IO.File]::WriteAllText(
    $manifestPath,
    $json,
    (New-Object System.Text.UTF8Encoding($false)))

Write-Output "Release site is ready in $releaseSite"
Write-Output "Version: $Version"
Write-Output "Update archive SHA256: $($manifest.sha256)"
Write-Output "Single EXE SHA256: $($manifest.singleSha256)"
Write-Output "Installer SHA256: $($manifest.installerSha256)"
