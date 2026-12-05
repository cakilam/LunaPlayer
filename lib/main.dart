import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  final window = WindowManager.instance.getCurrent();
  if (window != null) {
    window
      ..title = 'Luna Player'
      ..titleBarStyle = TitleBarStyle.hidden
      ..minimumSize = const Size(900, 580).toNative()
      ..setSize(const Size(1280, 800).toNative(), false)
      ..center()
      ..show()
      ..focus();
  }

  final initialSource = args.where((argument) {
    return !argument.startsWith('-');
  }).firstOrNull;

  runApp(LunaApp(initialSource: initialSource));
}
