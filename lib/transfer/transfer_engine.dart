import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../android_bridge.dart';
import '../config.dart';
import '../file_groups.dart';
import '../models.dart';
import '../save_folder.dart';
import '../state/settings.dart';
import 'identity.dart';
import 'pacer.dart';
import 'transfer_link.dart';

/// What a peer is asking to send us. The UI shows this and the user
/// accepts or declines before a single byte is written to disk.
class IncomingOffer {
  const IncomingOffer({
    required this.peerName,
    required this.files,
    this.deviceKey,
  });

  final String peerName;

  /// Set only when the sender proved that this key is its own.
  final String? deviceKey;
  final List<OfferedFile> files;

  int get totalBytes => files.fold(0, (sum, f) => sum + f.size);
}

class TransferDeclined implements Exception {
  @override
  String toString() => 'The other device declined the transfer.';
}

class TransferCancelled implements Exception {
  TransferCancelled({this.byPeer = false});

  final bool byPeer;

  @override
  String toString() => byPeer
      ? 'The other device cancelled the transfer.'
      : 'Transfer cancelled.';
}

/// One ordered inbox for everything the peer sends. Control messages and
/// file data stay in arrival order, so data can never slip past while the
/// receiver is busy (for example creating the output file).
class _Inbox {
  _Inbox(TransferLink link) {
    _subscription = link.messages.listen(
      (message) {
        Object item = message;
        if (message is String) {
          try {
            item = Map<String, dynamic>.from(jsonDecode(message) as Map);
          } catch (_) {
            return; // not ours; ignore
          }
          if ((item as Map)['t'] == 'cancel') peerCancelled = true;
        }
        _queue.add(item);
        _wake();
      },
      onDone: () {
        _closed = true;
        if (!_gone.isCompleted) _gone.complete();
        _wake();
      },
    );
  }

  final Queue<Object> _queue = Queue();
  final Completer<void> _gone = Completer();
  Completer<void>? _waiter;
  bool _closed = false;
  late final StreamSubscription<Object> _subscription;

  /// Set as soon as a cancel arrives, even while we are busy sending.
  bool peerCancelled = false;

  /// Completes when the peer disconnects.
  Future<void> get gone => _gone.future;

  void _wake() {
    final waiter = _waiter;
    _waiter = null;
    waiter?.complete();
  }

  /// Next item: control message (Map) or file data (Uint8List).
  /// Returns null after [timeout] so callers can poll for cancellation.
  Future<Object?> _poll(Duration timeout) async {
    if (_queue.isEmpty) {
      if (_closed) throw PeerDisconnected();
      final waiter = _waiter = Completer<void>();
      await waiter.future.timeout(timeout, onTimeout: () {});
      if (_queue.isEmpty) {
        if (_closed) throw PeerDisconnected();
        return null;
      }
    }
    return _queue.removeFirst();
  }

  Future<Object> next({
    required Duration timeout,
    required bool Function() isCancelled,
  }) async {
    final watch = Stopwatch()..start();
    while (true) {
      if (isCancelled()) throw TransferCancelled();
      final item = await _poll(const Duration(milliseconds: 200));
      if (item is Map && item['t'] == 'cancel') {
        throw TransferCancelled(byPeer: true);
      }
      if (item != null) return item;
      if (watch.elapsed > timeout) {
        throw TimeoutException('The other device stopped responding.');
      }
    }
  }

  Future<Map<String, dynamic>> nextControl({
    Duration timeout = const Duration(minutes: 2),
    required bool Function() isCancelled,
  }) async {
    final item = await next(timeout: timeout, isCancelled: isCancelled);
    if (item is Map<String, dynamic>) return item;
    throw StateError('Unexpected file data from peer');
  }

  Future<void> dispose() => _subscription.cancel();
}

class _Speedometer {
  final Stopwatch _watch = Stopwatch()..start();
  int _lastBytes = 0;
  int _lastMillis = 0;
  double _rate = 0;

