import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bundled Anime4K shader pipeline is present', () {
    const shaders = [
      'Anime4K_Clamp_Highlights.glsl',
      'Anime4K_Restore_CNN_M.glsl',
      'Anime4K_Upscale_CNN_x2_M.glsl',
    ];
    for (final shader in shaders) {
      expect(
        File('windows/runner/resources/download_tools/shaders/$shader')
            .existsSync(),
        isTrue,
        reason: '$shader must be copied with the Windows runner resources',
      );
    }
  });
}
