// Checks that a real browser's hidden address can be looked up on this
// system. Run by tool/mdns_check.py: dart run tool/mdns_check.dart <candidate>
import 'dart:io';

import 'package:phyle/transfer/mdns_candidate.dart';
import 'package:phyle/transfer/neighbors.dart';

Future<void> main(List<String> args) async {
  final neighbors = await localNeighbors();
  stdout.writeln(
    '${neighbors.isEmpty ? 'FAIL' : 'PASS'} nearby devices: ${neighbors.length}',
  );
  final watch = Stopwatch()..start();
  final own = await askMdns(args[0].split(' ')[4]);
  stdout.writeln('own query: $own after ${watch.elapsedMilliseconds} ms');
  final resolved = await resolveMdnsCandidate(args[0]);
  stdout.writeln(
    resolved == null || own == null ? 'FAIL mDNS lookup' : 'PASS mDNS lookup',
  );
  exit(resolved == null || own == null || neighbors.isEmpty ? 1 : 0);
}
