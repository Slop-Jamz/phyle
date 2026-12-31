import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Proves which device is sending, so a user can choose to always accept
/// from it. Names prove nothing: anyone can copy one.
///
/// The sender signs the fingerprints of both ends of this very connection.
/// Those belong to certificates made fresh for every connection, so a
/// signature is worthless on any other one.
class DeviceIdentity {
  DeviceIdentity._(this._pair, this.publicKey);

  final SimpleKeyPair _pair;

  /// Base64; safe to tell anyone.
  final String publicKey;

  static final _algorithm = Ed25519();

  /// [seed] is the secret from [newSeed].
  static Future<DeviceIdentity> fromSeed(String seed) async {
    final pair = await _algorithm.newKeyPairFromSeed(base64Decode(seed));
    final key = await pair.extractPublicKey();
    return DeviceIdentity._(pair, base64Encode(key.bytes));
  }

  static Future<String> newSeed() async {
    final pair = await _algorithm.newKeyPair();
    return base64Encode(await pair.extractPrivateKeyBytes());
  }

  static List<int> _statement(String sender, String receiver) =>
      utf8.encode('phyle-sender-1\n$sender\n$receiver');

  Future<String> sign({
    required String sender,
    required String receiver,
  }) async {
    final signature = await _algorithm.sign(
      _statement(sender, receiver),
      keyPair: _pair,
    );
    return base64Encode(signature.bytes);
  }

  static Future<bool> verify({
    required Object? publicKey,
    required Object? signature,
    required String sender,
    required String receiver,
  }) async {
    if (publicKey is! String || signature is! String) return false;
    try {
      return await _algorithm.verify(
        _statement(sender, receiver),
        signature: Signature(
          base64Decode(signature),
          publicKey: SimplePublicKey(
            base64Decode(publicKey),
            type: KeyPairType.ed25519,
          ),
        ),
      );
    } catch (_) {
      return false;
    }
  }

  /// The certificate fingerprint in an SDP. Null unless there is exactly
  /// one: with several, we could check a different one than WebRTC does.
  static String? fingerprintIn(String? sdp) {
    final found = RegExp(
      r'^a=fingerprint:(.*?)\s*$',
      multiLine: true,
      caseSensitive: false,
    ).allMatches(sdp ?? '').map((m) => m[1]!.toUpperCase()).toSet();
    if (found.length != 1) return null;
    return found.single.startsWith('SHA-256 ') ? found.single : null;
  }
}
