import 'package:web_socket_channel/web_socket_channel.dart';

import '../config.dart';
import 'auto_signaling.dart';
import 'signaling_channel.dart';

/// Optional room-code signaling through your own relay in relay/.
/// Only used when PHYLE_RELAY is set; [AutoSignaling] is the default.
///
/// The host (receiver) opens `wss://<relay>/room/ABCD-1234?role=host` and
/// waits; the guest (sender) opens the same room with `role=guest`.
/// The relay forwards JSON between the two sockets and tells each side
/// `{"t":"peer-joined"}` when the other arrives. That is all it does —
/// SDP/ICE introduction only, then it steps aside.
class RelaySignaling {
  static JsonSocketChannel _connect(String code, String role) {
    final uri = Uri.parse(
      '${PhyleConfig.ownRelay}/room/${Uri.encodeComponent(code)}?role=$role',
    );
    final socket = WebSocketChannel.connect(uri);
    return JsonSocketChannel(
      incoming: socket.stream,
      sendRaw: (data) => socket.sink.add(data),
      closeRaw: () => socket.sink.close(),
    );
  }

  /// Receiver side: claim [code] and wait for a sender to join.
  static JsonSocketChannel host(String code) => _connect(code, 'host');

  /// Sender side: join the room the receiver is hosting.
  static JsonSocketChannel guest(String code) => _connect(code, 'guest');
}
