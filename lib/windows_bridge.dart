import 'dart:io';

import 'package:flutter/services.dart';

/// The few things Phyle needs from Windows itself (see flutter_window.cpp).
/// Every call is a harmless no-op on other platforms.
class WindowsBridge {
  static const _channel = MethodChannel('app.phyle/windows');

  /// Files and folders chosen in File Explorer, now and from here on.
  static Future<void> listenForFiles(void Function(List<String>) onFiles) {
    if (!Platform.isWindows) return Future.value();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'files') onFiles((call.arguments as List).cast());
    });
    return _call<void>('ready');
  }

  /// Start hidden with Windows, and stay by the clock when closed.
  static Future<void> setLaunchAtLogin(bool on) =>
      _call<void>('setLaunchAtLogin', on);

  static Future<void> setExplorerMenu(bool on) =>
      _call<void>('setExplorerMenu', on);

  /// Someone has to answer: show the window, or flash it if it is open
  /// behind others.
  static Future<void> attention() => _call<void>('attention');

  /// A message by the clock, only while the window is hidden.
  static Future<void> notify(String text) => _call<void>('notify', text);

  /// Opens the folder of a file, with the file selected.
  static Future<void> reveal(String path) => _call<void>('reveal', path);

  static Future<T?> _call<T>(String method, [Object? arguments]) async {
    if (!Platform.isWindows) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