  double update(int totalBytes) {
    final millis = _watch.elapsedMilliseconds;
    final elapsed = millis - _lastMillis;
    if (elapsed >= 250) {
      final instant = (totalBytes - _lastBytes) * 1000 / elapsed;
      _rate = _rate == 0 ? instant : _rate * 0.7 + instant * 0.3;
      _lastBytes = totalBytes;
      _lastMillis = millis;
    }
    return _rate;
  }
}

/// Where received files land: Downloads where the platform has one
/// (Windows/macOS/Android), otherwise the app documents folder
/// (iOS — visible in the Files app, see Info.plist file sharing).
Future<Directory> receiveDirectory() async {
  Directory? dir;
  try {
    dir = await getDownloadsDirectory();
  } catch (_) {
    dir = null;
  }
  dir ??= await getApplicationDocumentsDirectory();
  final phyleDir = Directory('${dir.path}${Platform.pathSeparator}Phyle');
  if (!await phyleDir.exists()) await phyleDir.create(recursive: true);
  return phyleDir;
}

Future<File> _uniqueFile(Directory dir, String name) async {
  final safe = safeFileName(name);
  var candidate = File('${dir.path}${Platform.pathSeparator}$safe');
  if (!await candidate.exists()) return candidate;
  final dot = safe.lastIndexOf('.');
  final stem = dot > 0 ? safe.substring(0, dot) : safe;
  final ext = dot > 0 ? safe.substring(dot) : '';
  for (var i = 1; ; i++) {
    candidate = File('${dir.path}${Platform.pathSeparator}$stem ($i)$ext');
    if (!await candidate.exists()) return candidate;
  }
}

Future<Directory> _uniqueFolder(Directory dir, String name) async {
  for (var i = 0; ; i++) {
    final folder = Directory(
      '${dir.path}${Platform.pathSeparator}$name${i == 0 ? '' : ' ($i)'}',
    );
    if (await FileSystemEntity.type(folder.path) ==
        FileSystemEntityType.notFound) {
      return folder.create();
    }
  }
}

