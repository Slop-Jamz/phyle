import '../models.dart';

/// Nearby discovery, behind an interface so the mDNS implementation can
/// be swapped (or disabled per-platform) without touching the UI.
///
/// A device that is ready to receive advertises itself; a device that
/// wants to send browses and shows what it finds. Discovery only finds
/// the peer's LAN signaling address — the transfer itself is WebRTC.
abstract class NearbyDiscovery {
  /// Current nearby devices, emitted whenever the set changes.
  Stream<List<NearbyDevice>> get devices;

  /// Start browsing for nearby Phyle devices.
  Future<void> startBrowsing();

  /// Advertise this device as ready to receive on [port].
  Future<void> startAdvertising({
    required String deviceName,
    required String platform,
    required int port,
  });

  Future<void> stopAdvertising();

  Future<void> dispose();
}
