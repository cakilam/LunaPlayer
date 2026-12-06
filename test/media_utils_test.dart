import 'package:flutter_test/flutter_test.dart';
import 'package:luna_player/core/media_utils.dart';

void main() {
  group('formatDuration', () {
    test('formats short and long durations', () {
      expect(formatDuration(const Duration(seconds: 5)), '00:05');
      expect(formatDuration(const Duration(minutes: 2, seconds: 9)), '02:09');
      expect(
        formatDuration(const Duration(hours: 1, minutes: 3, seconds: 7)),
        '1:03:07',
      );
    });

    test('clamps negative durations', () {
      expect(formatDuration(const Duration(seconds: -2)), '00:00');
    });
  });

  group('mediaTitleFromSource', () {
    test('extracts a local file name', () {
      expect(mediaTitleFromSource(r'C:\Media\演示 视频.mkv'), '演示 视频.mkv');
    });

    test('decodes network path names', () {
      expect(
        mediaTitleFromSource(
          'https://cdn.example.com/live/%E6%B5%8B%E8%AF%95.m3u8?token=1',
        ),
        '测试.m3u8',
      );
    });

    test('falls back for an empty source', () {
      expect(mediaTitleFromSource('   '), '未命名媒体');
    });
  });

  group('validateNetworkMediaAddress', () {
    test('accepts http and https URLs', () {
      expect(
        validateNetworkMediaAddress('https://example.com/live.m3u8'),
        isNull,
      );
      expect(
        validateNetworkMediaAddress('http://192.168.1.4:8080/live.m3u8'),
        isNull,
      );
      expect(
        validateNetworkMediaAddress(
          'https://cdn.example.com/video/chunk-0001.m4s?token=abc',
        ),
        isNull,
      );
    });

    test('rejects empty, relative, and unsupported URLs', () {
      expect(validateNetworkMediaAddress(''), isNotNull);
      expect(validateNetworkMediaAddress('example.com/live.m3u8'), isNotNull);
      expect(validateNetworkMediaAddress('rtsp://example.com/live'), isNotNull);
    });
  });

  test('recognizes HLS paths', () {
    expect(isHlsSource('https://example.com/live.m3u8?token=abc'), isTrue);
    expect(isHlsSource('https://example.com/video.mp4'), isFalse);
  });
}
