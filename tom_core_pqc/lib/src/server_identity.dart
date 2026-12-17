/// The post-quantum algorithms of a server identity: the composite
/// ML-DSA-65 + Ed25519 identity key (RFC 10073) and the ML-KEM-768 + X25519
/// one-time key (X-Wing), behind the kernel's [TomServerIdentityAlgorithm]
/// and [TomServerIdentityCrypto].
///
/// [TomPqcServerIdentity.install] makes them the server identity's algorithm
/// ([TomServerIdentityAlgorithms.installed], which `tom_core_server`'s
/// `TomServerIdentity` uses). A client checks a server's proof and seals to
/// its one-time key with [TomPqcServerIdentityCrypto].
///
/// The signature over an identity exchange carries the exchange's context
/// (`tom-server-identity-v1`, or the Tom Secrets Manager's
/// `tsm-identity-v1`) as the composite's application context, as the Tom
/// Secrets Manager signs it, so its proofs verify byte for byte.
library;

import 'dart:typed_data';

import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_pqc/tom_pqc.dart';

/// The composite ML-DSA-65 + Ed25519 key's public key length.
const int tomPqcIdentityKeyLength = MlDsa65Ed25519.publicKeyLength;

/// The ML-KEM-768 + X25519 one-time key's public key length.
const int tomPqcOneTimeKeyLength = MlKem768X25519.publicKeyLength;

/// The primitives a client checks a server's identity with: composite
/// signatures with a context, and encapsulation to an ML-KEM-768 + X25519
/// key.
final class TomPqcServerIdentityCrypto implements TomServerIdentityCrypto {
  /// The primitives.
  const TomPqcServerIdentityCrypto();

  @override
  Future<bool> verify({
    required Uint8List publicKey,
    required Uint8List message,
    required Uint8List signature,
    required Uint8List context,
  }) async {
    try {
      return await MlDsa65Ed25519.verify(
        message,
        signature,
        publicKey,
        context: context,
      );
    } on Object {
      // A key or signature of the wrong length is no signature of the key.
      return false;
    }
  }

  @override
  Future<({Uint8List ciphertext, Uint8List sharedSecret})> encapsulate(
    Uint8List publicKey,
  ) async {
    final sealed = await MlKem768X25519.encapsulate(publicKey);
    try {
      return (
        ciphertext: sealed.ciphertext,
        sharedSecret: sealed.sharedSecret.extractBytes(),
      );
    } finally {
      sealed.sharedSecret.dispose();
    }
  }
}

/// A composite ML-DSA-65 + Ed25519 identity key.
final class TomPqcIdentitySigningKey implements TomServerIdentitySigningKey {
  /// The key of [pair], which it disposes in [dispose].
  TomPqcIdentitySigningKey(this.pair);

  /// The key pair.
  final MlDsa65Ed25519KeyPair pair;

  @override
  Uint8List get publicKey => pair.publicKey;

  @override
  Uint8List extractSecretKey() => pair.secretKey.extractBytes();

  @override
  Future<Uint8List> sign(Uint8List message, Uint8List context) =>
      MlDsa65Ed25519.sign(message, pair.secretKey, context: context);

  @override
  void dispose() => pair.dispose();
}

/// An ML-KEM-768 + X25519 one-time key.
final class TomPqcOneTimeKey implements TomServerOneTimeKey {
  /// The key of [pair], which it disposes in [dispose].
  TomPqcOneTimeKey(this.pair);

  /// The key pair.
  final MlKem768X25519KeyPair pair;

  /// A new one-time key.
  static Future<TomPqcOneTimeKey> generate() async =>
      TomPqcOneTimeKey(await MlKem768X25519.generateKeyPair());

  @override
  Uint8List get publicKey => pair.publicKey;

  @override
  Future<Uint8List> decapsulate(Uint8List ciphertext) async {
    final secret = await MlKem768X25519.decapsulate(ciphertext, pair.secretKey);
    try {
      return secret.extractBytes();
    } finally {
      secret.dispose();
    }
  }

  @override
  void dispose() => pair.secretKey.dispose();
}

/// The composite ML-DSA-65 + Ed25519 identity key with ML-KEM-768 + X25519
/// one-time keys.
final class TomPqcServerIdentity implements TomServerIdentityAlgorithm {
  /// The algorithm.
  const TomPqcServerIdentity();

  /// The name recorded in a key file.
  static const String algorithmName = 'ml-dsa-65-ed25519';

  /// Makes this the server identity's algorithm
  /// ([TomServerIdentityAlgorithms.installed]); calling it again changes
  /// nothing.
  static void install() =>
      TomServerIdentityAlgorithms.installed = const TomPqcServerIdentity();

  @override
  String get name => algorithmName;

  @override
  TomServerIdentityCrypto get crypto => const TomPqcServerIdentityCrypto();

  @override
  Future<TomServerIdentitySigningKey> generate() async =>
      TomPqcIdentitySigningKey(await MlDsa65Ed25519.generateKeyPair());

  @override
  Future<TomServerIdentitySigningKey> fromSecretKey(Uint8List secretKey) async {
    if (secretKey.length != MlDsa65Ed25519.secretKeyLength) {
      throw FormatException(
        'an $algorithmName secret key is '
        '${MlDsa65Ed25519.secretKeyLength} bytes',
      );
    }
    return TomPqcIdentitySigningKey(
      await MlDsa65Ed25519.keyPairFromSecretKey(
        SecretBytes.fromBytes(secretKey),
      ),
    );
  }

  @override
  Future<TomServerOneTimeKey> newOneTimeKey() => TomPqcOneTimeKey.generate();
}
