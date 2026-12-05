import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'download_service.dart';

typedef InterpolationProgressCallback = void Function(
  double? fraction,
  String status,
);

class InterpolationResult {
  const InterpolationResult({required this.path});

  final String path;
}

class ExperimentalInterpolationService {
  Process? _activeProcess;
  bool _cancelled = false;

  Future<InterpolationResult> interpolate({
    required String source,
    required String title,
    required Duration duration,
    required double targetFps,
    required InterpolationProgressCallback onProgress,
  }) async {
    final ffmpeg = findBundledTool('ffmpeg.exe');
    if (ffmpeg == null) {
      throw StateError('缺少 FFmpeg，无法生成实验性插帧文件');
    }
    if (duration <= Duration.zero) {
      throw StateError('无法获取媒体时长，不能进行实验性插帧预处理');
    }
    final outputFps = targetFps.isFinite && targetFps > 0 ? targetFps : 60.0;
    _cancelled = false;
    final outputDirectory = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}LunaPlayer'
      '${Platform.pathSeparator}interpolated',
    );
    await outputDirectory.create(recursive: true);
    final outputPath = _availablePath(
      outputDirectory,
      '${_safeFileName(title)}-${outputFps.toInt()}fps.mp4',
    );

    try {
      final amfResult = await _runFfmpeg(
        executable: ffmpeg,
        source: source,
        outputPath: outputPath,
        duration: duration,
        targetFps: outputFps,
        encoder: 'h264_amf',
        encoderArgs: const [
          '-usage',
          'transcoding',
          '-quality',
          'speed',
          '-rc',
          'cqp',
          '-qp_i',
          '22',
          '-qp_p',
          '24',
          '-max_b_frames',
          '0',
        ],
        onProgress: onProgress,
      );
      if (amfResult) {
        return InterpolationResult(path: outputPath);
      }
      if (_cancelled) {
        throw const InterpolationCancelledException();
      }
      onProgress(null, 'AMD AMF 不可用，尝试 NVIDIA NVENC...');
      final output = File(outputPath);
      if (await output.exists()) {
        await output.delete();
      }
      final nvencResult = await _runFfmpeg(
        executable: ffmpeg,
        source: source,
        outputPath: outputPath,
        duration: duration,
        targetFps: outputFps,
        encoder: 'h264_nvenc',
        encoderArgs: const ['-preset', 'p4', '-rc', 'vbr', '-cq', '23'],
        onProgress: onProgress,
      );
      if (nvencResult) {
        return InterpolationResult(path: outputPath);
      }
      if (_cancelled) {
        throw const InterpolationCancelledException();
      }
      onProgress(null, 'NVENC 不可用，回退软件编码...');
      if (await output.exists()) {
        await output.delete();
      }
      final softwareResult = await _runFfmpeg(
        executable: ffmpeg,
        source: source,
        outputPath: outputPath,
        duration: duration,
        targetFps: outputFps,
        encoder: 'libx264',
        encoderArgs: const ['-preset', 'veryfast', '-crf', '20'],
        onProgress: onProgress,
      );
      if (!softwareResult) {
        throw StateError('FFmpeg 未能生成插帧文件');
      }
      return InterpolationResult(path: outputPath);
    } catch (_) {
      final output = File(outputPath);
      if (await output.exists()) {
        await output.delete();
      }
      rethrow;
    } finally {
      _activeProcess = null;
    }
  }

  void cancel() {
    _cancelled = true;
    _activeProcess?.kill();
  }

  Future<void> deleteOutput(String? path) async {
    if (path == null || path.isEmpty) {
      return;
    }
    await _deleteWithRetry(path);
  }

  Future<bool> _runFfmpeg({
    required String executable,
    required String source,
    required String outputPath,
    required Duration duration,
    required double targetFps,
    required String encoder,
    required List<String> encoderArgs,
    required InterpolationProgressCallback onProgress,
  }) async {
    final process = await Process.start(executable, [
      '-y',
      '-hide_banner',
      '-nostdin',
      '-i',
      source,
      '-map',
      '0:v:0',
      '-map',
      '0:a?',
      '-vf',
      'minterpolate=fps=${targetFps.toStringAsFixed(3)}:mi_mode=mci:'
          'mc_mode=obmc:me_mode=bilat:me=epzs:vsbmc=0,format=yuv420p',
      '-c:v',
      encoder,
      ...encoderArgs,
      '-c:a',
      'aac',
      '-b:a',
      '192k',
      '-movflags',
      '+faststart',
      '-progress',
      'pipe:1',
      '-nostats',
      outputPath,
    ]);
    _activeProcess = process;
    final errors = <String>[];
    final durationMicros = duration.inMicroseconds.toDouble();
    final report = _ThrottledProgress(onProgress);
    final stdoutDone = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          if (line.startsWith('out_time_us=')) {
            final micros = double.tryParse(line.substring(12));
            if (micros != null && durationMicros > 0) {
              report(
                (micros / durationMicros).clamp(0, 1).toDouble(),
                '正在生成实验性插帧文件',
              );
            }
          } else if (line == 'progress=end') {
            report(1, '插帧处理完成', force: true);
          }
        });
    final stderrDone = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          if (errors.length == 30) {
            errors.removeAt(0);
          }
          if (line.trim().isNotEmpty) {
            errors.add(line.trim());
          }
        });
    final exitCode = await process.exitCode;
    await Future.wait([stdoutDone, stderrDone]);
    _activeProcess = null;
    if (_cancelled) {
      throw const InterpolationCancelledException();
    }
    if (exitCode != 0) {
      if (errors.any(
        (line) =>
            line.toLowerCase().contains('amf') ||
            line.toLowerCase().contains('nvenc') ||
            line.toLowerCase().contains('nvcuda') ||
            line.toLowerCase().contains('cuda') ||
            line.toLowerCase().contains('encoder'),
      )) {
        return false;
      }
      throw ProcessException(
        executable,
        const [],
        errors.isEmpty ? 'FFmpeg 执行失败' : errors.last,
      );
    }
    return true;
  }
}

class InterpolationCancelledException implements Exception {
  const InterpolationCancelledException();
}

String _safeFileName(String value) {
  final name = value.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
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
      '${directory.path}${Platform.pathSeparator}$stem-$index$extension',
    );
    index++;
  }
  return candidate.path;
}

class _ThrottledProgress {
  _ThrottledProgress(this._callback);

  final InterpolationProgressCallback _callback;
  DateTime _lastReport = DateTime.fromMillisecondsSinceEpoch(0);

  void call(double? fraction, String status, {bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastReport).inMilliseconds < 100) {
      return;
    }
    _lastReport = now;
    _callback(fraction, status);
  }
}

Future<void> _deleteWithRetry(String path) async {
  final file = File(path);
  for (var attempt = 0; attempt < 6; attempt++) {
    try {
      if (!await file.exists()) {
        return;
      }
      await file.delete();
      return;
    } on FileSystemException {
      if (attempt == 5) {
        return;
      }
    }
    await Future<void>.delayed(Duration(milliseconds: 100 * (attempt + 1)));
  }
}
