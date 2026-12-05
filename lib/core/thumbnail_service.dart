import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'download_service.dart';

class ThumbnailService {
  static const int _maxCacheEntries = 80;
  static const int _maxCacheBytes = 8 * 1024 * 1024;

  final LinkedHashMap<String, Uint8List?> _cache =
      LinkedHashMap<String, Uint8List?>();
  final Map<String, Future<Uint8List?>> _pending =
      <String, Future<Uint8List?>>{};
  Process? _activeProcess;
  int _requestSerial = 0;
  int _cacheBytes = 0;

  Future<Uint8List?> thumbnailAt({
    required String source,
    required Duration position,
  }) async {
    final seconds = position.inSeconds.clamp(0, 1 << 31);
    final bucket = seconds ~/ 4;
    final key = '$source\u0000$bucket';
    if (_cache.containsKey(key)) {
      final cached = _cache.remove(key);
      _cache[key] = cached;
      return cached;
    }
    final pending = _pending[key];
    if (pending != null) {
      return pending;
    }
    late final Future<Uint8List?> request;
    request = _loadThumbnail(source: source, key: key, position: position)
        .whenComplete(() {
          if (identical(_pending[key], request)) {
            _pending.remove(key);
          }
        });
    _pending[key] = request;
    return request;
  }

  Future<Uint8List?> _loadThumbnail({
    required String source,
    required String key,
    required Duration position,
  }) async {
    final requestId = ++_requestSerial;
    _activeProcess?.kill();
    Process? process;
    final ffmpeg = findBundledTool('ffmpeg.exe');
    if (ffmpeg == null) {
      _remember(key, null);
      return null;
    }
    try {
      process = await Process.start(ffmpeg, [
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'error',
        '-threads',
        '1',
        '-an',
        '-sn',
        '-dn',
        '-ss',
        (position.inMilliseconds / 1000).toStringAsFixed(3),
        '-i',
        source,
        '-frames:v',
        '1',
        '-vf',
        'scale=320:-2:force_original_aspect_ratio=decrease',
        '-c:v',
        'mjpeg',
        '-q:v',
        '5',
        '-f',
        'image2pipe',
        'pipe:1',
      ]);
      if (requestId != _requestSerial) {
        process.kill();
      } else {
        _activeProcess = process;
      }
      final bytesFuture = _readAll(process.stdout);
      final errorsFuture = process.stderr.drain<void>();
      final exitCode = await process.exitCode;
      final bytes = await bytesFuture;
      await errorsFuture;
      if (requestId != _requestSerial) {
        return null;
      }
      if (exitCode != 0 || bytes.isEmpty) {
        _remember(key, null);
        return null;
      }
      _remember(key, bytes);
      return bytes;
    } catch (_) {
      return null;
    } finally {
      if (identical(_activeProcess, process)) {
        _activeProcess = null;
      }
    }
  }

  Future<Uint8List> _readAll(Stream<List<int>> stream) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  void _remember(String key, Uint8List? bytes) {
    final previous = _cache.remove(key);
    if (previous != null) {
      _cacheBytes -= previous.lengthInBytes;
    }
    _cache[key] = bytes;
    if (bytes != null) {
      _cacheBytes += bytes.lengthInBytes;
    }
    while (_cache.isNotEmpty &&
        (_cache.length > _maxCacheEntries || _cacheBytes > _maxCacheBytes)) {
      final oldest = _cache.remove(_cache.keys.first);
      if (oldest != null) {
        _cacheBytes -= oldest.lengthInBytes;
      }
    }
  }

  void dispose() {
    _requestSerial++;
    _activeProcess?.kill();
    _activeProcess = null;
    _pending.clear();
    _cache.clear();
    _cacheBytes = 0;
  }

  void clearCache() {
    _requestSerial++;
    _activeProcess?.kill();
    _activeProcess = null;
    _cache.clear();
    _cacheBytes = 0;
  }
}
