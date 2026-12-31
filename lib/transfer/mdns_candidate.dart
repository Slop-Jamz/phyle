import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Whether [candidate] names its address instead of giving it.
bool isHiddenCandidate(String candidate) {
  final parts = candidate.split(' ');
  return parts.length > 5 && parts[4].toLowerCase().endsWith('.local');
}

/// Web browsers hide their local address behind a random mDNS name such as
/// `1b2c...-....local`, which native WebRTC cannot look up. On the same
/// Wi-Fi that leaves only the browser able to start the connection, and a
/// firewall on our side blocks that. Looking the name up ourselves lets us
/// reach out first.
///
/// Returns [candidate] with the real address, or null if it has a name that
/// cannot be resolved. Ordinary candidates are returned unchanged.
Future<String?> resolveMdnsCandidate(String candidate) async {
  final parts = candidate.split(' ');
  if (parts.length < 5 || !parts[4].toLowerCase().endsWith('.local')) {
    return candidate;
  }
  // Only the names browsers generate; never look up anything else for a peer.
  if (!RegExp(r'^[0-9a-fA-F-]{36}\.local$').hasMatch(parts[4])) return null;
  final address = await _lookup(parts[4]);
  if (address == null) return null;
  parts[4] = address;
  return parts.join(' ');
}

Future<String?> _lookup(String name) {
  final result = Completer<String?>();
  void found(String? address) {
    if (address != null && !result.isCompleted) result.complete(address);
  }

  // The operating system may know how (Windows 10+, Apple); asking the
  // network ourselves covers the rest.
  Future.wait([_systemLookup(name).then(found), askMdns(name).then(found)])
      .whenComplete(() {
        if (!result.isCompleted) result.complete(null);
      });
  return result.future;
}

Future<String?> _systemLookup(String name) async {
  try {
    final found = await InternetAddress.lookup(
      name,
      type: InternetAddressType.IPv4,
    ).timeout(const Duration(seconds: 5));
    return found.firstOrNull?.address;
  } catch (_) {
    return null;
  }
}

/// Asks the local network for [name]. Sent from an ordinary port, so proper
/// responders (Apple) answer straight back to us (RFC 6762 section 6.7).
/// Chrome only ever answers the mDNS group, so listen there as well.
Future<String?> askMdns(
  String name, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final group = InternetAddress('224.0.0.251');
  final query = _query(name);
  final result = Completer<String?>();
  final sockets = <RawDatagramSocket>[];
  final senders = <RawDatagramSocket>[];
  Timer? repeat;
  void listen(RawDatagramSocket socket) {
    sockets.add(socket);
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final data = socket.receive()?.data;
      final address = data == null ? null : parseMdnsAnswer(data, name);
      if (address != null && !result.isCompleted) result.complete(address);
    }, onError: (_) {});
  }

  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    try {
      final shared = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        5353,
        reusePort: !Platform.isWindows, // Windows shares it without
      );
      // Never send from this one: Dart closes a socket whose send fails, and
      // one adapter refusing would then lose the answers from all of them.
      listen(shared);
      for (final interface in interfaces) {
        try {
          shared.joinMulticast(group, interface);
        } catch (_) {}
      }
    } catch (_) {
      // Another program keeps the port to itself.
    }
    // Ask on every network: a PC often has virtual adapters besides Wi-Fi.
    for (final interface in interfaces) {
      final own = interface.addresses.first;
      try {
        final socket = await RawDatagramSocket.bind(own, 0);
        listen(socket);
        senders.add(socket);
        socket.setRawOption(
          RawSocketOption(
            RawSocketOption.levelIPv4,
            RawSocketOption.IPv4MulticastInterface,
            own.rawAddress,
          ),
        );
      } catch (_) {
        // This adapter cannot do multicast; the others still can.
      }
    }
    void ask() {
      for (final socket in senders) {
        try {
          socket.send(query, group, 5353);
        } catch (_) {}
      }
    }

    ask();
    repeat = Timer.periodic(const Duration(milliseconds: 700), (_) => ask());
    return await result.future.timeout(timeout, onTimeout: () => null);
  } catch (_) {
    return null;
  } finally {
    repeat?.cancel();
    for (final socket in sockets) {
      socket.close();
    }
  }
}

Uint8List _query(String name) {
  final packet = BytesBuilder()
    ..add([0x50, 0x68, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
  for (final label in name.split('.')) {
    final bytes = ascii.encode(label);
    packet
      ..addByte(bytes.length)
      ..add(bytes);
  }
  packet.add([0, 0, 1, 0, 1]); // type A, class IN
  return packet.takeBytes();
}

/// The IPv4 address [packet] gives for [name], if any.
String? parseMdnsAnswer(Uint8List packet, String name) {
  try {
    final data = ByteData.sublistView(packet);
    if (packet[2] & 0x80 == 0) return null; // a question, not an answer
    var at = 12;

    String readName() {
      final labels = <String>[];
      var from = at, jumps = 0;
      int? resume;
      while (packet[from] != 0) {
        if (packet[from] & 0xC0 == 0xC0) {
          resume ??= from + 2;
          if (++jumps > 10) throw const FormatException('name loop');
          from = data.getUint16(from) & 0x3FFF;
        } else {
          final end = from + 1 + packet[from];
          labels.add(latin1.decode(packet.sublist(from + 1, end)));
          from = end;
        }
      }
      at = resume ?? from + 1;
      return labels.join('.');
    }

    for (var i = data.getUint16(4); i > 0; i--) {
      readName();
      at += 4;
    }
    final records = data.getUint16(6) + data.getUint16(8) + data.getUint16(10);
    for (var i = 0; i < records; i++) {
      final owner = readName();
      final type = data.getUint16(at);
      final length = data.getUint16(at + 8);
      at += 10;
      if (type == 1 &&
          length == 4 &&
          owner.toLowerCase() == name.toLowerCase()) {
        return packet.sublist(at, at + 4).join('.');
      }
      at += length;
    }
  } on RangeError {
    // Truncated or malformed.
  } on FormatException {
    // Malformed.
  }
  return null;
}
