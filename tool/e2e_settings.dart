// Checks that every setting does what it says, in the real app: taps the
// switches on the Settings screen, then transfers files with a second device
// played by Phyle's own transfer code. Build with -t tool/e2e_settings.dart.
// Prints PASS or FAIL lines, then "settings: finished". It replaces the saved
// settings, so do not run it where Phyle is really used.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:phyle/config.dart';
import 'package:phyle/models.dart';
import 'package:phyle/signaling/lan_signaling.dart';
import 'package:phyle/sounds.dart';
import 'package:phyle/state/phyle_controller.dart';
import 'package:phyle/state/settings.dart';
import 'package:phyle/transfer/identity.dart';
import 'package:phyle/transfer/peer_session.dart';
import 'package:phyle/transfer/transfer_engine.dart';
import 'package:phyle/ui/app.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _file = Platform.environment['SETTINGS_LOG'];

void log(String line) {
  // Android shows only print; Macs put a word in front of it.
  // ignore: avoid_print
  Platform.isAndroid ? print(line) : stdout.writeln(line);
  if (_file != null) {
    File(_file!).writeAsStringSync('$line\n', mode: FileMode.append);
  }
}

/// Stands in for the system's own window for choosing a folder.
class _Picker extends FilePicker {
  _Picker(this.folder);
  final String folder;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => folder;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Timer(const Duration(minutes: 9), () => finish('FAIL took too long'));
  try {
    await run();
    finish();
  } catch (e, stack) {
    finish('FAIL $e\n$stack');
  }
}

Future<void> finish([String? problem]) async {
  if (problem != null) log(problem);
  log('settings: finished');
  if (Platform.isAndroid) return;
  await stdout.flush();
  exit(0);
}

