import 'dart:convert';

/// A folder the user picked for received files.
class SaveLocation {
  const SaveLocation({required this.label, this.path, this.token});

  /// What the user sees: the path, or the folder's name on Android.
  final String label;

  /// Null on Android, where folders are not reachable by path.
  final String? path;

  /// What Android and macOS need to use the folder after a restart.
  final String? token;

  Map<String, dynamic> toJson() => {
    'label': label,
    'path': ?path,
    'token': ?token,
  };

  static SaveLocation fromJson(Map<String, dynamic> json) => SaveLocation(
    label: json['label'] as String,
    path: json['path'] as String?,
    token: json['token'] as String?,
  );
}

/// A speed limit in megabits per second, which keeps its number while off.
class SpeedLimit {
  const SpeedLimit({this.mbps = 50, this.on = false});

  static const max = 100000;

  final int mbps;
  final bool on;

  /// Null when off.
  int? get bytesPerSecond => on ? mbps * 125000 : null;

  Map<String, dynamic> toJson() => {'mbps': mbps, 'on': on};

  static SpeedLimit fromJson(Object? json) => json is Map
      ? SpeedLimit(
          mbps: (json['mbps'] as num).toInt().clamp(1, max),
          on: json['on'] as bool,
        )
      : const SpeedLimit();
}

class Settings {
  const Settings({
    this.saveLocation,
    this.sounds = true,
    this.sendLimit = const SpeedLimit(),
    this.receiveLimit = const SpeedLimit(),
  });

  /// Null for the usual Downloads/Phyle.
  final SaveLocation? saveLocation;
  final bool sounds;
  final SpeedLimit sendLimit;
  final SpeedLimit receiveLimit;

  Settings copyWith({
    SaveLocation? Function()? saveLocation,
    bool? sounds,
    SpeedLimit? sendLimit,
    SpeedLimit? receiveLimit,
  }) => Settings(
    saveLocation: saveLocation == null ? this.saveLocation : saveLocation(),
    sounds: sounds ?? this.sounds,
    sendLimit: sendLimit ?? this.sendLimit,
    receiveLimit: receiveLimit ?? this.receiveLimit,
  );

  String encode() => jsonEncode({
    'saveLocation': ?saveLocation?.toJson(),
    'sounds': sounds,
    'sendLimit': sendLimit.toJson(),
    'receiveLimit': receiveLimit.toJson(),
  });

  /// Damaged or missing settings are the defaults.
  static Settings decode(String? text) {
    if (text == null) return const Settings();
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      final location = json['saveLocation'] as Map<String, dynamic>?;
      return Settings(
        saveLocation: location == null ? null : SaveLocation.fromJson(location),
        sounds: json['sounds'] as bool? ?? true,
        sendLimit: SpeedLimit.fromJson(json['sendLimit']),
        receiveLimit: SpeedLimit.fromJson(json['receiveLimit']),
      );
    } catch (_) {
      return const Settings();
    }
  }
}
