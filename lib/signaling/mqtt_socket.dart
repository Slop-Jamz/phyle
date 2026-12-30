import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// The small part of MQTT 3.1.1 that Phyle needs, over WebSocket:
/// subscribe to one topic, publish to others, keep the link alive.
class MqttSocket {
  MqttSocket._(this._socket);

  final WebSocket _socket;
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  final Completer<void> _subscribed = Completer();
  final StreamController<Uint8List> _incoming = StreamController();
  Timer? _ping;
  DateTime _lastHeard = DateTime.now();

  /// Payloads published to the subscribed topic. Closes with the connection.
  Stream<Uint8List> get incoming => _incoming.stream;

  static const _keepAliveSeconds = 30;

  static Future<MqttSocket> connect(
    String url, {
    required String subscribeTo,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final socket = await _open(url, timeout);
    final mqtt = MqttSocket._(socket);
    socket.listen(
      mqtt._onData,
      onError: (_) => mqtt.close(),
      onDone: mqtt.close,
      cancelOnError: true,
    );
    try {
      final random = Random.secure();
      final clientId =
          'phyle${List.generate(16, (_) => random.nextInt(16).toRadixString(16)).join()}';
      mqtt._send(0x10, [
        ..._string('MQTT'),
        4, // protocol level 3.1.1
        2, // clean session
        0, _keepAliveSeconds,
        ..._string(clientId),
      ]);
      mqtt._send(0x82, [0, 1, ..._string(subscribeTo), 0]);
      await mqtt._subscribed.future.timeout(timeout);
      mqtt._ping = Timer.periodic(
        const Duration(seconds: _keepAliveSeconds ~/ 2),
        (_) {
          // A phone that slept, or changed network, holds a dead socket that
          // reports no error. Close it so the owner reconnects.
          final silence = DateTime.now().difference(mqtt._lastHeard);
          if (silence.inSeconds > _keepAliveSeconds * 1.5) return mqtt.close();
          mqtt._send(0xC0, const []);
        },
      );
      return mqtt;
    } catch (_) {
      mqtt.close();
      rethrow;
    }
  }

  static Future<WebSocket> _open(String url, Duration timeout) async {
    final opening = WebSocket.connect(url, protocols: ['mqtt']);
    try {
      return await opening.timeout(timeout);
    } on TimeoutException {
      // If it still opens later, do not leave it dangling.
      unawaited(opening.then((s) => s.close(), onError: (_) {}));
      rethrow;
    }
  }

  void publish(String topic, Uint8List payload) =>
      _send(0x30, [..._string(topic), ...payload]);

  void close() {
    _ping?.cancel();
    if (!_subscribed.isCompleted) {
      _subscribed.completeError(const SocketException('Broker hung up'));
      _subscribed.future.ignore();
    }
    if (!_incoming.isClosed) unawaited(_incoming.close());
    unawaited(_socket.close().catchError((_) {}));
  }

  static List<int> _string(String s) {
    final bytes = utf8.encode(s);
    return [bytes.length >> 8, bytes.length & 0xFF, ...bytes];
  }

  void _send(int header, List<int> body) {
    if (_incoming.isClosed) return;
    final packet = BytesBuilder()..addByte(header);
    var length = body.length;
    do {
      final digit = length & 0x7F;
      length >>= 7;
      packet.addByte(length > 0 ? digit | 0x80 : digit);
    } while (length > 0);
    packet.add(body);
    _socket.add(packet.takeBytes());
  }

  /// MQTT packets need not line up with WebSocket frames.
  void _onData(dynamic data) {
    if (data is! List<int>) return;
    _lastHeard = DateTime.now();
    _buffer.add(data);
    final bytes = _buffer.takeBytes();
    var offset = 0;
    while (true) {
      var length = 0, shift = 0, at = offset + 1;
      var complete = false;
      while (at < bytes.length && shift <= 21) {
        final digit = bytes[at++];
        length |= (digit & 0x7F) << shift;
        shift += 7;
        if (digit & 0x80 == 0) {
          complete = true;
          break;
        }
      }
      if (length > 256 * 1024 || (!complete && shift > 21)) return close();
      if (!complete || at + length > bytes.length) break;
      _onPacket(bytes[offset], Uint8List.sublistView(bytes, at, at + length));
      offset = at + length;
    }
    _buffer.add(Uint8List.sublistView(bytes, offset));
  }

  void _onPacket(int header, Uint8List body) {
    switch (header >> 4) {
      case 2: // CONNACK
        if (body.length < 2 || body[1] != 0) close();
      case 9: // SUBACK
        if (body.length < 3 || body[2] == 0x80) return close();
        if (!_subscribed.isCompleted) _subscribed.complete();
      case 3: // PUBLISH (we only ever ask for QoS 0)
        if (body.length < 2) return;
        final start = 2 + (body[0] << 8 | body[1]);
        if (start <= body.length && !_incoming.isClosed) {
          _incoming.add(Uint8List.sublistView(body, start));
        }
    }
  }
}
