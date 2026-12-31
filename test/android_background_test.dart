import 'package:flutter_test/flutter_test.dart';
import 'package:phyle/android_background.dart';
import 'package:phyle/models.dart';
import 'package:phyle/state/phyle_controller.dart';
import 'package:phyle/transfer/transfer_engine.dart';

class _Phyle extends PhyleController {
  bool? answer;
  bool cancelled = false;

  @override
  void answerOffer(bool accept) {
    answer = accept;
    super.answerOffer(accept);
  }

  @override
  void cancelActive() {
    cancelled = true;
    super.cancelActive();
  }

  void set(SessionPhase to, {String? message, String? error}) {
    phase = to;
    statusMessage = message;
    errorMessage = error;
    notifyListeners();
  }

  void changed() => notifyListeners();
}

void main() {
  const offer = IncomingOffer(
    peerName: 'MacBook',
    files: [OfferedFile(name: 'a.jpg', size: 2048)],
  );
  late _Phyle phyle;
  late AndroidBackground background;
  Map<String, Object?>? running, alert;
  var ended = 0;

  Future<void> begin(WidgetTester t) async {
    running = alert = null;
    ended = 0;
    phyle = _Phyle();
    background = AndroidBackground(
      phyle,
      show: (status) {
        running = status;
        if (status == null) ended++;
      },
      alert: (a) => alert = a,
    )..start();
    addTearDown(background.dispose);
  }

  testWidgets('a transfer goes on in the background, and reports', (t) async {
    await begin(t);
    phyle.transfer = const TransferInfo(
      sending: false,
      peer: 'MacBook',
      summary: '1 file',
    );
    phyle.set(SessionPhase.transferring);
    await t.pump(const Duration(milliseconds: 1));
    expect(running!['title'], 'Receiving from MacBook');
    background.left();
    phyle.progress = const TransferProgress(
      peerName: 'x',
      fileName: 'a',
      fileIndex: 0,
      fileCount: 1,
      bytesDone: 50,
      bytesTotal: 200,
      bytesPerSecond: 10,
    );
    phyle.changed();
    await t.pump(const Duration(seconds: 1));
    expect(running!['percent'], 25);
    expect(running!['text'], startsWith('25% · '));
    expect(running!['button'], 'Cancel');

    phyle.progress = null;
    phyle.set(SessionPhase.done, message: 'Received 1 file.');
    expect(alert!['title'], 'Received 1 file.');
    await t.pump(const Duration(seconds: 4));
    expect(running, isNull);
    background.returned();
    expect(alert, isNull);
  });

  testWidgets('Accept and Decline only answer their own offer', (t) async {
    await begin(t);
    phyle.set(SessionPhase.transferring);
    phyle.pendingOffer = offer;
    phyle.changed();
    expect(alert, isNull, reason: 'the app itself is asking');
    background.left();
    expect(alert!['title'], 'MacBook wants to send you 1 file');
    final first = alert!['id']! as int;

    phyle.pendingOffer = null;
    phyle.changed();
    expect(alert, isNull);
    phyle.pendingOffer = const IncomingOffer(peerName: 'Stranger', files: []);
    phyle.changed();
    background.pressed('accept', first);
    expect(phyle.answer, isNull);
    background.pressed('accept', alert!['id']! as int);
    expect(phyle.answer, isTrue);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('listens for ten minutes after leaving Receive', (t) async {
    await begin(t);
    phyle.roomCode = 'ABCD-1234';
    background.left();
    await t.pump(const Duration(seconds: 1));
    expect(running, isNull, reason: 'another screen was open');
    background.returned();

    phyle.receiveOpen = true;
    background.left();
    expect(running!['text'], 'Code ABCD-1234');
    // The code goes away for a moment when a transfer starts or ends.
    phyle.roomCode = null;
    phyle.changed();
    await t.pump(const Duration(seconds: 1));
    phyle.roomCode = 'EFGH-5678';
    phyle.changed();
    await t.pump(const Duration(seconds: 3));
    expect(ended, 0);
    expect(running!['text'], 'Code EFGH-5678');
    await t.pump(const Duration(minutes: 10));
    await t.pump(const Duration(seconds: 3));
    expect(running, isNull);

    background.returned();
    background.left();
    expect(running, isNotNull);
    background.pressed('stop', 0);
    await t.pump(const Duration(seconds: 3));
    expect(running, isNull);
    background.returned();
  });

  testWidgets('Cancel cancels, without reporting it as a problem', (t) async {
    await begin(t);
    phyle.set(SessionPhase.transferring);
    background.left();
    background.pressed('cancel', 0);
    expect(phyle.cancelled, isTrue);
    phyle.set(SessionPhase.error, error: 'Transfer cancelled.');
    expect(alert, isNull);
    await t.pump(const Duration(seconds: 4));

    phyle.set(SessionPhase.transferring);
    phyle.set(SessionPhase.error, error: 'The connection was lost.');
    expect(alert!['text'], 'The connection was lost.');
    await t.pump(const Duration(seconds: 4));
    background.returned();
  });
}
