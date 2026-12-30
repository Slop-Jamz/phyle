import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../state/phyle_controller.dart';
import 'widgets.dart';

class SendScreen extends StatefulWidget {
  const SendScreen({super.key, required this.controller});

  final PhyleController controller;

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  final List<QueuedFile> _files = [];
  final TextEditingController _codeController = TextEditingController();
  NearbyDevice? _selected;
  bool _dragging = false;

  PhyleController get controller => widget.controller;
  bool get _busy =>
      controller.phase == SessionPhase.connecting ||
      controller.phase == SessionPhase.transferring;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _addPaths(Iterable<String> paths) async {
    for (final path in paths) {
      final file = File(path);
      if (!await file.exists()) continue;
      final name = path.split(RegExp(r'[/\\]')).last;
      if (_files.any((f) => f.path == path)) continue;
      _files.add(QueuedFile(path: path, name: name, size: await file.length()));
    }
    if (mounted) setState(() {});
  }

  Future<void> _pickFiles() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null) return;
    await _addPaths(result.files.map((f) => f.path).whereType<String>());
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
            'Files go directly to the other device. '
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
                    'Any size. Multiple files are fine.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (_files.isNotEmpty) ...[
            const SizedBox(height: 12),
            GroupCard(
              child: Column(
                children: [
                  for (var i = 0; i < _files.length; i++)
                    QueuedFileRow(
                      file: _files[i],
                      onRemove: () => setState(() => _files.removeAt(i)),
                    ),
                ],
              ),
            ),
          ],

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
            onPressed: (_busy || _files.isEmpty || _selected == null)
                ? null
                : () => controller.sendToNearby(_selected!, List.of(_files)),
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
                    onPressed: (_busy || _files.isEmpty || code == null)
                        ? null
                        : () => controller.sendWithCode(code, List.of(_files)),
                    child: const Text('Send'),
                  ),
                ],
              ),
            ),
          ),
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
