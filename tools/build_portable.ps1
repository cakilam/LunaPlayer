param(
    [string]$FlutterSdk = $env:FLUTTER_ROOT,
    [switch]$SkipTests,
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
Set-Location $root

if (-not $SkipBuild) {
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

    $iconGenerator = Join-Path $PSScriptRoot "generate_icon.ps1"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $iconGenerator

    $downloadTools = Join-Path $PSScriptRoot "fetch_download_tools.ps1"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $downloadTools
    if ($LASTEXITCODE -ne 0) {
        throw "Download tool preparation failed."
    }

    & $flutter pub get
    if ($LASTEXITCODE -ne 0) {
        throw "flutter pub get failed."
    }

    & $flutter analyze
    if ($LASTEXITCODE -ne 0) {
        throw "flutter analyze failed."
    }

    if (-not $SkipTests) {
        & $flutter test
        if ($LASTEXITCODE -ne 0) {
            throw "flutter test failed."
        }
    }

    & $flutter build windows --release
    if ($LASTEXITCODE -ne 0) {
        throw "flutter build windows failed."
    }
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

$portableRoot = Join-Path $root ".build\portable"
$resolvedPortableRoot = [System.IO.Path]::GetFullPath($portableRoot)
if (-not $resolvedPortableRoot.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Portable build directory resolved outside the workspace."
}
if (Test-Path -LiteralPath $resolvedPortableRoot) {
    Remove-Item -LiteralPath $resolvedPortableRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $resolvedPortableRoot -Force | Out-Null

$payloadPath = Join-Path $resolvedPortableRoot "LunaPlayer.Payload.zip"
Compress-Archive -Path (Join-Path $releaseDirectory "*") -DestinationPath $payloadPath -CompressionLevel Optimal

$distDirectory = Join-Path $root "dist"
New-Item -ItemType Directory -Path $distDirectory -Force | Out-Null
$outputPath = Join-Path $distDirectory "LunaPlayer-Single.exe"
if (Test-Path -LiteralPath $outputPath) {
    Remove-Item -LiteralPath $outputPath -Force
}

$launcherSource = Join-Path $PSScriptRoot "portable_launcher\Program.cs"
& $csc `
    /nologo `
    /target:winexe `
    /platform:x64 `
    /optimize+ `
    /debug- `
    "/win32icon:$iconPath" `
    "/out:$outputPath" `
    "/resource:$payloadPath,LunaPlayer.Payload.zip" `
    /reference:System.dll `
    /reference:System.Core.dll `
    /reference:System.IO.Compression.dll `
    /reference:System.IO.Compression.FileSystem.dll `
    /reference:System.Windows.Forms.dll `
    $launcherSource

if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $outputPath)) {
    throw "Portable launcher compilation failed."
}

$result = Get-Item -LiteralPath $outputPath
Write-Output (
    "Built portable executable: {0} ({1:N1} MB)" -f $result.FullName, ($result.Length / 1MB)
)
