import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phyle/models.dart';
import 'package:phyle/state/phyle_controller.dart';
import 'package:phyle/transfer/transfer_engine.dart';
import 'package:phyle/ui/app.dart';

class _FakeController extends PhyleController {
  bool? answer;
  List<QueuedFile>? sent;

  @override
  Future<void> sendWithCode(String code, List<QueuedFile> files) async =>
      sent = files;

  @override
  Future<void> init() async {}
  @override
  Future<void> startReceiving({bool keepStatus = false}) async {}
  @override
  Future<void> stopReceiving() async {}
  @override
  void answerOffer(bool accept) {
    answer = accept;
    super.answerOffer(accept);
  }

  void setOffer(IncomingOffer? offer) {
    pendingOffer = offer;
    notifyListeners();
  }
}

void main() {
  const offer = IncomingOffer(
    peerName: 'Other PC',
    files: [OfferedFile(name: 'photo.jpg', size: 2048)],
  );

  testWidgets('an incoming offer shows a working Accept dialog', (t) async {
    final controller = _FakeController();
    await t.pumpWidget(PhyleApp(controller: controller));
    for (var i = 0; i < 2; i++) {
      controller.answer = null;
      controller.setOffer(offer);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Other PC wants to send you 1 file'), findsOneWidget);
      await t.tap(find.text('Accept'));
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      expect(controller.answer, isTrue);
      expect(find.text('Accept'), findsNothing);
      expect(find.text('Drop files here, or tap to choose'), findsOneWidget);
    }
  });

  testWidgets('Copy code and Copy link work', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final controller = _FakeController()..roomCode = 'ABCD-1234';
    await t.pumpWidget(PhyleApp(controller: controller));
    await t.tap(find.text('Receive'));
    await t.pump();
    await t.ensureVisible(find.text('Copy code'));
    await t.tap(find.text('Copy code'));
    await t.pump();
    expect(copied, 'ABCD-1234');
    expect(find.text('Copied'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    expect(find.text('Copy code'), findsOneWidget);
    await t.tap(find.text('Copy link'));
    await t.pump();
    expect(copied, 'https://slop-jamz.github.io/phyle/#ABCD-1234');
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('received text is shown and can be copied', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final controller = _FakeController();
    await t.pumpWidget(PhyleApp(controller: controller));
    controller.setOffer(
      const IncomingOffer(
        peerName: 'iPhone',
        files: [OfferedFile(name: 'Text.txt', size: 5, isText: true)],
      ),
    );
    await t.pump(const Duration(seconds: 1));
    expect(find.text('iPhone wants to send you text'), findsOneWidget);
    await t.tap(find.text('Accept'));
    await t.pump(const Duration(seconds: 1));
    controller.receivedText = HistoryEntry(
      fileName: 'Text',
      size: 5,
      peerName: 'iPhone',
      direction: TransferDirection.received,
      at: DateTime(2026),
      text: 'hello',
    );
    controller.setOffer(null); // notifies
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Text from iPhone'), findsOneWidget);
    expect(find.text('hello'), findsOneWidget);
    await t.tap(find.text('Copy'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(copied, 'hello');
    expect(find.text('Text from iPhone'), findsNothing);
  });

  testWidgets('text can be pasted and sent without any file', (t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? {'text': 'from clipboard'}
          : null,
    );
    final controller = _FakeController();
    await t.pumpWidget(PhyleApp(controller: controller));
    await t.tap(find.byTooltip('Paste'));
    await t.pump();
    expect(find.text('from clipboard'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('ABCD-1234'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.enterText(find.byType(TextField).last, 'abcd1234');
    await t.pump();
    await t.ensureVisible(find.text('Send').last);
    await t.tap(find.widgetWithText(FilledButton, 'Send').last);
    await t.pump();
    expect(controller.sent!.single.isText, isTrue);
    expect(controller.sent!.single.size, 'from clipboard'.length);
  });

  testWidgets('the dialog closes if the sender disconnects', (t) async {
    final controller = _FakeController();
    await t.pumpWidget(PhyleApp(controller: controller));
    controller.setOffer(offer);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Accept'), findsOneWidget);
    controller.setOffer(null);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Accept'), findsNothing);
    expect(find.text('Drop files here, or tap to choose'), findsOneWidget);
  });
}
