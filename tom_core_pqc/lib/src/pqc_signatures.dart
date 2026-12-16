/// ML-DSA-65 and the composite ML-DSA-65 + Ed25519 as [TomSignatureAlgorithm]s.
///
/// [TomPqcSignatures.install] registers both with [TomSignatures], under
/// [TomSignatures.mlDsa65] and [TomSignatures.mlDsa65Ed25519]. From then on
/// everything that verifies through the registry accepts them — in a Tom
/// server, a device key's challenge answer (`TomKeyChallengeAuthentication`)
/// and a key-signed request (`TomKeySignedRequests`).
///
/// Both verify with an empty context string: the messages a Tom server has
/// signed carry their own domain label (`tom-key-challenge-v1`,
/// `tom-key-request-v1`). The composite is RFC 10073's: its two halves are
/// computed over one representative and **both must verify**.
library;

import 'dart:typed_data';

import 'package:tom_crypto/tom_crypto.dart';
import 'package:tom_pqc/tom_pqc.dart';

/// ML-DSA-65 (FIPS 204): 1952-byte public keys, 3309-byte signatures.
class TomMlDsa65Signature implements TomSignatureAlgorithm {
  /// The algorithm.
  const TomMlDsa65Signature();

  @override
  String get name => TomSignatures.mlDsa65;

  @override
  Future<bool> verify(
    Uint8List publicKey,
    Uint8List message,
    Uint8List signature,
  ) async => MlDsa65.verify(message, signature, publicKey);
}

/// The composite ML-DSA-65 + Ed25519 (RFC 10073): the two public keys and the
/// two signatures concatenated, ML-DSA-65's first; both halves must verify.
class TomMlDsa65Ed25519Signature implements TomSignatureAlgorithm {
  /// The algorithm.
  const TomMlDsa65Ed25519Signature();

  @override
  String get name => TomSignatures.mlDsa65Ed25519;

  @override
  Future<bool> verify(
    Uint8List publicKey,
    Uint8List message,
    Uint8List signature,
  ) => MlDsa65Ed25519.verify(message, signature, publicKey);
}

/// Installs the post-quantum algorithms.
abstract final class TomPqcSignatures {
  /// Registers [TomMlDsa65Signature] and [TomMlDsa65Ed25519Signature] with
  /// [TomSignatures]; calling it again changes nothing.
  static void install() {
    TomSignatures.register(const TomMlDsa65Signature());
    TomSignatures.register(const TomMlDsa65Ed25519Signature());
  }
}
