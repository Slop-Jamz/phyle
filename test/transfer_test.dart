import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:phyle/models.dart';
import 'package:phyle/state/settings.dart';
import 'package:phyle/transfer/transfer_engine.dart';
import 'package:phyle/transfer/transfer_link.dart';

/// Two ends of an in-memory connection.
class MemoryLink implements TransferLink {
  final StreamController<Object> incoming = StreamController();
  late final MemoryLink peer;

  static (MemoryLink, MemoryLink) pair() {
    final a = MemoryLink(), b = MemoryLink();
    a.peer = b;
    b.peer = a;
    return (a, b);
  }

  void disconnect() {
    unawaited(incoming.close());
    unawaited(peer.incoming.close());
  }

  void _deliver(Object message) {
    if (peer.incoming.isClosed) throw PeerDisconnected();
    peer.incoming.add(message);
  }

  @override
  Stream<Object> get messages => incoming.stream;
  @override
  ({String ours, String theirs})? fingerprints;
  @override
  int maxMessageSize = 256 * 1024;
  @override
  Future<void> sendText(String text) async => _deliver(text);
  @override
  Future<void> sendBinary(Uint8List chunk) async {
    // Slow enough that throttled progress reports happen mid-file.
    // 16 MB/s whatever the chunk size.
    await Future<void>.delayed(Duration(milliseconds: chunk.length ~/ 16384));
    _deliver(chunk);
  }
}

