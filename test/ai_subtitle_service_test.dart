import 'package:flutter_test/flutter_test.dart';
import 'package:luna_player/core/ai_subtitle_service.dart';

void main() {
  group('AiSubtitleService transcript cleanup', () {
    test('removes blank-audio markers and timestamp prefixes', () {
      final raw = '''
[00:00:01.000 --> 00:00:03.000]  你好，Luna。
[BLANK_AUDIO]
(music)
这是实时字幕。
''';

      expect(AiSubtitleService.cleanWhisperText(raw), '你好，Luna。 这是实时字幕。');
    });

    test('removes common hallucination-only output', () {
      expect(AiSubtitleService.cleanWhisperText('Thank you.'), isEmpty);
    });

    test('normalizes punctuation and spacing for deduplication', () {
      expect(
        AiSubtitleService.normalizedTextKey(' Luna，你好！ '),
        AiSubtitleService.normalizedTextKey('luna 你好'),
      );
    });
  });

  test('service reports missing bundled dependencies', () {
    final service = AiSubtitleService(
      ffmpegPath: '__missing_ffmpeg__',
      whisperPath: '__missing_whisper__',
      modelPath: '__missing_model__',
    );

    expect(service.isAvailable, isFalse);
    expect(service.missingDependency, '缺少 ffmpeg.exe');
  });
}
