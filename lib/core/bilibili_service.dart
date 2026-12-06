import 'dart:convert';

import 'package:http/http.dart' as http;

const _bilibiliUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
    'AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/131.0.0.0 Safari/537.36';

const _apiHeaders = <String, String>{
  'User-Agent': _bilibiliUserAgent,
  'Referer': 'https://www.bilibili.com/',
  'Origin': 'https://www.bilibili.com',
  'Accept': 'application/json, text/plain, */*',
};

class BilibiliPlaybackInfo {
  const BilibiliPlaybackInfo({
    required this.title,
    required this.videoUrl,
    required this.audioUrl,
  });

  final String title;
  final String videoUrl;
  final String? audioUrl;
}

class BilibiliService {
  BilibiliService({this.httpClient});

  final http.Client? httpClient;
  static final _bvidPattern = RegExp(
    r'BV[0-9A-Za-z]{10}',
    caseSensitive: false,
  );

  static bool isVideoPageUrl(String value) {
    return bvidFromUrl(value) != null;
  }

  static String? bvidFromUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        !_isBilibiliHost(uri.host)) {
      return null;
    }
    final match = _bvidPattern.firstMatch(uri.path)?.group(0);
    return match == null ? null : 'BV${match.substring(2)}';
  }

  static Map<String, String>? headersForMediaUrl(String value) {
    final uri = Uri.tryParse(value);
    final host = uri?.host.toLowerCase() ?? '';
    if (host.contains('bilivideo') || _isBilibiliHost(host)) {
      return const {
        'User-Agent': _bilibiliUserAgent,
        'Referer': 'https://www.bilibili.com/',
        'Origin': 'https://www.bilibili.com',
        'Accept': '*/*',
      };
    }
    return null;
  }

  Future<BilibiliPlaybackInfo> resolve(String pageUrl) async {
    final bvid = bvidFromUrl(pageUrl);
    if (bvid == null) {
      throw const BilibiliException('请输入 Bilibili BV 视频页地址');
    }

    final client = httpClient ?? http.Client();
    try {
      final metadata = await _getJson(
        client,
        Uri.https('api.bilibili.com', '/x/web-interface/view', {'bvid': bvid}),
        '视频信息',
      );
      final metadataData = _map(metadata['data'], '视频信息');
      final cid = _integer(metadataData['cid']);
      if (cid == null) {
        throw const BilibiliException('视频信息缺少 CID');
      }
      final title = metadataData['title']?.toString().trim();
      final playUrl = await _getJson(
        client,
        Uri.https('api.bilibili.com', '/x/player/playurl', {
          'bvid': bvid,
          'cid': cid.toString(),
          'qn': '127',
          'fnval': '4048',
          'fourk': '1',
          'platform': 'pc',
        }),
        '播放地址',
      );
      final playData = _map(playUrl['data'], '播放地址');
      final dash = _map(playData['dash'], 'DASH 媒体信息');
      final video = _bestVideo(_list(dash['video']));
      final audio = _bestAudio(_list(dash['audio']));
      final videoUrl = _mediaUrl(video);
      if (videoUrl == null) {
        throw const BilibiliException('没有找到可播放的视频轨');
      }
      return BilibiliPlaybackInfo(
        title: title == null || title.isEmpty ? bvid : title,
        videoUrl: videoUrl,
        audioUrl: _mediaUrl(audio),
      );
    } on BilibiliException {
      rethrow;
    } catch (error) {
      throw BilibiliException('Bilibili 视频解析失败：$error');
    } finally {
      if (httpClient == null) {
        client.close();
      }
    }
  }

  Future<Map<String, dynamic>> _getJson(
    http.Client client,
    Uri uri,
    String label,
  ) async {
    final response = await client.get(uri, headers: _apiHeaders);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BilibiliException('$label请求失败：HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw BilibiliException('$label返回格式无效');
    }
    final code = decoded['code'];
    if (code != 0) {
      final message = decoded['message']?.toString().trim();
      throw BilibiliException(
        '$label请求失败${message == null || message.isEmpty ? '' : '：$message'}',
      );
    }
    return decoded;
  }

  static Map<String, dynamic> _map(dynamic value, String label) {
    if (value is Map<String, dynamic>) {
      return value;
    }
    if (value is Map) {
      return value.map((key, item) => MapEntry(key.toString(), item));
    }
    throw BilibiliException('$label格式无效');
  }

  static List<Map<String, dynamic>> _list(dynamic value) {
    if (value is! List) {
      return const [];
    }
    return value
        .whereType<Map>()
        .map(
          (item) => item.map((key, value) => MapEntry(key.toString(), value)),
        )
        .toList(growable: false);
  }

  static Map<String, dynamic>? _bestVideo(List<Map<String, dynamic>> tracks) {
    Map<String, dynamic>? best;
    var bestScore = -1;
    for (final track in tracks) {
      if (_mediaUrl(track) == null) {
        continue;
      }
      final quality = _integer(track['id']) ?? 0;
      final width = _integer(track['width']) ?? 0;
      final height = _integer(track['height']) ?? 0;
      final codec = _integer(track['codecid']) ?? 0;
      final codecScore = switch (codec) {
        7 => 3,
        12 => 2,
        13 => 1,
        _ => 0,
      };
      final score = quality * 1000000000 + width * height * 10 + codecScore;
      if (score > bestScore) {
        best = track;
        bestScore = score;
      }
    }
    return best;
  }

  static Map<String, dynamic>? _bestAudio(List<Map<String, dynamic>> tracks) {
    Map<String, dynamic>? best;
    var bestBandwidth = -1;
    for (final track in tracks) {
      if (_mediaUrl(track) == null) {
        continue;
      }
      final bandwidth = _integer(track['bandwidth']) ?? 0;
      if (bandwidth > bestBandwidth) {
        best = track;
        bestBandwidth = bandwidth;
      }
    }
    return best;
  }

  static String? _mediaUrl(Map<String, dynamic>? track) {
    final value =
        track?['baseUrl']?.toString() ?? track?['base_url']?.toString() ?? '';
    final uri = Uri.tryParse(value);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    return value;
  }

  static int? _integer(dynamic value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(value?.toString() ?? '');
  }

  static bool _isBilibiliHost(String host) {
    final normalized = host.toLowerCase();
    return normalized == 'bilibili.com' || normalized.endsWith('.bilibili.com');
  }
}

class BilibiliException implements Exception {
  const BilibiliException(this.message);

  final String message;

  @override
  String toString() => message;
}
