import 'dart:async';
import 'dart:convert';

/// A signaling channel carries ONLY introduction messages between two
/// peers: SDP offer/answer and ICE candidates, as JSON maps.
/// File bytes never travel over signaling — they go peer-to-peer over
/// the WebRTC data channel once the introduction is done.
///
/// Two implementations exist:
///  - RelaySignaling: via the tiny Cloudflare relay, paired by room code
///    (works across different networks).
///  - LAN signaling (lan_signaling.dart): a direct WebSocket to the
///    receiving device on the same Wi-Fi (Nearby; no code, no relay).
abstract class SignalingChannel {
  /// Incoming introduction messages from the peer.
  Stream<Map<String, dynamic>> get messages;

  /// Completes when the peer has joined (relay) / connected (LAN).
  /// For the host side this is how we know someone typed our code.
  Future<void> get peerJoined;

  void send(Map<String, dynamic> message);

  Future<void> close();
}

/// Shared JSON-over-WebSocket plumbing for both implementations.
class JsonSocketChannel implements SignalingChannel {
  JsonSocketChannel({
    required Stream<dynamic> incoming,
    required this._sendRaw,
    required this._closeRaw,
  }) {
    _subscription = incoming.listen(
      (data) {
        try {
          final decoded = jsonDecode(data as String);
          if (decoded is Map) {
            final message = Map<String, dynamic>.from(decoded);
            if (message['t'] == 'peer-joined' && !_peerJoined.isCompleted) {
              _peerJoined.complete();
            }
            // Buffered so a late subscriber (e.g. the receiver wiring
            // up its peer connection after the offer already arrived)
            // still sees every introduction message.
            _history.add(message);
            _messages.add(message);
          }
        } catch (_) {
          // Ignore malformed frames; signaling is best-effort JSON.
        }
      },
      onError: (Object e) {
        if (!_peerJoined.isCompleted) _peerJoined.completeError(e);
        if (!_messages.isClosed) _messages.addError(e);
      },
      onDone: () {
        if (!_messages.isClosed) _messages.close();
      },
    );
  }

  final void Function(String data) _sendRaw;
  final Future<void> Function() _closeRaw;
  final StreamController<Map<String, dynamic>> _messages =
      StreamController.broadcast();
  final Completer<void> _peerJoined = Completer<void>();
  final List<Map<String, dynamic>> _history = [];
  late final StreamSubscription<dynamic> _subscription;
  bool _closed = false;

  /// LAN host side: the peer connecting IS the join event.
  void markPeerJoined() {
    if (!_peerJoined.isCompleted) _peerJoined.complete();
  }

  @override
  Stream<Map<String, dynamic>> get messages {
    late StreamController<Map<String, dynamic>> controller;
    StreamSubscription<Map<String, dynamic>>? subscription;
    controller = StreamController(
      onListen: () {
        for (final message in _history) {
          controller.add(message);
        }
        subscription = _messages.stream.listen(
          controller.add,
          onError: controller.addError,
          onDone: controller.close,
        );
      },
      onCancel: () => subscription?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> get peerJoined => _peerJoined.future;

  @override
  void send(Map<String, dynamic> message) {
    if (_closed) return;
    try {
      _sendRaw(jsonEncode(message));
    } catch (_) {
      // Peer already gone; the transfer layer times out / errors out.
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription.cancel();
    await _closeRaw();
    if (!_messages.isClosed) await _messages.close();
  }
}
