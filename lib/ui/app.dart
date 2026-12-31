import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../file_groups.dart';
import '../models.dart';
import '../state/phyle_controller.dart';
import 'history_screen.dart';
import 'receive_screen.dart';
import 'send_screen.dart';
import 'settings_screen.dart';
import 'widgets.dart';

/// Apple-like shell: bottom tab bar on phones, sidebar on desktop.
/// One obvious action per screen, grouped cards, system blue accent.
class PhyleApp extends StatefulWidget {
  const PhyleApp({super.key, this.controller});

  /// Injected by tests; the app creates its own.
  final PhyleController? controller;

  @override
  State<PhyleApp> createState() => _PhyleAppState();
}

class _PhyleAppState extends State<PhyleApp> {
  late final PhyleController _controller =
      widget.controller ?? PhyleController();
  // This State sits above MaterialApp, so its own context has no Navigator.
  // Dialogs must go through the app's navigator instead.
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  int _tab = 0;
  bool _offerDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_maybeShowOffer);
    _controller.addListener(_maybeShowText);
    _controller.init();
  }

  @override
  void dispose() {
    _controller.removeListener(_maybeShowOffer);
    _controller.removeListener(_maybeShowText);
    _controller.dispose();
    super.dispose();
  }

  void _maybeShowText() {
    final received = _controller.receivedText;
    final navigator = _navigatorKey.currentState;
    if (received == null || !mounted || navigator == null) return;
    _controller.receivedText = null;
    showDialog<void>(
      context: navigator.context,
      barrierDismissible: false, // Closing loses the text.
      builder: (dialogContext) => AlertDialog(
        title: Text('Text from ${received.peerName}'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: SingleChildScrollView(child: SelectableText(received.text!)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: received.text!));
              if (dialogContext.mounted) Navigator.pop(dialogContext);
            },
            icon: const Icon(Icons.copy_outlined, size: 18),
            label: const Text('Copy'),
          ),
        ],
      ),
    );
  }

  void _maybeShowOffer() {
    final offer = _controller.pendingOffer;
    final navigator = _navigatorKey.currentState;
    if (!mounted || navigator == null) return;
    if (offer == null) {
      // The sender went away before the user answered.
      if (_offerDialogOpen) {
        _offerDialogOpen = false;
        navigator.pop();
      }
      return;
    }
    if (_offerDialogOpen) return;
    _offerDialogOpen = true;
    final texts = offer.files.where((f) => f.isText).length;
    final files = offer.files.length - texts;
    var always = false;
    showDialog<void>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.file_download_outlined, size: 36),
        title: Text(
          '${offer.peerName} wants to send you '
          '${describeItems(files, texts)}',
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final file in groupFiles(offer.files).take(200))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Icon(
                          file.isText
                              ? Icons.notes_outlined
                              : file.isFolder
                              ? Icons.folder_outlined
                              : Icons.insert_drive_file_outlined,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            file.isText ? 'Text' : file.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(formatBytes(file.size)),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                if (files == 0)
                  const Text('You can read and copy it here. It is not saved.')
                else
                  ListenableBuilder(
                    listenable: _controller,
                    builder: (context, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total ${formatBytes(offer.totalBytes)}. '
                          'Saves to ${_controller.saveLabel}.',
                        ),
                        const SizedBox(height: 4),
                        TextButton.icon(
                          onPressed: _controller.chooseOfferLocation,
                          icon: const Icon(Icons.folder_outlined, size: 18),
                          label: const Text('Save somewhere else'),
                        ),
                      ],
                    ),
                  ),
                if (offer.deviceKey != null)
                  StatefulBuilder(
                    builder: (context, setLocal) => CheckboxListTile(
                      value: always,
                      onChanged: (on) => setLocal(() => always = on!),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('Always accept from this device'),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              _offerDialogOpen = false;
              Navigator.pop(dialogContext);
              _controller.answerOffer(false);
            },
            child: const Text('Decline'),
          ),
          FilledButton(
            onPressed: () {
              _offerDialogOpen = false;
              Navigator.pop(dialogContext);
              if (always) _controller.alwaysAccept(offer);
              _controller.answerOffer(true);
            },
            child: const Text('Accept'),
          ),
        ],
      ),
    );
  }

  ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF007AFF), // Apple system blue
      brightness: brightness,
    );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: brightness == Brightness.light
          ? Colors.white
          : Colors.black,
      useMaterial3: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Phyle',
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final screens = [
            SendScreen(
              controller: _controller,
              onHanded: (handed) =>
                  setState(() => _tab = handed.open == 'receive' ? 1 : 0),
            ),
            ReceiveScreen(controller: _controller),
            HistoryScreen(controller: _controller),
            SettingsScreen(controller: _controller),
          ];
          final wide = MediaQuery.sizeOf(context).width >= 760;
          return Scaffold(
            body: SafeArea(
              child: Row(
                children: [
                  if (wide)
                    NavigationRail(
                      selectedIndex: _tab,
                      onDestinationSelected: (i) => setState(() => _tab = i),
                      labelType: NavigationRailLabelType.all,
                      leading: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Text(
                          'Phyle',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      destinations: const [
                        NavigationRailDestination(
                          icon: Icon(Icons.arrow_upward_outlined),
                          selectedIcon: Icon(Icons.arrow_upward),
                          label: Text('Send'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.arrow_downward_outlined),
                          selectedIcon: Icon(Icons.arrow_downward),
                          label: Text('Receive'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.history_outlined),
                          selectedIcon: Icon(Icons.history),
                          label: Text('History'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.settings_outlined),
                          selectedIcon: Icon(Icons.settings),
                          label: Text('Settings'),
                        ),
                      ],
                    ),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 640),
                        child: IndexedStack(index: _tab, children: screens),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _StatusBanner(controller: _controller),
                if (!wide)
                  NavigationBar(
                    selectedIndex: _tab,
                    onDestinationSelected: (i) => setState(() => _tab = i),
                    destinations: const [
                      NavigationDestination(
                        icon: Icon(Icons.arrow_upward_outlined),
                        selectedIcon: Icon(Icons.arrow_upward),
                        label: 'Send',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.arrow_downward_outlined),
                        selectedIcon: Icon(Icons.arrow_downward),
                        label: 'Receive',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.history_outlined),
                        selectedIcon: Icon(Icons.history),
                        label: 'History',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.settings_outlined),
                        selectedIcon: Icon(Icons.settings),
                        label: 'Settings',
                      ),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Transfer progress / result, pinned above the tab bar so it is
/// visible from every screen.
class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.controller});

  final PhyleController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final phase = controller.phase;
    final progress = controller.progress;

    Widget? content;
    if (phase == SessionPhase.connecting ||
        (phase == SessionPhase.transferring && progress == null)) {
      content = Row(
        children: [
          const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          const SizedBox(width: 14),
          Expanded(child: Text(controller.statusMessage ?? 'Connecting…')),
        ],
      );
    } else if (phase == SessionPhase.transferring && progress != null) {
      content = Row(
        children: [
          ProgressRing(fraction: progress.fraction, size: 56),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  progress.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  '${formatBytes(progress.bytesDone)} of '
                  '${formatBytes(progress.bytesTotal)} · '
                  '${formatSpeed(progress.bytesPerSecond)}'
                  '${progress.eta != null ? ' · ${formatEta(progress.eta)}' : ''}'
                  '${progress.fileCount > 1 ? ' · file ${progress.fileIndex + 1} of ${progress.fileCount}' : ''}',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: controller.cancelActive,
            child: const Text('Cancel'),
          ),
        ],
      );
    } else if (phase == SessionPhase.done && controller.statusMessage != null) {
      content = Row(
        children: [
          Icon(Icons.check_circle, color: scheme.primary),
          const SizedBox(width: 12),
          Expanded(child: Text(controller.statusMessage!)),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: controller.resetStatus,
          ),
        ],
      );
    } else if (phase == SessionPhase.error && controller.errorMessage != null) {
      content = Row(
        children: [
          Icon(Icons.error_outline, color: scheme.error),
          const SizedBox(width: 12),
          Expanded(child: Text(controller.errorMessage!)),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: controller.resetStatus,
          ),
        ],
      );
    }

    if (content == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: content,
    );
  }
}
