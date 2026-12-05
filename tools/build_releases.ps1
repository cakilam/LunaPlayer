param(
    [string]$FlutterSdk = $env:FLUTTER_ROOT,
    [string]$Version = "",
    [string]$Notes = "",
    [switch]$SkipTests
)

$ErrorActionPreference = "Stop"
$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
Set-Location $root

$appVersionSource = Get-Content `
    -LiteralPath (Join-Path $root "lib\core\app_version.dart") -Raw -Encoding UTF8
$appVersionMatch = [regex]::Match(
    $appVersionSource,
    "lunaPlayerVersion\s*=\s*'([^']+)'"
)
if (-not $appVersionMatch.Success) {
    throw "Unable to read lunaPlayerVersion from app_version.dart."
}
$pubspecSource = Get-Content `
    -LiteralPath (Join-Path $root "pubspec.yaml") -Raw -Encoding UTF8
$pubspecVersionMatch = [regex]::Match(
    $pubspecSource,
    "(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+[0-9]+)?\s*$"
)
if (-not $pubspecVersionMatch.Success) {
    throw "Unable to read the application version from pubspec.yaml."
}
$sourceVersion = $appVersionMatch.Groups[1].Value
$pubspecVersion = $pubspecVersionMatch.Groups[1].Value
if ([string]::IsNullOrWhiteSpace($Version)) {
    $Version = $sourceVersion
}
if ($sourceVersion -ne $Version -or $pubspecVersion -ne $Version) {
    throw (
        "Release version mismatch. Requested {0}, app_version.dart has {1}, " +
        "pubspec.yaml has {2}."
    ) -f $Version, $sourceVersion, $pubspecVersion
}

$folderBuild = Join-Path $PSScriptRoot "build_folder_portable.ps1"
$folderArguments = @(
    "-NoProfile"
    "-ExecutionPolicy"
    "Bypass"
    "-File"
    $folderBuild
    "-FlutterSdk"
    $FlutterSdk
)
if ($SkipTests) {
    $folderArguments += "-SkipTests"
}
& powershell.exe @folderArguments
if ($LASTEXITCODE -ne 0) {
    throw "Folder portable build failed."
}

$singleBuild = Join-Path $PSScriptRoot "build_portable.ps1"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $singleBuild `
    -SkipBuild
if ($LASTEXITCODE -ne 0) {
    throw "Single-file build failed."
}

$installerBuild = Join-Path $PSScriptRoot "build_installer.ps1"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $installerBuild `
    -Version $Version -SkipBuild
if ($LASTEXITCODE -ne 0) {
    throw "Installer build failed."
}

$releaseSiteBuild = Join-Path $PSScriptRoot "build_release_site.ps1"
$releaseSiteArguments = @(
    "-NoProfile",
    "-ExecutionPolicy",
    "Bypass",
    "-File",
    $releaseSiteBuild,
    "-Version",
    $Version
)
if (-not [string]::IsNullOrWhiteSpace($Notes)) {
    $releaseSiteArguments += @("-Notes", $Notes)
}
& powershell.exe @releaseSiteArguments
if ($LASTEXITCODE -ne 0) {
    throw "Release site build failed."
}

Write-Output "Luna Player $Version release artifacts are ready."
Write-Output "Installer: dist\LunaPlayer-Setup.exe"
Write-Output "Single EXE: dist\LunaPlayer-Single.exe"
Write-Output "Update archive: dist\LunaPlayer-Portable.zip"
