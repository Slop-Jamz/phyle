import 'package:material_ui/material_ui.dart';

import '../state/phyle_controller.dart';
import '../state/settings.dart';
import 'device_name.dart';
import 'theme.dart';
import 'widgets.dart';

/// The screens, in the order of their tabs.
const destinations = [
  (Icons.arrow_upward, 'Send'),
  (Icons.arrow_downward, 'Receive'),
  (Icons.history, 'History'),
  (Icons.settings_outlined, 'Settings'),
];

class Sidebar extends StatelessWidget {
  const Sidebar({
    super.key,
    required this.controller,
    required this.tab,
    required this.onTab,
  });

  final PhyleController controller;
  final int tab;
  final ValueChanged<int> onTab;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = PhyleColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;

    Widget item(int i) {
      final (icon, label) = destinations[i];
      final color = i == tab ? scheme.primary : scheme.onSurfaceVariant;
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Tappable(
          onTap: () => onTab(i),
          selected: i == tab,
          radius: 10,
          color: i == tab ? scheme.primaryContainer : Colors.transparent,
          hoverColor: colors.track,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Icon(icon, size: 20, color: color),
                const SizedBox(width: 11),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      width: 228,
      decoration: BoxDecoration(
        color: colors.sunken,
        border: Border(right: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 20, 14, 8),
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 6, bottom: 20),
                  child: Row(
                    children: [
                      Image.asset(
                        'assets/icon.png',
                        width: 42,
                        height: 42,
                        filterQuality: FilterQuality.medium,
                        excludeFromSemantics: true,
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Phyle',
                              style: TextStyle(
                                fontSize: 20,
                                height: 1.15,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                              ),
                            ),
                            Text(
                              'Peer-to-peer transfer',
                              style: softText(context, 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                for (var i = 0; i < 4; i++) item(i),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Tooltip(
                  message: 'Rename this device',
                  child: Tappable(
                    onTap: () => editDeviceName(context, controller),
                    color: scheme.surface,
                    border: BorderSide(color: scheme.outlineVariant),
                    radius: 12,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Icon(
                            platformIcon(PhyleController.platformName),
                            size: 20,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  controller.deviceName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  controller.isReceiving
                                      ? 'Ready to receive'
                                      : 'Not receiving',
                                  style: softText(context, 12),
                                ),
                              ],
                            ),
                          ),
                          StatusDot(
                            color: controller.isReceiving
                                ? colors.good
                                : colors.faint,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => controller.updateSettings(
                    controller.settings.copyWith(
                      look: dark ? Look.light : Look.dark,
                    ),
                  ),
                  icon: Icon(
                    dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                    size: 17,
                  ),
                  label: Text(dark ? 'Light mode' : 'Dark mode'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
