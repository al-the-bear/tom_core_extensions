// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's side of the recipient's proof: the challenges, sealed by the
/// configured [TomRelayRecipientProof], and the tokens they carry, each good
/// for one request within the proof's lifetime. The challenges per caller
/// address an hour are the server's rate-limit rule `proofChallenges`
/// (`tomRelayLimits`), counted before a challenge is made, so a stranger
/// cannot exhaust a recipient's.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:tom_core_relay_client/tom_core_relay_client.dart';
import 'mailbox.dart';
import 'relay_config.dart';

/// The recipients' proofs: challenges answered with a sealed proof text,
/// and the tokens they carry (each good for one request).
final class TomRelayProofs {
  /// The proofs under [config], sealed by [proof], ids checked by
  /// [isRecipient] (default [tomRelayIsRecipient]), the time read from
  /// [clock].
  TomRelayProofs(
    this.config, {
    this.proof = const TomRelayHybridKeyProof(),
    bool Function(String)? isRecipient,
    DateTime Function()? clock,
    Random? random,
  }) : isRecipient = isRecipient ?? tomRelayIsRecipient,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  /// The settings.
  final TomRelayConfig config;

  /// How a proof text is sealed to the recipient.
  final TomRelayRecipientProof proof;

  /// Whether a text is a recipient id.
  final bool Function(String) isRecipient;

  final DateTime Function() _clock;
  final Random _random;

  /// Token hash → (recipient, valid until).
  final Map<String, (String, DateTime)> _proofs = {};

  /// The challenge for [recipient], whose key [claim] names, asked of the
  /// relay reached as [relay] (its authority): [tomRelayProofText] with a
  /// fresh token, sealed by [proof]. Throws [TomRelayRefused] 400 when
  /// [recipient] is no id or the claim does not name it.
  Future<Uint8List> challenge(
    String recipient,
    String claim, {
    required String relay,
  }) async {
    if (!isRecipient(recipient)) {
      throw const TomRelayRefused(400, 'not a recipient id');
    }
    _expireProofs();
    final token = base64Url
        .encode(List.generate(32, (_) => _random.nextInt(256)))
        .replaceAll('=', '');
    final Uint8List sealed;
    try {
      sealed = await proof.seal(
        recipient: recipient,
        claim: claim,
        text: tomRelayProofText(proof.version, relay, recipient, token),
      );
    } on TomRelayClaimRefused catch (e) {
      throw TomRelayRefused(400, e.message);
    }
    _proofs[_hash(token)] = (recipient, _clock().add(config.proofLifetime));
    return sealed;
  }

  /// Whether [token] proves [recipient] now; a token is used up by the
  /// request it is sent with (proven or not), so it is never good twice.
  bool verify(String recipient, String? token) {
    if (token == null || token.isEmpty) return false;
    final p = _proofs.remove(_hash(token));
    if (p == null) return false;
    return p.$1 == recipient && p.$2.isAfter(_clock());
  }

  /// Forgets the tokens that ran out (the expiry job).
  void expire() => _expireProofs();

  void _expireProofs() {
    final now = _clock();
    _proofs.removeWhere((_, p) => !p.$2.isAfter(now));
  }

  static String _hash(String token) =>
      sha256.convert(utf8.encode(token)).toString();
}
