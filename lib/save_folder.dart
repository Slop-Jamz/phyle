import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';

import 'android_bridge.dart';
import 'mac_bridge.dart';
import 'state/settings.dart';

const defaultSaveLabel = 'Downloads/Phyle';

/// Asks the user for a folder. Null if they backed out.
Future<SaveLocation?> chooseSaveLocation() async {
  if (Platform.isAndroid) {
    final picked = await AndroidBridge.chooseFolder();
    return picked == null
        ? null
        : SaveLocation(label: picked['label']!, token: picked['uri']);
  }
  final path = await FilePicker.platform.getDirectoryPath(
    dialogTitle: 'Save received files to',
  );
  if (path == null) return null;
  return SaveLocation(
    label: path,
    path: path,
    token: await MacBridge.bookmark(path),
  );
}

/// The folder, if files can really be written there right now. Not for
/// Android, where finished files are handed over instead.
Future<Directory?> openSaveLocation(SaveLocation location) async {
  final token = location.token;
  final path =
      (token == null ? null : await MacBridge.openBookmark(token)) ??
      location.path;
  if (path == null) return null;
  final dir = Directory(path);
  final probe = File(
    '$path${Platform.pathSeparator}.phyle-${Random().nextInt(1 << 32)}',
  );
  try {
    // A folder that is gone may be an unplugged drive: do not recreate it.
    if (!await dir.exists()) return null;
    await probe.create(exclusive: true);
    await probe.delete();
    return dir;
  } catch (_) {
    return null;
  }
}
