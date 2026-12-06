param(
    [string]$FlutterSdk = $env:FLUTTER_ROOT,
    [string]$Version = "",
    [string]$InnoCompiler,
    [switch]$SkipTests,
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
Set-Location $root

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

if (-not $SkipBuild) {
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
        throw "Windows release build failed."
    }
}

$releaseDirectory = Join-Path $root "build\windows\x64\runner\Release"
if (-not (Test-Path -LiteralPath (Join-Path $releaseDirectory "luna_player.exe"))) {
    throw "Windows release output was not found."
}

$prepareRelease = Join-Path $PSScriptRoot "prepare_release_directory.ps1"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $prepareRelease `
    -ReleaseDirectory $releaseDirectory
if ($LASTEXITCODE -ne 0) {
    throw "Release directory preparation failed."
}

if (-not $InnoCompiler) {
    $fetchCompiler = Join-Path $PSScriptRoot "fetch_inno_setup.ps1"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $fetchCompiler
    if ($LASTEXITCODE -ne 0) {
        throw "Inno Setup preparation failed."
    }
    $InnoCompiler = Get-ChildItem `
        -LiteralPath (Join-Path $root ".build\inno-setup") `
        -Filter ISCC.exe -Recurse |
        Select-Object -First 1 -ExpandProperty FullName
}

if (-not $InnoCompiler -or -not (Test-Path -LiteralPath $InnoCompiler)) {
    throw "ISCC.exe was not found. Pass -InnoCompiler explicitly."
}

$distDirectory = Join-Path $root "dist"
New-Item -ItemType Directory -Path $distDirectory -Force | Out-Null
$artGenerator = Join-Path $PSScriptRoot "generate_installer_art.ps1"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $artGenerator `
    -Version $Version
if ($LASTEXITCODE -ne 0) {
    throw "Installer artwork generation failed."
}
$scriptPath = Join-Path $PSScriptRoot "installer\LunaPlayer.iss"
$arguments = @(
    "/Qp"
    "/DMyAppVersion=$Version"
    "/DSourceDir=$releaseDirectory"
    "/DOutputDir=$distDirectory"
    "/DRepoRoot=$root"
    $scriptPath
)
& $InnoCompiler @arguments
if ($LASTEXITCODE -ne 0) {
    throw "Inno Setup compilation failed."
}

$outputPath = Join-Path $distDirectory "LunaPlayer-Setup.exe"
if (-not (Test-Path -LiteralPath $outputPath)) {
    throw "Installer output was not found."
}

$result = Get-Item -LiteralPath $outputPath
Write-Output (
    "Built installer: {0} ({1:N1} MB)" -f
        $result.FullName,
        ($result.Length / 1MB)
)
