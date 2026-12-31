import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:phyle/file_groups.dart';
import 'package:phyle/models.dart';
import 'package:phyle/transfer/identity.dart';
import 'package:phyle/transfer/transfer_engine.dart';

import 'transfer_test.dart' show MemoryLink;

const a = 'SHA-256 AA:AA', b = 'SHA-256 BB:BB', c = 'SHA-256 CC:CC';

void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('phyle_t'));
  tearDown(() => temp.delete(recursive: true));

  /// What the receiver learns about the sender.
  Future<String?> keySeen(
    DeviceIdentity? identity, {
    required (String, String) senderSees,
    required (String, String) receiverSees,
  }) async {
    final (s, r) = MemoryLink.pair();
    s.fingerprints = (ours: senderSees.$1, theirs: senderSees.$2);
    r.fingerprints = (ours: receiverSees.$1, theirs: receiverSees.$2);
    IncomingOffer? offer;
    final sending = TransferEngine.sendFiles(
      session: s,
      files: [QueuedFile.text('x')],
      ownName: 'A',
      peerName: 'B',
      onProgress: (_) {},
      isCancelled: () => false,
      identity: identity,
    );
    await TransferEngine.receiveFiles(
      session: r,
      decide: (o) async {
        offer = o;
        return true;
      },
      onProgress: (_) {},
      isCancelled: () => false,
      saveTo: temp,
    );
    await sending;
    return offer!.deviceKey;
  }

  test('a device is only recognised over its own connection', () async {
    final seed = await DeviceIdentity.newSeed();
    final me = await DeviceIdentity.fromSeed(seed);
    expect((await DeviceIdentity.fromSeed(seed)).publicKey, me.publicKey);
    expect(
      await keySeen(me, senderSees: (a, b), receiverSees: (b, a)),
      me.publicKey,
    );
    // Someone in the middle passes the proof on over another connection.
    expect(await keySeen(me, senderSees: (a, c), receiverSees: (b, c)), isNull);
    expect(await keySeen(me, senderSees: (a, c), receiverSees: (b, a)), isNull);
    expect(
      await keySeen(null, senderSees: (a, b), receiverSees: (b, a)),
      isNull,
    );
    final other = await DeviceIdentity.fromSeed(await DeviceIdentity.newSeed());
    final signature = await other.sign(sender: a, receiver: b);
    for (final (key, sig) in [
      (me.publicKey, signature),
      (me.publicKey, 'junk'),
      (null, signature),
      ('', ''),
    ]) {
      expect(
        await DeviceIdentity.verify(
          publicKey: key,
          signature: sig,
          sender: a,
          receiver: b,
        ),
        isFalse,
      );
    }
  });

  test('an ambiguous fingerprint proves nothing', () {
    String? read(String? sdp) => DeviceIdentity.fingerprintIn(sdp);
    expect(read('v=0\r\na=fingerprint:sha-256 aa:bb\r\n'), 'SHA-256 AA:BB');
    expect(
      read('a=fingerprint:sha-256 aa\r\na=fingerprint:sha-256 AA\r\n'),
      'SHA-256 AA',
    );
    expect(
      read('a=fingerprint:sha-256 aa\r\na=fingerprint:sha-256 bb\r\n'),
      isNull,
    );
    expect(read('a=fingerprint:sha-1 aa\r\n'), isNull);
    expect(read(null), isNull);
  });

  test(
    'folders arrive as folders, and a second time beside the first',
    () async {
      final source = File('${temp.path}/source')..writeAsStringSync('data');
      final into = Directory('${temp.path}/in')..createSync();
      // Far more names than fit in one message.
      final files = [
        for (var i = 0; i < 3000; i++)
          QueuedFile(
            path: source.path,
            name: 'file $i.txt',
            size: 4,
            folderPath: 'Trip/${'day' * 20} ${i % 3}/file $i.txt',
          ),
        QueuedFile(path: source.path, name: 'loose.txt', size: 4),
      ];
      for (var round = 0; round < 2; round++) {
        final (s, r) = MemoryLink.pair();
        s.maxMessageSize = 64 * 1024;
        final sending = TransferEngine.sendFiles(
          session: s,
          files: round == 0 ? files : files.take(2).toList(),
          ownName: 'A',
          peerName: 'B',
          onProgress: (_) {},
          isCancelled: () => false,
        );
        final saved = await TransferEngine.receiveFiles(
          session: r,
          decide: (offer) async {
            final groups = groupFiles(offer.files);
            expect(groups.first.label, startsWith('Trip ('));
            if (round == 0) {
              expect(groups.map((g) => g.files), [3000, 1]);
            }
            return true;
          },
          onProgress: (_) {},
          isCancelled: () => false,
          saveTo: into,
        );
        await sending;
        expect(saved.first.folder, 'Trip');
      }
      final names = into
          .listSync()
          .map((e) => e.uri.pathSegments.lastWhere((p) => p.isNotEmpty))
          .toSet();
      expect(names, {'Trip', 'Trip (1)', 'loose.txt'});
      final all = Directory('${into.path}/Trip').listSync(recursive: true);
      expect(all.whereType<File>(), hasLength(3000));
      expect(
        File('${into.path}/Trip/${'day' * 20} 1/file 1.txt').readAsStringSync(),
        'data',
      );
    },
  );

  test('a path from a peer never leaves its folder', () {
    expect(safeFolderPath('Trip/a.txt'), 'Trip/a.txt');
    for (final bad in [
      '../a', 'a/../b', '/etc/passwd', 'a//b', 'a.txt', './a', '', 3, null, //
      'a/', '${'a/' * 50}b',
    ]) {
      expect(safeFolderPath(bad), isNull, reason: '$bad');
    }
    expect(safeFolderPath(r'a/..\..\b'), 'a/b');
    expect(safeFolderPath('a/.. /b'), 'a/file/b');
    if (Platform.isWindows) {
      expect(safeFolderPath('C:/a:b.txt'), 'C_/a_b.txt');
      expect(safeFileName('con.txt'), '_con.txt');
      expect(safeFileName('a. .'), 'a');
      expect(safeFileName('...'), 'file');
    }
  });
}
