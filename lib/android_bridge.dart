import 'dart:io';

import 'package:flutter/services.dart';

/// The few things Phyle needs from Android itself (see MainActivity.kt).
/// Every call is a harmless no-op on other platforms.
class AndroidBridge {
  static const _channel = MethodChannel('app.phyle/android');

  /// The phone's own name, e.g. "Pixel 9". Null elsewhere.
  static Future<String?> deviceName() => _call('deviceName');

  /// Moves a finished file into the public Downloads/Phyle folder, where the
  /// user can find it, or into [folder] from [chooseFolder]. Returns the new
  /// path, or null if it stayed put.
  static Future<String?> publishDownload(
    String path,
    String name, {
    String? folder,
    String? subfolder,
  }) => _call('publishDownload', {
    'path': path,
    'name': name,
    'folder': ?folder,
    'subfolder': ?subfolder,
  });

  /// Lets the user pick a folder: its `uri` and `label`, or null.
  static Future<Map<String, String>?> chooseFolder() async =>
      (await _call<Map<Object?, Object?>>('chooseFolder'))?.cast();

  /// Asks Android to put a widget on the home screen: "all" or "receive".
  /// Not true if the home screen cannot do that.
  static Future<bool?> addWidget(String which) => _call('addWidget', which);

  /// What other apps share with Phyle: a `text`, or `paths` of copies. From
  /// Phyle's widgets: `open`, naming the button.
  /// [onShared] also runs for things shared later.
  static Future<void> listenForShared(
    void Function(Map<Object?, Object?>) onShared,
  ) {
    if (!Platform.isAndroid) return Future.value();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') onShared(call.arguments as Map);
    });
    return _call<void>('ready');
  }

  /// Whether it plays.
  static Future<bool?> playSound(String asset) => _call('playSound', asset);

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
