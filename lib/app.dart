import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'screens/player_screen.dart';
import 'theme/luma_theme.dart';

class LunaApp extends StatefulWidget {
  const LunaApp({super.key, this.initialSource});

  final String? initialSource;

  @override
  State<LunaApp> createState() => _LunaAppState();
}

class _LunaAppState extends State<LunaApp> {
  static const _windowChannel = MethodChannel('luna_player/window');

  bool _lightTheme = true;

  @override
  void initState() {
    super.initState();
    _applyTitleBarColors(_lightTheme);
  }

  Future<void> _applyTitleBarColors(bool lightTheme) async {
    try {
      await _windowChannel.invokeMethod<void>('setDarkMode', !lightTheme);
    } on PlatformException {
      // The app still switches themes if the native runner cannot respond.
    }
  }

  void _toggleTheme() {
    final next = !_lightTheme;
    setState(() => _lightTheme = next);
    _applyTitleBarColors(next);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Luna Player',
      debugShowCheckedModeBanner: false,
      theme: _lightTheme ? LumaTheme.light : LumaTheme.dark,
      themeAnimationDuration: const Duration(milliseconds: 220),
      home: PlayerScreen(
        initialSource: widget.initialSource,
        lightTheme: _lightTheme,
        onToggleTheme: _toggleTheme,
      ),
    );
  }
}
