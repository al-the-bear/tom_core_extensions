/// Importing a key into a key service, wrapped so it never travels in clear,
/// and generating a tenant key that is imported, split into recovery shares
/// and forgotten.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_crypto/tom_crypto.dart';

/// The kinds of key a [TomKeyImporter] takes: an AES-256 key (32 raw bytes)
/// or an RSA or EC private key (its PKCS #8 `PrivateKeyInfo` DER, as
/// [TomKeyFiles] opens it).
enum TomImportKeyType {
  /// AES-256: 32 bytes.
  aes256,

  /// RSA, 2048-bit modulus.
  rsa2048,

  /// RSA, 3072-bit modulus.
  rsa3072,

  /// RSA, 4096-bit modulus.
  rsa4096,

  /// EC on P-256.
  ecP256,

  /// EC on P-384.
  ecP384;

  /// Whether the key is a private key in PKCS #8.
  bool get isAsymmetric => this != aes256;

  /// The type of [material]: 32 bytes are an AES-256 key, a PKCS #8
  /// `PrivateKeyInfo` an RSA or EC key of a size above. Throws
  /// `secrets.key_import.unsupported_key` for anything else.
  static TomImportKeyType of(Uint8List material) {
    if (material.length == 32) return aes256;
    final type = _privateKeyInfoType(material);
    if (type == null) {
      throw TomSecretsException(
        'secrets.key_import.unsupported_key',
        'The key is neither an AES-256 key nor an RSA (2048, 3072, 4096) '
            'or EC (P-256, P-384) private key in PKCS #8.',
      );
    }
    return type;
  }
}

/// A key a key service now holds: where, under which id, and the SHA-256
/// fingerprint of the material ([TomProtectedValue.digest]) — never the
/// material.
final class TomImportedKey {
  /// A key [keyId] in [service].
  const TomImportedKey({
    required this.service,
    required this.keyId,
    required this.type,
    required this.fingerprint,
    this.version,
  });

  /// The key service: [TomKeyImporter.service].
  final String service;

  /// The service's id of the key (an ARN, a Vault key name, a crypto key's
  /// resource name, a Key Vault key id).
  final String keyId;

  /// The service's version of the imported material, where it has one.
  final String? version;

  /// What was imported.
  final TomImportKeyType type;

  /// The SHA-256 of the material, in hex.
  final String fingerprint;

  @override
  String toString() =>
      'TomImportedKey($service $keyId${version == null ? '' : ' v$version'}, '
      '${type.name})';
}

/// A key service a key is imported into through its wrapped import: the
/// material is wrapped for the service's import key in memory
/// ([TomRsaAesKeyWrap]) and only the wrapped form is sent. Failures are
/// [TomSecretsException]s keyed `secrets.key_import.*` or the provider's
/// `secrets.write.*`.
abstract interface class TomKeyImporter {
  /// The service's name in [TomImportedKey.service]: `aws-kms`,
  /// `vault-transit`, `gcp-kms`, `azure-managed-hsm`.
  String get service;

  /// The key types the service imports.
  Set<TomImportKeyType> get supportedTypes;

  /// Imports [material] as the key [name] — a new key; the caller disposes
  /// [material]. [type] defaults to [TomImportKeyType.of] the material.
  Future<TomImportedKey> importKey(
    String name,
    TomProtectedValue material, {
    TomImportKeyType? type,
  });
}

/// What [TomTenantKeyGeneration.generate] answers: where the key is held,
/// its fingerprint, and the recovery shares — the only copy of the key
/// outside the key service, to be handed out once and not kept.
final class TomGeneratedTenantKey {
  TomGeneratedTenantKey._(this.imported, this.shares);

  /// The key in the key service.
  final TomImportedKey imported;

  /// The key's SHA-256 fingerprint, all that is kept of it.
  String get fingerprint => imported.fingerprint;

  /// The recovery shares: [TomRecoveryShare.text] with its
  /// [TomRecoveryShare.checkCode], one per keeper. Dispose them once handed
  /// out ([disposeShares]).
  final List<TomRecoveryShare> shares;

  /// Wipes the shares.
  void disposeShares() {
    for (final share in shares) {
      share.dispose();
    }
  }
}

