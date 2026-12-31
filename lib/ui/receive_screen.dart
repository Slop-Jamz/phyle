import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../config.dart';
import '../state/phyle_controller.dart';
import 'widgets.dart';

class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key, required this.controller});

  final PhyleController controller;

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  PhyleController get controller => widget.controller;
  String? _copied;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = text);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = null);
    });
  }

  @override
  void initState() {
    super.initState();
    // Opening Receive means "I'm ready" — start both paths immediately.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!controller.isReceiving &&
          controller.phase != SessionPhase.transferring) {
        controller.startReceiving();
      }
    });
  }

  Future<void> _editName() async {
    final textController = TextEditingController(text: controller.deviceName);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Device name'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'How this device appears to nearby senders',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, textController.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name != null) await controller.setDeviceName(name);
  }

  Widget _copyButton(String label, IconData icon, String text) =>
      FilledButton.tonalIcon(
        onPressed: () => _copy(text),
        icon: Icon(_copied == text ? Icons.check : icon, size: 18),
        label: Text(_copied == text ? 'Copied' : label),
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final code = controller.roomCode;
    final link = code == null ? null : PhyleConfig.webLink(code);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        Text(
          'Receive',
          style: Theme.of(context).textTheme.displaySmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          'Keep Phyle open on this screen while files arrive.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 24),

        GroupCard(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
            child: Column(
              children: [
                Icon(
                  platformIcon(PhyleController.platformName),
                  size: 40,
                  color: scheme.primary,
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        controller.deviceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      onPressed: _editName,
                      tooltip: 'Rename this device',
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                if (code != null) ...[
                  QrImageView(
                    data: link ?? 'phyle:$code',
                    size: 168,
                    backgroundColor: Colors.white,
                    padding: const EdgeInsets.all(12),
                  ),
                  const SizedBox(height: 20),
                  FittedBox(
                    child: Text(
                      code,
                      style: const TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 6,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      _copyButton('Copy code', Icons.copy_outlined, code),
                      if (link != null)
                        _copyButton('Copy link', Icons.link, link),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    link == null
                        ? 'Give this code to the sender, on any network.'
                        : 'Give this code to the sender, on any network. '
                              'No app? They can scan the QR code or open the '
                              'link to send from a web browser.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ] else
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: CircularProgressIndicator(),
                  ),
              ],
            ),
          ),
        ),

        const SectionLabel(
          icon: Icons.wifi,
          title: 'Nearby',
          subtitle:
              'Same Wi-Fi network. You appear automatically — '
              'no code needed.',
          tag: 'Automatic',
        ),
        GroupCard(
          child: ListTile(
            leading: Icon(
              controller.isReceiving
                  ? Icons.wifi_tethering
                  : Icons.wifi_off_outlined,
              color: scheme.primary,
            ),
            title: Text(
              controller.isReceiving
                  ? 'Visible to nearby devices'
                  : 'Not visible',
            ),
            subtitle: Text(
              controller.isReceiving
                  ? 'Senders on this Wi-Fi can tap ${controller.deviceName}.'
                  : 'Tap below to become visible again.',
            ),
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonal(
                onPressed: () => controller.startReceiving(),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: const Text('New code'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                onPressed: controller.isReceiving
                    ? () => controller.stopReceiving()
                    : null,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: const Text('Stop receiving'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.lock_outline, size: 14, color: scheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(
              'End-to-end encrypted, peer-to-peer',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ],
    );
  }
}
