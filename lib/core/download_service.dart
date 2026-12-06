import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef DownloadProgressCallback = void Function(
  double? fraction,
  String status,
);

class DownloadResult {
  const DownloadResult({required this.path});

  final String path;
}

class MediaDownloadService {
  Process? _activeProcess;
  HttpClient? _activeClient;
  bool _cancelled = false;

  Future<DownloadResult> download({
    required String source,
    required String title,
    required String outputDirectory,
    required DownloadProgressCallback onProgress,
  }) async {
    _cancelled = false;
    final uri = Uri.tryParse(source);
    if (uri == null || !uri.hasScheme) {
      throw const FormatException('无效的网络视频地址');
    }
    final isHls = uri.path.toLowerCase().endsWith('.m3u8');
    if (isHls) {
      return _downloadHls(
        source: source,
        title: title,
        outputDirectory: outputDirectory,
        onProgress: onProgress,
      );
    }
    return _downloadDirect(
      source: source,
      title: title,
      outputDirectory: outputDirectory,
      onProgress: onProgress,
    );
  }

  void cancel() {
    _cancelled = true;
    _activeProcess?.kill();
    _activeClient?.close(force: true);
  }

  Future<DownloadResult> _downloadDirect({
    required String source,
    required String title,
    required String outputDirectory,
    required DownloadProgressCallback onProgress,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    _activeClient = client;
    IOSink? sink;
    String? outputPath;
    var completed = false;
    try {
      onProgress(null, '正在连接...');
      final request = await client.getUrl(Uri.parse(source));
      request.headers.set(HttpHeaders.userAgentHeader, 'Luna Player/1.0');
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('下载请求失败：HTTP ${response.statusCode}');
      }
      if ((response.headers.contentType?.mimeType ?? '').toLowerCase().contains(
        'mpegurl',
      )) {
        await response.drain<void>();
        return await _downloadHls(
          source: source,
          title: title,
          outputDirectory: outputDirectory,
          onProgress: onProgress,
        );
      }

      final extension = _guessExtension(response.headers.contentType, source);
      final directory = Directory(outputDirectory);
      await directory.create(recursive: true);
      outputPath = _availablePath(
        directory,
        '${_safeFileName(title)}.$extension',
      );
      sink = File(outputPath).openWrite();
      final total = response.contentLength > 0 ? response.contentLength : null;
      var received = 0;
      var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
      await for (final chunk in response) {
        if (_cancelled) {
          throw const DownloadCancelledException();
        }
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastReport).inMilliseconds >= 100) {
          lastReport = now;
          onProgress(
            total == null ? null : (received / total).clamp(0, 1).toDouble(),
            total == null
                ? '已下载 ${_formatBytes(received)}'
                : '${(received / total * 100).clamp(0, 100).toStringAsFixed(1)}%',
          );
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      completed = true;
      onProgress(1, '下载完成');
      return DownloadResult(path: outputPath);
    } catch (error) {
      try {
        await sink?.close();
      } catch (_) {
        // Ignore close failures so the partial file can still be removed.
      }
      sink = null;
      if (!completed && outputPath != null) {
        await _deleteIfExists(outputPath);
      }
      if (error is DownloadCancelledException || _cancelled) {
        throw const DownloadCancelledException();
      }
      rethrow;
    } finally {
      _activeClient = null;
      client.close(force: true);
    }
  }

