import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:luna_player/core/ai_super_resolution_service.dart';
import 'package:luna_player/core/download_service.dart';
import 'package:luna_player/core/interpolation_service.dart';
import 'package:luna_player/core/update_service.dart';

void main() {
  group('MediaDownloadService direct downloads', () {
    late HttpServer server;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('writes a complete file and reports completion', () async {
      final payload = Uint8List.fromList(
        List<int>.generate(4096, (i) => i % 251),
      );
      server.listen((request) async {
        request.response.headers.contentType = ContentType('video', 'mp4');
        request.response.contentLength = payload.length;
        request.response.add(payload);
        await request.response.close();
      });
      final outputDirectory = await Directory.systemTemp.createTemp(
        'luna-download-test-',
      );
      addTearDown(() => outputDirectory.delete(recursive: true));
      final progress = <double?>[];
      final service = MediaDownloadService();

      final result = await service.download(
        source: 'http://127.0.0.1:${server.port}/clip.mp4',
        title: 'clip',
        outputDirectory: outputDirectory.path,
        onProgress: (fraction, _) => progress.add(fraction),
      );

      expect(await File(result.path).readAsBytes(), payload);
      expect(progress.last, 1);
    });

    test('preserves the m4s extension on direct downloads', () async {
      final payload = Uint8List.fromList(
        List<int>.generate(1024, (i) => i % 251),
      );
      server.listen((request) async {
        request.response.headers.contentType = ContentType('video', 'mp4');
        request.response.contentLength = payload.length;
        request.response.add(payload);
        await request.response.close();
      });
      final outputDirectory = await Directory.systemTemp.createTemp(
        'luna-download-m4s-test-',
      );
      addTearDown(() => outputDirectory.delete(recursive: true));
      final service = MediaDownloadService();

      final result = await service.download(
        source: 'http://127.0.0.1:${server.port}/chunk-0001.m4s',
        title: 'chunk-0001.m4s',
        outputDirectory: outputDirectory.path,
        onProgress: (_, _) {},
      );

      expect(result.path.toLowerCase(), endsWith('.m4s'));
      expect(await File(result.path).readAsBytes(), payload);
    });

    test('removes the partial file after cancellation', () async {
      final firstChunk = Uint8List(256 * 1024);
      final holdResponse = Completer<void>();
      server.listen((request) async {
        request.response.headers.contentType = ContentType('video', 'mp4');
        request.response.contentLength = firstChunk.length * 2;
        request.response.add(firstChunk);
        await request.response.flush();
        await holdResponse.future;
        request.response.add(firstChunk);
        await request.response.close();
      });
      final outputDirectory = await Directory.systemTemp.createTemp(
        'luna-download-cancel-test-',
      );
      addTearDown(() async {
        if (!holdResponse.isCompleted) {
          holdResponse.complete();
        }
        await outputDirectory.delete(recursive: true);
      });
      final service = MediaDownloadService();

      final download = service.download(
        source: 'http://127.0.0.1:${server.port}/cancel.mp4',
        title: 'cancel',
        outputDirectory: outputDirectory.path,
        onProgress: (_, _) {},
      );
      await _waitForFiles(outputDirectory);
      service.cancel();

      await expectLater(download, throwsA(isA<DownloadCancelledException>()));
      expect(await outputDirectory.list().toList(), isEmpty);
    });
  });

  group('generated output cleanup', () {
    test(
      'deletes files idempotently for both preprocessing services',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'luna-output-cleanup-test-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final aiOutput = File(
          '${directory.path}${Platform.pathSeparator}ai.mp4',
        );
        final interpolationOutput = File(
          '${directory.path}${Platform.pathSeparator}interpolation.mp4',
        );
        await aiOutput.writeAsBytes(const [1, 2, 3]);
        await interpolationOutput.writeAsBytes(const [4, 5, 6]);

        final aiService = AiSuperResolutionService();
        final interpolationService = ExperimentalInterpolationService();
        await aiService.deleteOutput(aiOutput.path);
        await aiService.deleteOutput(aiOutput.path);
        await interpolationService.deleteOutput(interpolationOutput.path);
        await interpolationService.deleteOutput(null);

        expect(await aiOutput.exists(), isFalse);
        expect(await interpolationOutput.exists(), isFalse);
      },
    );
  });

  test('update download resumes an existing partial file with Range', () async {
    final payload = Uint8List.fromList(
      List<int>.generate(512 * 1024, (index) => index % 251),
    );
    final split = payload.length ~/ 2;
    String? rangeHeader;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      final start = rangeHeader == null
          ? 0
          : int.parse(rangeHeader!.substring(6).split('-').first);
      final remaining = payload.sublist(start);
      request.response.statusCode = start > 0
          ? HttpStatus.partialContent
          : HttpStatus.ok;
      request.response.contentLength = remaining.length;
      request.response.add(remaining);
      await request.response.close();
    });

    final version =
        '99.0.${DateTime.now().microsecondsSinceEpoch.remainder(1000000)}';
    final partial = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'LunaPlayer-update-$version.zip',
    );
    addTearDown(() async {
      if (await partial.exists()) {
        await partial.delete();
      }
    });
    await partial.writeAsBytes(payload.sublist(0, split), flush: true);

    final service = UpdateService();
    final result = await service.downloadUpdate(
      UpdateInfo(
        version: version,
        downloadUrl: Uri.parse('http://127.0.0.1:${server.port}/update.zip'),
        sha256: sha256.convert(payload).toString(),
        singleExecutableUrl: null,
        singleExecutableSha256: null,
        notes: '',
      ),
      onProgress: (_, _) {},
    );

    expect(rangeHeader, 'bytes=$split-');
    expect(await result.readAsBytes(), payload);
  });
}

Future<void> _waitForFiles(Directory directory) async {
  for (var attempt = 0; attempt < 80; attempt++) {
    if ((await directory.list().toList()).isNotEmpty) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  fail('Timed out waiting for the download file to be created.');
}
