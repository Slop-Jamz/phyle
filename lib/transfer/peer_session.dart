import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../config.dart';
import '../signaling/signaling_channel.dart';
import 'identity.dart';
import 'mdns_candidate.dart';
import 'neighbors.dart';
import 'transfer_link.dart';

/// One WebRTC peer connection with a single ordered data channel.
///
/// The data channel is DTLS-encrypted by the WebRTC specification —
/// that is not an added feature, it is mandatory in the protocol.
/// Only the two endpoints hold keys; signaling (relay or LAN) only
/// ever sees SDP/ICE introduction metadata, never file contents.
class PeerSession implements TransferLink {
  PeerSession._(this._pc, this._signaling);

  final RTCPeerConnection _pc;
  final SignalingChannel _signaling;
  // Single-subscription on purpose: it buffers, so messages that arrive
  // before the transfer engine starts listening are not lost. It closes
  // when the peer goes away.
  final StreamController<Object> _messages = StreamController();
  final Completer<RTCDataChannel> _channelReady = Completer();
  final List<RTCIceCandidate> _pendingCandidates = [];
  bool _remoteDescriptionSet = false;
  final Set<String> _guessed = {};
  bool _toldFindings = false;
  bool _closed = false;

  RTCDataChannel? _channel;
  String? _localSdp;
  String? _remoteSdp;

  @override
  ({String ours, String theirs})? get fingerprints {
    final ours = DeviceIdentity.fingerprintIn(_localSdp);
    final theirs = DeviceIdentity.fingerprintIn(_remoteSdp);
    return ours == null || theirs == null ? null : (ours: ours, theirs: theirs);
  }

  @override
  int maxMessageSize = 65536; // what WebRTC promises when nothing is said
  int _sentSinceCheck = 0;

  @override
  Stream<Object> get messages => _messages.stream;

  void _peerGone() {
    if (!_channelReady.isCompleted) {
      _channelReady.completeError(
        TimeoutException('Could not connect directly to the other device.'),
      );
    }
    if (!_messages.isClosed) unawaited(_messages.close());
  }

  RTCDataChannel get channel {
    final channel = _channel;
    if (channel == null) throw StateError('Data channel not open yet');
    return channel;
  }

  static Future<RTCPeerConnection> _createPc() =>
      createPeerConnection({'iceServers': PhyleConfig.iceServers});

