import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../android_bridge.dart';
import '../config.dart';
import '../save_folder.dart';
import '../state/phyle_controller.dart';
import '../state/settings.dart';
import 'theme.dart';
import 'widgets.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.controller});

  final PhyleController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = controller.settings;
    final custom = settings.saveLocation != null;
    return ScreenPage(
      title: 'Settings',
      maxWidth: 820,
      children: [
        GroupCard(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: LayoutBuilder(
              builder: (context, size) {
                final name = Row(
                  children: [
                    Icon(Icons.contrast, color: scheme.primary),
                    const SizedBox(width: 16),
                    const Text(
                      'Appearance',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                );
                final choice = Segmented(
                  options: const [
                    (Look.system, 'Auto', null),
                    (Look.light, 'Light', null),
                    (Look.dark, 'Dark', null),
                  ],
                  value: settings.look,
                  onChanged: (look) => controller.updateSettings(
                    controller.settings.copyWith(look: look),
                  ),
                );
                return size.maxWidth < 420
                    ? Column(
                        children: [name, const SizedBox(height: 10), choice],
                      )
                    : Row(
                        children: [
                          Expanded(child: name),
                          SizedBox(width: 210, child: choice),
                        ],
                      );
              },
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (Platform.isWindows) ...[
          GroupCard(
            child: _Row(
              icon: Icons.power_settings_new,
              title: 'Launch at login',
              subtitle:
                  'Ready to receive as soon as your PC starts. Closing the '
                  'window keeps Phyle running by the clock.',
              onTap: () => _setLaunch(!settings.launchAtLogin),
              trailing: Switch(
                value: settings.launchAtLogin,
                onChanged: _setLaunch,
              ),
            ),
          ),
          const SizedBox(height: 12),
          GroupCard(
            child: _Row(
              icon: Icons.mouse_outlined,
              title: 'Send from File Explorer',
              subtitle:
                  'Right-click files and folders to send them. On Windows 11 '
                  'it is under "Show more options".',
              onTap: () => _setExplorer(!settings.explorerMenu),
              trailing: Switch(
                value: settings.explorerMenu,
                onChanged: _setExplorer,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        GroupCard(
          child: Column(
            children: [
              _Row(
                icon: Icons.verified_user_outlined,
                title: 'Auto-accept',
                subtitle: settings.trusted.isEmpty
                    ? 'To add a device, send something from it and tick '
                          '"Always accept from this device" here.'
                    : 'Accept from these devices without asking',
                trailing: Switch(
                  value: settings.autoAccept && settings.trusted.isNotEmpty,
                  onChanged: settings.trusted.isEmpty
                      ? null
                      : (on) => controller.updateSettings(
                          controller.settings.copyWith(autoAccept: on),
                        ),
                ),
              ),
              for (final device in settings.trusted)
                ListTile(
                  contentPadding: const EdgeInsets.only(left: 56, right: 12),
                  title: Text(device.name),
                  trailing: IconButton(
                    tooltip: 'Forget ${device.name}',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => controller.updateSettings(
                      controller.settings.copyWith(
                        trusted: [
                          for (final d in controller.settings.trusted)
                            if (d.key != device.key) d,
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GroupCard(
          child: _Row(
            icon: Icons.folder_outlined,
            title: 'Default save location',
            subtitle: settings.saveLocation?.label ?? defaultSaveLabel,
            onTap: _chooseFolder,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (custom)
                  IconButton(
                    tooltip: 'Use $defaultSaveLabel',
                    icon: const Icon(Icons.restart_alt),
                    onPressed: () => controller.updateSettings(
                      controller.settings.copyWith(saveLocation: () => null),
                    ),
                  ),
                OutlinedButton(
                  onPressed: _chooseFolder,
                  child: const Text('Change'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        GroupCard(
          child: _Row(
            icon: Icons.music_note_outlined,
            title: 'Play sound effects',
            subtitle: 'When someone wants to send, and when a transfer is done',
            onTap: () => _setSounds(!settings.sounds),
            trailing: Switch(value: settings.sounds, onChanged: _setSounds),
          ),
        ),
        const SizedBox(height: 12),
        GroupCard(
          child: Column(
            children: [
              _LimitRow(
                icon: Icons.arrow_upward,
                title: 'Sending speed limit',
                limit: settings.sendLimit,
                onChanged: (limit) => controller.updateSettings(
                  controller.settings.copyWith(sendLimit: limit),
                ),
              ),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
              _LimitRow(
                icon: Icons.arrow_downward,
                title: 'Receiving speed limit',
                limit: settings.receiveLimit,
                onChanged: (limit) => controller.updateSettings(
                  controller.settings.copyWith(receiveLimit: limit),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            '8 Mbps is 1 MB per second. The receiving limit starts with the '
            'next transfer, and needs Phyle 2.0 or newer on the sender.',
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
        ),
        if (Platform.isAndroid) ...[
          const SizedBox(height: 12),
          const GroupCard(
            child: _Row(
              icon: Icons.notifications_outlined,
              title: 'Notifications',
              subtitle: 'Incoming files and progress while you use other apps',
              onTap: AndroidBridge.openNotificationSettings,
              trailing: OutlinedButton(
                onPressed: AndroidBridge.openNotificationSettings,
                child: Text('Change'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          GroupCard(
            child: Column(
              children: [
                for (final (which, title, subtitle) in const [
                  ('all', 'Home screen widget', 'Send, Paste and Receive'),
                  ('receive', 'Small widget', 'Just Receive'),
                ])
                  _Row(
                    icon: Icons.widgets_outlined,
                    title: title,
                    subtitle: subtitle,
                    trailing: OutlinedButton(
                      onPressed: () => _addWidget(context, which),
                      child: const Text('Add'),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        GroupCard(
          child: _Row(
            icon: Icons.shield_outlined,
            title: 'Privacy',
            subtitle: 'No account, no tracking, no uploads',
            onTap: () => _showPrivacy(context),
            trailing: OutlinedButton(
              onPressed: () => _showPrivacy(context),
              child: const Text('View'),
            ),
          ),
        ),
        const SizedBox(height: 24),
        Text(
          'Phyle ${PhyleConfig.version}',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  // Keep in step with docs/privacy.html.
  Future<void> _showPrivacy(BuildContext context) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Privacy'),
      content: const SingleChildScrollView(
        child: Text(
          'Phyle has no account, no ads and no tracking. Its makers receive '
          'nothing from your device.\n\n'
          'Files and text go straight to the other device, encrypted. They '
          'are never stored on a server.\n\n'
          'To connect devices, Phyle uses public pairing servers (EMQX, '
          'HiveMQ and Mosquitto) and a Google server that tells a device its '
          'own internet address. They can see your IP address, but not your '
          'files, their names or the code. The device you connect to also '
          'sees your IP address.\n\n'
          'On the same Wi-Fi, devices with Phyle open can see your device '
          'name.\n\n'
          'Your history, settings and trusted devices stay on this device. '
          'Clear history in History, or remove everything by uninstalling '
          'Phyle.\n\n'
          'Full policy: ${PhyleConfig.privacyPage}',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Clipboard.setData(
            const ClipboardData(text: PhyleConfig.privacyPage),
          ),
          child: const Text('Copy link'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  Future<void> _addWidget(BuildContext context, String which) async {
    final asked = await AndroidBridge.addWidget(which);
    if (asked == true || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Hold an empty spot on your home screen, tap Widgets, and pick Phyle.',
        ),
      ),
    );
  }

  void _setLaunch(bool on) => controller.updateSettings(
    controller.settings.copyWith(launchAtLogin: on),
  );

  void _setExplorer(bool on) =>
      controller.updateSettings(controller.settings.copyWith(explorerMenu: on));

  void _setSounds(bool on) =>
      controller.updateSettings(controller.settings.copyWith(sounds: on));

  Future<void> _chooseFolder() async {
    final chosen = await chooseSaveLocation();
    if (chosen == null) return;
    await controller.updateSettings(
      controller.settings.copyWith(saveLocation: () => chosen),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    required this.trailing,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(cardRadius),
    ),
    leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
    title: Text(
      title,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    ),
    subtitle: subtitle == null
        ? null
        : Text(
            subtitle!,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: softText(context),
          ),
    onTap: onTap,
    trailing: trailing,
  );
}

class _LimitRow extends StatefulWidget {
  const _LimitRow({
    required this.icon,
    required this.title,
    required this.limit,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final SpeedLimit limit;
  final ValueChanged<SpeedLimit> onChanged;

  @override
  State<_LimitRow> createState() => _LimitRowState();
}

class _LimitRowState extends State<_LimitRow> {
  late final _text = TextEditingController(text: '${widget.limit.mbps}');
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    // An empty or zero box goes back to the number in use.
    _focus.addListener(() {
      if (!_focus.hasFocus) _text.text = '${widget.limit.mbps}';
    });
  }

  @override
  void didUpdateWidget(_LimitRow old) {
    super.didUpdateWidget(old);
    // Saved settings arrive after the first frame.
    if (!_focus.hasFocus) _text.text = '${widget.limit.mbps}';
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _set({int? mbps, bool? on}) => widget.onChanged(
    SpeedLimit(mbps: mbps ?? widget.limit.mbps, on: on ?? widget.limit.on),
  );

  @override
  Widget build(BuildContext context) => _Row(
    icon: widget.icon,
    title: widget.title,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 104,
          child: TextField(
            controller: _text,
            focusNode: _focus,
            enabled: widget.limit.on,
            textAlign: TextAlign.end,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(5),
            ],
            decoration: const InputDecoration(
              isDense: true,
              suffixText: ' Mbps',
            ),
            onChanged: (text) {
              final mbps = int.tryParse(text) ?? 0;
              if (mbps > 0) _set(mbps: mbps);
            },
          ),
        ),
        const SizedBox(width: 6),
        Switch(
          value: widget.limit.on,
          onChanged: (on) => _set(on: on),
        ),
      ],
    ),
  );
}
