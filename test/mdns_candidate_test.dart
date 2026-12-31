import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:phyle/transfer/mdns_candidate.dart';

void main() {
  const name = '1b2c3d4e-0000-4000-8000-123456789abc.local';
  final label = ascii.encode(name.split('.').first);
  final question = [36, ...label, 5, ...ascii.encode('local'), 0];
  Uint8List answer({int flags = 0x84, List<int> tail = const []}) =>
      Uint8List.fromList([
        0, 0, flags, 0, 0, 1, 0, 1, 0, 0, 0, 0, //
        ...question, 0, 1, 0, 1,
        0xC0, 12, 0, 1, 0x80, 1, 0, 0, 0, 120, 0, 4, 192, 168, 1, 23, ...tail,
      ]);

  test('reads the address from an mDNS answer', () {
    expect(parseMdnsAnswer(answer(), name), '192.168.1.23');
    expect(parseMdnsAnswer(answer(), 'other.local'), isNull);
    expect(parseMdnsAnswer(answer(flags: 0), name), isNull);
  });

  test('survives broken packets', () {
    final good = answer();
    for (var i = 0; i < good.length; i++) {
      expect(parseMdnsAnswer(good.sublist(0, i), name), isNull);
    }
    final loop = Uint8List.fromList([
      0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0xC0, 12, //
    ]);
    expect(parseMdnsAnswer(loop, name), isNull);
  });

  test('leaves ordinary candidates alone and refuses odd names', () async {
    const plain = 'candidate:1 1 udp 2113937151 192.168.1.5 54321 typ host';
    expect(await resolveMdnsCandidate(plain), plain);
    expect(await resolveMdnsCandidate(''), '');
    expect(
      await resolveMdnsCandidate(
        'candidate:1 1 udp 2113937151 printer.local 54321 typ host',
      ),
      isNull,
    );
  });
}
