import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:phyle/signaling/auto_signaling.dart';

/// Just enough of an MQTT broker to introduce two clients.
class TinyBroker {
  TinyBroker(this._server) {
    _server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (_) => 'mqtt',
      );
      sockets.add(socket);
      String? topic;
      socket.listen((data) {
        final packet = data as Uint8List;
        var at = 1;
        while (packet[at++] & 0x80 != 0) {}
        final body = packet.sublist(at);
        switch (packet[0] >> 4) {
          case 1:
            socket.add([0x20, 2, 0, 0]);
          case 8:
            topic = utf8.decode(body.sublist(4, body.length - 1));
            topics[topic!] = socket;
            socket.add([0x90, 3, body[0], body[1], 0]);
          case 3:
            seen.add(packet);
            final end = 2 + (body[0] << 8 | body[1]);
            // Split the frame: MQTT packets may span WebSocket messages.
            final target = topics[utf8.decode(body.sublist(2, end))];
            target?.add(packet.sublist(0, 5));
            target?.add(packet.sublist(5));
        }
      });
    });
  }

  static Future<TinyBroker> start() async =>
      TinyBroker(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final Map<String, WebSocket> topics = {};
  final List<WebSocket> sockets = [];
  final List<Uint8List> seen = [];
  String get url => 'ws://127.0.0.1:${_server.port}/mqtt';
  Future<void> stop() => _server.close(force: true);
}

void main() {
  const dead = 'ws://127.0.0.1:1/mqtt';

  test('pairs by code, both ways, exactly once, encrypted', () async {
    final one = await TinyBroker.start(), two = await TinyBroker.start();
    final brokers = [dead, one.url, two.url];
    final host = AutoSignaling.host('ABCD-1234', brokers: brokers);
    final guest = await AutoSignaling.guest('ABCD-1234', brokers: brokers);
    await host.peerJoined;
    final big = 'x' * 9000;
    guest.send({'t': 'offer', 'sdp': big});
    guest.send({'t': 'ice', 'candidate': '1'});
    host.send({'t': 'answer', 'sdp': 'secret-answer'});
    final atHost = <Map<String, dynamic>>[], atGuest = <Map<String, dynamic>>[];
    host.messages.listen(atHost.add);
    guest.messages.listen(atGuest.add);
    // Long enough for the automatic repeats to show up as duplicates.
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(atHost.map((m) => m['t']), ['peer-joined', 'offer', 'ice']);
    expect(atHost[1]['sdp'], big);
    expect(atGuest.map((m) => m['t']), ['peer-joined', 'answer']);
    for (final packet in [...one.seen, ...two.seen]) {
      final text = latin1.decode(packet);
      expect(text, isNot(contains('secret-answer')));
      expect(text, isNot(contains('ABCD')));
    }
    await host.close();
    await guest.close();
    await one.stop();
    await two.stop();
  });

  test('a wrong code says so', () async {
    final broker = await TinyBroker.start();
    final host = AutoSignaling.host('ABCD-1234', brokers: [broker.url]);
    await expectLater(
      AutoSignaling.guest(
        'ABCD-1235',
        brokers: [broker.url],
        timeout: const Duration(seconds: 5),
      ),
      throwsA(
        isA<TimeoutException>().having(
          (e) => e.message,
          'message',
          contains('No device is waiting'),
        ),
      ),
    );
    await host.close();
    await broker.stop();
  });

  test('no internet says so', () async {
    await expectLater(
      AutoSignaling.guest(
        'ABCD-1234',
        brokers: [dead],
        timeout: const Duration(seconds: 4),
      ),
      throwsA(
        isA<TimeoutException>().having(
          (e) => e.message,
          'message',
          contains('internet'),
        ),
      ),
    );
  });
}
