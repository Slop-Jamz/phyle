import 'dart:typed_data';

/// The other device went away before the transfer finished.
class PeerDisconnected implements Exception {
  @override
  String toString() => 'The other device disconnected.';
}

/// What the transfer protocol needs from a connection: ordered, reliable
/// messages. [PeerSession] provides it over WebRTC; tests use memory.
abstract class TransferLink {
  /// Incoming messages in order: [String] for control JSON, [Uint8List] for
  /// file data. Buffers until listened to; closes when the peer is gone.
  Stream<Object> get messages;

  Future<void> sendText(String text);

  /// The certificate fingerprints of this connection's two ends, if known.
  ({String ours, String theirs})? get fingerprints;

  /// The largest piece of file data the other side takes in one message.
  int get maxMessageSize;

  /// Sends file data, waiting while too much is already queued.
  Future<void> sendBinary(Uint8List chunk);
}
