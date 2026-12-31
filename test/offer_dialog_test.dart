import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phyle/models.dart';
import 'package:phyle/state/phyle_controller.dart';
import 'package:phyle/state/settings.dart';
import 'package:phyle/transfer/transfer_engine.dart';
import 'package:phyle/ui/app.dart';
import 'package:phyle/ui/code_boxes.dart';

class _FakeController extends PhyleController {
  bool? answer;
  List<QueuedFile>? sent;
  List<QueuedFile> Function()? shared;

  @override
  Future<void> shareWithBrowser(List<QueuedFile> Function() outgoing) async {
    shared = outgoing;
    shareCode = 'ABCD-1234';
    notifyListeners();
  }

  @override
  Future<void> sendWithCode(String code, List<QueuedFile> files) async =>
      sent = files;

  @override
  Future<void> updateSettings(Settings changed) async {
    settings = changed;
    notifyListeners();
  }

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
      expect(find.text('Drop files here, or click to choose'), findsOneWidget);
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
    expect(copied, 'https://getphyle.com/#ABCD-1234');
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
    await t.tap(find.text('Text'));
    await t.pump();
    await t.tap(find.text('Paste'));
    await t.pump();
    expect(find.text('from clipboard'), findsOneWidget);
    // Nothing to press until it can be sent.
    expect(find.bySubtype<FilledButton>().hitTestable(), findsNothing);
    await t.tap(find.text('Code'));
    await t.pump();
    final code = find.descendant(
      of: find.byType(CodeBoxes),
      matching: find.byType(TextField),
    );
    await t.enterText(code, 'ab3');
    await t.pump();
    expect(find.text('Codes are 4 letters, then 4 numbers.'), findsOneWidget);
    await t.enterText(code, 'abcd123');
    await t.pump();
    expect(find.text('1 more character to go'), findsOneWidget);
    await t.testTextInput.receiveAction(TextInputAction.send);
    expect(controller.sent, isNull);
    await t.enterText(code, 'abcd1234');
    await t.pump();
    expect(find.text('Send text to ABCD-1234'), findsOneWidget);
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pump();
    expect(controller.sent!.single.isText, isTrue);
    expect(controller.sent!.single.size, 'from clipboard'.length);
  });

  testWidgets('a QR code lets a web browser receive', (t) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final controller = _FakeController();
    await t.pumpWidget(PhyleApp(controller: controller));
    await t.tap(find.text('Browser'));
    await t.pump();
    expect(find.text('Show QR code'), findsNothing);
    expect(find.text('Choose files to send first.'), findsOneWidget);
    await t.tap(find.text('Text'));
    await t.pump();
    await t.enterText(find.byType(TextField).first, 'hi');
    await t.pump();
    await t.tap(find.text('Show QR code'));
    await t.pump();
    expect(controller.shared!().single.isText, isTrue);
    expect(find.textContaining('getphyle.com/#get=ABCD-1234'), findsOneWidget);
    await t.tap(find.text('Stop'));
    await t.pump();
    expect(find.text('Show QR code'), findsOneWidget);
  });

  for (final size in const [Size(1100, 800), Size(390, 844)]) {
    testWidgets('settings work at ${size.width} wide', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final controller = _FakeController();
      await t.pumpWidget(PhyleApp(controller: controller));
      Future<void> toggle(String title) async {
        final row = find.widgetWithText(ListTile, title);
        await t.ensureVisible(row);
        await t.pump();
        await t.tap(find.descendant(of: row, matching: find.byType(Switch)));
      }

      await t.tap(find.text('Settings').last);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Downloads/Phyle'), findsOneWidget);
      await toggle('Play sound effects');
      await t.pump();
      expect(controller.settings.sounds, isFalse);
      await toggle('Sending speed limit');
      await t.pump();
      final box = find.byType(TextField).hitTestable().first;
      await t.enterText(box, '8');
      await t.pump();
      expect(controller.settings.sendLimit.bytesPerSecond, 1000000);
      await t.enterText(box, '');
      await t.pump();
      expect(controller.settings.sendLimit.mbps, 8);
      await controller.updateSettings(
        controller.settings.copyWith(
          saveLocation: () => const SaveLocation(label: r'D:\Stuff', path: 'x'),
        ),
      );
      await t.pump();
      expect(find.text(r'D:\Stuff'), findsOneWidget);
      controller.setOffer(offer);
      await t.pump(const Duration(seconds: 1));
      expect(find.textContaining(r'Saves to D:\Stuff.'), findsOneWidget);
      controller.setOffer(null);
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      await t.ensureVisible(find.byTooltip('Use Downloads/Phyle'));
      await t.pump();
      await t.tap(find.byTooltip('Use Downloads/Phyle'));
      await t.pump();
      expect(controller.settings.saveLocation, isNull);
    });
  }

  testWidgets('a proven device can be accepted from now on', (t) async {
    final controller = _FakeController();
    await t.pumpWidget(PhyleApp(controller: controller));
    controller.setOffer(offer);
    await t.pump(const Duration(seconds: 1));
    // Nothing proves who this is.
    expect(find.text('Always accept from this device'), findsNothing);
    controller.setOffer(null);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    controller.setOffer(
      IncomingOffer(peerName: 'My phone', files: offer.files, deviceKey: 'k'),
    );
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Always accept from this device'));
    await t.pump();
    await t.tap(find.text('Accept'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(controller.answer, isTrue);
    expect(controller.settings.trusts('k'), isTrue);
    expect(controller.settings.trusts('other'), isFalse);
    expect(controller.settings.trusts(null), isFalse);
    expect(
      controller.settings.copyWith(autoAccept: false).trusts('k'),
      isFalse,
    );
    await t.tap(find.text('Settings').last);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('My phone'), findsOneWidget);
    await t.tap(find.byTooltip('Forget My phone'));
    await t.pump();
    expect(controller.settings.trusts('k'), isFalse);
  });

  testWidgets('a nearby device is picked, and forgotten when it leaves', (
    t,
  ) async {
    final controller = _FakeController();
    const phone = NearbyDevice(
      name: 'My phone',
      host: 'h',
      port: 1,
      platform: 'android',
    );
    await t.pumpWidget(PhyleApp(controller: controller));
    expect(find.text('Searching for nearby devices…'), findsOneWidget);
    await t.tap(find.text('Text'));
    await t.pump();
    await t.enterText(find.byType(TextField).first, 'hi');
    controller.nearbyDevices = [phone];
    controller.setOffer(null);
    await t.pump();
    expect(find.text('Android · Ready to receive'), findsOneWidget);
    await t.ensureVisible(find.text('My phone'));
    await t.pump();
    await t.tap(find.text('My phone'));
    await t.pump();
    expect(find.text('Send text to My phone'), findsOneWidget);
    controller.nearbyDevices = [];
    controller.setOffer(null);
    await t.pump();
    expect(find.text('Send text to My phone'), findsNothing);
  });

  testWidgets('a transfer covers a desktop window, and can be hidden', (
    t,
  ) async {
    t.view.physicalSize = const Size(1100, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final controller = _FakeController()
      ..phase = SessionPhase.transferring
      ..transfer = const TransferInfo(
        sending: true,
        peer: 'My phone',
        summary: '1 file · 10 B',
      )
      ..progress = const TransferProgress(
        peerName: 'My phone',
        fileName: 'a.txt',
        fileIndex: 0,
        fileCount: 1,
        bytesDone: 5,
        bytesTotal: 10,
        bytesPerSecond: 1,
      );
    await t.pumpWidget(PhyleApp(controller: controller));
    expect(find.text('Sending to My phone'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    await t.tap(find.text('Hide'));
    await t.pump();
    expect(find.text('Sending to My phone'), findsNothing);
    await t.tap(find.text('Show'));
    await t.pump();
    controller
      ..phase = SessionPhase.done
      ..statusMessage = 'Sent 1 file to My phone.'
      ..setOffer(null);
    await t.pump();
    expect(find.text('Sent 1 file to My phone.'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(find.text('Sent 1 file to My phone.'), findsNothing);
    // A phone keeps the strip above its tabs instead.
    t.view.physicalSize = const Size(390, 800);
    controller
      ..phase = SessionPhase.transferring
      ..setOffer(null);
    await t.pump();
    expect(find.text('Sending to My phone'), findsNothing);
    expect(find.text('a.txt'), findsOneWidget);
  });

  testWidgets('files, folders and text handed over are ready to send', (
    t,
  ) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final temp = Directory.systemTemp.createTempSync('phyle_h');
    addTearDown(() => temp.deleteSync(recursive: true));
    File('${temp.path}/Trip/day 1/a.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('12345');
    File('${temp.path}/Trip/b.txt').writeAsStringSync('1');
    File('${temp.path}/Trip/Thumbs.db').writeAsStringSync('1');
    File('${temp.path}/c.txt').writeAsStringSync('1');
    final controller = _FakeController();
    await t.pumpWidget(PhyleApp(controller: controller));
    await t.tap(find.text('History'));
    await t.pump();
    await t.runAsync(() async {
      controller.handed.add(
        Handed(paths: ['${temp.path}/Trip', '${temp.path}/c.txt'], text: 'hi'),
      );
    });
    // Real files in a test with a fake clock: let both move.
    for (var i = 0; i < 40; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await t.pump();
    }
    expect(find.text('Trip (2 files)'), findsOneWidget);
    expect(find.text('c.txt'), findsOneWidget);
    await t.tap(find.text('Browser'));
    await t.pump();
    await t.tap(find.text('Show QR code'));
    await t.pump();
    final out = controller.shared!();
    expect(out.map((f) => f.folderPath).toSet(), {
      'Trip/day 1/a.txt',
      'Trip/b.txt',
      null,
    });
    // What is on screen is what goes.
    expect(out.any((f) => f.isText), isFalse);
    await t.tap(find.text('Text'));
    await t.pump();
    expect(controller.shared!().single.isText, isTrue);
    await t.tap(find.text('Files'));
    await t.pump();
    await t.tap(find.byTooltip('Remove').last);
    await t.pump();
    expect(find.text('c.txt'), findsNothing);
    await t.tap(find.byTooltip('Remove').first);
    await t.pump();
    expect(find.text('Trip (2 files)'), findsNothing);
    controller.handed.add(const Handed(open: 'receive'));
    await t.pump();
    await t.pump();
    expect(
      find.textContaining('Keep Phyle open on this').hitTestable(),
      findsWidgets,
    );
  });

  testWidgets('the privacy policy can be read in the app', (t) async {
    t.view.physicalSize = const Size(1100, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(PhyleApp(controller: _FakeController()));
    await t.tap(find.text('Settings').last);
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('View'));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('getphyle.com/privacy.html'), findsOneWidget);
    expect(File('docs/privacy.html').existsSync(), isTrue);
    await t.tap(find.text('Close'));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Copy link'), findsNothing);
  });

  test('settings survive a restart, and damage', () {
    const settings = Settings(
      saveLocation: SaveLocation(label: 'a', path: '/a', token: 't'),
      sounds: false,
      receiveLimit: SpeedLimit(mbps: 7, on: true),
      look: Look.dark,
    );
    final read = Settings.decode(settings.encode());
    expect(read.encode(), settings.encode());
    expect(read.receiveLimit.bytesPerSecond, 875000);
    expect(read.look, Look.dark);
    expect(read.sendLimit.bytesPerSecond, isNull);
    expect(Settings.decode('{"sounds":3}').sounds, isTrue);
    expect(Settings.decode(null).saveLocation, isNull);
  });

  test('browser transfers are capped at 500 MB', () {
    QueuedFile file(int size) => QueuedFile(path: 'x', name: 'x', size: size);
    const limit = 500 * 1024 * 1024;
    expect(PhyleController.fitsBrowser([file(limit)]), isTrue);
    expect(PhyleController.fitsBrowser([file(limit), file(1)]), isFalse);
    expect(PhyleController.fitsBrowser([]), isFalse);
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
    expect(find.text('Drop files here, or click to choose'), findsOneWidget);
  });
}
