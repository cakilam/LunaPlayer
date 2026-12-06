import 'dart:io';

const supportedMediaExtensions = <String>[
  'mp4',
  'mkv',
  'webm',
  'mov',
  'avi',
  'm4v',
  'ts',
  'flv',
  'wmv',
  'm3u8',
  'm4s',
];

class FileAssociationService {
  static const _progId = 'LunaPlayer.Media';
  static const _applicationKey =
      r'HKCU\Software\Classes\Applications\LunaPlayer.exe';

  Future<Set<String>> loadAssociatedExtensions() async {
    final result = await Process.run('reg.exe', [
      'query',
      '$_applicationKey\\SupportedTypes',
    ]);
    if (result.exitCode != 0) {
      return <String>{};
    }
    final extensions = <String>{};
    for (final line in result.stdout.toString().split(RegExp(r'\r?\n'))) {
      final match = RegExp(
        r'\s(\.[a-z0-9]+)\s+REG_',
        caseSensitive: false,
      ).firstMatch(line);
      final extension = match?.group(1)?.substring(1).toLowerCase();
      if (extension != null && supportedMediaExtensions.contains(extension)) {
        extensions.add(extension);
      }
    }
    return extensions;
  }

  Future<void> setAssociatedExtensions(Set<String> extensions) async {
    final executable =
        Platform.environment['LUNA_PLAYER_LAUNCHER_PATH'] ??
        Platform.resolvedExecutable;
    final openCommand = '"$executable" "%1"';
    await _setString(
      r'HKCU\Software\Classes\LunaPlayer.Media',
      null,
      'Luna Player 媒体文件',
    );
    await _setString(
      r'HKCU\Software\Classes\LunaPlayer.Media\DefaultIcon',
      null,
      '$executable,0',
    );
    await _setString(
      r'HKCU\Software\Classes\LunaPlayer.Media\shell\open\command',
      null,
      openCommand,
    );
    await _setString(
      r'HKCU\Software\Classes\Applications\LunaPlayer.exe\shell\open\command',
      null,
      openCommand,
    );
    await _setString(
      r'HKCU\Software\Classes\Applications\LunaPlayer.exe',
      'FriendlyAppName',
      'Luna Player',
    );

    for (final extension in supportedMediaExtensions) {
      if (extensions.contains(extension)) {
        await _setString(
          'HKCU\\Software\\Classes\\.$extension\\OpenWithProgids',
          _progId,
          '',
        );
        await _setString(
          'HKCU\\Software\\Classes\\.$extension\\OpenWithList\\LunaPlayer.exe',
          null,
          'Luna Player',
        );
        await _setString('$_applicationKey\\SupportedTypes', '.$extension', '');
      } else {
        await _deleteValue(
          'HKCU\\Software\\Classes\\.$extension\\OpenWithProgids',
          _progId,
        );
        await _deleteKey(
          'HKCU\\Software\\Classes\\.$extension\\OpenWithList\\LunaPlayer.exe',
        );
        await _deleteValue('$_applicationKey\\SupportedTypes', '.$extension');
      }
    }
    await _notifyShell();
  }

  Future<void> _setString(
    String key,
    String? valueName,
    String value, {
    String type = 'REG_SZ',
  }) async {
    final args = <String>['add', key];
    if (valueName == null) {
      args.add('/ve');
    } else {
      args.addAll(['/v', valueName]);
    }
    args.addAll(['/t', type, '/d', value, '/f']);
    final result = await Process.run('reg.exe', args);
    if (result.exitCode != 0) {
      throw StateError('注册表写入失败：$key');
    }
  }

  Future<void> _deleteValue(String key, String valueName) async {
    await Process.run('reg.exe', ['delete', key, '/v', valueName, '/f']);
  }

  Future<void> _deleteKey(String key) async {
    await Process.run('reg.exe', ['delete', key, '/f']);
  }

  Future<void> _notifyShell() async {
    try {
      await Process.run('ie4uinit.exe', ['-show']);
    } catch (_) {
      // Windows refreshes file associations eventually even without the hint.
    }
  }
}
