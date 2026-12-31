import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'android_bridge.dart';
import 'models.dart';
import 'state/phyle_controller.dart';
import 'transfer/transfer_engine.dart';

/// Android freezes apps soon after they are left. This keeps Phyle running
/// while files move, and for [listenFor] after its Receive screen (or a QR
/// code for a browser) was left, so there is time to pass on the code. It
/// decides what the notifications say; TransferService.kt shows them.
class AndroidBackground {
  AndroidBackground(
    this._phyle, {
    this.show = AndroidBridge.showRunning,
    this.alert = AndroidBridge.showAlert,
  });

  static const listenFor = Duration(minutes: 10);

  final PhyleController _phyle;

  /// Null ends it.
  final void Function(Map<String, Object?>? status) show;
  final void Function(Map<String, Object?>? alert) alert;

  AppLifecycleListener? _lifecycle;
  bool _hidden = false;
  bool _listening = false; // since the app was left
  Timer? _listenEnd;
  Timer? _next;
  Timer? _ending;
  Map<String, Object?>? _shown;
  bool _wasBusy = false;
  bool _cancelled = false;
  IncomingOffer? _offer;
  int _offerId = 0;

  void start() {
    _lifecycle = AppLifecycleListener(onHide: left, onShow: returned);
    AndroidBridge.onAction = pressed;
    _phyle.addListener(_changed);
  }

  void dispose() {
    _phyle.removeListener(_changed);
    _lifecycle?.dispose();
    for (final timer in [_listenEnd, _next, _ending]) {
      timer?.cancel();
    }
  }

  void left() {
    _hidden = true;
    _listen();
    if (_offer != null) _alertOffer(_offer!);
    _update();
  }

  void returned() {
    _hidden = false;
    _listening = false;
    _listenEnd?.cancel();
    alert(null);
    _update();
  }

  /// A button on one of the notifications.
  void pressed(String action, int id) {
    switch (action) {
      case 'cancel':
        _cancelled = true;
        _phyle.cancelActive();
      case 'stop':
        _listening = false;
        _update();
      case 'accept' || 'decline':
        // Not for an offer that came after the one it was shown for.
        if (id == _offerId && _phyle.pendingOffer != null) {
          _phyle.answerOffer(action == 'accept');
        }
    }
  }

  void _listen() {
    _listening = _phyle.receiveOpen || _phyle.shareCode != null;
    _listenEnd?.cancel();
    _listenEnd = Timer(listenFor, () {
      _listening = false;
      _update();
    });
  }

  bool get _busy =>
      _phyle.phase == SessionPhase.connecting ||
      _phyle.phase == SessionPhase.transferring;

  void _changed() {
    final offer = _phyle.pendingOffer;
    if (!identical(offer, _offer)) {
      _offer = offer;
      if (offer != null) _offerId++;
      if (offer == null) alert(null);
      if (_hidden && offer != null) _alertOffer(offer);
    }

    if (_busy && !_wasBusy) _cancelled = false;
    if (!_busy && _wasBusy && _hidden) {
      _alertResult();
      _listen();
    }
    _wasBusy = _busy;

    // Progress comes many times a second.
    _next ??= Timer(
      _shown == null ? Duration.zero : const Duration(seconds: 1),
      _update,
    );
  }

  void _alertOffer(IncomingOffer offer) {
    final texts = offer.files.where((f) => f.isText).length;
    final files = offer.files.length - texts;
    alert({
      'id': _offerId,
      'title':
          '${offer.peerName} wants to send you ${describeItems(files, texts)}',
      'text': files == 0
          ? 'Open Phyle to read it.'
          : '${formatBytes(offer.totalBytes)} · saves to ${_phyle.saveLabel}',
    });
  }

  void _alertResult() {
    final failed = _phyle.phase == SessionPhase.error;
    final message = failed ? _phyle.errorMessage : _phyle.statusMessage;
    if (_cancelled || message == null) return;
    if (message == PhyleController.declined) return;
    alert({
      'title': failed ? 'Transfer did not finish' : message,
      'text': failed ? message : 'Tap to open Phyle.',
    });
  }

  void _update() {
    _next?.cancel();
    _next = null;
    final status = _status();
    if (status != null) {
      _ending?.cancel();
      _ending = null;
      if (mapEquals(status, _shown)) return;
      _shown = status;
      show(status);
      return;
    }
    if (_shown == null) return;
    // Between a transfer and listening again there is a short gap, and
    // Android would not let it start again from the background.
    _ending ??= Timer(const Duration(seconds: 2), () {
      _ending = null;
      if (_status() != null) return _update();
      _shown = null;
      show(null);
    });
  }

  Map<String, Object?>? _status() {
    if (_busy) {
      final transfer = _phyle.transfer;
      final progress = _phyle.progress;
      final asking = _phyle.pendingOffer != null;
      final eta = progress?.eta;
      return {
        'busy': true,
        'title': transfer == null
            ? 'Connecting…'
            : transfer.sending
            ? 'Sending to ${transfer.peer}'
            : 'Receiving from ${transfer.peer}',
        'text': asking
            ? 'Waiting for your answer'
            : progress == null
            ? _phyle.statusMessage ?? ''
            : '${(progress.fraction * 100).floor()}%'
                  ' · ${formatSpeed(progress.bytesPerSecond)}'
                  '${eta == null ? '' : ' · ${formatEta(eta)}'}',
        'percent': progress == null ? null : (progress.fraction * 100).floor(),
        'button': _phyle.phase == SessionPhase.transferring && !asking
            ? 'Cancel'
            : null,
      };
    }
    if (!_hidden || !_listening) return null;
    final code = _phyle.receiveOpen ? _phyle.roomCode : null;
    if (code == null && _phyle.shareCode == null) return null;
    return {
      'busy': false,
      'title': code != null ? 'Ready to receive' : 'Ready to send',
      'text': code != null
          ? 'Code $code'
          : 'Waiting for someone to open your link',
      'button': 'Stop',
    };
  }
}