void main() {
  late Directory temp;
  late Directory inbox;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('phyle_test');
    inbox = await Directory('${temp.path}/in').create();
  });
  tearDown(() => temp.delete(recursive: true));

  Future<QueuedFile> file(String name, int size) async {
    final random = Random(size);
    final f = File('${temp.path}/$name');
    await f.writeAsBytes(List.generate(size, (_) => random.nextInt(256)));
    return QueuedFile(path: f.path, name: name, size: size);
  }

  Future<void> send(
    TransferLink link,
    List<QueuedFile> files, {
    bool Function()? isCancelled,
    void Function(TransferProgress)? onProgress,
  }) => TransferEngine.sendFiles(
    session: link,
    files: files,
    ownName: 'A',
    peerName: 'B',
    onProgress: onProgress ?? (_) {},
    isCancelled: isCancelled ?? () => false,
  );

  Future<List<HistoryEntry>> receive(
    TransferLink link, {
    Future<bool> Function(IncomingOffer)? decide,
    bool Function()? isCancelled,
    void Function(TransferProgress)? onProgress,
  }) => TransferEngine.receiveFiles(
    session: link,
    decide: decide ?? (_) async => true,
    onProgress: onProgress ?? (_) {},
    isCancelled: isCancelled ?? () => false,
    saveTo: inbox,
  );

  test('files arrive byte for byte, including empty ones', () async {
    final (a, b) = MemoryLink.pair();
    final files = [
      await file('small.txt', 11),
      await file('empty.txt', 0),
      await file('big.bin', 3 * 1024 * 1024 + 7),
    ];
    final sending = send(a, files);
    // The offer is already on the wire before the receiver listens.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final saved = await receive(b);
    await sending;
    expect(saved, hasLength(3));
    for (var i = 0; i < files.length; i++) {
      expect(
        await File(saved[i].savedPath!).readAsBytes(),
        await File(files[i].path).readAsBytes(),
      );
    }
  });

  Future<double> secondsFor(int size, {int? ours, int? theirs}) async {
    final (a, b) = MemoryLink.pair();
    final files = [await file('timed.bin', size)];
    final watch = Stopwatch()..start();
    final sending = TransferEngine.sendFiles(
      session: a,
      files: files,
      ownName: 'A',
      peerName: 'B',
      onProgress: (_) {},
      isCancelled: () => false,
      limit: () => ours,
    );
    final saved = await TransferEngine.receiveFiles(
      session: b,
      decide: (_) async => true,
      onProgress: (_) {},
      isCancelled: () => false,
      saveTo: inbox,
      limit: theirs,
    );
    await sending;
    expect(
      await File(saved.single.savedPath!).readAsBytes(),
      await File(files.single.path).readAsBytes(),
    );
    return watch.elapsedMilliseconds / 1000;
  }

  test('speed limits hold, whichever side is slower', () async {
    const size = 2000000;
    expect(await secondsFor(size), lessThan(1));
    expect(await secondsFor(size, ours: 1000000), inInclusiveRange(1.5, 2.8));
    expect(await secondsFor(size, theirs: 1000000), inInclusiveRange(1.5, 2.8));
    expect(
      await secondsFor(size, ours: 1000000, theirs: 4000000),
      inInclusiveRange(1.5, 2.8),
    );
  });

  test(
    'files go to the chosen folder, or the usual one if it is gone',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => temp.path,
          );
      final chosen = await Directory('${temp.path}/chosen').create();
      final source = await file('a.bin', 100);
      for (final gone in [false, true]) {
        if (gone) await chosen.delete(recursive: true);
        final (a, b) = MemoryLink.pair();
        final sending = send(a, [source]);
        var fellBack = false;
        final saved = await TransferEngine.receiveFiles(
          session: b,
          decide: (_) async => true,
          onProgress: (_) {},
          isCancelled: () => false,
          location: () => SaveLocation(label: 'chosen', path: chosen.path),
          onFallback: () => fellBack = true,
        );
        await sending;
        expect(fellBack, gone);
        expect(
          File(saved.single.savedPath!).parent.path.replaceAll(r'\', '/'),
          (gone ? '${temp.path}/Phyle' : chosen.path).replaceAll(r'\', '/'),
        );
        if (!gone) expect(chosen.listSync(), hasLength(1));
        expect(chosen.existsSync(), !gone);
      }
    },
  );

  test('text arrives as text, next to a file, and is not saved', () async {
    final (a, b) = MemoryLink.pair();
    const text = 'Hello 👋\nhttps://example.com/?q=é';
    IncomingOffer? offer;
    final sending = send(a, [await file('x.bin', 10), QueuedFile.text(text)]);
    final saved = await receive(
      b,
      decide: (o) async {
        offer = o;
        return true;
      },
    );
    await sending;
    expect(offer!.files.map((f) => f.isText), [false, true]);
    expect(saved.map((f) => f.text), [null, text]);
    expect(saved.last.savedPath, isNull);
    expect(HistoryEntry.encodeList(saved), isNot(contains('Hello')));
    expect(inbox.listSync(), hasLength(1));
  });

  test('very long text arrives as a complete file', () async {
    final (a, b) = MemoryLink.pair();
    final text = 'é' * maxTextBytes; // two bytes each
    final sending = send(a, [QueuedFile.text(text)]);
    final saved = await receive(b);
    await sending;
    expect(saved.single.text, isNull);
    expect(await File(saved.single.savedPath!).readAsString(), text);
  });

  test('declining writes nothing and tells the sender', () async {
    final (a, b) = MemoryLink.pair();
    final sending = expectLater(
      send(a, [await file('x', 10)]),
      throwsA(isA<TransferDeclined>()),
    );
    expect(await receive(b, decide: (_) async => false), isEmpty);
    await sending;
    expect(inbox.listSync(), isEmpty);
  });

  test('losing the peer fails both sides promptly', () async {
    final (a, b) = MemoryLink.pair();
    final asked = Completer<void>();
    final sending = expectLater(
      send(a, [await file('x', 10)]),
      throwsA(isA<PeerDisconnected>()),
    );
    final receiving = expectLater(
      receive(
        b,
        decide: (_) {
          asked.complete();
          return Completer<bool>().future; // nobody answers
        },
      ),
      throwsA(isA<PeerDisconnected>()),
    );
    await asked.future;
    a.disconnect();
    await Future.wait([sending, receiving]).timeout(const Duration(seconds: 5));
  });

  for (final receiverCancels in [true, false]) {
    test('cancel by ${receiverCancels ? 'receiver' : 'sender'} '
        'stops both and removes the partial file', () async {
      final (a, b) = MemoryLink.pair();
      var cancelled = false;
      void onProgress(TransferProgress p) {
        if (p.bytesDone > 0) cancelled = true;
      }

      final files = [await file('big.bin', 4 * 1024 * 1024)];
      await Future.wait([
        expectLater(
          receiverCancels
              ? send(a, files)
              : send(
                  a,
                  files,
                  isCancelled: () => cancelled,
                  onProgress: onProgress,
                ),
          throwsA(isA<TransferCancelled>()),
        ),
        expectLater(
          receiverCancels
              ? receive(b, isCancelled: () => cancelled, onProgress: onProgress)
              : receive(b),
          throwsA(isA<TransferCancelled>()),
        ),
      ]);
      expect(inbox.listSync(), isEmpty);
    });
  }
}
