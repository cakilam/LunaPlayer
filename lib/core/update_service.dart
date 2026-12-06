import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

const lunaPlayerUpdateManifest = 'https://lunaplayer.xiangwhy.fun/latest.json';
const lunaPlayerUpdateCheckUrl =
    'https://lunaplayer.xiangwhy.fun/api/v1/update-check';

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.downloadUrl,
    required this.sha256,
    required this.singleExecutableUrl,
    required this.singleExecutableSha256,
    required this.notes,
  });

  final String version;
  final Uri downloadUrl;
  final String sha256;
  final Uri? singleExecutableUrl;
  final String? singleExecutableSha256;
  final String notes;
}

typedef UpdateDownloadProgress = void Function(double? fraction, String status);

class UpdateService {
  http.Client? _downloadClient;
  bool _downloadActive = false;
  bool _pauseRequested = false;

  bool get isDownloading => _downloadActive;

  void pauseDownload() {
    if (!_downloadActive) {
      return;
    }
    _pauseRequested = true;
    _downloadClient?.close();
  }

  Future<UpdateInfo?> checkForUpdate(String currentVersion) async {
    final client = http.Client();
    try {
      final response = await _fetchManifest(client);
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('更新服务器返回 HTTP ${response.statusCode}');
      }
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is! Map<String, dynamic>) {
        throw const FormatException('更新清单格式无效');
      }
      final version = json['version']?.toString().trim() ?? '';
      final download = json['downloadUrl']?.toString().trim() ?? '';
      final hash = json['sha256']?.toString().trim().toLowerCase() ?? '';
      if (version.isEmpty || download.isEmpty || hash.isEmpty) {
        throw const FormatException('更新清单缺少 version/downloadUrl/sha256');
      }
      final singleDownload = json['singleDownloadUrl']?.toString().trim() ?? '';
      final singleHash =
          json['singleSha256']?.toString().trim().toLowerCase() ?? '';
      if (!_isNewer(version, currentVersion)) {
        return null;
      }
      return UpdateInfo(
        version: version,
        downloadUrl: Uri.parse(lunaPlayerUpdateManifest).resolve(download),
        sha256: hash,
        singleExecutableUrl: singleDownload.isEmpty
            ? null
            : Uri.parse(lunaPlayerUpdateManifest).resolve(singleDownload),
        singleExecutableSha256: singleHash.isEmpty ? null : singleHash,
        notes: json['notes']?.toString().trim() ?? '',
      );
    } finally {
      client.close();
    }
  }

  Future<http.Response> _fetchManifest(http.Client client) async {
    final headers = const {
      HttpHeaders.cacheControlHeader: 'no-cache, no-store',
      HttpHeaders.pragmaHeader: 'no-cache',
      HttpHeaders.userAgentHeader: 'LunaPlayer-Updater/1.0',
    };
    try {
      final checked = await client.get(
        Uri.parse(lunaPlayerUpdateCheckUrl),
        headers: headers,
      );
      if (checked.statusCode == HttpStatus.ok) {
        return checked;
      }
    } catch (_) {
      // Update checks must keep working when the counter is unavailable.
    }
    return client.get(Uri.parse(lunaPlayerUpdateManifest), headers: headers);
  }

  Future<File> downloadUpdate(
    UpdateInfo info, {
    required UpdateDownloadProgress onProgress,
  }) async {
    if (_downloadActive) {
      throw StateError('更新下载已在进行中');
    }
    _downloadActive = true;
    _pauseRequested = false;
    final isSingleExecutable =
        Platform.environment['LUNA_PLAYER_LAUNCHER_PATH'] != null;
    final downloadUrl = isSingleExecutable
        ? info.singleExecutableUrl
        : info.downloadUrl;
    final expectedHash = isSingleExecutable
        ? info.singleExecutableSha256
        : info.sha256;
    if (downloadUrl == null || expectedHash == null) {
      throw const UpdateUnsupportedException('更新清单尚未提供单文件版更新包，请从发布页下载新版 EXE。');
    }
    final output = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'LunaPlayer-update-${info.version}.'
      '${isSingleExecutable ? 'exe' : 'zip'}',
    );
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final existingLength = await output.exists()
            ? await output.length()
            : 0;
        if (existingLength > 0) {
          final existingHash = await _sha256File(output);
          if (existingHash == expectedHash) {
            onProgress(1, '更新包已下载完成');
            return output;
          }
          onProgress(null, '正在恢复已下载的更新...');
        }

        final client = http.Client();
        _downloadClient = client;
        IOSink? sink;
        try {
          final request = http.Request('GET', downloadUrl)
            ..headers[HttpHeaders.userAgentHeader] = 'LunaPlayer-Updater/1.0';
          if (existingLength > 0) {
            request.headers[HttpHeaders.rangeHeader] = 'bytes=$existingLength-';
          }
          final response = await client.send(request);
          if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
              existingLength > 0) {
            await output.delete();
            if (attempt == 0) {
              continue;
            }
            throw const HttpException('更新服务器无法恢复当前下载');
          }
          final resumed =
              existingLength > 0 &&
              response.statusCode == HttpStatus.partialContent;
          if (response.statusCode != HttpStatus.ok && !resumed) {
            throw HttpException('下载更新失败：HTTP ${response.statusCode}');
          }
          final responseLength = response.contentLength;
          final total = responseLength == null || responseLength <= 0
              ? null
              : (resumed ? responseLength + existingLength : responseLength);
          var received = resumed ? existingLength : 0;
          var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
          sink = output.openWrite(
            mode: resumed ? FileMode.append : FileMode.write,
          );
          await for (final chunk in response.stream) {
            if (_pauseRequested) {
              throw const UpdateDownloadPausedException();
            }
            sink.add(chunk);
            received += chunk.length;
            final now = DateTime.now();
            if (now.difference(lastReport).inMilliseconds >= 120) {
              lastReport = now;
              onProgress(
                total == null
                    ? null
                    : (received / total).clamp(0, 1).toDouble(),
                total == null
                    ? '已下载 ${_formatBytes(received)}'
                    : '${(received / total * 100).clamp(0, 100).toStringAsFixed(1)}%',
              );
            }
          }
          await sink.flush();
          await sink.close();
          sink = null;
          final actualHash = await _sha256File(output);
          if (actualHash == expectedHash) {
            onProgress(1, '更新包下载完成');
            return output;
          }
          await output.delete();
          if (existingLength > 0 && attempt == 0) {
            onProgress(null, '续传文件校验失败，正在重新下载...');
            continue;
          }
          throw StateError('更新包 SHA256 校验失败');
        } catch (error) {
          await sink?.close();
          if (_pauseRequested || error is UpdateDownloadPausedException) {
            throw const UpdateDownloadPausedException();
          }
          rethrow;
        } finally {
          _downloadClient = null;
          client.close();
        }
      }
      throw StateError('更新下载未完成');
    } finally {
      _downloadActive = false;
      _pauseRequested = false;
      _downloadClient = null;
    }
  }

  Future<String> _sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  Future<void> installUpdate(File archive) async {
    final launcherPath = Platform.environment['LUNA_PLAYER_LAUNCHER_PATH'];
    final executable = File(Platform.resolvedExecutable);
    final installDirectory = executable.parent;
    final updater = File(
      '${installDirectory.path}${Platform.pathSeparator}'
      'LunaPlayerUpdater.exe',
    );
    if (!await updater.exists()) {
      throw const UpdateUnsupportedException('安装目录中缺少 LunaPlayerUpdater.exe');
    }
    final temporaryUpdater = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'LunaPlayerUpdater-${DateTime.now().microsecondsSinceEpoch}.exe',
    );
    await updater.copy(temporaryUpdater.path);
    if (launcherPath != null) {
      final launcher = File(launcherPath);
      if (!await launcher.exists()) {
        throw const UpdateUnsupportedException('找不到当前单文件版主程序');
      }
      await Process.start(
        temporaryUpdater.path,
        [
          '--pid',
          pid.toString(),
          '--source-file',
          archive.path,
          '--target-file',
          launcher.path,
        ],
        workingDirectory: temporaryUpdater.parent.path,
        mode: ProcessStartMode.detached,
      );
      return;
    }
    await Process.start(
      temporaryUpdater.path,
      [
        '--pid',
        pid.toString(),
        '--archive',
        archive.path,
        '--install-dir',
        installDirectory.path,
        '--executable',
        'luna_player.exe',
      ],
      workingDirectory: temporaryUpdater.parent.path,
      mode: ProcessStartMode.detached,
    );
  }
}

class UpdateUnsupportedException implements Exception {
  const UpdateUnsupportedException(this.message);

  final String message;

  @override
  String toString() => message;
}

class UpdateDownloadPausedException implements Exception {
  const UpdateDownloadPausedException();
}

bool _isNewer(String candidate, String current) {
  final next = _versionParts(candidate);
  final installed = _versionParts(current);
  final length = next.length > installed.length
      ? next.length
      : installed.length;
  for (var index = 0; index < length; index++) {
    final left = index < next.length ? next[index] : 0;
    final right = index < installed.length ? installed[index] : 0;
    if (left != right) {
      return left > right;
    }
  }
  return false;
}

List<int> _versionParts(String version) {
  final clean = version.trim().replaceFirst(RegExp(r'^v'), '');
  final core = clean.split('+').first.split('-').first;
  return core
      .split('.')
      .map((part) => int.tryParse(part) ?? 0)
      .toList(growable: false);
}

String _formatBytes(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}
