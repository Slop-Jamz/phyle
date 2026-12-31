import 'dart:io';

import 'package:flutter/services.dart';

/// The few things Phyle needs from macOS itself (see MainFlutterWindow.swift).
/// Every call is a harmless no-op on other platforms.
class MacBridge {
  static const _channel = MethodChannel('app.phyle/mac');

  /// A token that lets the sandboxed app use a folder the user picked again
  /// after a restart.
  static Future<String?> bookmark(String path) => _call('bookmark', path);

  /// Regains access to a folder; returns where it is now.
  static Future<String?> openBookmark(String token) =>
      _call('openBookmark', token);

  static Future<bool?> playSound(Uint8List wav) => _call('playSound', wav);

  /// Shows a file in Finder.
  static Future<void> reveal(String path) => _call<void>('reveal', path);

  static Future<T?> _call<T>(String method, [Object? arguments]) async {
    if (!Platform.isMacOS) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
