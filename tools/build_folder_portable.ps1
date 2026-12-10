param(
    [string]$FlutterSdk = $env:FLUTTER_ROOT,
    [switch]$SkipTests
)

$ErrorActionPreference = "Stop"
$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
Set-Location $root

if (-not $FlutterSdk) {
    $flutterCommand = Get-Command flutter.bat -ErrorAction SilentlyContinue
    if ($flutterCommand) {
        $FlutterSdk = Split-Path -Parent (Split-Path -Parent $flutterCommand.Source)
    }
}

if (-not $FlutterSdk) {
    throw "Flutter was not found. Pass -FlutterSdk or set FLUTTER_ROOT."
}

$flutter = Join-Path $FlutterSdk "bin\flutter.bat"
if (-not (Test-Path -LiteralPath $flutter)) {
    throw "Invalid Flutter SDK: $FlutterSdk"
}

$env:FLUTTER_ROOT = $FlutterSdk
if (Test-Path -LiteralPath "C:\Program Files\Git\cmd") {
    $env:PATH = "C:\Program Files\Git\cmd;$env:PATH"
}
$env:FLUTTER_SUPPRESS_ANALYTICS = "true"

& powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $PSScriptRoot "generate_icon.ps1")
& powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $PSScriptRoot "fetch_download_tools.ps1")
if ($LASTEXITCODE -ne 0) {
    throw "Download tool preparation failed."
}

& $flutter --no-version-check pub get --offline
if ($LASTEXITCODE -ne 0) {
    & $flutter --no-version-check pub get
    if ($LASTEXITCODE -ne 0) {
        throw "flutter pub get failed."
    }
}

& $flutter --no-version-check analyze
if ($LASTEXITCODE -ne 0) {
    throw "flutter analyze failed."
}

if (-not $SkipTests) {
    & $flutter --no-version-check test
    if ($LASTEXITCODE -ne 0) {
        throw "flutter test failed."
    }
}

& $flutter --no-version-check build windows --release
if ($LASTEXITCODE -ne 0) {
    throw "flutter build windows failed."
}

$releaseDirectory = Join-Path $root "build\windows\x64\runner\Release"
$releaseExecutable = Join-Path $releaseDirectory "luna_player.exe"
if (-not (Test-Path -LiteralPath $releaseExecutable)) {
    throw "Windows release output was not found."
}

$prepareRelease = Join-Path $PSScriptRoot "prepare_release_directory.ps1"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $prepareRelease `
    -ReleaseDirectory $releaseDirectory
if ($LASTEXITCODE -ne 0) {
    throw "Release directory preparation failed."
}

$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path -LiteralPath $csc)) {
    throw "The .NET Framework C# compiler was not found."
}
$iconPath = Join-Path $root "windows\runner\resources\app_icon.ico"
$updaterSource = Join-Path $PSScriptRoot "update_launcher\Program.cs"
$updaterOutput = Join-Path $releaseDirectory "LunaPlayerUpdater.exe"
& $csc `
    /nologo `
    /target:winexe `
    /platform:x64 `
    /optimize+ `
    /debug- `
    "/win32icon:$iconPath" `
    "/out:$updaterOutput" `
    /reference:System.dll `
    /reference:System.Core.dll `
    /reference:System.IO.Compression.dll `
    /reference:System.IO.Compression.FileSystem.dll `
    /reference:System.Windows.Forms.dll `
    $updaterSource
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $updaterOutput)) {
    throw "Updater compilation failed."
}

$stageRoot = Join-Path $root ".build\folder-portable"
$resolvedStageRoot = [System.IO.Path]::GetFullPath($stageRoot)
if (-not $resolvedStageRoot.StartsWith(
        $root,
        [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Portable staging directory resolved outside the workspace."
}
if (Test-Path -LiteralPath $resolvedStageRoot) {
    Remove-Item -LiteralPath $resolvedStageRoot -Recurse -Force
}
$applicationDirectory = Join-Path $resolvedStageRoot "LunaPlayer"
New-Item -ItemType Directory -Path $applicationDirectory -Force | Out-Null

Get-ChildItem -LiteralPath $releaseDirectory -Force | Copy-Item `
    -Destination $applicationDirectory -Recurse -Force

$distDirectory = Join-Path $root "dist"
New-Item -ItemType Directory -Path $distDirectory -Force | Out-Null
$outputPath = Join-Path $distDirectory "LunaPlayer-Portable.zip"
if (Test-Path -LiteralPath $outputPath) {
    Remove-Item -LiteralPath $outputPath -Force
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory(
    $resolvedStageRoot,
    $outputPath,
    [System.IO.Compression.CompressionLevel]::Optimal,
    $false
)

$result = Get-Item -LiteralPath $outputPath
Write-Output (
    "Built folder portable archive: {0} ({1:N1} MB)" -f
        $result.FullName,
        ($result.Length / 1MB)
)