/// A tenant's key made where only its holder and its keepers have it.
abstract final class TomTenantKeyGeneration {
  /// Generates an AES-256 key, imports it into [holder] as [name], splits it
  /// into [shares] recovery shares of which [threshold] restore it (5 and 3
  /// by default), keeps only its fingerprint and forgets the key. A failed
  /// import throws before any share exists.
  static Future<TomGeneratedTenantKey> generate(
    TomKeyImporter holder,
    String name, {
    int shares = 5,
    int threshold = 3,
  }) async {
    final key = TomProtectedValue.fromBytes(TomSecureBytes.generate(32));
    try {
      final imported = await holder.importKey(
        name,
        key,
        type: TomImportKeyType.aes256,
      );
      return TomGeneratedTenantKey._(
        imported,
        TomShamir.split(key, shares: shares, threshold: threshold),
      );
    } finally {
      key.dispose();
    }
  }

  /// Restores a generated tenant key from its saved recovery [shares] — at
  /// least their threshold, each read back with
  /// `TomRecoveryShare.parse(text, checkCode: words)` so a mistyped one is
  /// refused — checked against the [fingerprint] kept when it was generated.
  /// The caller disposes the key. Throws `TomShamirException`:
  /// `crypto.shamir.too_few_shares` for fewer than the threshold,
  /// `crypto.shamir.wrong_secret` when they restore another key.
  static TomProtectedValue recover(
    Iterable<TomRecoveryShare> shares, {
    required String fingerprint,
  }) => TomShamir.combine(shares, expectedDigest: fingerprint);

  /// Restores a generated tenant key from its saved recovery [shares]
  /// ([recover]) and imports it into [holder] as [name] — the key back in a
  /// key service after its holder lost it, or moved to another one. The
  /// restored key is disposed when the import is done.
  static Future<TomImportedKey> recoverInto(
    TomKeyImporter holder,
    String name,
    Iterable<TomRecoveryShare> shares, {
    required String fingerprint,
  }) async {
    final key = recover(shares, fingerprint: fingerprint);
    try {
      return await holder.importKey(name, key, type: TomImportKeyType.aes256);
    } finally {
      key.dispose();
    }
  }

  /// Opens an uploaded key [file] ([TomKeyFiles.openKey]) and imports its key
  /// into [holder] as [name]:
  ///
  /// - a private key: an encrypted PKCS #8 key, or the one private key of a
  ///   PKCS #12 file, opened with [passphrase];
  /// - an AES key: the one secret key of a PKCS #12 file (a `secretBag`, as
  ///   Java's keystore writes it) opened with [passphrase], a JSON Web Key
  ///   `oct`, or the raw 32 bytes of an AES-256 key — what the Tom Secrets
  ///   Manager, which holds AES-256 keys only, takes.
  ///
  /// The passphrase is used once and disposed; the opened key never leaves
  /// memory in clear and is disposed when the import is done. A key the
  /// holder does not take is refused by it
  /// (`secrets.key_import.unsupported_key`); a file that is no key file, or
  /// needs a passphrase it was not given, throws tom_crypto's
  /// `TomKeyFileException`.
  static Future<TomImportedKey> importFile(
    TomKeyImporter holder,
    String name,
    List<int> file, [
    TomProtectedValue? passphrase,
  ]) async {
    final key = TomKeyFiles.openKey(file, passphrase).key;
    try {
      return await holder.importKey(name, key);
    } finally {
      key.dispose();
    }
  }
}

/// The wrapped form of [material] for the service's import key [recipient],
/// with the type it holds checked against [supported]. Runs inside [TomProtectedValue.withRevealed], so the clear
/// bytes are zeroed when it returns.
(Uint8List, TomImportKeyType) tomWrapForImport(
  TomProtectedValue material,
  RSAPublicKey recipient, {
  required TomOaepHash hash,
  required Set<TomImportKeyType> supported,
  required String service,
  TomImportKeyType? type,
}) {
  return material.withRevealed((bytes) {
    final actual = type ?? TomImportKeyType.of(bytes);
    if (!supported.contains(actual)) {
      throw TomSecretsException(
        'secrets.key_import.unsupported_key',
        '$service does not import a key of the type ${actual.name}.',
        parameters: {'service': service, 'type': actual.name},
      );
    }
    return (TomRsaAesKeyWrap.wrap(recipient, bytes, hash: hash), actual);
  });
}

