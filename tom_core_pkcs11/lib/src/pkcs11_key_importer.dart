/// Importing a key into a PKCS #11 HSM.
library;

import 'dart:typed_data';

import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/key_import.dart';
import 'package:tom_crypto/tom_crypto.dart';

import 'pkcs11_key_encryption_key.dart';
import 'pkcs11_module.dart';

/// A [TomKeyImporter] into a PKCS #11 HSM: the token labelled [tokenLabel]
/// of the module at [module], logged in with the `pin` it is given.
///
/// The material is wrapped in memory for the token's RSA unwrapping key
/// [wrappingKeyLabel] — made on the token on first use (RSA [wrappingKeyBits],
/// unwrap and decrypt only, never extractable) — with [TomRsaAesKeyWrap]
/// (`CKM_RSA_AES_KEY_WRAP`'s format: RSA-OAEP of a fresh AES-256 key, then
/// AES key wrap with padding), and unwrapped on the token in two
/// `C_UnwrapKey` steps: the AES key with `CKM_RSA_PKCS_OAEP` as a session
/// object, then the material under it with AES key wrap with padding into a
/// token object labelled with the key's name — private, sensitive, never
/// extractable. The session AES key is destroyed afterwards. Only the wrapped
/// form crosses into the module; the material is read only inside
/// [TomProtectedValue.withRevealed].
///
/// An AES-256 key becomes a secret key for encrypting and decrypting (and so
/// a key of the kind `pkcs11`, [TomPkcs11KeyEncryptionKey]), an RSA or EC key
/// a private key for signing. Failures are `TomSecretsException`s keyed
/// `secrets.key_import.failed` with the status [TomPkcs11KeyEncryptionKey.statusOf]
/// gives, `secrets.key_import.unsupported_key` for a key it does not take,
/// and `secrets.key_import.exists` for a name the token holds already.
class TomPkcs11KeyImporter implements TomKeyImporter {
  /// Imports onto [tokenLabel] of the module at [module] with [pin]; the
  /// importer keeps [pin] and its caller disposes it once done.
  TomPkcs11KeyImporter({
    required this.module,
    required this.tokenLabel,
    required TomProtectedValue pin,
    this.wrappingKeyLabel = defaultWrappingKeyLabel,
    this.wrappingKeyBits = 3072,
    this.oaepHash = TomOaepHash.sha256,
  }) : _pin = pin;

  /// The label of the token's RSA unwrapping key unless one is named.
  static const String defaultWrappingKeyLabel = 'tom-import-wrapping-key';

  /// The PKCS #11 library's path.
  final String module;

  /// The label of the token keys are imported onto.
  final String tokenLabel;

  /// The label of the token's RSA unwrapping key.
  final String wrappingKeyLabel;

  /// The size of the RSA unwrapping key, when it is made.
  final int wrappingKeyBits;

  /// The RSA-OAEP hash (and MGF1 hash) of the wrapped AES key. With SHA-256
  /// (the default) a module that refuses its parameters — SoftHSM2 takes
  /// OAEP with SHA-1 only — is given SHA-1 instead.
  final TomOaepHash oaepHash;

  final TomProtectedValue _pin;

  @override
  String get service => 'pkcs11';

  @override
  Set<TomImportKeyType> get supportedTypes => TomImportKeyType.values.toSet();