  Future<DownloadResult> _downloadHls({
    required String source,
    required String title,
    required String outputDirectory,
    required DownloadProgressCallback onProgress,
  }) async {
    final downloader = findBundledTool('N_m3u8DL-RE.exe');
    final ffmpeg = findBundledTool('ffmpeg.exe');
    if (downloader == null || ffmpeg == null) {
      throw StateError('缺少 HLS 下载组件，请重新生成便携版');
    }
    final directory = Directory(outputDirectory);
    await directory.create(recursive: true);
    final safeName = _availableBaseName(directory, _safeFileName(title));
    final tempDirectory = await Directory.systemTemp.createTemp('luna-hls-');
    final startedAt = DateTime.now();
    Process? process;
    String? outputPath;
    var completed = false;
    try {
      if (_cancelled) {
        throw const DownloadCancelledException();
      }
      process = await Process.start(
        downloader,
        [
          source,
          '--tmp-dir',
          tempDirectory.path,
          '--save-dir',
          directory.path,
          '--save-name',
          safeName,
          '--ffmpeg-binary-path',
          ffmpeg,
          '--no-log',
          '--no-ansi-color',
          '--auto-select',
          '--mux-after-done',
          'format=mp4:muxer=ffmpeg',
          '--use-ffmpeg-concat-demuxer',
          '--disable-update-check',
          '--del-after-done',
          '--check-segments-count',
          'false',
        ],
        workingDirectory: File(downloader).parent.path,
        runInShell: false,
      );
      _activeProcess = process;
      if (_cancelled) {
        process.kill();
      }

      final percentPattern = RegExp(r'(\d+(?:\.\d+)?)\s*%');
      var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
      void report(double? fraction, String status, {bool force = false}) {
        final now = DateTime.now();
        if (!force && now.difference(lastReport).inMilliseconds < 120) {
          return;
        }
        lastReport = now;
        onProgress(fraction, status);
      }

      void handleLine(String line) {
        final status = line.trim();
        if (status.isEmpty) {
          return;
        }
        final match = percentPattern.firstMatch(status);
        final percent = double.tryParse(match?.group(1) ?? '');
        report(
          percent == null ? null : (percent / 100).clamp(0, 1).toDouble(),
          status,
        );
      }

      onProgress(null, '正在分析 HLS 流...');
      final stdoutDone = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .forEach(handleLine);
      final stderrDone = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .forEach(handleLine);
      final exitCode = await process.exitCode;
      await Future.wait([stdoutDone, stderrDone]);
      if (identical(_activeProcess, process)) {
        _activeProcess = null;
      }
      if (_cancelled) {
        throw const DownloadCancelledException();
      }
      if (exitCode != 0) {
        throw ProcessException(downloader, const [], 'HLS 下载失败 ($exitCode)');
      }

      final candidates = await directory
          .list()
          .where((entity) {
            if (entity is! File) {
              return false;
            }
            final name = entity.uri.pathSegments.last.toLowerCase();
            return name.startsWith(safeName.toLowerCase()) &&
                (name.endsWith('.mp4') ||
                    name.endsWith('.mkv') ||
                    name.endsWith('.ts'));
          })
          .cast<File>()
          .toList();
      candidates.sort(
        (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
      );
      if (candidates.isEmpty) {
        throw StateError('HLS 下载完成，但没有找到合并后的视频文件');
      }
      var output = candidates.first;
      outputPath = output.path;
      if (!output.path.toLowerCase().endsWith('.mp4')) {
        final sourcePath = output.path;
        final mp4Path = _availablePath(directory, '$safeName.mp4');
        outputPath = mp4Path;
        final remuxExitCode = await _runRemux(
          ffmpeg: ffmpeg,
          inputPath: sourcePath,
          outputPath: mp4Path,
        );
        if (_cancelled) {
          throw const DownloadCancelledException();
        }
        if (remuxExitCode != 0) {
          throw ProcessException(
            ffmpeg,
            const [],
            'FFmpeg 合并 MP4 失败 ($remuxExitCode)',
          );
        }
        await _deleteIfExists(sourcePath);
        output = File(mp4Path);
      }
      if (output.statSync().modified.isBefore(startedAt)) {
        throw StateError('下载器没有生成新的视频文件');
      }
      completed = true;
      onProgress(1, '下载完成');
      return DownloadResult(path: output.path);
    } finally {
      if (identical(_activeProcess, process)) {
        _activeProcess = null;
      }
      try {
        await tempDirectory.delete(recursive: true);
      } catch (_) {
        // Temporary segments are best-effort cleanup.
      }
      if (!completed) {
        await _deleteHlsArtifacts(directory, safeName, outputPath);
      }
    }
  }

  Future<int> _runRemux({
    required String ffmpeg,
    required String inputPath,
    required String outputPath,
  }) async {
    final process = await Process.start(ffmpeg, [
      '-y',
      '-hide_banner',
      '-nostdin',
      '-i',
      inputPath,
      '-c',
      'copy',
      '-movflags',
      '+faststart',
      outputPath,
    ]);
    _activeProcess = process;
    final stdoutDone = process.stdout.drain<void>();
    final stderrDone = process.stderr.drain<void>();
    final exitCode = await process.exitCode;
    await Future.wait([stdoutDone, stderrDone]);
    if (identical(_activeProcess, process)) {
      _activeProcess = null;
    }
    return exitCode;
  }
}

Future<void> _deleteHlsArtifacts(
  Directory directory,
  String safeName,
  String? outputPath,
) async {
  if (outputPath != null) {
    await _deleteIfExists(outputPath);
  }
  final prefix = safeName.toLowerCase();
  final extensions = const [
    '.mp4',
    '.mkv',
    '.ts',
    '.m4a',
    '.aac',
    '.part',
    '.tmp',
  ];
  try {
    await for (final entity in directory.list()) {
      if (entity is! File) {
        continue;
      }
      final name = entity.uri.pathSegments.last.toLowerCase();
      if (name.startsWith(prefix) &&
          extensions.any((extension) => name.endsWith(extension))) {
        await _deleteIfExists(entity.path);
      }
    }
  } catch (_) {
    // Failed-download cleanup is best effort.
  }
}

Future<void> _deleteIfExists(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  } catch (_) {
    // File cleanup is best effort.
  }
}

