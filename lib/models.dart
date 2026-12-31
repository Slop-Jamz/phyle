import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';
import 'dart:typed_data';

/// Text up to this size is shown on the other device; longer text arrives
/// as a file instead.
const int maxTextBytes = 1024 * 1024;

/// A file queued to send (a real path on disk; never loaded into memory),
/// or text typed or pasted into the text box.
class QueuedFile {
  const QueuedFile({
    required this.path,
    required this.name,
    required this.size,
    this.folderPath,
  }) : textBytes = null;

  QueuedFile._text(Uint8List bytes)
    : path = '',
      name = 'Text.txt',
      size = bytes.length,
      folderPath = null,
      textBytes = bytes;

  factory QueuedFile.text(String text) => QueuedFile._text(utf8.encode(text));

  final Uint8List? textBytes;
  bool get isText => textBytes != null;

  final String path;
  final String name;
  final int size;

  /// Where it belongs when it is part of a folder: "Trip/day 1/a.jpg".
  final String? folderPath;

  OfferedFile get offered =>
      OfferedFile(name: name, size: size, isText: isText, path: folderPath);

  /// Versions before 0.7 ignore 'path' and save the files without folders.
  /// Versions before 0.4 ignore 'text' and save Text.txt.
  Map<String, dynamic> toWire() => {
    'name': name,
    'size': size,
    if (isText && size <= maxTextBytes) 'text': true,
    'path': ?folderPath,
  };
}

/// A file a peer wants to send us, as announced on the data channel.
class OfferedFile {
  const OfferedFile({
    required this.name,
    required this.size,
    this.isText = false,
    this.path,
  });

  factory OfferedFile.fromWire(Map<String, dynamic> json) => OfferedFile(
    name: json['name'] as String? ?? 'file',
    size: (json['size'] as num?)?.toInt() ?? 0,
    isText:
        json['text'] == true &&
        ((json['size'] as num?)?.toInt() ?? 0) <= maxTextBytes,
    path: safeFolderPath(json['path']),
  );

  final String name;
  final int size;

  /// Text to show, rather than a file to save.
  final bool isText;

  /// "Trip/day 1/a.jpg" for a file in a folder; checked, never leaves it.
  final String? path;
}

/// A relative path from a peer with every part made safe, or null when it
/// does not name a file inside a folder.
String? safeFolderPath(Object? path) {
  if (path is! String) return null;
  final parts = path.split('/');
  if (parts.length < 2 || parts.length > 40) return null;
  for (final part in parts) {
    if (part.isEmpty || part == '.' || part == '..') return null;
  }
  return parts.map(safeFileName).join('/');
}

/// "2 files", "text" or "1 file and text".
String describeItems(int files, int texts) => [
  if (files > 0) '$files file${files == 1 ? '' : 's'}',
  if (texts > 0) 'text',
].join(' and ');

/// A Phyle device found on the local network.
class NearbyDevice {
  const NearbyDevice({
    required this.name,
    required this.host,
    required this.port,
    this.platform = '',
  });

  /// Display name the peer broadcasts (e.g. "Logan's PC").
  final String name;

  /// LAN address of its signaling server.
  final String host;
  final int port;

  /// 'windows' | 'macos' | 'android' | 'ios' | '' if unknown.
  final String platform;

  String get id => '$host:$port';

  @override
  bool operator ==(Object other) => other is NearbyDevice && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

enum TransferDirection { sent, received }

class HistoryEntry {
  const HistoryEntry({
    required this.fileName,
    required this.size,
    required this.peerName,
    required this.direction,
    required this.at,
    this.savedPath,
    this.text,
    this.folder,
  });

  factory HistoryEntry.fromJson(Map<String, dynamic> json) => HistoryEntry(
    fileName: json['fileName'] as String? ?? 'file',
    size: (json['size'] as num?)?.toInt() ?? 0,
    peerName: json['peerName'] as String? ?? 'Unknown',
    direction: json['direction'] == 'received'
        ? TransferDirection.received
        : TransferDirection.sent,
    at: DateTime.tryParse(json['at'] as String? ?? '') ?? DateTime.now(),
    savedPath: json['savedPath'] as String?,
  );

