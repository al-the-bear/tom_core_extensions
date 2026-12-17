// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The recipient's proof of a mailbox: how the relay seals a single-use
/// token so that only the recipient reads it, shared by the relay (which
/// seals) and the client (which opens).
///
/// A client posts its *claim* — the recipient's full public key, in the
/// text form the proof defines — to `POST /v1/mailbox/<recipient>/challenge`.
/// The relay checks that the claim names that mailbox
/// ([TomRelayRecipientProof.seal] refuses it otherwise) and answers the
/// proof text `<version> <relay> <recipient> <token>` sealed to the claimed
/// key. The client opens it, checks that the text names the relay it asked
/// and its own mailbox ([tomRelayProofToken]), and sends the token back as
/// `Authorization: Bearer`: good for one request within the proof's
/// lifetime. A relay passing on another relay's challenge gets nothing it
/// could use there.
///
/// The relay knows no key format: a [TomRelayRecipientProof] is configured.
/// [TomRelayHybridKeyProof] is the built-in one, over tom_secure_link's
/// key-slot envelope to an X-Wing (ML-KEM-768 + X25519) key; an application
/// with keys of its own (an `age` recipient, say) implements the interface.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_secure_link/tom_secure_link.dart';

/// A claim the relay will not seal a proof to: it is no key of the proof's
/// form, or it does not name the mailbox. The relay answers `400` with
/// [message].
final class TomRelayClaimRefused implements Exception {
  /// A refusal, said by [message].
  const TomRelayClaimRefused(this.message);

  /// For people.
  final String message;

  @override
  String toString() => 'TomRelayClaimRefused: $message';
}

/// How a relay seals a recipient's proof.
abstract interface class TomRelayRecipientProof {
  /// Seals [text] (the proof text, [tomRelayProofText]) to the key [claim]
  /// names, after checking that [claim] is the key of the mailbox
  /// [recipient]. Throws [TomRelayClaimRefused] when it is not.
  Future<Uint8List> seal({
    required String recipient,
    required String claim,
    required String text,
  });

  /// The first word of the proof texts this proof seals.
  String get version;
}

/// The proof text: `<version> <relay> <recipient> <token>`, the relay named
/// by its authority as the client reached it ([tomRelayAuthority]).
String tomRelayProofText(
  String version,
  String relay,
  String recipient,
  String token,
) => '$version $relay $recipient $token';

/// The token of a proof [text] when it is a [version] proof naming the relay
/// reached at the authority [relay] and the mailbox [recipient], else null.
/// Authorities compare without case and without the port 80 or 443, as the
/// relay writes them.
String? tomRelayProofToken(
  String text, {
  required String version,
  required String relay,
  required String recipient,
}) {
  final words = text.split(' ');
  if (words.length != 4 || words[0] != version) return null;
  if (words[1] != tomRelayAuthority(relay) || words[2] != recipient) {
    return null;
  }
  return words[3].isEmpty ? null : words[3];
}

/// [authority] (`host[:port]`) as a proof names it: lower case, without the
/// port 80 or 443.
String tomRelayAuthority(String authority) {
  var a = authority.trim().toLowerCase();
  for (final port in const [':443', ':80']) {
    if (a.endsWith(port)) a = a.substring(0, a.length - port.length);
  }
  return a;
}

/// The built-in proof: a recipient is an X-Wing (ML-KEM-768 + X25519) key,
/// its mailbox the lower-case base32 SHA-256 of the key's 1,216 bytes (52
/// characters, [mailboxOf]), its claim the key in base64. The proof text is
/// sealed in a key-slot envelope (the relay proof's own four-byte magic) with
/// one hybrid slot to the key, under the context [version]; the recipient
/// opens it with its [TomHybridSlotKeyPair] ([open]).
final class TomRelayHybridKeyProof implements TomRelayRecipientProof {
  /// The proof.
  const TomRelayHybridKeyProof();

  /// The first word of its proof texts, and the envelope's context.
  static const String proofVersion = 'tom-relay-proof-v1';

  static final TomKeySlotEnvelope _envelope = TomKeySlotEnvelope(
    utf8.encode('TRP1'),
  );

  @override
  String get version => proofVersion;

  /// The mailbox (recipient id) of the public key [key].
  static String mailboxOf(TomHybridSlotPublicKey key) =>
      tomBase32(tomSha256(key.bytes), lower: true);

  /// The claim a client posts for [key]: its bytes in base64.
  static String claimOf(TomHybridSlotPublicKey key) => base64.encode(key.bytes);

  @override
  Future<Uint8List> seal({
    required String recipient,
    required String claim,
    required String text,
  }) async {
    final TomHybridSlotPublicKey key;
    try {
      key = TomHybridSlotPublicKey(base64.decode(claim.trim()));
    } on Object {
      throw const TomRelayClaimRefused(
        'the body is no hybrid public key (1,216 bytes in base64)',
      );
    }
    if (mailboxOf(key) != recipient) {
      throw const TomRelayClaimRefused(
        'the key does not hash to the mailbox\'s id',
      );
    }
    return _envelope.seal(
      utf8.encode(text),
      context: proofVersion,
      slots: [(recipient: key, flags: 0)],
    );
  }

  /// The proof text of [sealed], opened with [key]. Throws
  /// `TomKeySlotEnvelopeException` or `TomKeySlotMissingException` for a
  /// file that is no proof to [key].
  static Future<String> open(
    Uint8List sealed,
    TomHybridSlotKeyPair key,
  ) async => utf8.decode(
    await _envelope.open(sealed, context: proofVersion, openers: [key]),
  );
}