String? findBundledTool(String fileName) {
  final executableDirectory = File(Platform.resolvedExecutable).parent.path;
  final candidate = File(
    '$executableDirectory${Platform.pathSeparator}$fileName',
  );
  return candidate.existsSync() ? candidate.path : null;
}

String _safeFileName(String value) {
  var name = value.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final lower = name.toLowerCase();
  for (final extension in const [
    '.mp4',
    '.mkv',
    '.webm',
    '.mov',
    '.avi',
    '.m4v',
    '.ts',
    '.m3u8',
    '.m4s',
  ]) {
    if (lower.endsWith(extension)) {
      name = name.substring(0, name.length - extension.length);
      break;
    }
  }
  return name.isEmpty ? 'Luna Player 视频' : name;
}

String _availablePath(Directory directory, String fileName) {
  final stem = fileName.contains('.')
      ? fileName.substring(0, fileName.lastIndexOf('.'))
      : fileName;
  final extension = fileName.contains('.')
      ? fileName.substring(fileName.lastIndexOf('.'))
      : '';
  var candidate = File('${directory.path}${Platform.pathSeparator}$fileName');
  var index = 2;
  while (candidate.existsSync()) {
    candidate = File(
      '${directory.path}${Platform.pathSeparator}$stem ($index)$extension',
    );
    index++;
  }
  return candidate.path;
}

String _availableBaseName(Directory directory, String baseName) {
  var candidate = baseName;
  var index = 2;
  while (const ['.mp4', '.mkv', '.ts'].any(
    (extension) =>
        File('${directory.path}${Platform.pathSeparator}$candidate$extension')
            .existsSync(),
  )) {
    candidate = '$baseName ($index)';
    index++;
  }
  return candidate;
}

String _guessExtension(ContentType? contentType, String source) {
  final mime = contentType?.mimeType.toLowerCase() ?? '';
  if (mime.contains('webm')) return 'webm';
  if (mime.contains('matroska')) return 'mkv';
  if (mime.contains('quicktime')) return 'mov';
  if (mime.contains('mpegurl')) return 'm3u8';
  final uri = Uri.tryParse(source);
  final path = uri?.path.toLowerCase() ?? '';
  for (final extension in const [
    'mp4',
    'mkv',
    'webm',
    'mov',
    'avi',
    'm4v',
    'ts',
    'm4s',
  ]) {
    if (path.endsWith('.$extension')) return extension;
  }
  return 'mp4';
}

String _formatBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}

class DownloadCancelledException implements Exception {
  const DownloadCancelledException();
}