Future<void> run() async {
  final temporary = await getTemporaryDirectory();
  // A Mac app's own one is only made when needed.
  await temporary.create(recursive: true);
  final temp = await temporary.createTemp('settings');
  final prefs = await SharedPreferences.getInstance();
  await prefs.clear();
  final sounds = <(Sound, bool)>[];
  onSound = (sound, ok) => sounds.add((sound, ok));

  final app = PhyleController();
  runApp(PhyleApp(controller: app));
  final ui = LiveWidgetController(WidgetsBinding.instance);

  /// Also until the screen has caught up, which takes seconds on a Mac
  /// without a graphics card.
  Future<void> pause([int ms = 400]) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    for (var i = 0; i < 3; i++) {
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  Future<void> until(String what, bool Function() ready) async {
    final end = DateTime.now().add(const Duration(seconds: 60));
    while (!ready()) {
      if (DateTime.now().isAfter(end)) throw StateError('no $what');
      await pause(50);
    }
  }

  void check(String name, bool ok, [Object? detail]) => log(
    '${ok ? 'PASS' : 'FAIL'} $name${ok || detail == null ? '' : ': $detail'}',
  );

  Future<void> show(Finder finder) async {
    final list = find
        .ancestor(
          of: find.text('Appearance', skipOffstage: false),
          matching: find.byType(Scrollable, skipOffstage: false),
        )
        .first;
    if (finder.evaluate().isEmpty) {
      await ui.scrollUntilVisible(finder, 150, scrollable: list);
    }
    await ui.ensureVisible(finder);
    await pause();
  }

  Future<void> top() async {
    // Not a swipe: the list may still be moving when the next tap comes.
    final list = find.byType(Scrollable).hitTestable().first;
    ui.state<ScrollableState>(list).position.jumpTo(0);
    await pause();
  }

  Finder row(String title) => find.widgetWithText(ListTile, title);
  Future<void> toggle(String title) async {
    await top();
    await show(row(title));
    await ui.tap(
      find.descendant(of: row(title), matching: find.byType(Switch)),
    );
    await pause();
  }

  // As the app would find them at its next start.
  Future<Settings> saved() async {
    await pause();
    await prefs.reload();
    return Settings.decode(prefs.getString('settings'));
  }

  await WidgetsBinding.instance.endOfFrame;
  await pause(3000);
  final opening = Stopwatch()..start();
  await until('Settings page', () {
    return find.text('Settings').evaluate().isNotEmpty;
  });
  await ui.tap(find.text('Settings').last);
  await until('Settings page', () {
    return find.text('Appearance').hitTestable().evaluate().isNotEmpty;
  });
  log('settings: the page opened in ${opening.elapsedMilliseconds} ms');
  await pause(800);

  // ---------------------------------------------------------------- Look
  Brightness look() => Theme.of(ui.element(find.text('Appearance'))).brightness;
  await top();
  await ui.tap(find.text('Dark'));
  await pause(800);
  check(
    'Appearance: Dark',
    look() == Brightness.dark && (await saved()).look == Look.dark,
    '${look()}, using ${app.settings.look}, saved ${(await saved()).look}',
  );
  await ui.tap(find.text('Light'));
  await pause(800);
  check(
    'Appearance: Light',
    look() == Brightness.light && (await saved()).look == Look.light,
    '${look()}, using ${app.settings.look}, saved ${(await saved()).look}',
  );
  await ui.tap(find.text('Auto'));
  await pause(800);
  check(
    'Appearance: Auto follows the system',
    look() == WidgetsBinding.instance.platformDispatcher.platformBrightness,
  );

  // ---------------------------------------------------- The other device
  final other = await DeviceIdentity.fromSeed(await DeviceIdentity.newSeed());
  final bytes = Uint8List.fromList(List.generate(3000000, (i) => i * 7 % 251));
  final source = await File('${temp.path}/photo.bin').writeAsBytes(bytes);
  final files = [
    QueuedFile(path: source.path, name: 'photo.bin', size: bytes.length),
  ];

  /// Sends to the app. Returns the seconds it took after being accepted, or
  /// null if the app asked and [answer] is null.
  Future<double?> offer({
    DeviceIdentity? identity,
    String? answer,
    bool always = false,
  }) async {
    app.resetStatus();
    if (!app.isReceiving) await app.startReceiving();
    await pause(500);
    final watch = Stopwatch();
    var stop = false;
    final channel = await connectLanSignaling(
      '127.0.0.1',
      PhyleConfig.lanSignalingPort,
    );
    final session = await PeerSession.connectAsSender(channel);
    Object? failure;
    var over = false;
    final sending =
        TransferEngine.sendFiles(
          session: session,
          files: files,
          ownName: 'Other device',
          peerName: 'App',
          onProgress: (_) => watch.start(),
          isCancelled: () => stop,
          identity: identity,
        ).then<void>((_) {}, onError: (Object e) => failure = e).whenComplete(
          () {
            watch.stop();
            over = true;
          },
        );
    await until(
      'offer or transfer',
      () => app.pendingOffer != null || watch.isRunning || over,
    );
    final asked = app.pendingOffer != null;
    if (asked) {
      await pause(800);
      if (always) {
        await ui.tap(find.text('Always accept from this device'));
        await pause();
      }
      if (answer == null) stop = true;
      await ui.tap(find.text(answer ?? 'Decline'));
    }
    await sending;
    await session.close();
    await until(
      'end of the transfer',
      () => !{
        SessionPhase.connecting,
        SessionPhase.transferring,
      }.contains(app.phase),
    );
    await pause(1000);
    final said = app.errorMessage;
    app.resetStatus();
    await pause();
    if (asked && answer == null) return null;
    if (failure != null) throw StateError('$failure; the app says $said');
    return watch.elapsedMilliseconds / 1000;
  }

  // -------------------------------------------------------------- Sounds
  final free = await offer(answer: 'Accept');
  check(
    'Sounds on: plays when asked and when done',
    listEquals([for (final s in sounds) s.$1], [Sound.request, Sound.done]),
    sounds,
  );
  log('settings: the system took the sounds: ${sounds.every((s) => s.$2)}');
  if (Platform.isAndroid || Platform.isMacOS) {
    check('Sounds: the system plays them', sounds.every((s) => s.$2));
  }
  await toggle('Play sound effects');
  sounds.clear();
  await offer(answer: 'Accept');
  check(
    'Sounds off: silent',
    sounds.isEmpty && !(await saved()).sounds,
    sounds,
  );
  await toggle('Play sound effects');
  check('Sounds back on', (await saved()).sounds);

  // -------------------------------------------------------- Save location
  if (!Platform.isAndroid) {
    // Android's own folder window is used for real in e2e_android.py.
    final chosen = await Directory('${temp.path}/Chosen folder é').create();
    FilePicker.platform = _Picker(chosen.path);
    await top();
    await show(find.text('Change'));
    await ui.tap(find.text('Change'));
    await pause(800);
    check('Save location: shown', find.text(chosen.path).evaluate().isNotEmpty);
    check(
      'Save location: remembered',
      (await saved()).saveLocation?.path == chosen.path,
    );
    await offer(answer: 'Accept');
    final got = File('${chosen.path}${Platform.pathSeparator}photo.bin');
    check(
      'Save location: files go there, whole',
      got.existsSync() && listEquals(got.readAsBytesSync(), bytes),
      chosen.listSync(),
    );
    await top();
    await show(find.byTooltip('Use Downloads/Phyle'));
    await ui.tap(find.byTooltip('Use Downloads/Phyle'));
    check(
      'Save location: back to Downloads/Phyle',
      (await saved()).saveLocation == null,
    );
    await offer(answer: 'Accept');
    check(
      'Save location: files go to Downloads/Phyle again',
      chosen.listSync().length == 1 &&
          app.history.first.savedPath!.contains('Phyle'),
      app.history.first.savedPath,
    );
  }

  // --------------------------------------------------------- Speed limits
  Future<void> limit(String title, String mbps) async {
    await toggle(title);
    final box = find.descendant(
      of: row(title),
      matching: find.byType(EditableText),
    );
    await ui.tap(box);
    await pause();
    // Typing goes in as if from the keyboard.
    ui
        .state<EditableTextState>(box)
        .userUpdateTextEditingValue(
          TextEditingValue(
            text: mbps,
            selection: TextSelection.collapsed(offset: mbps.length),
          ),
          SelectionChangedCause.keyboard,
        );
    await pause();
    FocusManager.instance.primaryFocus?.unfocus();
    await pause(800);
  }

  bool aboutSix(double? s) => s != null && s > 5.5 && s < 8;
  await limit('Receiving speed limit', '4');
  check(
    'Receiving limit: saved',
    (await saved()).receiveLimit.bytesPerSecond == 500000,
  );
  final limited = await offer(answer: 'Accept');
  check(
    'Receiving limit 4 Mbps: 3 MB take 6 seconds (${limited}s, $free without)',
    aboutSix(limited) && free! < 5,
  );
  await toggle('Receiving speed limit');
  final again = await offer(answer: 'Accept');
  check('Receiving limit off: fast again (${again}s)', again! < 5);

  Future<double> sendFromApp() async {
    final server = await LanSignalingServer.start(0);
    final into = await temp.createTemp('in');
    final watch = Stopwatch();
    final receiving = server.peers.first.then((channel) async {
      final session = await PeerSession.connectAsReceiver(channel);
      await TransferEngine.receiveFiles(
        session: session,
        decide: (_) async {
          watch.start();
          return true;
        },
        onProgress: (_) {},
        isCancelled: () => false,
        saveTo: into,
      );
      watch.stop();
      await session.close();
    });
    app.resetStatus();
    await app.sendToNearby(
      NearbyDevice(name: 'Other device', host: '127.0.0.1', port: server.port),
      files,
    );
    if (app.phase != SessionPhase.done) {
      throw StateError('sending: ${app.errorMessage}');
    }
    await receiving;
    await server.close();
    app.resetStatus();
    await pause();
    return watch.elapsedMilliseconds / 1000;
  }

  final freeOut = await sendFromApp();
  await limit('Sending speed limit', '4');
  check(
    'Sending limit: saved',
    (await saved()).sendLimit.bytesPerSecond == 500000,
  );
  final limitedOut = await sendFromApp();
  check(
    'Sending limit 4 Mbps: 3 MB take 6 seconds (${limitedOut}s, $freeOut without)',
    aboutSix(limitedOut) && freeOut < 5,
  );
  await toggle('Sending speed limit');
  final againOut = await sendFromApp();
  check('Sending limit off: fast again (${againOut}s)', againOut < 5);

  // --------------------------------------------------------- Auto-accept
  check(
    'Auto-accept: a new device has to ask',
    await offer(identity: other) == null,
  );
  await offer(identity: other, answer: 'Accept', always: true);
  check('Auto-accept: remembered', (await saved()).trusts(other.publicKey));
  check(
    'Auto-accept: that device no longer asks',
    await offer(identity: other) != null,
  );
  final stranger = await DeviceIdentity.fromSeed(
    await DeviceIdentity.newSeed(),
  );
  check(
    'Auto-accept: another with the same name still asks',
    await offer(identity: stranger) == null,
  );
  await toggle('Auto-accept');
  check('Auto-accept off: asks again', await offer(identity: other) == null);
  await toggle('Auto-accept');
  check(
    'Auto-accept back on: no longer asks',
    await offer(identity: other) != null,
  );
  await top();
  await show(find.byTooltip('Forget Other device'));
  await ui.tap(find.byTooltip('Forget Other device'));
  check('Auto-accept: forgotten', (await saved()).trusted.isEmpty);
  check(
    'Auto-accept: a forgotten device asks',
    await offer(identity: other) == null,
  );

  // ------------------------------------------------------------- Windows
  if (Platform.isWindows) {
    Future<String?> registry(String key, [String? value]) async {
      final r = await Process.run('reg', [
        'query',
        'HKCU\\$key',
        ...value == null ? ['/ve'] : ['/v', value],
      ]);
      return r.exitCode == 0 ? '${r.stdout}' : null;
    }

    const run = r'Software\Microsoft\Windows\CurrentVersion\Run';
    const approved =
        r'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run';
    const menus = [
      r'Software\Classes\*\shell\Phyle',
      r'Software\Classes\Directory\shell\Phyle',
    ];
    final exe = Platform.resolvedExecutable;
    if (await registry(run, 'Phyle') != null) {
      await Process.run('reg', ['delete', 'HKCU\\$run', '/v', 'Phyle', '/f']);
    }
    await toggle('Launch at login');
    check(
      'Launch at login on: in the start-up list',
      (await registry(run, 'Phyle'))?.contains('$exe" --background') ?? false,
    );
    check('Launch at login: saved', (await saved()).launchAtLogin);
    // What Task Manager writes when the entry is switched off there.
    await Process.run('reg', [
      'add',
      'HKCU\\$approved',
      '/v',
      'Phyle',
      '/t',
      'REG_BINARY',
      '/d',
      '030000000000000000000000',
      '/f',
    ]);
    await toggle('Launch at login');
    check(
      'Launch at login off: gone from the list',
      await registry(run, 'Phyle') == null,
    );
    await toggle('Launch at login');
    check(
      'Launch at login: off and on undoes Task Manager',
      await registry(approved, 'Phyle') == null &&
          await registry(run, 'Phyle') != null,
    );
    await toggle('Launch at login');

    await toggle('Send from File Explorer');
    final on = [for (final m in menus) await registry(m)];
    check(
      'File Explorer on: in both menus',
      on.every((v) => v != null && v.contains('Send with Phyle')),
      on,
    );
    await toggle('Send from File Explorer');
    final off = [for (final m in menus) await registry(m)];
    check(
      'File Explorer off: gone from both',
      off.every((v) => v == null),
      off,
    );
  }
  await temp.delete(recursive: true);
}
