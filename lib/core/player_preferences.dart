import 'dart:convert';
import 'dart:io';

abstract final class PlayerPreferences {
  static File get _file {
    final basePath =
        Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    return File(
      '$basePath${Platform.pathSeparator}LunaPlayer'
      '${Platform.pathSeparator}preferences.json',
    );
  }

  static bool loadGlassPlayback() {
    return _read()['glassPlayback'] == true;
  }

  static void saveGlassPlayback(bool enabled) {
    _write({..._read(), 'glassPlayback': enabled});
  }

  static Map<String, dynamic> _read() {
    try {
      final file = _file;
      if (!file.existsSync()) {
        return {};
      }
      final decoded = jsonDecode(file.readAsStringSync());
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      return {};
    }
  }

  static void _write(Map<String, dynamic> preferences) {
    try {
      final file = _file;
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(preferences), flush: true);
    } catch (_) {
      // Preference persistence must never block playback or startup.
    }
  }
}
