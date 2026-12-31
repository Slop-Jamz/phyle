import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../config.dart';
import '../state/phyle_controller.dart';
import 'device_name.dart';
import 'theme.dart';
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

  bool get _busy =>
      controller.phase == SessionPhase.connecting ||
      controller.phase == SessionPhase.transferring;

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

  Widget _copyButton(String label, IconData icon, String text) =>
      OutlinedButton.icon(
        onPressed: () => _copy(text),
        icon: Icon(_copied == text ? Icons.check : icon, size: 17),
        label: Text(_copied == text ? 'Copied' : label),
      );

  Widget _statusPill() {
    final colors = PhyleColors.of(context);
    final soft = Theme.of(context).colorScheme.onSurfaceVariant;
    final on = controller.isReceiving;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: on ? colors.goodSoft : colors.track,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusDot(color: on ? colors.good : soft),
          const SizedBox(width: 8),
          Text(
            on
                ? 'Listening'
                : _busy
                ? 'Busy with a transfer'
                : 'Not receiving',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: on ? colors.good : soft,
            ),
          ),
        ],
      ),
    );
  }

  Widget _codeCard(String? code, String? link) {
    final scheme = Theme.of(context).colorScheme;
    return GroupCard(
      padding: EdgeInsets.all(
        MediaQuery.sizeOf(context).width < wideLayout ? 18 : 24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _statusPill(),
          const SizedBox(height: 16),
          if (code != null) ...[
            FittedBox(
              child: Text(
                code,
                style: TextStyle(
                  fontFamily: codeFont,
                  fontSize: 54,
                  height: 1.1,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 3,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Give this code to the sender, on any network. It stops working '
              'when you stop receiving or ask for a new one.',
              style: softText(context, 13.5),
            ),
            const SizedBox(height: 18),
            _Buttons(
              children: [
                _copyButton('Copy code', Icons.copy_outlined, code),
                if (link != null) _copyButton('Copy link', Icons.link, link),
                OutlinedButton.icon(
                  onPressed: controller.startReceiving,
                  icon: const Icon(Icons.refresh, size: 17),
                  label: const Text('New code'),
                ),
                OutlinedButton(
                  onPressed: controller.stopReceiving,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: scheme.error,
                  ),
                  child: const Text('Stop receiving', maxLines: 1),
                ),
              ],
            ),
          ] else if (_busy)
            Text(
              'A new code appears here when this transfer is finished.',
              style: softText(context, 13.5),
            )
          else ...[
            Text(
              'Nobody can send to this device right now.',
              style: softText(context, 13.5),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: controller.startReceiving,
              child: const Text('Start receiving'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _nearbyCard() {
    final colors = PhyleColors.of(context);
    final on = controller.isReceiving;
    return GroupCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            on ? Icons.wifi : Icons.wifi_off_outlined,
            size: 22,
            color: on
                ? colors.good
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  on
                      ? 'Visible to nearby devices'
                      : 'Hidden from nearby devices',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  on
                      ? 'Senders on this Wi-Fi can tap '
                            '${controller.deviceName} — no code needed.'
                      : 'It comes back when you are receiving again.',
                  style: softText(context),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined, size: 17),
            onPressed: () => editDeviceName(context, controller),
            tooltip: 'Rename this device',
          ),
        ],
      ),
    );
  }

  Widget _qrCard(String link) => GroupCard(
    padding: const EdgeInsets.all(20),
    child: Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(controlRadius),
          child: QrImageView(
            data: link,
            size: 168,
            backgroundColor: Colors.white,
            padding: const EdgeInsets.all(12),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'No app? They scan this',
          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 3),
        Text(
          'It opens Phyle in their browser, so they can send straight to '
          'this device.',
          textAlign: TextAlign.center,
          style: softText(context),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final code = controller.roomCode;
    final link = code == null ? null : PhyleConfig.webLink(code);
    return ScreenPage(
      title: 'Receive',
      subtitle: Platform.isAndroid
          ? 'You can leave Phyle while files arrive. From this screen, it '
                'also listens for 10 minutes after you leave.'
          : 'Keep Phyle open on this screen while files arrive.',
      children: [
        TwoColumns(
          leftFlex: 5,
          rightFlex: 4,
          left: _codeCard(code, link),
          right: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (link != null) ...[_qrCard(link), const SizedBox(height: 14)],
              _nearbyCard(),
            ],
          ),
        ),
        const EncryptedNote(),
      ],
    );
  }
}

/// Side by side where they fit, else two equal columns.
class _Buttons extends StatelessWidget {
  const _Buttons({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) => Wrap(
      spacing: 9,
      runSpacing: 9,
      children: [
        for (final child in children)
          size.maxWidth < 380
              ? SizedBox(width: (size.maxWidth - 9) / 2, child: child)
              : child,
      ],
    ),
  );
}
