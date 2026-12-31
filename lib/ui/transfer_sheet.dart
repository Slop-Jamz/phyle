import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../mac_bridge.dart';
import '../models.dart';
import '../state/phyle_controller.dart';
import '../windows_bridge.dart';
import 'theme.dart';
import 'widgets.dart';

/// A transfer from start to finish, over the rest of a desktop window.
class TransferSheet extends StatelessWidget {
  const TransferSheet({
    super.key,
    required this.controller,
    required this.onHide,
  });

  final PhyleController controller;

  /// Leaves the transfer running, out of the way.
  final VoidCallback onHide;

  bool get _over =>
      controller.phase == SessionPhase.done ||
      controller.phase == SessionPhase.error;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final close = _over ? controller.resetStatus : onHide;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: FocusScope(
        autofocus: true,
        child: Stack(
          children: [
            const ModalBarrier(dismissible: false, color: Color(0x730F1420)),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Semantics(
                  scopesRoute: true,
                  explicitChildNodes: true,
                  label: 'Transfer',
                  child: Material(
                    color: scheme.surface,
                    elevation: 12,
                    shadowColor: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      width: 420,
                      padding: const EdgeInsets.fromLTRB(28, 30, 28, 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: _over
                            ? _result(context, controller.transfer!)
                            : _running(context, controller.transfer!),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 4),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );

  List<Widget> _running(BuildContext context, TransferInfo transfer) {
    final progress = controller.progress;
    Widget stat(String value, String label) => SizedBox(
      width: 130,
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          Text(label, style: softText(context, 12)),
        ],
      ),
    );
    final eta = formatEta(progress?.eta).replaceFirst(' left', '');
    return [
      ProgressRing(
        fraction: progress?.fraction,
        size: 132,
        child: progress == null
            ? Icon(
                transfer.sending ? Icons.arrow_upward : Icons.arrow_downward,
                size: 34,
                color: Theme.of(context).colorScheme.primary,
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${(progress.fraction * 100).floor()}%',
                    style: const TextStyle(
                      fontSize: 27,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'of ${formatBytes(progress.bytesTotal)}',
                    style: softText(context, 11.5),
                  ),
                ],
              ),
      ),
      _title(
        transfer.sending
            ? 'Sending to ${transfer.peer}'
            : 'Receiving from ${transfer.peer}',
      ),
      Text(
        progress == null
            ? controller.statusMessage ?? 'Connecting…'
            : progress.fileCount > 1
            ? '${progress.fileName} · file ${progress.fileIndex + 1} of '
                  '${progress.fileCount}'
            : progress.fileName,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: softText(context),
      ),
      const SizedBox(height: 16),
      if (progress != null)
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            stat(formatSpeed(progress.bytesPerSecond), 'Speed'),
            stat(eta.isEmpty ? '–' : eta, 'Time left'),
          ],
        )
      else
        Text(transfer.summary, style: softText(context)),
      const SizedBox(height: 20),
      Wrap(
        spacing: 9,
        children: [
          OutlinedButton(onPressed: onHide, child: const Text('Hide')),
          // Until it is connected there is nothing to stop.
          if (controller.phase == SessionPhase.transferring)
            OutlinedButton(
              onPressed: controller.cancelActive,
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              child: const Text('Cancel'),
            ),
        ],
      ),
    ];
  }

  List<Widget> _result(BuildContext context, TransferInfo transfer) {
    final scheme = Theme.of(context).colorScheme;
    final colors = PhyleColors.of(context);
    final good = controller.phase == SessionPhase.done;
    final path = transfer.savedPath;
    return [
      Container(
        width: 84,
        height: 84,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: good ? colors.goodSoft : scheme.error.withValues(alpha: 0.12),
        ),
        child: Icon(
          good ? Icons.check_rounded : Icons.close_rounded,
          size: 44,
          color: good ? colors.good : scheme.error,
        ),
      ),
      _title(
        good
            ? (transfer.sending ? 'Sent' : 'Received')
            : (transfer.sending ? 'Not sent' : 'Not received'),
      ),
      Text(
        (good ? controller.statusMessage : controller.errorMessage) ?? '',
        textAlign: TextAlign.center,
        style: softText(context, 13.5),
      ),
      const SizedBox(height: 20),
      Wrap(
        spacing: 9,
        runSpacing: 9,
        alignment: WrapAlignment.center,
        children: [
          if (good && path != null && (Platform.isWindows || Platform.isMacOS))
            OutlinedButton.icon(
              onPressed: () {
                WindowsBridge.reveal(path);
                MacBridge.reveal(path);
              },
              icon: const Icon(Icons.folder_outlined, size: 17),
              label: const Text('Show in folder'),
            ),
          FilledButton(
            autofocus: true,
            onPressed: controller.resetStatus,
            child: const Text('Done'),
          ),
        ],
      ),
    ];
  }
}
