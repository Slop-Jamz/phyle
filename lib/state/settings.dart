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

/// A device whose files are accepted without asking.
class TrustedDevice {
  const TrustedDevice({required this.key, required this.name});

  final String key; // proves who it is; see DeviceIdentity
  final String name; // only for showing
}

/// Which colours to use.
enum Look { system, light, dark }

class Settings {
  const Settings({
    this.saveLocation,
    this.sounds = true,
    this.sendLimit = const SpeedLimit(),
    this.receiveLimit = const SpeedLimit(),
    this.autoAccept = true,
    this.trusted = const [],
    this.launchAtLogin = false,
    this.explorerMenu = false,
    this.look = Look.system,
  });

  /// Null for the usual Downloads/Phyle.
  final SaveLocation? saveLocation;
  final bool sounds;
  final SpeedLimit sendLimit;
  final SpeedLimit receiveLimit;

  /// Pauses [trusted] without forgetting it.
  final bool autoAccept;
  final List<TrustedDevice> trusted;

  // Windows only.
  final bool launchAtLogin;
  final bool explorerMenu;

  final Look look;

  bool trusts(String? key) =>
      key != null && autoAccept && trusted.any((d) => d.key == key);

  Settings copyWith({
    SaveLocation? Function()? saveLocation,
    bool? sounds,
    SpeedLimit? sendLimit,
    SpeedLimit? receiveLimit,
    bool? autoAccept,
    List<TrustedDevice>? trusted,
    bool? launchAtLogin,
    bool? explorerMenu,
    Look? look,
  }) => Settings(
    saveLocation: saveLocation == null ? this.saveLocation : saveLocation(),
    sounds: sounds ?? this.sounds,
    sendLimit: sendLimit ?? this.sendLimit,
    receiveLimit: receiveLimit ?? this.receiveLimit,
    autoAccept: autoAccept ?? this.autoAccept,
    trusted: trusted ?? this.trusted,
    launchAtLogin: launchAtLogin ?? this.launchAtLogin,
    explorerMenu: explorerMenu ?? this.explorerMenu,
    look: look ?? this.look,
  );

  String encode() => jsonEncode({
    'saveLocation': ?saveLocation?.toJson(),
    'sounds': sounds,
    'sendLimit': sendLimit.toJson(),
    'receiveLimit': receiveLimit.toJson(),
    'autoAccept': autoAccept,
    'trusted': [
      for (final d in trusted) {'key': d.key, 'name': d.name},
    ],
    'launchAtLogin': launchAtLogin,
    'explorerMenu': explorerMenu,
    'look': look.name,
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
        autoAccept: json['autoAccept'] as bool? ?? true,
        trusted: [
          for (final d in json['trusted'] as List<dynamic>? ?? const [])
            TrustedDevice(key: d['key'] as String, name: d['name'] as String),
        ],
        launchAtLogin: json['launchAtLogin'] as bool? ?? false,
        explorerMenu: json['explorerMenu'] as bool? ?? false,
        look: Look.values.asNameMap()[json['look']] ?? Look.system,
      );
    } catch (_) {
      return const Settings();
    }
  }
}