/// The file-transfer protocol over an open [TransferLink].
///
/// Control messages are JSON text; file contents are binary chunks.
///   sender   -> {"t":"offer","from":name,"files":[{name,size}...]}
///              ("path" for files in a folder; "key" and "sig" prove who sends;
///              long lists come first, in {"t":"offer-part","files":[...]})
///   receiver -> {"t":"accept"} | {"t":"decline"}
///              (accept may carry "limit": the most bytes per second to send)
///              ("text":true marks text to show instead of a file to save)
///   per file:  {"t":"file-start","name":...,"size":...}
///              (binary chunks)
///              {"t":"file-end"}
///   receiver -> {"t":"file-saved","name":...}
///   sender   -> {"t":"all-done"}   receiver -> {"t":"done-ack"}
///   either   -> {"t":"cancel"}
class TransferEngine {
  /// Send [files] over an already-connected [session].
  /// Returns when every file is acknowledged saved by the peer.
  static Future<void> sendFiles({
    required TransferLink session,
    required List<QueuedFile> files,
    required String ownName,
    required String peerName,
    required void Function(TransferProgress progress) onProgress,
    required bool Function() isCancelled,
    int? Function()? limit, // bytes per second; read again as it goes
    DeviceIdentity? identity,
  }) async {
    final inbox = _Inbox(session);
    try {
      final ends = session.fingerprints;
      final proof = identity == null || ends == null
          ? const <String, String>{}
          : {
              'key': identity.publicKey,
              'sig': await identity.sign(
                sender: ends.ours,
                receiver: ends.theirs,
              ),
            };
      final parts = _split(files, session.maxMessageSize - 8 * 1024);
      for (final part in parts.take(parts.length - 1)) {
        await session.sendText(jsonEncode({'t': 'offer-part', 'files': part}));
      }
      await session.sendText(
        jsonEncode({
          't': 'offer',
          'from': ownName,
          'files': parts.last,
          ...proof,
        }),
      );
      // A person has to walk over and tap Accept; give them time.
      final reply = await inbox.nextControl(
        timeout: const Duration(minutes: 10),
        isCancelled: isCancelled,
      );
      if (reply['t'] == 'decline') throw TransferDeclined();
      if (reply['t'] != 'accept') {
        throw StateError('Unexpected reply from peer: ${reply['t']}');
      }

      final chunkSize = min(PhyleConfig.chunkSize, session.maxMessageSize);
      final theirs = switch (reply['limit']) {
        final num n when n > 0 => n.toInt(),
        _ => null,
      };
      int? limitNow() {
        final ours = limit?.call();
        if (ours == null || theirs == null) return ours ?? theirs;
        return min(ours, theirs);
      }

      void checkCancelled() {
        if (isCancelled()) throw TransferCancelled();
        if (inbox.peerCancelled) throw TransferCancelled(byPeer: true);
      }

      final pacer = Pacer();
      final totalBytes = files.fold<int>(0, (sum, f) => sum + f.size);
      var sentBytes = 0;
      final speed = _Speedometer();
      var lastReport = DateTime.fromMillisecondsSinceEpoch(0);

      void report(int index, String name, {bool force = false}) {
        final now = DateTime.now();
        if (!force && now.difference(lastReport).inMilliseconds < 100) return;
        lastReport = now;
        onProgress(
          TransferProgress(
            peerName: peerName,
            fileName: name,
            fileIndex: index,
            fileCount: files.length,
            bytesDone: sentBytes,
            bytesTotal: totalBytes,
            bytesPerSecond: speed.update(sentBytes),
          ),
        );
      }

      for (var i = 0; i < files.length; i++) {
        final file = files[i];
        await session.sendText(
          jsonEncode({'t': 'file-start', 'name': file.name, 'size': file.size}),
        );
        report(i, file.name, force: true);

        final text = file.textBytes;
        final raf = text == null ? await File(file.path).open() : null;
        var at = 0;
        try {
          while (true) {
            checkCancelled();
            final rate = limitNow();
            final size = Pacer.chunkSize(chunkSize, rate);
            final Uint8List chunk;
            if (raf != null) {
              chunk = await raf.read(size);
            } else {
              final end = min(at + size, text!.length);
              chunk = Uint8List.sublistView(text, at, end);
              at = end;
            }
            if (chunk.isEmpty) break;
            await pacer.wait(chunk.length, rate, checkCancelled);
            await session.sendBinary(chunk);
            sentBytes += chunk.length;
            report(i, file.name);
          }
        } finally {
          await raf?.close();
        }

        await session.sendText(jsonEncode({'t': 'file-end'}));
        report(i, file.name, force: true);
        final ack = await inbox.nextControl(
          timeout: const Duration(minutes: 10),
          isCancelled: isCancelled,
        );
        if (ack['t'] != 'file-saved') {
          throw StateError('Unexpected reply from peer: ${ack['t']}');
        }
      }

      await session.sendText(jsonEncode({'t': 'all-done'}));
      // Best-effort final ack; the files are already saved either way.
      try {
        await inbox.nextControl(
          timeout: const Duration(seconds: 10),
          isCancelled: () => false,
        );
      } catch (_) {}
    } catch (e) {
      await _notifyCancel(session, e);
      rethrow;
    } finally {
      await inbox.dispose();
    }
  }

  /// The list of files in pieces that each fit in one message.
  static List<List<Map<String, dynamic>>> _split(
    List<QueuedFile> files,
    int maxBytes,
  ) {
    final parts = [<Map<String, dynamic>>[]];
    var used = 0;
    for (final file in files) {
      final wire = file.toWire();
      final size = utf8.encode(jsonEncode(wire)).length + 1;
      if (used + size > maxBytes && parts.last.isNotEmpty) {
        parts.add([]);
        used = 0;
      }
      parts.last.add(wire);
      used += size;
    }
    return parts;
  }