  void _wireCommon() {
    _pc.onIceCandidate = (candidate) {
      _signaling.send({
        't': 'ice',
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      });
    };
    _pc.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _peerGone();
      }
    };
    _signaling.messages.listen((message) async {
      try {
        switch (message['t']) {
          case 'error':
            // The relay rejected us, e.g. nobody is waiting with that code.
            if (!_channelReady.isCompleted) {
              _channelReady.completeError(
                TimeoutException(message['message'] as String?),
              );
            }
          case 'answer':
            // Only the first: DeviceIdentity relies on this being the
            // answer in use.
            if (_remoteSdp != null) break;
            final sdp = message['sdp'] as String;
            // Before the next step, during which the channel may open.
            _remoteSdp = sdp;
            _readMaxMessageSize(sdp);
            await _pc.setRemoteDescription(
              RTCSessionDescription(sdp, 'answer'),
            );
            _remoteDescriptionSet = true;
            await _flushCandidates();
          case 'ice':
            final line = message['candidate'] as String? ?? '';
            if (!isHiddenCandidate(line)) {
              await _addCandidate(line, message);
              return;
            }
            final tries = _tryNeighbors(line, message);
            final resolved = await resolveMdnsCandidate(line);
            if (resolved != null) await _addCandidate(resolved, message);
            await tries;
            _tellFindings(resolved != null);
        }
      } catch (_) {
        // A single bad candidate must not kill the session; ICE has
        // other candidates to try.
      }
    }, onError: (_) {});
  }

  void _readMaxMessageSize(String sdp) {
    final said = RegExp(
      r'^a=max-message-size:(\d+)',
      multiLine: true,
    ).firstMatch(sdp)?[1];
    final size = int.tryParse(said ?? '');
    // Zero means "any size".
    if (size != null) {
      maxMessageSize = size == 0 ? PhyleConfig.chunkSize : size;
    }
  }

  Future<void> _addCandidate(String line, Map<String, dynamic> message) async {
    if (_closed) return;
    final candidate = RTCIceCandidate(
      line,
      message['sdpMid'] as String?,
      (message['sdpMLineIndex'] as num?)?.toInt(),
    );
    if (_remoteDescriptionSet) {
      await _pc.addCandidate(candidate);
    } else {
      _pendingCandidates.add(candidate);
    }
  }

  /// The browser hid its address but not its port, and some phones never
  /// answer when asked for the address. Try that port on the devices we have
  /// just heard from. Only the real one can complete the encrypted handshake.
  Future<void> _tryNeighbors(String line, Map<String, dynamic> message) async {
    final parts = line.split(' ');
    if (parts[2].toLowerCase() != 'udp') return;
    // The phone appears once it has our address and tries to reach us.
    for (final wait in const [0, 300, 500, 700, 1000, 1500, 2000]) {
      await Future<void>.delayed(Duration(milliseconds: wait));
      if (_closed || _channelReady.isCompleted) return;
      for (final address in await localNeighbors()) {
        if (!_guessed.add('$address ${parts[5]}')) continue;
        try {
          await _addCandidate(([...parts]..[4] = address).join(' '), message);
        } catch (_) {}
      }
    }
  }

  /// Lets the web page say what went wrong. Counts only, no addresses.
  void _tellFindings(bool resolved) {
    if (_toldFindings || _closed || _channelReady.isCompleted) return;
    _toldFindings = true;
    final tried = _guessed.map((guess) => guess.split(' ').first).toSet();
    _signaling.send({
      't': 'findings',
      'text':
          'Phyle ${PhyleConfig.version}, '
          'address ${resolved ? 'found' : 'not found'}, '
          '${tried.length} nearby tried',
    });
  }

  Future<void> _flushCandidates() async {
    for (final candidate in _pendingCandidates) {
      try {
        await _pc.addCandidate(candidate);
      } catch (_) {}
    }
    _pendingCandidates.clear();
  }

  void _adoptChannel(RTCDataChannel channel) {
    _channel = channel;
    channel.onMessage = (message) {
      if (!_messages.isClosed) {
        _messages.add(message.isBinary ? message.binary : message.text);
      }
    };
    channel.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen &&
          !_channelReady.isCompleted) {
        _channelReady.complete(channel);
      } else if (state == RTCDataChannelState.RTCDataChannelClosed) {
        _peerGone();
      }
    };
    if (channel.state == RTCDataChannelState.RTCDataChannelOpen &&
        !_channelReady.isCompleted) {
      _channelReady.complete(channel);
    }
  }

  Future<PeerSession> _waitOpen() async {
    await _channelReady.future.timeout(
      PhyleConfig.connectTimeout,
      onTimeout: () => throw TimeoutException(
        'Could not connect directly to the other device. '
        'This can happen on restrictive networks (no TURN relay in v1).',
      ),
    );
    return this;
  }

  /// Sender side: create the data channel and send the SDP offer.
  static Future<PeerSession> connectAsSender(SignalingChannel signaling) async {
    final pc = await _createPc();
    final session = PeerSession._(pc, signaling).._wireCommon();
    return session._closeOnError(() => session._offer());
  }

  /// A failed connection attempt must not leak its peer connection/socket.
  Future<PeerSession> _closeOnError(Future<PeerSession> Function() run) async {
    // Failures can land before _waitOpen() listens; they still reach it.
    _channelReady.future.ignore();
    try {
      return await run();
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<PeerSession> _offer() async {
    final channel = await _pc.createDataChannel(
      'phyle',
      RTCDataChannelInit()..ordered = true,
    );
    _adoptChannel(channel);
    final offer = await _pc.createOffer();
    await _pc.setLocalDescription(offer);
    _localSdp = offer.sdp;
    _signaling.send({'t': 'offer', 'sdp': offer.sdp});
    return _waitOpen();
  }

  /// Receiver side: wait for the sender's offer, answer it, and adopt
  /// the data channel the sender created.
  static Future<PeerSession> connectAsReceiver(
    SignalingChannel signaling,
  ) async {
    final pc = await _createPc();
    final session = PeerSession._(pc, signaling);
    pc.onDataChannel = session._adoptChannel;
    session._wireCommon();
    return session._closeOnError(() => session._answer());
  }

  Future<PeerSession> _answer() async {
    final offer = await _signaling.messages
        .firstWhere((m) => m['t'] == 'offer')
        .timeout(
          PhyleConfig.connectTimeout,
          onTimeout: () =>
              throw TimeoutException('Sender never started connecting.'),
        );
    await _pc.setRemoteDescription(
      RTCSessionDescription(offer['sdp'] as String, 'offer'),
    );
    _remoteSdp = offer['sdp'] as String;
    _readMaxMessageSize(offer['sdp'] as String);
    _remoteDescriptionSet = true;
    await _flushCandidates();
    final answer = await _pc.createAnswer();
    await _pc.setLocalDescription(answer);
    _localSdp = answer.sdp;
    _signaling.send({'t': 'answer', 'sdp': answer.sdp});
    return _waitOpen();
  }

  @override
  Future<void> sendText(String text) =>
      channel.send(RTCDataChannelMessage(text));

  @override
  Future<void> sendBinary(Uint8List chunk) async {
    // Ask the native side: the cached channel.bufferedAmount is only
    // updated by an event the Windows plugin never sends, so it stays 0
    // there and large files would overrun the SCTP send buffer.
    if (_sentSinceCheck >= PhyleConfig.maxBufferedBytes ~/ 4) {
      _sentSinceCheck = 0;
      while (await channel.getBufferedAmount() > PhyleConfig.maxBufferedBytes) {
        if (_closed || _messages.isClosed) throw PeerDisconnected();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
    if (_closed || _messages.isClosed) throw PeerDisconnected();
    _sentSinceCheck += chunk.length;
    await channel.send(RTCDataChannelMessage.fromBinary(chunk));
  }

  /// Let the last control message (decline, cancel, done-ack) leave before
  /// the connection is torn down.
  Future<void> _drain() async {
    final channel = _channel;
    if (channel == null || _messages.isClosed) return;
    try {
      for (var i = 0; i < 100; i++) {
        if (_messages.isClosed || await channel.getBufferedAmount() == 0) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    } catch (_) {}
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _drain();
    try {
      await _channel?.close();
    } catch (_) {}
    try {
      await _pc.close();
    } catch (_) {}
    await _signaling.close();
    if (!_messages.isClosed) unawaited(_messages.close());
  }
}
