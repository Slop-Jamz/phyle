import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:phyle/config.dart';
import 'package:phyle/transfer/mdns_candidate.dart';
import 'package:phyle/transfer/neighbors.dart';

void main() {
  test('reads the Linux ARP table, without failed entries', () {
    const table =
        'IP address       HW type     Flags       HW address            Mask     Device\n'
        '192.168.1.23     0x1         0x2         aa:bb:cc:dd:ee:ff     *        wlan0\n'
        '192.168.1.99     0x1         0x0         00:00:00:00:00:00     *        wlan0\n';
    expect(parseLinuxArpTable(table), ['192.168.1.23']);
  });

  test('only devices on a private network count', () {
    for (final ok in ['192.168.1.23', '10.0.0.2', '172.16.4.5']) {
      expect(isPrivateDevice(ok), isTrue, reason: ok);
    }
    for (final no in [
      '8.8.8.8',
      '224.0.0.251',
      '192.168.1.255',
      '172.32.0.1',
      'x',
    ]) {
      expect(isPrivateDevice(no), isFalse, reason: no);
    }
  });

  test('tells hidden candidates from ordinary ones', () {
    const hidden =
        'candidate:1 1 udp 2113937151 97a57143-f7df-47ef-a220-c3c483fe71f0.local 51066 typ host';
    expect(isHiddenCandidate(hidden), isTrue);
    expect(
      isHiddenCandidate('candidate:1 1 udp 1 10.0.0.2 5 typ host'),
      isFalse,
    );
    expect(isHiddenCandidate(''), isFalse);
  });

  test('the reported version is the real one', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: ${PhyleConfig.version}+'),
    );
  });
}
