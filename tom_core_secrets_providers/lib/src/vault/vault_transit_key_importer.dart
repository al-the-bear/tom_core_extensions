/// Importing a key into Vault's Transit engine.
library;

import 'dart:convert';

import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_crypto/tom_crypto.dart';

import '../key_import/key_import.dart';
import 'vault_secrets_provider.dart';

/// A [TomKeyImporter] into the Transit engine mounted at [mount], through
/// [vault]'s client and its authentication: the key is wrapped for Transit's
/// wrapping key (`GET <mount>/wrapping_key`, RSA 4096) with RSA-OAEP SHA-256
/// and AES-KWP, and imported with `POST <mount>/keys/<name>/import`.
class TomVaultTransitKeyImporter implements TomKeyImporter {
  /// Imports into the Transit engine at [mount] of [vault]. [exportable] and
  /// [allowRotation] set the imported key's `exportable` and
  /// `allow_rotation`.
  TomVaultTransitKeyImporter({
    required this.vault,
    this.mount = 'transit',
    this.exportable = false,
    this.allowRotation = false,
  });

  /// The Vault client.
  final TomVaultSecretsProvider vault;

  /// Where the Transit engine is mounted.
  final String mount;

  /// Whether the imported key may be exported again.
  final bool exportable;

  /// Whether the imported key may be rotated in Vault.
  final bool allowRotation;

  @override
  String get service => 'vault-transit';

  @override
  Set<TomImportKeyType> get supportedTypes => TomImportKeyType.values.toSet();

  static const Map<TomImportKeyType, String> _types = {
    TomImportKeyType.aes256: 'aes256-gcm96',
    TomImportKeyType.rsa2048: 'rsa-2048',
    TomImportKeyType.rsa3072: 'rsa-3072',
    TomImportKeyType.rsa4096: 'rsa-4096',
    TomImportKeyType.ecP256: 'ecdsa-p256',
    TomImportKeyType.ecP384: 'ecdsa-p384',
  };

  @override
  Future<TomImportedKey> importKey(
    String name,
    TomProtectedValue material, {
    TomImportKeyType? type,
  }) async {
    final answer = await vault.call('GET', '$mount/wrapping_key');
    final data = answer['data'];
    final pem = data is Map ? data['public_key'] : null;
    if (pem is! String) {
      throw TomSecretsException(
        'secrets.key_import.failed',
        'Vault Transit at $mount answered no wrapping key.',
        parameters: {'service': service, 'name': name},
      );
    }
    final (wrapped, actual) = tomWrapForImport(
      material,
      tomImportKeyFromPem(pem),
      hash: TomOaepHash.sha256,
      supported: supportedTypes,
      service: service,
      type: type,
    );
    await vault.call(
      'POST',
      '$mount/keys/${Uri.encodeComponent(name)}/import',
      body: {
        'ciphertext': base64.encode(wrapped),
        'hash_function': 'SHA256',
        'type': _types[actual],
        'exportable': exportable,
        'allow_rotation': allowRotation,
      },
    );
    return TomImportedKey(
      service: service,
      keyId: name,
      version: '1',
      type: actual,
      fingerprint: material.digest,
    );
  }
}
