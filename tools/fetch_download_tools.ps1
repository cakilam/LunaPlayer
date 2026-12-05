param(
    [switch]$Force
)

$ErrorActionPreference = "Stop"
$root = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$destination = Join-Path $root "windows\runner\resources\download_tools"
$cache = Join-Path $root ".build\download-tools-cache"

$tools = @(
    @{
        Name = "ffmpeg"
        Url = "https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/autobuild-2026-12-03-12-48/ffmpeg-N-129473-g979c397ce7-win64-gpl.zip"
        Sha256 = "ae64c66d8d4a5ea4e61e4140d760cba40a60438dd199078acf5a50b91b8d5687"
        Archive = "ffmpeg-win64-gpl.zip"
        Marker = "ffmpeg.exe"
        Kind = "zip"
    },
    @{
        Name = "N_m3u8DL-RE"
        Url = "https://github.com/nilaoda/N_m3u8DL-RE/releases/download/v0.6.0-beta/N_m3u8DL-RE_v0.6.0-beta_win-x64_20260629.zip"
        Sha256 = "3825fd42ee502f98a9378f6fdddb2f7822709f521806214f466db6935c950f1a"
        Archive = "N_m3u8DL-RE_v0.6.0-beta_win-x64_20260629.zip"
        Marker = "N_m3u8DL-RE.exe"
        Kind = "zip"
    },
    @{
        Name = "Real-ESRGAN"
        Url = "https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesrgan-ncnn-vulkan-20220424-windows.zip"
        Sha256 = "abc02804e17982a3be33675e4d471e91ea374e65b70167abc09e31acb412802d"
        Archive = "realesrgan-ncnn-windows.zip"
        Marker = "realesrgan-ncnn-vulkan.exe"
        Kind = "zip"
        IncludeFiles = @(
            "models\realesr-animevideov3-x2.bin"
            "models\realesr-animevideov3-x2.param"
        )
    },
    @{
        Name = "Whisper.cpp"
        Url = "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-bin-x64.zip"
        Sha256 = "ecca07b277d943e9b9f4712856a144b857271a6b333104e511e1988e80db582b"
        Archive = "whisper-bin-x64.zip"
        Marker = "whisper-cli.exe"
        Kind = "zip"
    }
)

New-Item -ItemType Directory -Path $destination -Force | Out-Null
New-Item -ItemType Directory -Path $cache -Force | Out-Null

foreach ($tool in $tools) {
    $markerPath = Join-Path $destination $tool.Marker
    if ((Test-Path -LiteralPath $markerPath) -and -not $Force) {
        continue
    }

    $archivePath = Join-Path $cache $tool.Archive
    if (-not (Test-Path -LiteralPath $archivePath) -or $Force) {
        Write-Host "Downloading $($tool.Name)..."
        Invoke-WebRequest -Uri $tool.Url -OutFile $archivePath
    }

    if ($tool.Sha256) {
        $actualHash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actualHash -ne $tool.Sha256) {
            Remove-Item -LiteralPath $archivePath -Force
            throw "$($tool.Name) download failed integrity verification."
        }
    }

    if ($tool.Kind -eq "gzip") {
        $source = [System.IO.File]::OpenRead($archivePath)
        try {
            $gzip = New-Object System.IO.Compression.GZipStream(
                $source,
                [System.IO.Compression.CompressionMode]::Decompress
            )
            try {
                $target = [System.IO.File]::Create($markerPath)
                try {
                    $gzip.CopyTo($target)
                }
                finally {
                    $target.Dispose()
                }
            }
            finally {
                $gzip.Dispose()
            }
        }
        finally {
            $source.Dispose()
        }
    }
    else {
        $extractPath = Join-Path $cache "$($tool.Name)-extract"
        if (Test-Path -LiteralPath $extractPath) {
            Remove-Item -LiteralPath $extractPath -Recurse -Force
        }
        Expand-Archive -LiteralPath $archivePath -DestinationPath $extractPath -Force
        $executable = Get-ChildItem -LiteralPath $extractPath -Filter $tool.Marker -Recurse |
            Select-Object -First 1
        if (-not $executable) {
            throw "$($tool.Name) archive does not contain $($tool.Marker)."
        }
        Copy-Item -LiteralPath $executable.FullName -Destination $destination -Force
        Get-ChildItem -LiteralPath $executable.Directory.FullName -File |
            Where-Object { $_.Extension -in ".dll", ".json", ".config" } |
            Copy-Item -Destination $destination -Force
        if ($tool.IncludeDirs) {
            foreach ($directoryName in $tool.IncludeDirs) {
                $sourceDirectory = Join-Path $executable.Directory.FullName $directoryName
                if (Test-Path -LiteralPath $sourceDirectory) {
                    Copy-Item -LiteralPath $sourceDirectory -Destination $destination `
                        -Recurse -Force
                }
            }
        }
        if ($tool.IncludeFiles) {
            foreach ($relativePath in $tool.IncludeFiles) {
                $sourceFile = Join-Path $executable.Directory.FullName $relativePath
                if (-not (Test-Path -LiteralPath $sourceFile)) {
                    throw "$($tool.Name) archive does not contain $relativePath."
                }
                $targetFile = Join-Path $destination $relativePath
                New-Item -ItemType Directory -Path (Split-Path -Parent $targetFile) `
                    -Force | Out-Null
                Copy-Item -LiteralPath $sourceFile -Destination $targetFile -Force
            }
        }
    }
}

$whisperModelPath = Join-Path $destination "ggml-base-q5_1.bin"
if (-not (Test-Path -LiteralPath $whisperModelPath) -or $Force) {
    $whisperModelArchive = Join-Path $cache "ggml-base-q5_1.bin"
    if (-not (Test-Path -LiteralPath $whisperModelArchive) -or $Force) {
        Write-Host "Downloading Whisper base model..."
        Invoke-WebRequest `
            -Uri "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q5_1.bin" `
            -OutFile $whisperModelArchive
    }
    $modelHash = (Get-FileHash -LiteralPath $whisperModelArchive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($modelHash -ne "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898") {
        Remove-Item -LiteralPath $whisperModelArchive -Force
        throw "Whisper model download failed integrity verification."
    }
    Copy-Item -LiteralPath $whisperModelArchive -Destination $whisperModelPath -Force
}

$modelDirectory = Join-Path $destination "models"
$requiredModels = @(
    "realesr-animevideov3-x2.bin"
    "realesr-animevideov3-x2.param"
)
if (Test-Path -LiteralPath $modelDirectory) {
    Get-ChildItem -LiteralPath $modelDirectory -File |
        Where-Object { $_.Name -notin $requiredModels } |
        Remove-Item -Force
}

$shaderSource = Join-Path $root "assets\shaders"
$shaderDestination = Join-Path $destination "shaders"
if (Test-Path -LiteralPath $shaderSource) {
    New-Item -ItemType Directory -Path $shaderDestination -Force | Out-Null
    Copy-Item -Path (Join-Path $shaderSource "*.glsl") `
        -Destination $shaderDestination -Force
}

Write-Output "Download tools are ready in $destination"