  final String fileName;
  final int size;
  final String peerName;
  final TransferDirection direction;
  final DateTime at;
  final String? savedPath;

  /// The folder it was sent in, until the history groups it.
  final String? folder;

  /// Text that just arrived. Never written to disk with the history.
  final String? text;

  Map<String, dynamic> toJson() => {
    'fileName': fileName,
    'size': size,
    'peerName': peerName,
    'direction': direction.name,
    'at': at.toIso8601String(),
    'savedPath': savedPath,
  };

  static String encodeList(List<HistoryEntry> entries) =>
      jsonEncode(entries.map((e) => e.toJson()).toList());

  static List<HistoryEntry> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map(
            (e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// Live progress for one transfer session (possibly several files).
class TransferProgress {
  const TransferProgress({
    required this.peerName,
    required this.fileName,
    required this.fileIndex,
    required this.fileCount,
    required this.bytesDone,
    required this.bytesTotal,
    required this.bytesPerSecond,
  });

  final String peerName;
  final String fileName;
  final int fileIndex; // 0-based
  final int fileCount;
  final int bytesDone; // across all files in the session
  final int bytesTotal;
  final double bytesPerSecond;

  double get fraction =>
      bytesTotal <= 0 ? 0 : (bytesDone / bytesTotal).clamp(0.0, 1.0);

  Duration? get eta {
    if (bytesPerSecond <= 0 || bytesDone >= bytesTotal) return null;
    return Duration(
      seconds: ((bytesTotal - bytesDone) / bytesPerSecond).ceil(),
    );
  }
}

/// Room codes look like ABCD-1234: 4 letters, dash, 4 digits.
/// Ambiguous letters (I, O) are excluded so codes survive being read aloud.
/// About 3.3 billion combinations: codes are also the pairing key.
class RoomCode {
  static const String _letters = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
  static final Random _random = Random.secure();

  static String generate() {
    final letters = List.generate(
      4,
      (_) => _letters[_random.nextInt(_letters.length)],
    ).join();
    final digits = List.generate(4, (_) => _random.nextInt(10)).join();
    return '$letters-$digits';
  }

  /// Normalizes user input ("abcd1234", " abcd 1234 ") to "ABCD-1234",
  /// or returns null if it cannot be a code.
  static String? normalize(String input) {
    final cleaned = input.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (!RegExp(r'^[A-Z]{4}[0-9]{4}$').hasMatch(cleaned)) return null;
    return '${cleaned.substring(0, 4)}-${cleaned.substring(4)}';
  }
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
}

String formatSpeed(double bytesPerSecond) =>
    '${formatBytes(bytesPerSecond.round())}/s';

String formatEta(Duration? eta) {
  if (eta == null) return '';
  if (eta.inSeconds < 60) return '${eta.inSeconds}s left';
  if (eta.inMinutes < 60) {
    return '${eta.inMinutes}m ${eta.inSeconds % 60}s left';
  }
  return '${eta.inHours}h ${eta.inMinutes % 60}m left';
}

/// Strips any directory components a peer might sneak into a file name.
String safeFileName(String name) {
  var base = name.split(RegExp(r'[/\\]')).last.trim();
  if (Platform.isWindows) base = _safeOnWindows(base);
  return base.isEmpty || base == '.' || base == '..' ? 'file' : base;
}

/// Phones and Macs allow names that Windows does not.
String _safeOnWindows(String name) {
  final safe = name
      .replaceAll(RegExp(r'[<>:"|?*\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'[. ]+$'), '');
  final device = RegExp(
    r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)',
    caseSensitive: false,
  );
  return device.hasMatch(safe) ? '_$safe' : safe;
}
