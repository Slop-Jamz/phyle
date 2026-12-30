import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../state/phyle_controller.dart';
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        Text(
          'History',
          style: Theme.of(context).textTheme.displaySmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          'Stored only on this device.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        if (controller.history.isEmpty)
          GroupCard(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: [
                  Icon(Icons.history, size: 36, color: scheme.onSurfaceVariant),
                  const SizedBox(height: 12),
                  const Text(
                    'Nothing yet',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Files you send and receive will show up here.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          )
        else
          GroupCard(
            child: Column(
              children: [
                for (final entry in controller.history)
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: scheme.primaryContainer,
                      child: Icon(
                        entry.direction == TransferDirection.sent
                            ? Icons.arrow_upward
                            : Icons.arrow_downward,
                        color: scheme.onPrimaryContainer,
                        size: 18,
                      ),
                    ),
                    title: Text(
                      entry.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${entry.direction == TransferDirection.sent ? 'To' : 'From'} '
                      '${entry.peerName} · ${formatBytes(entry.size)} · '
                      '${_when(entry.at)}',
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
