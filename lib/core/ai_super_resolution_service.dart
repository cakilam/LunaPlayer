import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'download_service.dart';

typedef AiSuperResolutionProgressCallback = void Function(
  double? fraction,
  String status,
);

class AiSuperResolutionResult {
  const AiSuperResolutionResult({required this.path});

  final String path;
}

class AiSuperResolutionService {
  Process? _activeProcess;
  bool _cancelled = false;

  Future<AiSuperResolutionResult> enhance({
    required String source,
    required String title,
    required Duration duration,
    required double sourceFps,
    int? sourceWidth,
    int? sourceHeight,
    required AiSuperResolutionProgressCallback onProgress,
  }) async {
    final ffmpeg = findBundledTool('ffmpeg.exe');
    final upscaler = findBundledTool('realesrgan-ncnn-vulkan.exe');
    if (ffmpeg == null || upscaler == null) {
      throw StateError('缺少 AI 超分组件，请重新生成便携版');
    }
    if (duration <= Duration.zero) {
      throw StateError('直播流或未知时长媒体暂不支持 AI 超分预处理');
    }
    _cancelled = false;
    final toolDirectory = File(upscaler).parent.path;
    final root = await Directory.systemTemp.createTemp('luna-superres-');
    final frames = Directory('${root.path}${Platform.pathSeparator}frames');
    final upscaled = Directory('${root.path}${Platform.pathSeparator}upscaled');
    await frames.create();
    await upscaled.create();
    final outputDirectory = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}LunaPlayer'
      '${Platform.pathSeparator}superres',
    );
    await outputDirectory.create(recursive: true);
    final output = File(
      _availablePath(outputDirectory, '${_safeFileName(title)}-ai-2x.mp4'),
    );
    try {
      final sourceLongEdge = sourceWidth == null || sourceHeight == null
          ? null
          : (sourceWidth > sourceHeight ? sourceWidth : sourceHeight);
      final cappedFor4k = sourceLongEdge != null && sourceLongEdge > 1920;
      final frameLimit = cappedFor4k ? '（预处理上限 1920px，最终最高 4K）' : '';
      onProgress(0, '正在提取视频帧$frameLimit...');
      await _runFfmpeg(
        executable: ffmpeg,
        args: [
          '-y',
          '-hide_banner',
          '-nostdin',
          '-i',
          source,
          '-map',
          '0:v:0',
          '-fps_mode',
          'passthrough',
          '-vf',
          "scale='min(1920,iw)':'min(1920,ih)':"
              'force_original_aspect_ratio=decrease:force_divisible_by=2',
          '-q:v',
          '2',
          '-start_number',
          '0',
          '${frames.path}${Platform.pathSeparator}%08d.jpg',
          '-progress',
          'pipe:1',
          '-nostats',
        ],
        duration: duration,
        onProgress: (fraction, _) {
          onProgress(
            fraction == null ? null : fraction * 0.3,
            '正在提取视频帧$frameLimit...',
          );
        },
      );
      onProgress(0.3, 'Real-ESRGAN 正在执行 AI 修复...');
      await _runUpscaler(
        executable: upscaler,
        workingDirectory: toolDirectory,
        modelPath: '$toolDirectory${Platform.pathSeparator}models',
        input: frames.path,
        output: upscaled.path,
        onProgress: (fraction, status) {
          onProgress(
            fraction == null ? null : 0.3 + fraction.clamp(0, 1) * 0.45,
            status,
          );
        },
      );
      try {
        await frames.delete(recursive: true);
      } catch (_) {
        // The intermediate frame directory can be cleaned again below.
      }
      onProgress(0.75, '正在编码 AI 修复视频...');
      final fps = sourceFps > 0 ? sourceFps : 30.0;
      final encoded = await _encode(
        ffmpeg: ffmpeg,
        frames: upscaled,
        source: source,
        output: output.path,
        fps: fps,
        duration: duration,
        onProgress: (fraction, status) {
          onProgress(
            fraction == null ? null : 0.75 + fraction.clamp(0, 1) * 0.25,
            status,
          );
        },
      );
      if (!encoded) {
        throw StateError('FFmpeg 未能生成 AI 超分视频');
      }
      onProgress(1, 'AI 超分处理完成');
      return AiSuperResolutionResult(path: output.path);
    } catch (_) {
      if (await output.exists()) {
        await output.delete();
      }
      rethrow;
    } finally {
      _activeProcess = null;
      try {
        await root.delete(recursive: true);
      } catch (_) {
        // Temporary frame directories are best-effort cleanup.
      }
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

  Future<void> _runFfmpeg({
    required String executable,
    required List<String> args,
    required Duration duration,
    required AiSuperResolutionProgressCallback onProgress,
  }) async {
    final process = await Process.start(executable, args);
    _activeProcess = process;
    final durationMicros = duration.inMicroseconds.toDouble();
    final errors = <String>[];
    final report = _ThrottledProgress(onProgress);
    final stdoutDone = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          if (line.startsWith('out_time_us=') && durationMicros > 0) {
            final micros = double.tryParse(line.substring(12));
            if (micros != null) {
              report(
                (micros / durationMicros).clamp(0, 1).toDouble(),
                '正在提取视频帧...',
              );
            }
          }
        });
    final stderrDone = _collectErrors(process, errors);
    final exitCode = await process.exitCode;
    await Future.wait([stdoutDone, stderrDone]);
    _activeProcess = null;
    if (_cancelled) {
      throw const AiSuperResolutionCancelledException();
    }
    if (exitCode != 0) {
      throw ProcessException(
        executable,
        args,
        errors.isEmpty ? 'FFmpeg 执行失败' : errors.last,
      );
    }
  }

  Future<void> _runUpscaler({
    required String executable,
    required String workingDirectory,
    required String modelPath,
    required String input,
    required String output,
    required AiSuperResolutionProgressCallback onProgress,
  }) async {
    final process = await Process.start(executable, [
      '-i',
      input,
      '-o',
      output,
      '-s',
      '2',
      '-m',
      modelPath,
      '-n',
      'realesr-animevideov3',
      '-f',
      'jpg',
      '-j',
      '1:2:2',
    ], workingDirectory: workingDirectory);
    _activeProcess = process;
    final errors = <String>[];
    final report = _ThrottledProgress(onProgress);
    final progressPattern = RegExp(r'\[(\d+)/(\d+)\]');
    final percentPattern = RegExp(r'([\d.]+)\s*%');
    final stdoutDone = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          final match = progressPattern.firstMatch(line);
          if (match != null) {
            final current = double.tryParse(match.group(1) ?? '');
            final total = double.tryParse(match.group(2) ?? '');
            if (current != null && total != null && total > 0) {
              report(
                current / total,
                'Real-ESRGAN ${current.toInt()}/${total.toInt()}',
              );
            }
          } else {
            final percent = percentPattern.firstMatch(line);
            final value = double.tryParse(percent?.group(1) ?? '');
            if (value != null) {
              report(
                (value / 100).clamp(0, 1).toDouble(),
                'Real-ESRGAN ${value.toStringAsFixed(0)}%',
              );
            } else if (line.trim().isNotEmpty) {
              final status = line
                  .replaceAll(RegExp(r'\x1B\[[0-9;]*m'), '')
                  .trim();
              if (status.isNotEmpty) {
                report(
                  null,
                  status.length > 80 ? status.substring(0, 80) : status,
                );
              }
            }
          }
        });
    final stderrDone = _collectErrors(process, errors);
    final exitCode = await process.exitCode;
    await Future.wait([stdoutDone, stderrDone]);
    _activeProcess = null;
    if (_cancelled) {
      throw const AiSuperResolutionCancelledException();
    }
    if (exitCode != 0) {
      throw ProcessException(
        executable,
        const [],
        errors.isEmpty ? 'Real-ESRGAN 执行失败' : errors.last,
      );
    }
  }

  Future<bool> _encode({
    required String ffmpeg,
    required Directory frames,
    required String source,
    required String output,
    required double fps,
    required Duration duration,
    required AiSuperResolutionProgressCallback onProgress,
  }) async {
    Future<bool> run(String encoder, List<String> encoderArgs) {
      return _runEncodeAttempt(
        ffmpeg: ffmpeg,
        frames: frames,
        source: source,
        output: output,
        fps: fps,
        duration: duration,
        encoder: encoder,
        encoderArgs: encoderArgs,
        onProgress: onProgress,
      );
    }

    final amf = await run('h264_amf', const [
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
    ]);
    if (amf) {
      return true;
    }
    if (_cancelled) {
      throw const AiSuperResolutionCancelledException();
    }
    final partial = File(output);
    if (await partial.exists()) {
      await partial.delete();
    }
    onProgress(0, 'AMD AMF 不可用，尝试 NVIDIA NVENC...');
    final nvenc = await run('h264_nvenc', const [
      '-preset',
      'p4',
      '-rc',
      'vbr',
      '-cq',
      '23',
    ]);
    if (nvenc) {
      return true;
    }
    if (_cancelled) {
      throw const AiSuperResolutionCancelledException();
    }
    if (await partial.exists()) {
      await partial.delete();
    }
    onProgress(0, 'NVENC 不可用，回退软件编码...');
    return run('libx264', const ['-preset', 'veryfast', '-crf', '20']);
  }

  Future<bool> _runEncodeAttempt({
    required String ffmpeg,
    required Directory frames,
    required String source,
    required String output,
    required double fps,
    required Duration duration,
    required String encoder,
    required List<String> encoderArgs,
    required AiSuperResolutionProgressCallback onProgress,
  }) async {
    final process = await Process.start(ffmpeg, [
      '-y',
      '-hide_banner',
      '-nostdin',
      '-framerate',
      fps.toStringAsFixed(6),
      '-start_number',
      '0',
      '-i',
      '${frames.path}${Platform.pathSeparator}%08d.jpg',
      '-i',
      source,
      '-map',
      '0:v:0',
      '-map',
      '1:a?',
      '-c:v',
      encoder,
      ...encoderArgs,
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-b:a',
      '192k',
      '-movflags',
      '+faststart',
      '-progress',
      'pipe:1',
      '-nostats',
      output,
    ]);
    _activeProcess = process;
    final errors = <String>[];
    final durationMicros = duration.inMicroseconds.toDouble();
    final report = _ThrottledProgress(onProgress);
    final stdoutDone = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          if (line.startsWith('out_time_us=') && durationMicros > 0) {
            final micros = double.tryParse(line.substring(12));
            if (micros != null) {
              report(
                (micros / durationMicros).clamp(0, 1).toDouble(),
                '正在编码 AI 修复视频...',
              );
            }
          }
        });
    final stderrDone = _collectErrors(process, errors);
    final exitCode = await process.exitCode;
    await Future.wait([stdoutDone, stderrDone]);
    _activeProcess = null;
    if (_cancelled) {
      throw const AiSuperResolutionCancelledException();
    }
    if (exitCode == 0) {
      return true;
    }
    final details = errors.join('\n').toLowerCase();
    if (details.contains('amf') ||
        details.contains('nvenc') ||
        details.contains('nvcuda') ||
        details.contains('cuda') ||
        details.contains('encoder')) {
      return false;
    }
    throw ProcessException(
      ffmpeg,
      const [],
      errors.isEmpty ? 'AI 超分编码失败' : errors.last,
    );
  }

  Future<void> _collectErrors(Process process, List<String> errors) {
    return process.stderr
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
  }
}

class AiSuperResolutionCancelledException implements Exception {
  const AiSuperResolutionCancelledException();
}

String _safeFileName(String value) {
  final name = value.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  return name.isEmpty ? 'Luna Player 视频' : name;
}

String _availablePath(Directory directory, String fileName) {
  final stem = fileName.substring(0, fileName.lastIndexOf('.'));
  final extension = fileName.substring(fileName.lastIndexOf('.'));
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

  final AiSuperResolutionProgressCallback _callback;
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
