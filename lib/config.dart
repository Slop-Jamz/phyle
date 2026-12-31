/// Phyle configuration. Nothing here needs changing for Phyle to work.
library;

class PhyleConfig {
  /// Free public MQTT brokers where two devices with the same code find each
  /// other (see signaling/auto_signaling.dart). All are used at once; one
  /// that both devices can reach is enough. They only ever carry encrypted
  /// introductions, never files.
  static const List<String> brokers = [
    'wss://broker.emqx.io:8084/mqtt',
    'wss://broker.hivemq.com:8884/mqtt',
    'wss://test.mosquitto.org:8081/mqtt',
  ];

  /// Shown when a web browser reports why it could not connect.
  /// Keep in step with pubspec.yaml (a test checks).
  static const String version = '2.0.1';

  /// Optional: use your own relay (see relay/README.md) instead of the
  /// public brokers. Both devices need a build with the same setting:
  /// `flutter build windows --dart-define=PHYLE_RELAY=wss://...`
  static const String ownRelay = String.fromEnvironment('PHYLE_RELAY');

  /// The page that sends files from a web browser (source: docs/). The code
  /// goes after the #, which browsers never send to the web server.
  static const String webSender = 'https://slop-jamz.github.io/phyle/';

  static const String privacyPage = '${webSender}privacy.html';

  /// Null when using an own relay: the page only knows the public brokers.
  static String? webLink(String code) =>
      ownRelay.isEmpty ? '$webSender#$code' : null;

  /// Opens the same page to receive from this device instead.
  static String? webReceiveLink(String code) =>
      ownRelay.isEmpty ? '$webSender#get=$code' : null;

  /// Browsers keep a download in memory until it is saved, so transfers to
  /// one are capped. Keep in step with MAX_DOWNLOAD in docs/phyle.js.
  static const int maxBrowserBytes = 500 * 1024 * 1024;

  /// STUN servers for NAT traversal on the code path. STUN only tells a
  /// peer its own public address; it never sees file data.
  /// NOTE: there is deliberately no TURN server in v1 (see README —
  /// hostile NATs / CGNAT may fail to connect directly).
  static const List<Map<String, dynamic>> iceServers = [
    {
      'urls': ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302'],
    },
  ];

  /// mDNS service type broadcast/browsed for Nearby discovery.
  static const String serviceType = '_phyle._tcp';

  /// Port of the LAN signaling server a receiving device listens on.
  /// Nearby senders connect straight to it — no relay, no code.
  static const int lanSignalingPort = 53317;

  /// Data-channel chunk size: the largest message WebRTC allows. Measured
  /// well over 50% faster than 64 KiB chunks. Receivers accept any size.
  static const int chunkSize = 256 * 1024;

  /// Pause sending while more than this is queued in the data channel.
  static const int maxBufferedBytes = 4 * 1024 * 1024;

  /// How long to wait for a peer / data channel before giving up.
  static const Duration connectTimeout = Duration(seconds: 45);
}
