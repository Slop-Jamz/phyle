import 'package:material_ui/material_ui.dart';

import '../models.dart';

/// Clean, concise section header: title, one-line explanation, small tag.
/// e.g. "Nearby" / "Same Wi-Fi network. Tap a device — no code needed."
/// with an "Automatic" tag.
class SectionLabel extends StatelessWidget {
  const SectionLabel({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tag,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String tag;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              tag,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A grouped, rounded card like iOS Settings groups.
class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      // Rows draw their tap ripple on this.
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

IconData platformIcon(String platform) => switch (platform) {
  'windows' => Icons.laptop_windows_outlined,
  'macos' => Icons.laptop_mac_outlined,
  'android' => Icons.phone_android_outlined,
  'ios' => Icons.phone_iphone_outlined,
  _ => Icons.devices_outlined,
};

class DeviceRow extends StatelessWidget {
  const DeviceRow({
    super.key,
    required this.device,
    required this.selected,
    required this.onTap,
  });

  final NearbyDevice device;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      leading: CircleAvatar(
        backgroundColor: scheme.primaryContainer,
        child: Icon(
          platformIcon(device.platform),
          color: scheme.onPrimaryContainer,
        ),
      ),
      title: Text(
        device.name,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: const Text('Ready to receive'),
      trailing: selected
          ? Icon(Icons.check_circle, color: scheme.primary)
          : Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
      onTap: onTap,
    );
  }
}

class QueuedFileRow extends StatelessWidget {
  const QueuedFileRow({
    super.key,
    required this.name,
    required this.size,
    required this.onRemove,
    this.isFolder = false,
  });

  final String name;
  final int size;
  final bool isFolder;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: Icon(
        isFolder ? Icons.folder_outlined : Icons.insert_drive_file_outlined,
        color: scheme.primary,
      ),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(formatBytes(size)),
      trailing: IconButton(
        icon: const Icon(Icons.close, size: 18),
        onPressed: onRemove,
        tooltip: 'Remove',
      ),
    );
  }
}

/// Circular progress with percentage in the middle, Apple-style.
class ProgressRing extends StatelessWidget {
  const ProgressRing({super.key, required this.fraction, this.size = 72});

  final double fraction;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            width: size,
            height: size,
            child: CircularProgressIndicator(
              value: fraction <= 0 ? null : fraction,
              strokeWidth: 6,
              backgroundColor: scheme.surfaceContainerHighest,
              color: scheme.primary,
            ),
          ),
          Text(
            '${(fraction * 100).round()}%',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
