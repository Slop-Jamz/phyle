import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import 'android_bridge.dart';
import 'mac_bridge.dart';

enum Sound { request, done }

/// For tests: hears of every sound, and whether the system took it.
void Function(Sound sound, bool ok)? onSound;

/// Plays a short chime. Never fails: a missing speaker is not an error.
Future<void> playSound(Sound sound) async {
  final asset = 'assets/${sound.name}.wav';
  var ok = false;
  try {
    if (Platform.isAndroid) {
      ok = await AndroidBridge.playSound(asset) ?? false;
    } else if (Platform.isMacOS) {
      final data = await rootBundle.load(asset);
      ok = await MacBridge.playSound(data.buffer.asUint8List()) ?? false;
    } else if (Platform.isWindows) {
      ok = playOnWindows(asset);
    }
  } catch (_) {}
  onSound?.call(sound, ok);
}

/// Whether Windows accepted the sound.
bool playOnWindows(String asset) {
  const async = 0x1, noDefault = 0x2, fileName = 0x20000;
  final play = DynamicLibrary.open('winmm.dll')
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, IntPtr, Uint32),
        int Function(Pointer<Utf16>, int, int)
      >('PlaySoundW');
  final folder = File(Platform.resolvedExecutable).parent.path;
  final path = '$folder\\data\\flutter_assets\\${asset.replaceAll('/', r'\')}'
      .toNativeUtf16();
  try {
    return play(path, 0, async | noDefault | fileName) != 0;
  } finally {
    malloc.free(path);
  }
}
