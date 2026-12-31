import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../android_background.dart';
import '../android_bridge.dart';
import '../config.dart';
import '../file_groups.dart';
import '../discovery/bonsoir_discovery.dart';
import '../discovery/discovery.dart';
import '../models.dart';
import '../save_folder.dart';
import '../signaling/auto_signaling.dart';
import '../signaling/lan_signaling.dart';
import '../signaling/relay_signaling.dart';
import '../signaling/signaling_channel.dart';
import '../sounds.dart';
import '../transfer/identity.dart';
import '../transfer/peer_session.dart';
import '../transfer/transfer_engine.dart';
import '../windows_bridge.dart';
import 'settings.dart';

enum SessionPhase {
  idle,
  connecting,
  waitingForPeer,
  transferring,
  done,
  error,
}

/// What is being sent or received, for showing it.
class TransferInfo {
  const TransferInfo({
    required this.sending,
    required this.peer,
    required this.summary,
    this.savedPath,
  });

  final bool sending;
  final String peer;
  final String summary; // "2 files · 8.4 MB"

  /// One of the received files, once they are saved.
  final String? savedPath;
}

/// App-wide state and orchestration. Plain ChangeNotifier — no state
/// management package needed at this size.
///
/// Receiving model: tapping "Ready to receive" (or opening the Receive
/// tab) starts BOTH paths at once — a room code on the relay and a LAN
/// advertisement for Nearby. Whichever peer connects first wins; the
/// other path is torn down for that session.
/// What Phyle was opened for: files or text from another app, or a button on
/// a widget.
class Handed {
  const Handed({this.paths = const [], this.text, this.open});

  /// "send", "paste" or "receive".
  final String? open;

  final List<String> paths;
  final String? text;
}

class PhyleController extends ChangeNotifier {
  PhyleController() {
    _discovery = BonsoirDiscovery(ownDeviceName: deviceName);
    _nearbySub = _discovery.devices.listen((devices) {
      nearbyDevices = devices;
      notifyListeners();
    });
  }

  late final NearbyDiscovery _discovery;
  late final StreamSubscription<List<NearbyDevice>> _nearbySub;

  String deviceName = _defaultDeviceName();
  List<NearbyDevice> nearbyDevices = [];
  List<HistoryEntry> history = [];
  Settings settings = const Settings();

  /// Things to send from File Explorer or Android's Share menu.
  final StreamController<Handed> handed = StreamController();

  DeviceIdentity? _identity;

  /// Where the offered files go, when that is not the usual folder.
  SaveLocation? offerLocation;

  SaveLocation? get saveLocation => offerLocation ?? settings.saveLocation;
  String get saveLabel => saveLocation?.label ?? defaultSaveLabel;

  static const declined = 'Transfer declined.';

  AndroidBackground? _background;

  /// Whether the Receive screen is the one in view.
  bool receiveOpen = false;

  // Receive side
  String? roomCode;
  bool get isReceiving => roomCode != null;
  LanSignalingServer? _lanServer;
  StreamSubscription<JsonSocketChannel>? _lanPeerSub;
  JsonSocketChannel? _relayHost;

  // Sending to a web browser: the code in the QR code on the Send screen.
  String? shareCode;
  JsonSocketChannel? _shareHost;

  // Active session (either direction)
  SessionPhase phase = SessionPhase.idle;
  TransferProgress? progress;

  /// The running or last transfer. Null until the other side said what it
  /// has to send.
  TransferInfo? transfer;
  String? statusMessage;
  String? errorMessage;
  IncomingOffer? pendingOffer;

  /// Text that just arrived, until the app has shown it.
  HistoryEntry? receivedText;
  Completer<bool>? _offerDecision;
  bool _cancelRequested = false;
  PeerSession? _activeSession;

