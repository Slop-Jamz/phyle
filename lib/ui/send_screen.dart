import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../config.dart';
import '../file_groups.dart';
import '../models.dart';
import '../state/phyle_controller.dart';
import 'code_boxes.dart';
import 'code_formatter.dart';
import 'theme.dart';
import 'widgets.dart';

enum _What { files, text }

enum _Where { nearby, code, browser }

class SendScreen extends StatefulWidget {
  const SendScreen({super.key, required this.controller, this.onHanded});

  final PhyleController controller;

  /// Phyle was opened for something, so the right screen should show.
  final void Function(Handed)? onHanded;

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  final List<QueuedFile> _files = [];
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _textController = TextEditingController();
  _What _what = _What.files;
  _Where _where = _Where.nearby;
  final _scroll = ScrollController();
  bool _showTips = false;
  bool _showAll = false;
  NearbyDevice? _picked;
  bool _dragging = false;
  bool _linkCopied = false;
  Timer? _linkCopiedTimer;

  PhyleController get controller => widget.controller;
  bool get _busy =>
      controller.phase == SessionPhase.connecting ||
      controller.phase == SessionPhase.transferring;

  StreamSubscription<Handed>? _handedSub;

  @override
  void initState() {
    super.initState();
    _handedSub = controller.handed.stream.listen((handed) async {
      widget.onHanded?.call(handed);
      if (_busy) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      final text = handed.text;
      setState(() {
        if (text != null) _textController.text = text;
        if (handed.open == 'send' || handed.paths.isNotEmpty) {
          _what = _What.files;
        } else if (handed.open == 'paste' || text != null) {
          _what = _What.text;
        }
      });
      if (handed.open == 'send') await _pickFiles();
      if (handed.open == 'paste') await _pasteWhenAllowed();
      await _addPaths(handed.paths);
    });
  }

  @override
  void dispose() {
    unawaited(_handedSub?.cancel());
    _linkCopiedTimer?.cancel();
    _scroll.dispose();
    _codeController.dispose();
    _textController.dispose();
    super.dispose();
  }

  /// What is on screen is what goes: the files or the text.
  List<QueuedFile> _outgoing() => switch (_what) {
    _What.files => [..._files],
    _What.text => [
      if (_textController.text.trim().isNotEmpty)
        QueuedFile.text(_textController.text),
    ],
  };

  /// Null once a device that was picked goes away.
  NearbyDevice? get _selected =>
      controller.nearbyDevices.contains(_picked) ? _picked : null;

  /// Puts the clipboard's text where the cursor is.
  Future<void> _paste() async {
    final pasted = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (!mounted || pasted == null || pasted.isEmpty) return;
    final value = _textController.value;
    final at = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    setState(() {
      _textController.value = TextEditingValue(
        text: value.text.replaceRange(at.start, at.end, pasted),
        selection: TextSelection.collapsed(offset: at.start + pasted.length),
      );
    });
  }

  Future<void> _pasteCode() async {
    final pasted = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (!mounted || pasted == null) return;
    setState(() {
      _codeController.value = CodeFormatter().formatEditUpdate(
        TextEditingValue.empty,
        TextEditingValue(
          text: pasted,
          selection: TextSelection.collapsed(offset: pasted.length),
        ),
      );
    });
  }

  static String _nameOf(String path) =>
      path.split(RegExp(r'[/\\]')).lastWhere((p) => p.isNotEmpty);

