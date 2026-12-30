import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:bonsoir/bonsoir.dart' as bonsoir;

import '../config.dart';
import '../models.dart';
import 'discovery.dart';

/// mDNS/Bonjour implementation via the bonsoir package
/// (Apple Bonjour on iOS/macOS, Android NSD, Windows mDNS).
///
/// Honest limitations:
///  - iOS/macOS need the Local Network permission + NSBonjourServices
///    entry (already in ios/Runner/Info.plist); the user can deny it,
///    in which case Nearby simply finds nothing and the code path is
///    the fallback.
///  - Some networks (guest Wi-Fi, AP isolation, VPNs) block mDNS.
///    Again: code path still works.
///  - Android emulators generally cannot discover real LAN services.
class BonsoirDiscovery implements NearbyDiscovery {
  BonsoirDiscovery({required this.ownDeviceName});

  /// Marks our own advertisement. Names are not unique: two phones of the
  /// same model must still see each other.
  final String _instanceId = List.generate(
    12,
    (_) => Random().nextInt(16).toRadixString(16),
  ).join();

  /// Filters out ourselves for peers too old to send an id.
  String ownDeviceName;

  final StreamController<List<NearbyDevice>> _devices =
      StreamController.broadcast();
  final Map<String, NearbyDevice> _found = {}; // by service name

  bonsoir.BonsoirDiscovery? _discovery;
  StreamSubscription<bonsoir.BonsoirDiscoveryEvent>? _discoverySub;
  bonsoir.BonsoirBroadcast? _broadcast;

  @override
  Stream<List<NearbyDevice>> get devices => _devices.stream;

  void _emit() {
    final list = _found.values.toSet().toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    if (!_devices.isClosed) _devices.add(list);
  }

  @override
  Future<void> startBrowsing() async {
    if (_discovery != null) return;
    final discovery = bonsoir.BonsoirDiscovery(type: PhyleConfig.serviceType);
    _discovery = discovery;
    await discovery.initialize();
    _discoverySub = discovery.eventStream?.listen((event) {
      switch (event) {
        case bonsoir.BonsoirDiscoveryServiceFoundEvent(:final service):
          // Found but not resolved yet (no address): ask to resolve.
          discovery.serviceResolver.resolveService(service);
        case bonsoir.BonsoirDiscoveryServiceResolvedEvent(:final service) ||
            bonsoir.BonsoirDiscoveryServiceUpdatedEvent(:final service):
          final id = service.attributes['id'];
          final name = service.attributes['name'] ?? service.name;
          if (id == null ? name == ownDeviceName : id == _instanceId) break;
          // Our LAN server is IPv4; Android may list IPv6 addresses first.
          final host =
              service.hostAddresses
                  .where(
                    (a) =>
                        InternetAddress.tryParse(a)?.type ==
                        InternetAddressType.IPv4,
                  )
                  .firstOrNull ??
              service.hostAddress ??
              service.hostname;
          if (host != null && host.isNotEmpty) {
            final device = NearbyDevice(
              name: name,
              host: host,
              port: service.port,
              platform: service.attributes['platform'] ?? '',
            );
            _found[service.name] = device;
            _emit();
          }
        case bonsoir.BonsoirDiscoveryServiceLostEvent(:final service):
          _found.removeWhere(
            (key, d) =>
                key == service.name || d.name == service.attributes['name'],
          );
          _emit();
        default:
          break;
      }
    });
    await discovery.start();
  }

  @override
  Future<void> startAdvertising({
    required String deviceName,
    required String platform,
    required int port,
  }) async {
    ownDeviceName = deviceName;
    await stopAdvertising();
    final service = bonsoir.BonsoirService(
      name: deviceName,
      type: PhyleConfig.serviceType,
      port: port,
      attributes: {'name': deviceName, 'platform': platform, 'id': _instanceId},
    );
    final broadcast = bonsoir.BonsoirBroadcast(service: service);
    _broadcast = broadcast;
    await broadcast.initialize();
    await broadcast.start();
  }

  @override
  Future<void> stopAdvertising() async {
    await _broadcast?.stop();
    _broadcast = null;
  }

  @override
  Future<void> dispose() async {
    await stopAdvertising();
    await _discoverySub?.cancel();
    await _discovery?.stop();
    _discovery = null;
    await _devices.close();
  }
}
