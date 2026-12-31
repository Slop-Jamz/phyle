import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// IPv4 addresses of devices this one has recently exchanged packets with on
/// the local network: the system's own ARP table. Reading it sends nothing.
///
/// A phone that tries to reach us shows up here even when our firewall drops
/// what it sends, because the firewall does not cover ARP.
Future<List<String>> localNeighbors() async {
  try {
    final found = Platform.isWindows
        ? _windowsArpTable()
        : Platform.isLinux
        ? parseLinuxArpTable(await File('/proc/net/arp').readAsString())
        : const <String>[]; // Phones have no firewall that needs this.
    return found.where(isPrivateDevice).toSet().take(64).toList();
  } catch (_) {
    return const [];
  }
}

/// Home and office networks only; no broadcast addresses.
bool isPrivateDevice(String address) {
  final p = address.split('.').map(int.tryParse).toList();
  if (p.length != 4 || p.any((n) => n == null || n > 255)) return false;
  if (p[3] == 0 || p[3] == 255) return false;
  return p[0] == 10 ||
      (p[0] == 172 && p[1]! >= 16 && p[1]! < 32) ||
      (p[0] == 192 && p[1] == 168) ||
      (p[0] == 169 && p[1] == 254);
}

List<String> parseLinuxArpTable(String table) => [
  for (final line in table.split('\n').skip(1))
    if (line.trim().split(RegExp(r'\s+'))
        case [final address, _, final flags, ...] when flags != '0x0')
      address,
];

/// GetIpNetTable: a count, then rows of index, length, MAC (8 bytes),
/// address and type, 24 bytes each.
List<String> _windowsArpTable() {
  final getTable = DynamicLibrary.open('iphlpapi.dll')
      .lookupFunction<
        Uint32 Function(Pointer<Uint8>, Pointer<Uint32>, Int32),
        int Function(Pointer<Uint8>, Pointer<Uint32>, int)
      >('GetIpNetTable');
  final size = calloc<Uint32>()..value = 64 * 1024;
  try {
    // The table can grow between two calls, so allow a few.
    for (var attempt = 0; attempt < 3; attempt++) {
      final capacity = size.value;
      final table = calloc<Uint8>(capacity);
      try {
        final result = getTable(table, size, 0);
        if (result == 122) continue; // Too small; size now says how much.
        if (result != 0) return const [];
        final rows = table.cast<Uint32>().value;
        return [
          for (var i = 0; i < rows && 4 + (i + 1) * 24 <= capacity; i++)
            if ((table + 4 + i * 24 + 20).cast<Uint32>().value != 2) // invalid
              (table + 4 + i * 24 + 16).asTypedList(4).join('.'),
        ];
      } finally {
        calloc.free(table);
      }
    }
    return const [];
  } finally {
    calloc.free(size);
  }
}
