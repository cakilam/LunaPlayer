import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'download_service.dart';

class AiSubtitleSegment {
  const AiSubtitleSegment({
    required this.text,
    required this.start,
    required this.end,
    required this.language,
  });

  final String text;
  final Duration start;
  final Duration end;
  final String language;
}

class AiSubtitleService {
  AiSubtitleService({
    String? ffmpegPath,
    String? whisperPath,
    String? modelPath,
  }) : _ffmpegPath = ffmpegPath ?? findBundledTool('ffmpeg.exe'),
       _whisperPath = whisperPath ?? findBundledTool('whisper-cli.exe'),
       _modelPath = modelPath ?? findBundledTool('ggml-base-q5_1.bin');

  static const supportedLanguages = <String, String>{
    'zh': '中文',
    'auto': '自动',
    'en': 'English',
    'ja': '日本語',
    'ko': '한국어',
  };

  final String? _ffmpegPath;
  final String? _whisperPath;
  final String? _modelPath;

  Process? _activeFfmpeg;
  Process? _activeWhisper;
  Directory? _activeTempDirectory;
  int _requestSerial = 0;

  String? get missingDependency {
    if (_ffmpegPath == null || !File(_ffmpegPath).existsSync()) {
      return '缺少 ffmpeg.exe';
    }
    if (_whisperPath == null || !File(_whisperPath).existsSync()) {
      return '缺少 whisper-cli.exe';
    }
    if (_modelPath == null || !File(_modelPath).existsSync()) {
      return '缺少 Whisper 语音模型';
    }
    return null;
  }

  bool get isAvailable => missingDependency == null;

  Future<AiSubtitleSegment?> transcribeWindow({
    required String source,
    required Duration start,
    required Duration end,
    required String language,
  }) async {
    final missing = missingDependency;
    if (missing != null) {
      throw StateError(missing);
    }
    final safeStart = start.isNegative ? Duration.zero : start;
    final safeEnd = end <= safeStart ? safeStart : end;
    final duration = safeEnd - safeStart;
    if (duration < const Duration(milliseconds: 800)) {
      return null;
    }

    final requestId = ++_requestSerial;
    final tempDirectory = await Directory.systemTemp.createTemp(
      'luna-ai-subtitle-',
    );
    _activeTempDirectory = tempDirectory;
    final wavPath = '${tempDirectory.path}${Platform.pathSeparator}segment.wav';
    try {
      final sourceUri = Uri.tryParse(source);
      final isNetwork =
          sourceUri != null &&
          (sourceUri.scheme == 'http' || sourceUri.scheme == 'https');
      var extract = await _extractAudio(
        source: source,
        start: safeStart,
        duration: duration,
        wavPath: wavPath,
        isNetwork: isNetwork,
      );
      if (requestId != _requestSerial) {
        return null;
      }
      if (_extractionFailed(extract, wavPath) && isNetwork) {
        extract = await _extractAudio(
          source: source,
          start: Duration.zero,
          duration: duration,
          wavPath: wavPath,
          isNetwork: true,
          useSeek: false,
        );
      }
      if (requestId != _requestSerial) {
        return null;
      }
      if (_extractionFailed(extract, wavPath)) {
        return null;
      }

      final languageCode = supportedLanguages.containsKey(language)
          ? language
          : 'zh';
      final threads = (Platform.numberOfProcessors ~/ 2).clamp(2, 8);
      final fastMode = Platform.numberOfProcessors <= 4;
      final transcription = await _runProcess(
        _whisperPath!,
        [
          '-m',
          _modelPath!,
          '-f',
          wavPath,
          '-l',
          languageCode,
          '-t',
          '$threads',
          '-ng',
          '-np',
          '-nt',
          '-sns',
          '-bo',
          fastMode ? '1' : '2',
          '-bs',
          fastMode ? '1' : '2',
          if (languageCode == 'zh') ...['--prompt', '以下是普通话简体中文字幕。'],
        ],
        timeout: const Duration(seconds: 50),
        onStarted: (process) => _activeWhisper = process,
      );
      if (requestId != _requestSerial) {
        return null;
      }
      if (transcription == null || transcription.exitCode != 0) {
        return null;
      }
      final text = cleanWhisperText(transcription.stdout);
      if (text.isEmpty) {
        return null;
      }
      return AiSubtitleSegment(
        text: text,
        start: safeStart,
        end: safeEnd,
        language: languageCode,
      );
    } finally {
      if (identical(_activeTempDirectory, tempDirectory)) {
        _activeTempDirectory = null;
      }
      try {
        await tempDirectory.delete(recursive: true);
      } catch (_) {
        // Temporary audio cleanup is best effort.
      }
    }
  }

