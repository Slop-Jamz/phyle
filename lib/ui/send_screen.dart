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
import 'code_formatter.dart';
import 'widgets.dart';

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
  NearbyDevice? _selected;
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
      if (handed.open == 'send') await _pickFiles();
      if (handed.open == 'paste') await _pasteWhenAllowed();
      final text = handed.text;
      if (text != null) setState(() => _textController.text = text);
      await _addPaths(handed.paths);
    });
  }

  @override
  void dispose() {
    unawaited(_handedSub?.cancel());
    _linkCopiedTimer?.cancel();
    _codeController.dispose();
    _textController.dispose();
    super.dispose();
  }

  bool get _nothingToSend =>
      _files.isEmpty && _textController.text.trim().isEmpty;

  List<QueuedFile> _outgoing() => [
    ..._files,
    if (_textController.text.trim().isNotEmpty)
      QueuedFile.text(_textController.text),
  ];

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
    final groups = groupFiles(_files.map((f) => f.offered));
    final loose = _files.where((f) => f.folderPath == null).iterator;
    return [
      for (final group in groups)
        if (group.isFolder)
          QueuedFileRow(
            name: group.label,
            size: group.size,
            isFolder: true,
            onRemove: () => setState(
              () => _files.removeWhere(
                (f) => topFolder(f.folderPath) == group.name,
              ),
            ),
          )
        else if ((loose..moveNext()).current case final file)
          QueuedFileRow(
            name: file.name,
            size: file.size,
            onRemove: () => setState(() => _files.remove(file)),
          ),
    ];
  }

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

  /// Path 3: the other device has no Phyle, only a web browser.
  Widget _browserCard(ColorScheme scheme) {
    final code = controller.shareCode;
    final link = code == null ? null : PhyleConfig.webReceiveLink(code);
    final soft = TextStyle(color: scheme.onSurfaceVariant);
    final items = _outgoing();
    final tooBig = items.isNotEmpty && !PhyleController.fitsBrowser(items);
    if (link == null || tooBig || items.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.tonalIcon(
            onPressed: _busy || items.isEmpty || tooBig
                ? null
                : () => controller.shareWithBrowser(_outgoing),
            icon: const Icon(Icons.qr_code_2, size: 20),
            label: const Text('Show QR code'),
          ),
          if (items.isEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Choose files or type text first.',
              textAlign: TextAlign.center,
              style: soft,
            ),
          ],
          if (tooBig) ...[
            const SizedBox(height: 10),
            Text(
              'Browsers can take up to '
              '${formatBytes(PhyleConfig.maxBrowserBytes)} at a time. For more, '
              'use Phyle on both devices: it has no limit.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.error),
            ),
          ],
        ],
      );
    }
    return Column(
      children: [
        QrImageView(
          data: link,
          size: 168,
          backgroundColor: Colors.white,
          padding: const EdgeInsets.all(12),
        ),
        const SizedBox(height: 12),
        Text(
          'Scan this with the other device, then tap Accept there. '
          'Keep Phyle open.',
          textAlign: TextAlign.center,
          style: soft,
        ),
        const SizedBox(height: 8),
        Text(
          link.replaceFirst('https://', ''),
          textAlign: TextAlign.center,
          style: soft.copyWith(fontSize: 12),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: () => _copyLink(link),
              icon: Icon(_linkCopied ? Icons.check : Icons.link, size: 18),
              label: Text(_linkCopied ? 'Copied' : 'Copy link'),
            ),
            OutlinedButton(
              onPressed: controller.stopSharing,
              child: const Text('Stop'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final code = RoomCode.normalize(_codeController.text);

    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) {
        setState(() => _dragging = false);
        _addPaths(details.files.map((f) => f.path));
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Text(
            'Send',
            style: Theme.of(context).textTheme.displaySmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            'Files and text go directly to the other device. '
            'Nothing is uploaded anywhere.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 20),

          // ---- Files ----
          InkWell(
            onTap: _busy ? null : _pickFiles,
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              decoration: BoxDecoration(
                color: _dragging
                    ? scheme.primaryContainer
                    : scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: _dragging ? scheme.primary : scheme.outlineVariant,
                  width: _dragging ? 2 : 1,
                ),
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
                    Platform.isAndroid || Platform.isIOS
                        ? 'Tap to choose files'
                        : 'Drop files here, or tap to choose',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    Platform.isAndroid || Platform.isIOS
                        ? 'Any size. Multiple files are fine.'
                        : 'Any size. Multiple files and folders are fine.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (!Platform.isAndroid && !Platform.isIOS)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _busy ? null : _pickFolder,
                icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                label: const Text('Add a folder'),
              ),
            ),
          if (_files.isNotEmpty) ...[
            const SizedBox(height: 12),
            GroupCard(child: Column(children: _fileRows())),
          ],

          // ---- Text ----
          const SizedBox(height: 12),
          GroupCard(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      minLines: 2,
                      maxLines: 8,
                      keyboardType: TextInputType.multiline,
                      decoration: const InputDecoration(
                        hintText: 'Type or paste text to send',
                        border: InputBorder.none,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.content_paste_outlined, size: 20),
                    onPressed: _paste,
                    tooltip: 'Paste',
                  ),
                  if (_textController.text.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => setState(_textController.clear),
                      tooltip: 'Clear text',
                    ),
                ],
              ),
            ),
          ),

          // ---- Path 1: Nearby ----
          const SectionLabel(
            icon: Icons.wifi,
            title: 'Nearby',
            subtitle: 'Same Wi-Fi network. Tap a device — no code needed.',
            tag: 'Automatic',
          ),
          GroupCard(
            child: controller.nearbyDevices.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        Icon(
                          Icons.wifi_find_outlined,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'No devices found yet. Open Phyle on the other '
                            'device and tap Receive — it will appear here.',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      for (final device in controller.nearbyDevices)
                        DeviceRow(
                          device: device,
                          selected: _selected == device,
                          onTap: () => setState(() => _selected = device),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: (_busy || _nothingToSend || _selected == null)
                ? null
                : () => controller.sendToNearby(_selected!, _outgoing()),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: Text(
              _selected == null ? 'Send' : 'Send to ${_selected!.name}',
            ),
          ),

          // ---- Divider ----
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const Expanded(child: Divider()),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    'or',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
                const Expanded(child: Divider()),
              ],
            ),
          ),

          // ---- Path 2: Code ----
          const SectionLabel(
            icon: Icons.pin_outlined,
            title: 'Send with a code',
            subtitle:
                'Different network? Enter the code from their Receive screen.',
            tag: 'Anywhere',
          ),
          GroupCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _codeController,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      enableSuggestions: false,
                      inputFormatters: [CodeFormatter()],
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 3,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'ABCD-1234',
                        border: InputBorder.none,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  FilledButton.tonal(
                    onPressed: (_busy || _nothingToSend || code == null)
                        ? null
                        : () => controller.sendWithCode(code, _outgoing()),
                    child: const Text('Send'),
                  ),
                ],
              ),
            ),
          ),

          // ---- Path 3: a web browser ----
          if (PhyleConfig.ownRelay.isEmpty) ...[
            const SectionLabel(
              icon: Icons.qr_code_2,
              title: 'Send to a web browser',
              subtitle: 'No Phyle on the other device? They scan a QR code.',
              tag: 'No app',
            ),
            GroupCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _browserCard(scheme),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.lock_outline,
                size: 14,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                'End-to-end encrypted, peer-to-peer',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
