import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../state/phyle_controller.dart';
import 'theme.dart';
import 'widgets.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key, required this.controller});

  final PhyleController controller;

  String _when(DateTime at) {
    final now = DateTime.now();
    final sameDay =
        at.year == now.year && at.month == now.month && at.day == now.day;
    final time =
        '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    return sameDay ? 'Today $time' : '${at.month}/${at.day}/${at.year} $time';
  }

  Future<void> _clear(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear history?'),
        content: const Text(
          'This empties the list. The files themselves are not touched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (sure == true) await controller.clearHistory();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PhyleColors.of(context);
    return ScreenPage(
      title: 'History',
      subtitle: 'Stored only on this device.',
      maxWidth: 820,
      children: [
        if (controller.history.isEmpty)
          const HintBar(
            'Nothing yet. Files you send and receive will show up here.',
          )
        else ...[
          for (final entry in controller.history)
            RowCard(
              leading: entry.direction == TransferDirection.sent
                  ? const IconPlate(Icons.arrow_upward)
                  : IconPlate(
                      Icons.arrow_downward,
                      color: colors.good,
                      on: colors.goodSoft,
                    ),
              title: entry.fileName,
              subtitle:
                  '${entry.direction == TransferDirection.sent ? 'To' : 'From'} '
                  '${entry.peerName} · ${formatBytes(entry.size)} · '
                  '${_when(entry.at)}',
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: () => _clear(context),
              child: const Text('Clear history'),
            ),
          ),
        ],
      ],
    );
  }
}
