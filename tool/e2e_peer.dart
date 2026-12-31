// The desktop side of the Android end-to-end test (tool/e2e_android.py).
// Uses the app's own pairing, connection and transfer code, without the UI.
//
// PEER_MODE=send|receive|share (send to a web browser)  PEER_CODE=ABCD-1234  PEER_PATH=<file or folder>
// PEER_LIMIT=<most bytes per second to receive, if any>
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:phyle/mac_bridge.dart';
import 'package:phyle/models.dart';
import 'package:phyle/save_folder.dart';
import 'package:phyle/signaling/auto_signaling.dart';
import 'package:phyle/state/settings.dart';
import 'package:phyle/transfer/peer_session.dart';
import 'package:phyle/transfer/transfer_engine.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  final code = env['PEER_CODE']!;
  final path = env['PEER_PATH']!;
  void log(String message) => stdout.writeln('peer: $message');
  try {
    final mode = env['PEER_MODE'];
    if (mode == 'send' || mode == 'share') {
      final PeerSession session;
      if (mode == 'share') {
        final host = AutoSignaling.host(code);
        log('waiting');
        await host.peerJoined;
        session = await PeerSession.connectAsReceiver(host);
      } else {
        session = await PeerSession.connectAsSender(
          await AutoSignaling.guest(code),
        );
      }
      log('connected');
      final file = File(path);
      await TransferEngine.sendFiles(
        session: session,
        files: [
          QueuedFile(
            path: path,
            name: path.split('/').last,
            size: await file.length(),
          ),
        ],
        ownName: 'Desktop',
        peerName: 'Phone',
        onProgress: (_) {},
        isCancelled: () => false,
      );
      log('sent');
      await session.close();
    } else {
      if (Platform.isMacOS) {
        final folder = (await receiveDirectory()).path;
        final token = await MacBridge.bookmark(folder);
        final again = await openSaveLocation(
          SaveLocation(label: folder, token: token),
        );
        log('remembers the folder: ${token != null && again != null}');
        final wav = await rootBundle.load('assets/request.wav');
        log('plays: ${await MacBridge.playSound(wav.buffer.asUint8List())}');
      }
      final signaling = AutoSignaling.host(code);
      log('waiting');
      await signaling.peerJoined;
      final session = await PeerSession.connectAsReceiver(signaling);
      log('connected');
      final watch = Stopwatch();
      final saved = await TransferEngine.receiveFiles(
        session: session,
        decide: (_) async {
          watch.start();
          return true;
        },
        limit: int.tryParse(env['PEER_LIMIT'] ?? ''),
        onProgress: (_) {},
        isCancelled: () => false,
        // "downloads": wherever the app itself saves on this system.
        saveTo: path == 'downloads' ? null : Directory(path),
      );
      for (final item in saved.where((f) => f.text != null)) {
        log('text ${jsonEncode(item.text)}');
      }
      log('took ${watch.elapsed.inSeconds} seconds');
      log('received ${saved.map((f) => f.savedPath).join(', ')}');
      await session.close();
    }
    await stdout.flush();
    exit(0);
  } catch (e, stack) {
    log('FAILED $e\n$stack');
    await stdout.flush();
    exit(1);
  }
}
