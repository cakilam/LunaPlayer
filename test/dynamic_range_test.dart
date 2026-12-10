import 'package:flutter_test/flutter_test.dart';
import 'package:luna_player/core/dynamic_range.dart';

void main() {
  test('detects HDR10 from PQ transfer and BT.2020 primaries', () {
    final info = detectDynamicRange(
      primaries: 'bt.2020',
      transfer: 'pq',
      signalPeak: 1000,
    );

    expect(info?.kind, DynamicRangeKind.hdr10);
    expect(info?.badgeLabel, 'HDR10');
  });

  test('detects HLG transfers', () {
    final info = detectDynamicRange(
      primaries: 'bt.2020',
      transfer: 'arib-std-b67',
    );

    expect(info?.kind, DynamicRangeKind.hlg);
    expect(info?.badgeLabel, 'HLG');
  });

  test('detects Dolby Vision profiles and levels', () {
    final info = detectDynamicRange(
      primaries: 'bt.2020',
      transfer: 'pq',
      dolbyVisionProfile: '8.1',
      dolbyVisionLevel: '6',
    );

    expect(info?.kind, DynamicRangeKind.dolbyVision);
    expect(info?.badgeLabel, 'DV P8.1');
    expect(info?.detailLabel, contains('Level 6'));
  });

  test('detects Dolby Vision primaries without a profile', () {
    final info = detectDynamicRange(
      primaries: 'dolbyvision',
      transfer: 'dolbyvision',
    );

    expect(info?.kind, DynamicRangeKind.dolbyVision);
    expect(info?.badgeLabel, 'DV');
  });

  test('leaves regular SDR video unmarked', () {
    expect(
      detectDynamicRange(
        primaries: 'bt.709',
        transfer: 'bt.1886',
        signalPeak: 100,
      ),
      isNull,
    );
  });

  test('parses HDR10 stream metadata from ffmpeg output', () {
    final info = detectDynamicRangeFromFfmpegOutput(
      'Stream #0:0: Video: hevc (Main 10), '
      'yuv420p10le(tv, bt2020nc/bt2020/smpte2084)',
    );

    expect(info?.kind, DynamicRangeKind.hdr10);
  });

  test('parses Dolby Vision profile metadata from ffmpeg output', () {
    final info = detectDynamicRangeFromFfmpegOutput(
      'DOVI configuration record: version: 1.0, profile: 8, level: 6, '
      'rpu flag: 1, el flag: 0, bl flag: 1',
    );

    expect(info?.kind, DynamicRangeKind.dolbyVision);
    expect(info?.badgeLabel, 'DV P8');
    expect(info?.dolbyVisionLevel, '6');
  });

  test('recognizes Dolby Vision codec tags', () {
    final info = detectDynamicRangeFromFfmpegOutput(
      'Stream #0:0: Video: hevc (Main 10), yuv420p10le, '
      '1920x1080 (dvhe.05.06)',
    );

    expect(info?.kind, DynamicRangeKind.dolbyVision);
    expect(info?.dolbyVisionProfile, '5');
    expect(info?.dolbyVisionLevel, '6');
  });
}
