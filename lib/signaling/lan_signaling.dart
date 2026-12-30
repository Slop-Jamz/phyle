import 'dart:async';
import 'dart:io';

import 'signaling_channel.dart';

/// Nearby (same Wi-Fi) signaling: no relay, no code.
///
/// The receiving device runs a tiny WebSocket server on the LAN and
/// advertises it over mDNS (see discovery/). A nearby sender connects
/// straight to it; SDP/ICE introduction happens over that socket, then
/// files flow peer-to-peer over WebRTC exactly like the code path.
///
/// Note: this uses dart:io, so it covers Windows/macOS/Android/iOS —
/// every Phyle target. It would not run in a web build.
class LanSignalingServer {
  LanSignalingServer._(this._server);

  final HttpServer _server;
  final StreamController<JsonSocketChannel> _peers =
      StreamController.broadcast();

  int get port => _server.port;

  /// Emits a channel for each nearby sender that connects.
  Stream<JsonSocketChannel> get peers => _peers.stream;

  static Future<LanSignalingServer> start(int port) async {
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    final lan = LanSignalingServer._(server);
    server.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        final channel = JsonSocketChannel(
          incoming: socket,
          sendRaw: socket.add,
          closeRaw: () => socket.close(),
        );
        channel.markPeerJoined();
        lan._peers.add(channel);
      } else {
        request.response
          ..statusCode = HttpStatus.notFound
          ..close();
      }
    });
    return lan;
  }

  Future<void> close() async {
    await _server.close(force: true);
    await _peers.close();
  }
}

/// Sender side of Nearby: connect to a discovered device's LAN server.
Future<JsonSocketChannel> connectLanSignaling(String host, int port) async {
  final socket = await WebSocket.connect('ws://$host:$port/')
      .timeout(const Duration(seconds: 10));
  final channel = JsonSocketChannel(
    incoming: socket,
    sendRaw: socket.add,
    closeRaw: () => socket.close(),
  );
  channel.markPeerJoined();
  return channel;
}
