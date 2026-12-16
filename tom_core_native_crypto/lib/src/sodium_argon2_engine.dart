/// Argon2 through libsodium's `crypto_pwhash`.
library;

import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';
import 'package:tom_crypto/tom_crypto.dart';

/// A [TomArgon2Engine] over libsodium (`crypto_pwhash`, the sumo build).
///
/// libsodium computes Argon2i and Argon2id, version 1.3, with **one lane**,
/// a 16-byte salt and an output of at least 16 bytes; Argon2i needs at least
/// three passes. A request outside that — the four lanes of tom_crypto's
/// default before 1.8, Argon2d, version 1.0 — answers `null`, and
/// `TomPasswordHasher` computes it in Dart. Within it the bytes are the
/// reference implementation's, the same pointycastle derives.
class TomSodiumArgon2Engine implements TomArgon2Engine {
  /// Wraps an initialised libsodium.
  TomSodiumArgon2Engine(this._sodium);

  final SodiumSumo _sodium;

  /// The Argon2 version libsodium computes (1.3).
  static const int supportedVersion = 0x13;

  /// The fewest passes libsodium accepts for Argon2i.
  static const int argon2iMinimumIterations = 3;

  @override
  Uint8List? derive(TomArgon2Request request) {
    final pwhash = _sodium.crypto.pwhash;
    final algorithm = switch (request.variant) {
      TomArgon2Variant.argon2id => CryptoPwhashAlgorithm.argon2id13,
      TomArgon2Variant.argon2i => CryptoPwhashAlgorithm.argon2i13,
      TomArgon2Variant.argon2d => null,
    };
    final memoryBytes = request.memoryKiB * 1024;
    if (algorithm == null ||
        request.version != supportedVersion ||
        request.lanes != 1 ||
        request.salt.length != pwhash.saltBytes ||
        request.keyLength < pwhash.bytesMin ||
        request.keyLength > pwhash.bytesMax ||
        request.iterations < pwhash.opsLimitMin ||
        request.iterations > pwhash.opsLimitMax ||
        (algorithm == CryptoPwhashAlgorithm.argon2i13 &&
            request.iterations < argon2iMinimumIterations) ||
        memoryBytes < pwhash.memLimitMin ||
        memoryBytes > pwhash.memLimitMax ||
        request.password.length > pwhash.passwdMax) {
      return null;
    }
    final key = pwhash.callRaw(
      outLen: request.keyLength,
      password: Int8List.view(
        request.password.buffer,
        request.password.offsetInBytes,
        request.password.length,
      ),
      salt: request.salt,
      opsLimit: request.iterations,
      memLimit: memoryBytes,
      alg: algorithm,
    );
    try {
      return key.extractBytes();
    } finally {
      key.dispose();
    }
  }
}
