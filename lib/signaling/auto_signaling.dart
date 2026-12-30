import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';

import '../config.dart';
import 'mqtt_socket.dart';
import 'signaling_channel.dart';

/// Room-code signaling that needs no setup and no server of our own.
///
/// Both devices meet on free public MQTT brokers, on a topic derived from
/// the code. Several unrelated brokers are used at the same time and
/// duplicates dropped, so any single one may be down or blocked.
///
/// The brokers are untrusted. Topic and key both come from the code through
/// a slow hash, and every message is AES-GCM encrypted, so a broker sees
/// IP addresses, timing and random-looking bytes. It never sees file names
/// or contents: those go peer-to-peer over the DTLS data channel.
class AutoSignaling {
  /// Receiver side: wait under [code]. `peerJoined` completes when a sender
  /// proves it knows the code.
  static JsonSocketChannel host(String code, {List<String>? brokers}) =>
      _Meeting(code, isHost: true, brokers: brokers).channel;

  /// Sender side: completes once the receiver has answered.
  static Future<JsonSocketChannel> guest(
    String code, {
    List<String>? brokers,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final meeting = _Meeting(code, isHost: false, brokers: brokers);
    try {
      await meeting.channel.peerJoined.timeout(timeout);
      return meeting.channel;
    } on TimeoutException {
      final online = meeting.everConnected;
      await meeting.channel.close();
      throw TimeoutException(
        online
            ? 'No device is waiting with that code. Check the code, and that '
                  'Phyle is open on the other device.'
            : 'Could not reach the pairing service. Check your internet '
                  'connection, or use Nearby on the same Wi-Fi.',
      );
    }
  }
}

class _Secrets {
  const _Secrets(this.topic, this.key);
  final String topic;
  final List<int> key;
}

/// Slow on purpose: it is what stops a broker from trying every code.
Future<_Secrets> _derive(String code) => Isolate.run(() async {
  final kdf = DartPbkdf2(
    macAlgorithm: const DartHmac(DartSha256()),
    iterations: 60000,
    bits: 384,
  );
  final key = await kdf.deriveKeyFromPassword(
    password: code,
    nonce: utf8.encode('phyle-pairing-v1'),
  );
  final bytes = await key.extractBytes();
  final topic = bytes
      .take(16)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return _Secrets(topic, bytes.sublist(16));
});

class _Meeting {
  _Meeting(String code, {required this.isHost, List<String>? brokers})
    : _brokers = brokers ?? PhyleConfig.brokers {
    channel = JsonSocketChannel(
      incoming: _toChannel.stream,
      sendRaw: (data) => _post({'m': data}),
      closeRaw: _close,
    );
    unawaited(_start(code));
  }

  final bool isHost;
  final List<String> _brokers;
  late final JsonSocketChannel channel;
  bool everConnected = false;

  final StreamController<String> _toChannel = StreamController();
  final Set<MqttSocket> _sockets = {};
  final List<Map<String, dynamic>> _sent = [];
  final Set<int> _seen = {};
  final String _me = base64Url.encode(
    List.generate(12, (_) => Random.secure().nextInt(256)),
  );
  final AesGcm _cipher = DartAesGcm.with256bits();
  late final _Secrets _secrets;
  String? _peer;
  Timer? _repeat;
  bool _closed = false;

  String _topic(bool toHost) =>
      'phyle/v1/${_secrets.topic}/${toHost ? 'host' : 'guest'}';

  Future<void> _start(String code) async {
    _secrets = await _derive(code);
    if (_closed) return;
    for (final url in _brokers) {
      unawaited(_stayConnected(url));
    }
    var repeats = 0;
    _repeat = Timer.periodic(const Duration(seconds: 2), (timer) {
      if (_peer == null) {
        if (!isHost) unawaited(_publish({'hello': true}));
        return;
      }
      // Brokers may drop messages; repeat ours while the peers connect.
      for (final message in List.of(_sent)) {
        unawaited(_publish(message));
      }
      if (++repeats >= 15) timer.cancel();
    });
  }

  /// A receiver can wait for hours, so dropped brokers are reconnected.
  Future<void> _stayConnected(String url) async {
    var delay = 2;
    while (!_closed) {
      try {
        final socket = await MqttSocket.connect(
          url,
          subscribeTo: _topic(isHost),
        );
        if (_closed) return socket.close();
        delay = 2;
        everConnected = true;
        _sockets.add(socket);
        if (!isHost && _peer == null) unawaited(_publish({'hello': true}));
        await for (final payload in socket.incoming) {
          await _receive(payload);
        }
        _sockets.remove(socket);
      } catch (_) {
        // Down or blocked; the other brokers carry on.
      }
      if (_closed) return;
      await Future<void>.delayed(Duration(seconds: delay));
      delay = min(delay * 2, 60);
    }
  }

  void _post(Map<String, dynamic> message) {
    final numbered = {...message, 'n': _sent.length};
    _sent.add(numbered);
    unawaited(_publish(numbered));
  }

  Future<void> _publish(Map<String, dynamic> message) async {
    final topic = _topic(!isHost);
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode({...message, 'from': _me, 'to': ?_peer})),
      secretKey: SecretKey(_secrets.key),
      aad: utf8.encode(topic),
    );
    final bytes = box.concatenation();
    for (final socket in List.of(_sockets)) {
      socket.publish(topic, bytes);
    }
  }

  Future<void> _receive(Uint8List payload) async {
    final Map<String, dynamic> message;
    try {
      final clear = await _cipher.decrypt(
        SecretBox.fromConcatenation(payload, nonceLength: 12, macLength: 16),
        secretKey: SecretKey(_secrets.key),
        aad: utf8.encode(_topic(isHost)),
      );
      message = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    } catch (_) {
      return; // Not from someone who knows the code.
    }
    if (_closed) return;
    final from = message['from'] as String?;
    final to = message['to'] as String?;
    if (from == null || (to != null && to != _me)) return;
    if (_peer != null && _peer != from) return; // one sender per code

    if (message['hello'] == true) {
      if (!isHost) return;
      _join(from);
      return unawaited(_publish({'welcome': true}));
    }
    if (to == null) return;
    if (message['welcome'] == true && isHost) return;
    if (isHost && _peer == null) return;
    _join(from);
    final n = message['n'];
    if (n is int && _seen.add(n)) _toChannel.add(message['m'] as String);
  }

  void _join(String peer) {
    if (_peer != null) return;
    _peer = peer;
    _toChannel.add(jsonEncode({'t': 'peer-joined'}));
  }

  Future<void> _close() async {
    _closed = true;
    _repeat?.cancel();
    for (final socket in List.of(_sockets)) {
      socket.close();
    }
    _sockets.clear();
    unawaited(_toChannel.close());
  }
}