  @override
  Future<TomImportedKey> importKey(
    String name,
    TomProtectedValue material, {
    TomImportKeyType? type,
  }) async {
    final actual =
        type ?? material.withRevealed<TomImportKeyType>(TomImportKeyType.of);
    final kind = switch (actual) {
      TomImportKeyType.aes256 => TomPkcs11KeyKind.aes,
      TomImportKeyType.ecP256 ||
      TomImportKeyType.ecP384 => TomPkcs11KeyKind.ecPrivate,
      _ => TomPkcs11KeyKind.rsaPrivate,
    };
    _session((session) {
      if (session.findObject(_classOf(kind), name) != null) {
        throw TomSecretsException(
          'secrets.key_import.exists',
          'The token $tokenLabel holds a key labelled $name already.',
          parameters: {'service': service, 'name': name},
        );
      }
      final unwrapping = _unwrappingKey(session);
      final recipient = RSAPublicKey(
        _unsigned(
          session.attributeValue(
            unwrapping.publicKey,
            TomPkcs11Attributes.modulus,
          ),
        ),
        _unsigned(
          session.attributeValue(
            unwrapping.publicKey,
            TomPkcs11Attributes.publicExponent,
          ),
        ),
      );
      final split = (recipient.modulus!.bitLength + 7) ~/ 8;
      late Uint8List wrapped;
      int? aesKey;
      for (final hash in _hashesToTry) {
        wrapped = material.withRevealed(
          (bytes) => TomRsaAesKeyWrap.wrap(recipient, bytes, hash: hash),
        );
        try {
          aesKey = session.unwrapRsaOaepAesKey(
            unwrapping.privateKey,
            Uint8List.sublistView(wrapped, 0, split),
            sha256: hash == TomOaepHash.sha256,
          );
          break;
        } on TomPkcs11Exception catch (error) {
          // A module that takes OAEP with SHA-1 only (SoftHSM2) refuses the
          // SHA-256 parameters; nothing was unwrapped, so the AES key is
          // wrapped afresh with SHA-1.
          final refusedParameters =
              error.code == TomPkcs11Codes.argumentsBad ||
              error.code == TomPkcs11Codes.mechanismParamInvalid;
          if (!refusedParameters || hash == _hashesToTry.last) rethrow;
        }
      }
      final sessionKey = aesKey!;
      try {
        session.unwrapAesKwp(
          sessionKey,
          Uint8List.sublistView(wrapped, split),
          name,
          kind,
        );
      } finally {
        session.destroy(sessionKey);
      }
    }, name);
    return TomImportedKey(
      service: service,
      keyId: '$tokenLabel/$name',
      type: actual,
      fingerprint: material.digest,
    );
  }

  List<TomOaepHash> get _hashesToTry => oaepHash == TomOaepHash.sha256
      ? const [TomOaepHash.sha256, TomOaepHash.sha1]
      : const [TomOaepHash.sha1];

  ({int publicKey, int privateKey}) _unwrappingKey(TomPkcs11Session session) {
    final privateKey = session.findObject(
      TomPkcs11Classes.privateKey,
      wrappingKeyLabel,
    );
    final publicKey = session.findObject(
      TomPkcs11Classes.publicKey,
      wrappingKeyLabel,
    );
    if (privateKey != null && publicKey != null) {
      return (publicKey: publicKey, privateKey: privateKey);
    }
    return session.generateRsaUnwrappingKeyPair(
      wrappingKeyLabel,
      bits: wrappingKeyBits,
    );
  }

  void _session(void Function(TomPkcs11Session session) body, String name) {
    try {
      _pin.withRevealed(
        (pin) =>
            TomPkcs11Module.open(module).withSession(tokenLabel, pin, body),
      );
    } on TomPkcs11Exception catch (error) {
      throw TomSecretsException(
        'secrets.key_import.failed',
        'PKCS #11 import of $name onto $tokenLabel failed: $error',
        parameters: {
          'service': service,
          'name': name,
          'status': TomPkcs11KeyEncryptionKey.statusOf(error),
        },
        rootException: error,
      );
    }
  }

  static int _classOf(TomPkcs11KeyKind kind) => kind == TomPkcs11KeyKind.aes
      ? TomPkcs11Classes.secretKey
      : TomPkcs11Classes.privateKey;

  static BigInt _unsigned(Uint8List bytes) {
    var value = BigInt.zero;
    for (final b in bytes) {
      value = (value << 8) | BigInt.from(b);
    }
    return value;
  }
}