/// The RSA public key [pem] holds (SubjectPublicKeyInfo or PKCS #1).
RSAPublicKey tomImportKeyFromPem(String pem) =>
    RsaKeyHelper.parsePublicKeyFromPem(pem);

/// A DER public key (SubjectPublicKeyInfo), as AWS KMS answers it, in PEM.
String tomPublicKeyPem(List<int> der) {
  final text = base64.encode(der);
  final lines = [
    for (var i = 0; i < text.length; i += 64)
      text.substring(i, i + 64 > text.length ? text.length : i + 64),
  ];
  return '-----BEGIN PUBLIC KEY-----\n${lines.join('\n')}\n'
      '-----END PUBLIC KEY-----\n';
}

// --- PKCS #8 PrivateKeyInfo: which key it holds --------------------------------

const _rsaEncryption = '1.2.840.113549.1.1.1';
const _ecPublicKey = '1.2.840.10045.2.1';
const _p256 = '1.2.840.10045.3.1.7';
const _p384 = '1.3.132.0.34';

TomImportKeyType? _privateKeyInfoType(Uint8List der) {
  final info = _Tlv.read(der, 0);
  if (info == null || info.tag != 0x30 || info.end != der.length) return null;
  final version = _Tlv.read(der, info.start);
  if (version == null || version.tag != 0x02) return null;
  final algorithm = _Tlv.read(der, version.end);
  if (algorithm == null || algorithm.tag != 0x30) return null;
  final oid = _Tlv.read(der, algorithm.start);
  if (oid == null || oid.tag != 0x06) return null;
  final privateKey = _Tlv.read(der, algorithm.end);
  if (privateKey == null || privateKey.tag != 0x04) return null;
  switch (_oid(der, oid)) {
    case _rsaEncryption:
      final rsa = _Tlv.read(der, privateKey.start);
      final rsaVersion = rsa == null ? null : _Tlv.read(der, rsa.start);
      final modulus = rsaVersion == null
          ? null
          : _Tlv.read(der, rsaVersion.end);
      if (modulus == null || modulus.tag != 0x02) return null;
      var start = modulus.start;
      while (start < modulus.end && der[start] == 0) {
        start++;
      }
      final bits = (modulus.end - start) * 8;
      return switch (bits) {
        2048 => TomImportKeyType.rsa2048,
        3072 => TomImportKeyType.rsa3072,
        4096 => TomImportKeyType.rsa4096,
        _ => null,
      };
    case _ecPublicKey:
      final curve = _Tlv.read(der, oid.end);
      if (curve == null || curve.tag != 0x06) return null;
      return switch (_oid(der, curve)) {
        _p256 => TomImportKeyType.ecP256,
        _p384 => TomImportKeyType.ecP384,
        _ => null,
      };
  }
  return null;
}

String _oid(Uint8List der, _Tlv oid) {
  final parts = <int>[];
  var value = 0;
  for (var i = oid.start; i < oid.end; i++) {
    value = (value << 7) | (der[i] & 0x7f);
    if (der[i] & 0x80 == 0) {
      if (parts.isEmpty) {
        parts
          ..add(value < 80 ? value ~/ 40 : 2)
          ..add(value < 80 ? value % 40 : value - 80);
      } else {
        parts.add(value);
      }
      value = 0;
    }
  }
  return parts.join('.');
}

/// One DER element: its tag and where its contents start and end.
final class _Tlv {
  const _Tlv(this.tag, this.start, this.end);

  final int tag;
  final int start;
  final int end;

  static _Tlv? read(Uint8List der, int offset) {
    if (offset + 2 > der.length) return null;
    final tag = der[offset];
    var length = der[offset + 1];
    var start = offset + 2;
    if (length & 0x80 != 0) {
      final count = length & 0x7f;
      if (count == 0 || count > 3 || start + count > der.length) return null;
      length = 0;
      for (var i = 0; i < count; i++) {
        length = (length << 8) | der[start + i];
      }
      start += count;
    }
    final end = start + length;
    return end > der.length ? null : _Tlv(tag, start, end);
  }
}
