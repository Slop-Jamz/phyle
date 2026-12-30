import 'dart:io';

import 'package:flutter/services.dart';

/// The few things Phyle needs from Android itself (see MainActivity.kt).
/// Every call is a harmless no-op on other platforms.
class AndroidBridge {
  static const _channel = MethodChannel('app.phyle/android');

  /// The phone's own name, e.g. "Pixel 9". Null elsewhere.
  static Future<String?> deviceName() => _call('deviceName');

  /// Moves a finished file into the public Downloads/Phyle folder, where the
  /// user can find it. Returns the new path, or null if it stayed put.
  static Future<String?> publishDownload(String path, String name) =>
      _call('publishDownload', {'path': path, 'name': name});

  /// Android pauses apps when the screen turns off, which would break a
  /// running transfer.
  static Future<void> keepScreenOn(bool on) =>
      _call<void>('keepScreenOn', {'on': on});

  static Future<T?> _call<T>(String method, [Object? arguments]) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
