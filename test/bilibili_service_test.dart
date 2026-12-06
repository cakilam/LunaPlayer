import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:luna_player/core/bilibili_service.dart';

void main() {
  group('BilibiliService', () {
    test('recognizes BV video pages and media hosts', () {
      const page = 'https://www.bilibili.com/video/BV1QoTEzrEFs/?spm_id_from=1';
      expect(BilibiliService.isVideoPageUrl(page), isTrue);
      expect(
        BilibiliService.bvidFromUrl(
          'https://m.bilibili.com/video/bv1QoTEzrEFs',
        ),
        'BV1QoTEzrEFs',
      );
      expect(
        BilibiliService.isVideoPageUrl(
          'https://upos-sz-mirrorhwo1.bilivideo.com/video.m4s',
        ),
        isFalse,
      );
      expect(
        BilibiliService.headersForMediaUrl(
          'https://upos-sz-mirrorhwo1.bilivideo.com/video.m4s',
        )?['Referer'],
        'https://www.bilibili.com/',
      );
    });

    test('resolves the best video and audio tracks', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path.endsWith('/x/web-interface/view')) {
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {'title': '测试视频', 'cid': 30320757633},
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'dash': {
                'video': [
                  {
                    'id': 32,
                    'baseUrl': 'https://cdn.example.com/480.m4s',
                    'width': 640,
                    'height': 360,
                    'codecid': 7,
                  },
                  {
                    'id': 80,
                    'baseUrl': 'https://cdn.example.com/1080.m4s',
                    'width': 1920,
                    'height': 1080,
                    'codecid': 7,
                  },
                  {
                    'id': 80,
                    'baseUrl': 'https://cdn.example.com/1080-av1.m4s',
                    'width': 1920,
                    'height': 1080,
                    'codecid': 13,
                  },
                ],
                'audio': [
                  {
                    'baseUrl': 'https://cdn.example.com/audio-low.m4s',
                    'bandwidth': 64000,
                  },
                  {
                    'baseUrl': 'https://cdn.example.com/audio-high.m4s',
                    'bandwidth': 192000,
                  },
                ],
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final service = BilibiliService(httpClient: client);

      final result = await service.resolve(
        'https://www.bilibili.com/video/BV1QoTEzrEFs/',
      );

      expect(result.title, '测试视频');
      expect(result.videoUrl, 'https://cdn.example.com/1080.m4s');
      expect(result.audioUrl, 'https://cdn.example.com/audio-high.m4s');
      expect(requests, hasLength(2));
      expect(requests.first.url.queryParameters['bvid'], 'BV1QoTEzrEFs');
      expect(requests.last.url.queryParameters['cid'], '30320757633');
      expect(requests.first.headers['Referer'], 'https://www.bilibili.com/');
    });
  });
}