  static String _defaultDeviceName() {
    final host = Platform.localHostname.trim();
    if (host.isNotEmpty && host != 'localhost') return host;
    return switch (Platform.operatingSystem) {
      'windows' => 'Windows PC',
      'macos' => 'Mac',
      'android' => 'Android phone',
      'ios' => 'iPhone',
      _ => 'Phyle device',
    };
  }

  static String get platformName => Platform.operatingSystem;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    deviceName =
        prefs.getString('deviceName') ??
        await AndroidBridge.deviceName() ??
        deviceName;
    history = HistoryEntry.decodeList(prefs.getString('history'));
    settings = Settings.decode(prefs.getString('settings'));
    notifyListeners();
    unawaited(_connectToSystem());
    try {
      var seed = prefs.getString('identity');
      if (seed == null) {
        seed = await DeviceIdentity.newSeed();
        await prefs.setString('identity', seed);
      }
      _identity = await DeviceIdentity.fromSeed(seed);
    } catch (_) {
      // Sending still works; the other device just has to ask.
    }
    // Browsing is cheap and makes Nearby feel instant on the Send tab.
    try {
      await _discovery.startBrowsing();
    } catch (_) {
      // mDNS unavailable (permission denied, odd network): Nearby just
      // stays empty; the code path is unaffected.
    }
  }

  Future<void> _connectToSystem() async {
    // Again at every start: the app may have been moved.
    if (settings.launchAtLogin) await WindowsBridge.setLaunchAtLogin(true);
    if (settings.explorerMenu) await WindowsBridge.setExplorerMenu(true);
    await WindowsBridge.listenForFiles(
      (paths) => handed.add(Handed(paths: paths)),
    );
    if (Platform.isAndroid) _background = AndroidBackground(this)..start();
    if (Platform.isWindows) {
      // Started hidden, the Receive screen may never be drawn.
      Timer(const Duration(seconds: 3), () {
        if (!isReceiving && phase == SessionPhase.idle) {
          unawaited(startReceiving());
        }
      });
    }
    await AndroidBridge.listenForShared(
      (shared) => handed.add(
        Handed(
          paths: (shared['paths'] as List?)?.cast<String>() ?? const [],
          text: shared['text'] as String?,
          open: shared['open'] as String?,
        ),
      ),
    );
  }

  Future<void> setDeviceName(String name) async {
    deviceName = name.trim().isEmpty ? deviceName : name.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('deviceName', deviceName);
    notifyListeners();
    if (isReceiving) await startReceiving(); // re-advertise under new name
  }

  Future<void> updateSettings(Settings changed) async {
    final before = settings;
    settings = changed;
    notifyListeners();
    if (changed.launchAtLogin != before.launchAtLogin) {
      unawaited(WindowsBridge.setLaunchAtLogin(changed.launchAtLogin));
    }
    if (changed.explorerMenu != before.explorerMenu) {
      unawaited(WindowsBridge.setExplorerMenu(changed.explorerMenu));
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('settings', changed.encode());
  }

  /// Accepts what is offered now, and everything this device sends later.
  void alwaysAccept(IncomingOffer offer) {
    final key = offer.deviceKey;
    if (key == null) return;
    unawaited(
      updateSettings(
        settings.copyWith(
          autoAccept: true,
          trusted: [
            for (final d in settings.trusted)
              if (d.key != key) d,
            TrustedDevice(key: key, name: offer.peerName),
          ],
        ),
      ),
    );
  }

  /// Another folder for the files being offered, just this once.
  Future<void> chooseOfferLocation() async {
    final offer = pendingOffer;
    final chosen = await chooseSaveLocation();
    if (chosen == null || !identical(offer, pendingOffer)) return;
    offerLocation = chosen;
    notifyListeners();
  }

  void _play(Sound sound) {
    if (settings.sounds) unawaited(playSound(sound));
  }

  Future<void> _saveHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('history', HistoryEntry.encodeList(history));
  }

  Future<void> clearHistory() async {
    history = [];
    notifyListeners();
    await _saveHistory();
  }

  void _addHistory(List<HistoryEntry> files) {
    // A folder is one entry, however many files it holds.
    final entries = [
      ...files.where((f) => f.folder == null),
      for (final group in groupFiles(
        files
            .where((f) => f.folder != null)
            .map((f) => OfferedFile(name: '', size: f.size, path: f.folder)),
      ))
        HistoryEntry(
          fileName: group.label,
          size: group.size,
          peerName: files.first.peerName,
          direction: files.first.direction,
          at: files.first.at,
        ),
    ];
    history = [...entries.reversed, ...history].take(200).toList();
    notifyListeners();
    unawaited(_saveHistory());
  }

  // ------------------------------------------------------------------
  // Receiving
  // ------------------------------------------------------------------

  /// With [keepStatus], becomes visible again without hiding the result
  /// banner of the transfer that just ended.
  Future<void> startReceiving({bool keepStatus = false}) async {
    await stopReceiving();
    roomCode = RoomCode.generate();
    if (!keepStatus) {
      phase = SessionPhase.waitingForPeer;
      statusMessage = 'Waiting for a sender…';
      errorMessage = null;
    }
    notifyListeners();

    // Path 1: Nearby — LAN signaling server + mDNS advertisement.
    try {
      _lanServer = await LanSignalingServer.start(PhyleConfig.lanSignalingPort);
      _lanPeerSub = _lanServer!.peers.listen(_handleIncomingPeer);
      await _discovery.startAdvertising(
        deviceName: deviceName,
        platform: platformName,
        port: _lanServer!.port,
      );
    } catch (_) {
      // LAN path unavailable (port taken, permission): code path remains.
    }

    // Path 2: room code, for senders on other networks.
    final code = roomCode;
    if (code == null) return; // stopped meanwhile
    final host = PhyleConfig.ownRelay.isEmpty
        ? AutoSignaling.host(code)
        : RelaySignaling.host(code);
    _relayHost = host;
    unawaited(
      host.peerJoined
          .then((_) {
            if (identical(host, _relayHost)) _handleIncomingPeer(host);
          })
          .catchError((_) {}),
    );
  }

  Future<void> stopReceiving() async {
    roomCode = null;
    await _lanPeerSub?.cancel();
    _lanPeerSub = null;
    await _lanServer?.close();
    _lanServer = null;
    await _relayHost?.close();
    _relayHost = null;
    try {
      await _discovery.stopAdvertising();
    } catch (_) {}
    if (phase == SessionPhase.waitingForPeer) {
      phase = SessionPhase.idle;
      statusMessage = null;
    }
    notifyListeners();
  }

  Future<void> _handleIncomingPeer(JsonSocketChannel signaling) async {
    if (_activeSession != null) {
      await signaling.close(); // one transfer at a time in v1
      return;
    }
    // This peer wins; stop advertising/hosting for other senders.
    await _lanPeerSub?.cancel();
    _lanPeerSub = null;
    await _lanServer?.close();
    _lanServer = null;
    try {
      await _discovery.stopAdvertising();
    } catch (_) {}
    if (!identical(signaling, _relayHost)) {
      await _relayHost?.close();
    }
    _relayHost = null;
    roomCode = null;

    phase = SessionPhase.connecting;
    transfer = null;
    statusMessage = 'Connecting…';
    _cancelRequested = false;
    notifyListeners();
    unawaited(AndroidBridge.keepScreenOn(true));

    offerLocation = null;
    var fellBack = false;
    String? wanted;
    try {
      final session = await PeerSession.connectAsReceiver(signaling);
      _activeSession = session;
      phase = SessionPhase.transferring;
      statusMessage = 'Connected. Waiting for file details…';
      notifyListeners();
      final saved = await TransferEngine.receiveFiles(
        session: session,
        decide: (offer) {
          final texts = offer.files.where((f) => f.isText).length;
          transfer = TransferInfo(
            sending: false,
            peer: offer.peerName,
            summary:
                '${describeItems(offer.files.length - texts, texts)}'
                ' · ${formatBytes(offer.totalBytes)}',
          );
          if (settings.trusts(offer.deviceKey)) return Future.value(true);
          pendingOffer = offer;
          _play(Sound.request);
          unawaited(WindowsBridge.attention());
          _offerDecision = Completer<bool>();
          notifyListeners();
          return _offerDecision!.future;
        },
        onProgress: (p) {
          progress = p;
          notifyListeners();
        },
        isCancelled: () => _cancelRequested,
        location: () {
          wanted = saveLocation?.label;
          return saveLocation;
        },
        onFallback: () => fellBack = true,
        limit: settings.receiveLimit.bytesPerSecond,
      );
      pendingOffer = null;
      _addHistory(saved);
      final texts = saved.where((f) => f.text != null);
      receivedText = texts.firstOrNull;
      final asked = transfer;
      transfer = asked == null || saved.length == texts.length
          ? null // declined, or the text is shown by itself
          : TransferInfo(
              sending: false,
              peer: asked.peer,
              summary: asked.summary,
              savedPath: saved
                  .map((f) => f.savedPath)
                  .firstWhere((p) => p != null, orElse: () => null),
            );
      phase = SessionPhase.done;
      statusMessage = saved.isEmpty
          ? declined
          : 'Received ${describeItems(saved.length - texts.length, texts.length)}.'
                '${fellBack && saved.length > texts.length ? ' Saved in $defaultSaveLabel, because $wanted could not be used.' : ''}';
      if (saved.isNotEmpty) {
        _play(Sound.done);
        unawaited(
          texts.isEmpty
              ? WindowsBridge.notify(statusMessage!)
              : WindowsBridge.attention(),
        );
      }
    } catch (e) {
      phase = SessionPhase.error;
      errorMessage = _friendlyError(e);
    } finally {
      offerLocation = null;
      pendingOffer = null;
      await _activeSession?.close();
      _activeSession = null;
      progress = null;
      notifyListeners();
      unawaited(AndroidBridge.keepScreenOn(false));
      // Ready for the next sender, with a fresh code.
      await startReceiving(keepStatus: true);
    }
  }

  void answerOffer(bool accept) {
    final decision = _offerDecision;
    pendingOffer = null;
    notifyListeners();
    if (decision != null && !decision.isCompleted) {
      decision.complete(accept);
    }
  }

  // ------------------------------------------------------------------
  // Sending
  // ------------------------------------------------------------------

  Future<void> sendToNearby(NearbyDevice device, List<QueuedFile> files) async {
    await _send(
      files: files,
      peerName: device.name,
      connect: () => connectLanSignaling(device.host, device.port),
    );
  }

  Future<void> sendWithCode(String code, List<QueuedFile> files) async {
    await _send(
      files: files,
      peerName: 'Code $code',
      connect: () async => PhyleConfig.ownRelay.isEmpty
          ? await AutoSignaling.guest(code)
          : RelaySignaling.guest(code),
    );
  }

  /// Waits for a web browser to open the link with [shareCode], then sends
  /// what [outgoing] returns at that moment.
  Future<void> shareWithBrowser(List<QueuedFile> Function() outgoing) async {
    await stopSharing();
    final code = shareCode = RoomCode.generate();
    final host = _shareHost = AutoSignaling.host(code);
    notifyListeners();
    unawaited(
      host.peerJoined
          .then((_) async {
            if (!identical(host, _shareHost)) return;
            _shareHost = null;
            shareCode = null;
            final files = outgoing();
            final busy =
                phase == SessionPhase.connecting ||
                phase == SessionPhase.transferring;
            if (busy || !fitsBrowser(files)) {
              await host.close();
              notifyListeners();
              if (busy) return; // Leave the running transfer's status alone.
              phase = SessionPhase.error;
              errorMessage = 'Could not send. Show a new QR code to try again.';
              notifyListeners();
              return;
            }
            await _send(
              files: files,
              peerName: 'a web browser',
              connect: () async => host,
              open: PeerSession.connectAsReceiver,
            );
          })
          .catchError((_) {}),
    );
  }

  static bool fitsBrowser(List<QueuedFile> files) =>
      files.isNotEmpty &&
      files.fold<int>(0, (sum, f) => sum + f.size) <=
          PhyleConfig.maxBrowserBytes;

  Future<void> stopSharing() async {
    final host = _shareHost;
    _shareHost = null;
    shareCode = null;
    notifyListeners();
    await host?.close();
  }

  Future<void> _send({
    required List<QueuedFile> files,
    required String peerName,
    required Future<JsonSocketChannel> Function() connect,
    // The browser always makes the WebRTC offer, whichever way files go.
    Future<PeerSession> Function(SignalingChannel) open =
        PeerSession.connectAsSender,
  }) async {
    if (_activeSession != null || files.isEmpty) return;
    AndroidBridge.askForNotifications();
    phase = SessionPhase.connecting;
    final textCount = files.where((f) => f.isText).length;
    transfer = TransferInfo(
      sending: true,
      peer: peerName,
      summary:
          '${describeItems(files.length - textCount, textCount)}'
          ' · ${formatBytes(files.fold(0, (sum, f) => sum + f.size))}',
    );
    statusMessage = 'Connecting to $peerName…';
    errorMessage = null;
    progress = null;
    _cancelRequested = false;
    notifyListeners();
    unawaited(AndroidBridge.keepScreenOn(true));

    try {
      final signaling = await connect();
      final session = await open(signaling);
      _activeSession = session;
      phase = SessionPhase.transferring;
      statusMessage = 'Waiting for the other device to accept…';
      notifyListeners();
      await TransferEngine.sendFiles(
        session: session,
        files: files,
        ownName: deviceName,
        peerName: peerName,
        onProgress: (p) {
          progress = p;
          notifyListeners();
        },
        isCancelled: () => _cancelRequested,
        limit: () => settings.sendLimit.bytesPerSecond,
        identity: _identity,
      );
      _addHistory(
        files
            .map(
              (f) => HistoryEntry(
                fileName: f.isText ? 'Text' : f.name,
                size: f.size,
                folder: topFolder(f.folderPath),
                peerName: peerName,
                direction: TransferDirection.sent,
                at: DateTime.now(),
              ),
            )
            .toList(),
      );
      phase = SessionPhase.done;
      final texts = files.where((f) => f.isText).length;
      statusMessage =
          'Sent ${describeItems(files.length - texts, texts)} to $peerName.';
      _play(Sound.done);
    } catch (e) {
      phase = SessionPhase.error;
      errorMessage = _friendlyError(e);
    } finally {
      await _activeSession?.close();
      _activeSession = null;
      progress = null;
      notifyListeners();
      unawaited(AndroidBridge.keepScreenOn(false));
    }
  }

  void cancelActive() {
    _cancelRequested = true;
    notifyListeners();
  }

  void resetStatus() {
    if (phase == SessionPhase.done || phase == SessionPhase.error) {
      phase = SessionPhase.idle;
      statusMessage = null;
      errorMessage = null;
      notifyListeners();
    }
  }

  String _friendlyError(Object e) {
    if (e is TransferDeclined) return e.toString();
    if (e is TransferCancelled) return e.toString();
    if (e is TimeoutException) return e.message ?? 'Timed out.';
    if (e is SocketException) {
      return 'Could not reach the other device (${e.message}). '
          'Check both devices are online and Phyle is open on the receiver.';
    }
    return e.toString();
  }

  @override
  void dispose() {
    _background?.dispose();
    unawaited(_nearbySub.cancel());
    unawaited(handed.close());
    unawaited(_shareHost?.close());
    unawaited(stopReceiving());
    unawaited(_discovery.dispose());
    super.dispose();
  }
}