  Future<_ProcessOutput?> _extractAudio({
    required String source,
    required Duration start,
    required Duration duration,
    required String wavPath,
    required bool isNetwork,
    bool useSeek = true,
  }) {
    final sourceUri = Uri.tryParse(source);
    final isHls =
        sourceUri != null && sourceUri.path.toLowerCase().endsWith('.m3u8');
    final origin = sourceUri != null && sourceUri.authority.isNotEmpty
        ? '${sourceUri.scheme}://${sourceUri.authority}/'
        : null;
    final startSeconds = _seconds(start);
    final durationSeconds = _seconds(duration);
    return _runProcess(
      _ffmpegPath!,
      [
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'error',
        if (isNetwork) ...[
          '-user_agent',
          'Luna Player/1.0',
          if (origin != null) ...['-referer', origin],
          if (origin != null) ...[
            '-headers',
            'Referer: $origin\r\nOrigin: $origin\r\n',
          ],
          if (isHls) ...[
            '-protocol_whitelist',
            'file,http,https,tcp,tls,crypto',
            '-allowed_extensions',
            'ALL',
          ],
          '-reconnect',
          '1',
          '-reconnect_streamed',
          '1',
          '-reconnect_at_eof',
          '1',
          '-reconnect_delay_max',
          '2',
        ],
        if (isHls && !useSeek) ...['-live_start_index', '-1'],
        if (useSeek && !isNetwork) ...[
          '-ss',
          startSeconds,
          '-t',
          durationSeconds,
          '-i',
          source,
        ] else if (useSeek) ...[
          '-i',
          source,
          '-ss',
          startSeconds,
          '-t',
          durationSeconds,
        ] else ...[
          '-i',
          source,
          '-t',
          durationSeconds,
        ],
        '-map',
        '0:a:0?',
        '-vn',
        '-sn',
        '-dn',
        '-ac',
        '1',
        '-ar',
        '16000',
        '-c:a',
        'pcm_s16le',
        '-f',
        'wav',
        '-y',
        wavPath,
      ],
      timeout: Duration(seconds: isNetwork ? 20 : 40),
      onStarted: (process) => _activeFfmpeg = process,
    );
  }

  bool _extractionFailed(_ProcessOutput? result, String wavPath) {
    final wav = File(wavPath);
    return result == null ||
        result.exitCode != 0 ||
        !wav.existsSync() ||
        wav.lengthSync() < 1024;
  }

  Future<_ProcessOutput?> _runProcess(
    String executable,
    List<String> arguments, {
    required Duration timeout,
    required void Function(Process process) onStarted,
  }) async {
    Process? process;
    try {
      process = await Process.start(executable, arguments);
      onStarted(process);
      final stdoutFuture = process.stdout.transform(utf8.decoder).join();
      final stderrFuture = process.stderr.transform(utf8.decoder).join();
      int? exitCode;
      try {
        exitCode = await process.exitCode.timeout(timeout);
      } on TimeoutException {
        process.kill();
        exitCode = await process.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () => -1,
        );
      }
      return _ProcessOutput(
        exitCode: exitCode,
        stdout: await stdoutFuture,
        stderr: await stderrFuture,
      );
    } catch (_) {
      process?.kill();
      return null;
    } finally {
      if (identical(_activeFfmpeg, process)) {
        _activeFfmpeg = null;
      }
      if (identical(_activeWhisper, process)) {
        _activeWhisper = null;
      }
    }
  }

  void cancel() {
    _requestSerial++;
    _activeFfmpeg?.kill();
    _activeWhisper?.kill();
    _activeFfmpeg = null;
    _activeWhisper = null;
    final tempDirectory = _activeTempDirectory;
    _activeTempDirectory = null;
    if (tempDirectory != null) {
      unawaited(
        tempDirectory
            .delete(recursive: true)
            .then<void>((_) {}, onError: (_) {}),
      );
    }
  }

  void dispose() {
    cancel();
  }

  static String cleanWhisperText(String raw) {
    final lines = <String>[];
    for (final originalLine in raw.replaceAll('\r', '').split('\n')) {
      var line = originalLine.trim();
      if (line.isEmpty) {
        continue;
      }
      line = line.replaceFirst(
        RegExp(r'^\[\d{2}:\d{2}:\d{2}[.,]\d{3}\s*-->\s*[^\]]+\]\s*'),
        '',
      );
      if (line.startsWith('whisper_') ||
          line.startsWith('read_audio_data:') ||
          line.startsWith('main:') ||
          RegExp(r'^\[[^\]]+\]$').hasMatch(line) ||
          RegExp(
            r'^\([^)]*(music|silence|noise)[^)]*\)$',
            caseSensitive: false,
          ).hasMatch(line)) {
        continue;
      }
      final normalized = line.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (normalized.isEmpty ||
          const {
            'thank you.',
            'thanks for watching.',
            '请不吝点赞 订阅 转发 打赏支持明镜与点点栏目',
          }.contains(normalized.toLowerCase())) {
        continue;
      }
      lines.add(normalized);
    }
    return lines.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String normalizedTextKey(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'[\s，。！？、,.!?;；:：\-—]+'), '');
  }

  String _seconds(Duration value) {
    return (value.inMilliseconds / 1000).toStringAsFixed(3);
  }
}

class _ProcessOutput {
  const _ProcessOutput({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
}
