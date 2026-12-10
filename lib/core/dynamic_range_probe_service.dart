import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'download_service.dart';
import 'dynamic_range.dart';

class DynamicRangeProbeService {
  DynamicRangeProbeService({this.ffmpegPath});

  final String? ffmpegPath;
  Process? _activeProcess;
  int _requestSerial = 0;

  Future<DynamicRangeInfo?> probe({
    required String source,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final requestId = ++_requestSerial;
    _activeProcess?.kill();
    _activeProcess = null;
    final ffmpeg = ffmpegPath ?? findBundledTool('ffmpeg.exe');
    if (ffmpeg == null) {
      return null;
    }

    Process? process;
    Timer? killTimer;
    try {
      final arguments = <String>[
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'info',
        '-analyzeduration',
        '20M',
        '-probesize',
        '20M',
      ];
      if (headers != null && headers.isNotEmpty) {
        arguments.addAll([
          '-headers',
          headers.entries
              .map((entry) => '${entry.key}: ${entry.value}\r\n')
              .join(),
        ]);
      }
      arguments.addAll(['-i', source]);
      process = await Process.start(ffmpeg, arguments);
      if (requestId != _requestSerial) {
        process.kill();
        return null;
      }
      _activeProcess = process;
      killTimer = Timer(timeout, () {
        if (requestId == _requestSerial) {
          process?.kill();
        }
      });
      final outputFuture = process.stderr.transform(utf8.decoder).join();
      unawaited(process.stdout.drain<void>());
      await process.exitCode;
      final output = await outputFuture;
      if (requestId != _requestSerial) {
        return null;
      }
      return detectDynamicRangeFromFfmpegOutput(output);
    } catch (_) {
      return null;
    } finally {
      killTimer?.cancel();
      if (identical(_activeProcess, process)) {
        _activeProcess = null;
      }
    }
  }

  void cancel() {
    _requestSerial++;
    _activeProcess?.kill();
    _activeProcess = null;
  }
}