  /// Tell the peer we stopped, unless it already knows.
  static Future<void> _notifyCancel(TransferLink session, Object error) async {
    if (error is PeerDisconnected || error is TransferDeclined) return;
    if (error is TransferCancelled && error.byPeer) return;
    try {
      await session.sendText(jsonEncode({'t': 'cancel'}));
    } catch (_) {}
  }

  static Future<String?> _provenKey(
    TransferLink session,
    Map<String, dynamic> offer,
  ) async {
    final ends = session.fingerprints;
    if (ends == null) return null;
    final proven = await DeviceIdentity.verify(
      publicKey: offer['key'],
      signature: offer['sig'],
      sender: ends.theirs,
      receiver: ends.ours,
    );
    return proven ? offer['key'] as String : null;
  }

  /// Receive files over an already-connected [session].
  /// [decide] is asked once, with the full offer, before anything is
  /// written. Returns history entries for files actually saved.
  static Future<List<HistoryEntry>> receiveFiles({
    required TransferLink session,
    required Future<bool> Function(IncomingOffer offer) decide,
    required void Function(TransferProgress progress) onProgress,
    required bool Function() isCancelled,
    Directory? saveTo,
    // The user's folder, asked for once they accepted.
    SaveLocation? Function()? location,
    // That folder could not be used, so files went to the usual place.
    void Function()? onFallback,
    int? limit, // bytes per second
  }) async {
    final inbox = _Inbox(session);
    final saved = <HistoryEntry>[];
    RandomAccessFile? output;
    File? partialFile;
    try {
      final listed = <dynamic>[];
      var offerMessage = await inbox.nextControl(isCancelled: isCancelled);
      while (offerMessage['t'] == 'offer-part' && listed.length < 500000) {
        listed.addAll(offerMessage['files'] as List<dynamic>);
        offerMessage = await inbox.nextControl(isCancelled: isCancelled);
      }
      if (offerMessage['t'] != 'offer') {
        throw StateError('Unexpected message from peer: ${offerMessage['t']}');
      }
      final offer = IncomingOffer(
        peerName: offerMessage['from'] as String? ?? 'Unknown device',
        deviceKey: await _provenKey(session, offerMessage),
        files: [...listed, ...offerMessage['files'] as List<dynamic>? ?? []]
            .map(
              (f) => OfferedFile.fromWire(Map<String, dynamic>.from(f as Map)),
            )
            .toList(),
      );

      final accepted = await Future.any([
        decide(offer),
        inbox.gone.then<bool>((_) => throw PeerDisconnected()),
      ]);
      if (!accepted) {
        await session.sendText(jsonEncode({'t': 'decline'}));
        return saved;
      }
      final chosen = location?.call();
      final androidFolder = Platform.isAndroid ? chosen?.token : null;
      var dir = saveTo;
      if (dir == null && chosen != null && !Platform.isAndroid) {
        dir = await openSaveLocation(chosen);
        if (dir == null) onFallback?.call();
      }
      dir ??= await receiveDirectory();
      await session.sendText(jsonEncode({'t': 'accept', 'limit': ?limit}));

      final folders = <String, Directory>{}; // sent folder -> where it goes
      var receivedBytes = 0;
      final speed = _Speedometer();
      var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
      var currentIndex = 0;
      var currentName = '';

      void report({bool force = false}) {
        final now = DateTime.now();
        if (!force && now.difference(lastReport).inMilliseconds < 100) return;
        lastReport = now;
        onProgress(
          TransferProgress(
            peerName: offer.peerName,
            fileName: currentName,
            fileIndex: currentIndex,
            fileCount: offer.files.length,
            bytesDone: receivedBytes,
            bytesTotal: offer.totalBytes,
            bytesPerSecond: speed.update(receivedBytes),
          ),
        );
      }

      for (var i = 0; i < offer.files.length; i++) {
        final start = await inbox.nextControl(isCancelled: isCancelled);
        if (start['t'] != 'file-start') {
          throw StateError('Unexpected message from peer: ${start['t']}');
        }
        currentIndex = i;
        currentName = safeFileName(start['name'] as String? ?? 'file');
        final expectedSize = (start['size'] as num?)?.toInt() ?? 0;
        final textBytes = offer.files[i].isText ? BytesBuilder() : null;
        if (textBytes == null) {
          var into = dir;
          final path = offer.files[i].path;
          if (path != null) {
            final parts = path.split('/');
            currentName = parts.last;
            // Android moves files to their folder once they are complete.
            if (!Platform.isAndroid) {
              final top = folders[parts.first] ??= await _uniqueFolder(
                dir,
                parts.first,
              );
              into = await Directory(
                [
                  top.path,
                  ...parts.sublist(1, parts.length - 1),
                ].join(Platform.pathSeparator),
              ).create(recursive: true);
            }
          }
          partialFile = await _uniqueFile(into, currentName);
          output = await partialFile.open(mode: FileMode.write);
        } else {
          currentName = 'Text';
        }
        var fileBytes = 0;
        report(force: true);

        while (true) {
          final item = await inbox.next(
            timeout: const Duration(minutes: 2),
            isCancelled: isCancelled,
          );
          if (item is Uint8List) {
            fileBytes += item.length;
            if (textBytes == null) {
              await output!.writeFrom(item);
            } else if (fileBytes > maxTextBytes) {
              throw StateError('The text is longer than announced.');
            } else {
              textBytes.add(item);
            }
            receivedBytes += item.length;
            report();
          } else if (item is Map && item['t'] == 'file-end') {
            break;
          } else {
            throw StateError(
              'Unexpected message from peer during $currentName',
            );
          }
        }
        await output?.close();
        output = null;

        if (fileBytes != expectedSize) {
          // Truncated/corrupt: do not keep a silently broken file.
          try {
            await partialFile?.delete();
          } catch (_) {}
          throw StateError(
            '$currentName arrived incomplete ($fileBytes of $expectedSize bytes).',
          );
        }

        String? path;
        if (partialFile != null) {
          final from = partialFile.path;
          final parts = offer.files[i].path?.split('/');
          final subfolder = parts?.take(parts.length - 1).join('/');
          if (androidFolder != null) {
            path = await AndroidBridge.publishDownload(
              from,
              currentName,
              folder: androidFolder,
              subfolder: subfolder,
            );
            if (path == null) onFallback?.call();
          }
          path ??=
              await AndroidBridge.publishDownload(
                from,
                currentName,
                subfolder: subfolder,
              ) ??
              from;
        }
        saved.add(
          HistoryEntry(
            fileName: currentName,
            size: fileBytes,
            peerName: offer.peerName,
            direction: TransferDirection.received,
            at: DateTime.now(),
            savedPath: path,
            folder: topFolder(offer.files[i].path),
            text: textBytes == null
                ? null
                : utf8.decode(textBytes.takeBytes(), allowMalformed: true),
          ),
        );
        partialFile = null;
        report(force: true);
        await session.sendText(
          jsonEncode({'t': 'file-saved', 'name': currentName}),
        );
      }

      // Every file is already saved; a lost goodbye must not look like failure.
      try {
        final done = await inbox.nextControl(
          timeout: const Duration(seconds: 10),
          isCancelled: () => false,
        );
        if (done['t'] == 'all-done') {
          await session.sendText(jsonEncode({'t': 'done-ack'}));
        }
      } catch (_) {}
      return saved;
    } catch (e) {
      await _notifyCancel(session, e);
      // Clean up a partial file; never leave half a file looking whole.
      try {
        await output?.close();
      } catch (_) {}
      if (partialFile != null) {
        try {
          await partialFile.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      await inbox.dispose();
    }
  }
}
