import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../android_bridge.dart';
import '../file_groups.dart';
import '../models.dart';
import '../state/phyle_controller.dart';
import '../state/settings.dart';
import 'history_screen.dart';
import 'receive_screen.dart';
import 'send_screen.dart';
import 'settings_screen.dart';
import 'sidebar.dart';
import 'theme.dart';
import 'transfer_sheet.dart';
import 'widgets.dart';

/// The shell: a sidebar where there is room, tabs at the bottom on phones.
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

  /// Set when the user puts the transfer out of the way.
  TransferInfo? _minimised;

  bool get _showSheet =>
      _controller.transfer != null &&
      !identical(_controller.transfer, _minimised) &&
      _controller.pendingOffer == null &&
      const {
        SessionPhase.connecting,
        SessionPhase.transferring,
        SessionPhase.done,
        SessionPhase.error,
      }.contains(_controller.phase);

  void _open(int tab) {
    setState(() => _tab = tab);
    _controller.receiveOpen = tab == 1;
    if (tab == 1) AndroidBridge.askForNotifications();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) => MaterialApp(
      title: 'Phyle',
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: phyleTheme(Brightness.light),
      darkTheme: phyleTheme(Brightness.dark),
      themeMode: switch (_controller.settings.look) {
        Look.system => ThemeMode.system,
        Look.light => ThemeMode.light,
        Look.dark => ThemeMode.dark,
      },
      home: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => _home(context),
      ),
    ),
  );

  Widget _home(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= wideLayout;
    // On a phone the strip above the tabs shows the same.
    final sheet = wide && _showSheet;
    final screens = [
      SendScreen(
        controller: _controller,
        onHanded: (handed) => _open(handed.open == 'receive' ? 1 : 0),
      ),
      ReceiveScreen(controller: _controller),
      HistoryScreen(controller: _controller),
      SettingsScreen(controller: _controller),
    ];
    return Stack(
      children: [
        ExcludeFocus(
          excluding: sheet,
          child: Scaffold(
            body: SafeArea(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide)
                    Sidebar(controller: _controller, tab: _tab, onTab: _open),
                  Expanded(
                    child: IndexedStack(
                      index: _tab,
                      sizing: StackFit.expand,
                      children: [
                        for (final (i, screen) in screens.indexed)
                          TickerMode(
                            enabled: i == _tab,
                            child: ExcludeFocus(
                              excluding: i != _tab,
                              child: screen,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!sheet)
                  _StatusBanner(
                    controller: _controller,
                    onExpand: wide && _minimised != null
                        ? () => setState(() => _minimised = null)
                        : null,
                  ),
                if (!wide)
                  NavigationBar(
                    selectedIndex: _tab,
                    onDestinationSelected: _open,
                    destinations: [
                      for (final (icon, label) in destinations)
                        NavigationDestination(icon: Icon(icon), label: label),
                    ],
                  ),
              ],
            ),
          ),
        ),
        if (sheet)
          TransferSheet(
            controller: _controller,
            onHide: () => setState(() => _minimised = _controller.transfer),
          ),
      ],
    );
  }
}

/// Transfer progress / result, pinned above the tab bar so it is
/// visible from every screen.
class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.controller, this.onExpand});

  final PhyleController controller;

  /// Back to the large view, where there is one.
  final VoidCallback? onExpand;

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
          ProgressRing(fraction: progress.fraction),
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
          if (onExpand != null)
            TextButton(onPressed: onExpand, child: const Text('Show')),
          TextButton(
            onPressed: controller.cancelActive,
            child: const Text('Cancel'),
          ),
        ],
      );
    } else if (phase == SessionPhase.done && controller.statusMessage != null) {
      content = Row(
        children: [
          Icon(Icons.check_circle, color: PhyleColors.of(context).good),
          const SizedBox(width: 12),
          Expanded(child: Text(controller.statusMessage!)),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            tooltip: 'Dismiss',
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
            tooltip: 'Dismiss',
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
        color: scheme.surface,
        borderRadius: BorderRadius.circular(cardRadius),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: content,
    );
  }
}