  /// Android only shows the clipboard to an app that has the focus, which
  /// takes a moment after a widget opened it.
  Future<void> _pasteWhenAllowed() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        continue;
      }
      final before = _textController.text;
      await _paste();
      if (!mounted || _textController.text != before) return;
    }
  }

  Future<void> _addPaths(Iterable<String> paths) async {
    final known = {for (final file in _files) file.path};
    Future<void> add(File file, [String? folderPath]) async {
      if (!known.add(file.path)) return;
      try {
        _files.add(
          QueuedFile(
            path: file.path,
            name: _nameOf(file.path),
            size: await file.length(),
            folderPath: folderPath,
          ),
        );
      } catch (_) {} // gone, or not ours to read
    }

    for (final path in paths) {
      if (await FileSystemEntity.isFile(path)) {
        await add(File(path));
      } else if (await FileSystemEntity.isDirectory(path)) {
        final folder = _nameOf(path);
        // Without following links, which can lead in circles.
        final inside = Directory(path)
            .list(recursive: true, followLinks: false)
            .handleError((_) {}); // folders we may not open
        await for (final entry in inside) {
          if (entry is! File) continue;
          final name = _nameOf(entry.path).toLowerCase();
          if (const {'.ds_store', 'thumbs.db', 'desktop.ini'}.contains(name)) {
            continue;
          }
          final below = entry.path
              .substring(path.length)
              .split(RegExp(r'[/\\]'))
              .where((p) => p.isNotEmpty);
          await add(entry, [folder, ...below].join('/'));
        }
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _pickFolder() async {
    final path = await FilePicker.platform.getDirectoryPath();
    if (path != null) await _addPaths([path]);
  }

  /// One row per file, and one per folder.
  List<Widget> _fileRows() {
    Widget row(IconData icon, String name, int size, VoidCallback onRemove) =>
        RowCard(
          leading: IconPlate(icon),
          title: name,
          subtitle: formatBytes(size),
          trailing: IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: _busy ? null : () => setState(onRemove),
            tooltip: 'Remove',
          ),
        );
    final groups = groupFiles(_files.map((f) => f.offered));
    final loose = _files.where((f) => f.folderPath == null).iterator;
    return [
      for (final group in groups)
        if (group.isFolder)
          row(
            Icons.folder_outlined,
            group.label,
            group.size,
            () => _files.removeWhere(
              (f) => topFolder(f.folderPath) == group.name,
            ),
          )
        else if ((loose..moveNext()).current case final file)
          row(
            _isPicture(file.name)
                ? Icons.image_outlined
                : Icons.insert_drive_file_outlined,
            file.name,
            file.size,
            () => _files.remove(file),
          ),
    ];
  }

  /// A long list would push everything else off the screen.
  List<Widget> _shortened(List<Widget> rows) {
    const few = 4;
    if (rows.length <= few + 1) return rows;
    return [
      ...rows.take(_showAll ? rows.length : few),
      TextButton(
        onPressed: () => setState(() => _showAll = !_showAll),
        child: Text(_showAll ? 'Show fewer' : 'Show ${rows.length - few} more'),
      ),
    ];
  }

  static bool _isPicture(String name) => RegExp(
    r'\.(jpe?g|png|gif|webp|heic|bmp)$',
    caseSensitive: false,
  ).hasMatch(name);

  Future<void> _pickFiles() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null) return;
    await _addPaths(result.files.map((f) => f.path).whereType<String>());
  }

  Future<void> _copyLink(String link) async {
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    setState(() => _linkCopied = true);
    _linkCopiedTimer?.cancel();
    _linkCopiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _linkCopied = false);
    });
  }

  Future<void> _setWhere(_Where where) async {
    setState(() => _where = where);
    // A code nobody can see any more should not stay open.
    if (where != _Where.browser && controller.shareCode != null) {
      await controller.stopSharing();
    }
  }

  static final bool _phone = Platform.isAndroid || Platform.isIOS;

  // ---- What ----

  Widget _filesPanel() {
    final scheme = Theme.of(context).colorScheme;
    if (_files.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CustomPaint(
            foregroundPainter: DashedBorder(
              _dragging ? scheme.primary : scheme.outline,
            ),
            child: Tappable(
              onTap: _busy ? null : _pickFiles,
              color: _dragging ? scheme.primaryContainer : scheme.surface,
              hoverColor: scheme.primaryContainer.withValues(alpha: 0.5),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  vertical: _phone ? 26 : 38,
                  horizontal: 16,
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.file_upload_outlined,
                      size: 36,
                      color: scheme.primary,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _phone
                          ? 'Tap to choose files'
                          : 'Drop files here, or click to choose',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _phone
                          ? 'Any size. Multiple files are fine.'
                          : 'Any size. Multiple files and folders are fine.',
                      textAlign: TextAlign.center,
                      style: softText(context),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (!_phone)
            Align(
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextButton(
                  onPressed: _busy ? null : _pickFolder,
                  child: const Text('Choose a folder instead'),
                ),
              ),
            ),
        ],
      );
    }
    final total = _files.fold<int>(0, (sum, f) => sum + f.size);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._shortened(_fileRows()),
        const SizedBox(height: 2),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _pickFiles,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add files'),
              ),
            ),
            if (!_phone) ...[
              const SizedBox(width: 9),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _pickFolder,
                  icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                  label: const Text('Add a folder'),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '${describeItems(_files.length, 0)} · ${formatBytes(total)}'
          '${_dragging ? ' · drop to add more' : ''}',
          style: softText(context),
        ),
      ],
    );
  }

  Widget _textPanel() {
    final length = _textController.text.characters.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _textController,
          minLines: _phone ? 4 : 7,
          maxLines: 14,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(
            hintText: 'Type or paste text to send',
            filled: true,
            fillColor: Theme.of(context).colorScheme.surface,
            contentPadding: const EdgeInsets.all(16),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            TextButton.icon(
              onPressed: _paste,
              icon: const Icon(Icons.content_paste_outlined, size: 17),
              label: const Text('Paste'),
            ),
            if (length > 0)
              TextButton(
                onPressed: () => setState(_textController.clear),
                child: const Text('Clear'),
              ),
            const Spacer(),
            Text(
              '$length character${length == 1 ? '' : 's'}',
              style: softText(context, 12.5),
            ),
          ],
        ),
      ],
    );
  }

  // ---- Where ----

  Widget _nearbyPanel() {
    final devices = controller.nearbyDevices;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final device in devices)
          DeviceTile(
            device: device,
            selected: _selected == device,
            onTap: () =>
                setState(() => _picked = _selected == device ? null : device),
          ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // Once something is found, there is no need to keep moving.
            if (devices.isEmpty) ...[
              const PulseDot(),
              const SizedBox(width: 8),
              Text(
                'Searching for nearby devices…',
                style: softText(context, 13.5),
              ),
            ],
            TextButton(
              onPressed: () => setState(() => _showTips = !_showTips),
              child: const Text('Not seeing a device?'),
            ),
          ],
        ),
        if (_showTips)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Both devices need to be on the same Wi-Fi, with Phyle open on '
              'the other one. If it still does not show up, use Code: that '
              'works on any network.',
              style: softText(context),
            ),
          ),
      ],
    );
  }

  Widget _codePanel() {
    final problem = CodeBoxes.problem(_codeController.text);
    return Column(
      children: [
        const SizedBox(height: 8),
        CodeBoxes(
          controller: _codeController,
          onChanged: () => setState(() {}),
          onSubmitted: _send,
        ),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              problem?.text ?? 'Code complete',
              style: softText(context).copyWith(
                color: problem?.wrong ?? false
                    ? Theme.of(context).colorScheme.error
                    : null,
              ),
            ),
            TextButton(onPressed: _pasteCode, child: const Text('Paste code')),
          ],
        ),
      ],
    );
  }

  /// The other device has no Phyle, only a web browser.
  Widget _browserPanel() {
    final code = controller.shareCode;
    if (code == null) return const SizedBox.shrink();
    final link = PhyleConfig.webReceiveLink(code)!;
    return GroupCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(controlRadius),
            child: QrImageView(
              data: link,
              size: 176,
              backgroundColor: Colors.white,
              padding: const EdgeInsets.all(12),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Waiting for them to scan…',
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          Text(
            'Scan this with the other device, then tap Accept there. '
            'Keep Phyle open.',
            textAlign: TextAlign.center,
            style: softText(context),
          ),
          const SizedBox(height: 6),
          Text(
            link.replaceFirst('https://', ''),
            textAlign: TextAlign.center,
            style: softText(context, 12),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 9,
            runSpacing: 9,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: () => _copyLink(link),
                icon: Icon(_linkCopied ? Icons.check : Icons.link, size: 17),
                label: Text(_linkCopied ? 'Copied' : 'Copy link'),
              ),
              OutlinedButton(
                onPressed: controller.stopSharing,
                child: const Text('Stop'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---- Send ----

  /// What has to happen first. Null when [_send] can go.
  ({String text, bool error})? _missing(List<QueuedFile> items) {
    ({String text, bool error}) hint(String text, {bool error = false}) =>
        (text: text, error: error);
    if (_busy) return hint('One transfer at a time: this one is still going.');
    if (items.isEmpty) {
      return hint(
        _what == _What.files
            ? 'Choose files to send first.'
            : 'Type or paste some text first.',
      );
    }
    return switch (_where) {
      _Where.nearby when controller.nearbyDevices.isEmpty => hint(
        'Open Phyle on the other device, and it appears here.',
      ),
      _Where.nearby when _selected == null => hint('Pick a device above.'),
      _Where.code when RoomCode.normalize(_codeController.text) == null => hint(
        'Enter the code from their Receive screen.',
      ),
      _Where.browser when !PhyleController.fitsBrowser(items) => hint(
        'Browsers can take up to ${formatBytes(PhyleConfig.maxBrowserBytes)} '
        'at a time. For more, use Phyle on both devices: it has no limit.',
        error: true,
      ),
      _ => null,
    };
  }

  void _send() {
    final items = _outgoing();
    if (_missing(items) != null) return;
    switch (_where) {
      case _Where.nearby:
        controller.sendToNearby(_selected!, items);
      case _Where.code:
        controller.sendWithCode(
          RoomCode.normalize(_codeController.text)!,
          items,
        );
      case _Where.browser:
        controller.shareWithBrowser(_outgoing);
    }
  }

  /// The button to press next, or null while something is missing.
  Widget? _button() {
    if (_where == _Where.browser && controller.shareCode != null) return null;
    final items = _outgoing();
    if (_missing(items) != null) return null;
    if (_where == _Where.browser) {
      return PrimaryButton(
        label: 'Show QR code',
        icon: Icons.qr_code_2,
        onPressed: _send,
      );
    }
    final what = _what == _What.text ? 'text' : describeItems(items.length, 0);
    final to = _where == _Where.nearby
        ? _selected!.name
        : RoomCode.normalize(_codeController.text);
    return PrimaryButton(
      label: 'Send $what to $to',
      icon: Icons.arrow_upward,
      onPressed: _send,
    );
  }

  Widget _hint() {
    if (_where == _Where.browser && controller.shareCode != null) {
      return const SizedBox.shrink();
    }
    final missing = _missing(_outgoing());
    return missing == null
        ? const SizedBox.shrink()
        : HintBar(missing.text, error: missing.error);
  }

  @override
  Widget build(BuildContext context) {
    final button = _button();
    // On a narrow screen the button stays in reach of the thumb, above the
    // tabs or the keyboard, however long the page is.
    final narrow = MediaQuery.sizeOf(context).width < wideLayout;
    final page = _page(narrow ? _hint() : button ?? _hint());
    if (!narrow) return page;
    return Column(
      children: [
        Expanded(child: page),
        if (button != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
            child: SizedBox(width: double.infinity, child: button),
          ),
      ],
    );
  }

  Widget _page(Widget next) {
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) {
        setState(() {
          _dragging = false;
          _what = _What.files;
        });
        _addPaths(details.files.map((f) => f.path));
      },
      child: ScreenPage(
        title: 'Send',
        scroll: _scroll,
        subtitle:
            'Files and text go directly to the other device. '
            'Nothing is uploaded anywhere.',
        children: [
          TwoColumns(
            left: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const StepLabel('1 · What'),
                Segmented(
                  options: const [
                    (_What.files, 'Files', Icons.insert_drive_file_outlined),
                    (_What.text, 'Text', Icons.notes),
                  ],
                  value: _what,
                  onChanged: (what) => setState(() => _what = what),
                ),
                const SizedBox(height: 14),
                switch (_what) {
                  _What.files => _filesPanel(),
                  _What.text => _textPanel(),
                },
              ],
            ),
            right: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const StepLabel('2 · Where'),
                Segmented(
                  options: [
                    (_Where.nearby, 'Nearby', null),
                    (_Where.code, 'Code', null),
                    if (PhyleConfig.ownRelay.isEmpty)
                      (_Where.browser, 'Browser', null),
                  ],
                  value: _where,
                  onChanged: _setWhere,
                ),
                const SizedBox(height: 14),
                Text(switch (_where) {
                  _Where.nearby =>
                    'Same Wi-Fi network. Pick a device — no code needed.',
                  _Where.code =>
                    'Different network? Enter the code from their Receive '
                        'screen.',
                  _Where.browser =>
                    'No Phyle on the other device? They scan a QR code and '
                        'get it in their browser.',
                }, style: softText(context, 13.5)),
                const SizedBox(height: 12),
                switch (_where) {
                  _Where.nearby => _nearbyPanel(),
                  _Where.code => _codePanel(),
                  _Where.browser => _browserPanel(),
                },
                const SizedBox(height: 14),
                next,
              ],
            ),
          ),
          const EncryptedNote(),
        ],
      ),
    );
  }
}
