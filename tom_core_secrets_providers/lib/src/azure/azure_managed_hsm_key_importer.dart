/// Importing a key into Azure Key Vault Managed HSM (BYOK).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

import '../key_import/key_import.dart';
import 'azure_secrets_provider.dart';

/// A [TomKeyImporter] into Azure Key Vault Managed HSM by its "bring your
/// own key" import: the material is wrapped in memory for the key-exchange
/// key [kekName] (an `RSA-HSM` key with the key operation `import` in the
/// same HSM) with `CKM_RSA_AES_KEY_WRAP` — RSA-OAEP with SHA-1, as the BYOK
/// specification prescribes, and AES-KWP — put into a BYOK transfer blob and
/// imported with `PUT keys/<name>` (`key_hsm`). The requests go through
/// [hsm]'s client with its Entra ID credential (a service principal or the
/// host's managed identity); [hsm]'s `vaultUri` is the HSM's URI.
///
/// Only a Managed HSM imports AES keys this way (`oct-HSM`); a Key Vault
/// Premium vault takes RSA and EC keys. The import with a JSON Web Key in
/// clear, which a standard vault offers, is not used: the key would travel
/// in clear inside TLS.
class TomAzureManagedHsmKeyImporter implements TomKeyImporter {
  /// Imports into [hsm] under the key-exchange key [kekName].
  TomAzureManagedHsmKeyImporter({required this.hsm, required this.kekName});

  /// The client of the HSM.
  final TomAzureKeyVaultSecretsProvider hsm;

  /// The key-exchange key the material is wrapped for.
  final String kekName;

  /// What the BYOK blob names as its maker.
  static const String generator = 'Tom tom_core_secrets_providers';

  @override
  String get service => 'azure-managed-hsm';

  @override
  Set<TomImportKeyType> get supportedTypes => TomImportKeyType.values.toSet();

  @override
  Future<TomImportedKey> importKey(
    String name,
    TomProtectedValue material, {
    TomImportKeyType? type,
  }) async {
    final kek = await hsm.call('GET', 'keys/$kekName', path: kekName);
    final jwk = kek['key'];
    final kid = jwk is Map ? jwk['kid'] : null;
    final n = jwk is Map ? jwk['n'] : null;
    final e = jwk is Map ? jwk['e'] : null;
    if (kid is! String || n is! String || e is! String) {
      throw TomSecretsException(
        'secrets.key_import.failed',
        'The key-exchange key $kekName is no RSA key.',
        parameters: {'service': service, 'name': name},
      );
    }
    final (wrapped, actual) = tomWrapForImport(
      material,
      RSAPublicKey(_unsigned(n), _unsigned(e)),
      hash: TomOaepHash.sha1,
      supported: supportedTypes,
      service: service,
      type: type,
    );
    final blob = jsonEncode({
      'schema_version': '1.0.0',
      'header': {'kid': kid, 'alg': 'dir', 'enc': 'CKM_RSA_AES_KEY_WRAP'},
      'ciphertext': _base64Url(wrapped),
      'generator': generator,
    });
    final answer = await hsm.call(
      'PUT',
      'keys/$name',
      path: name,
      write: true,
      body: {
        'key': {
          'kty': switch (actual) {
            TomImportKeyType.aes256 => 'oct-HSM',
            TomImportKeyType.ecP256 || TomImportKeyType.ecP384 => 'EC-HSM',
            _ => 'RSA-HSM',
          },
          'key_ops': switch (actual) {
            TomImportKeyType.aes256 => [
              'encrypt',
              'decrypt',
              'wrapKey',
              'unwrapKey',
            ],
            _ => ['sign', 'verify'],
          },
          if (actual == TomImportKeyType.ecP256) 'crv': 'P-256',
          if (actual == TomImportKeyType.ecP384) 'crv': 'P-384',
          'key_hsm': _base64Url(utf8.encode(blob)),
        },
        'attributes': {'enabled': true},
      },
    );
    final imported = answer['key'];
    final importedKid = imported is Map ? imported['kid'] : null;
    return TomImportedKey(
      service: service,
      keyId: importedKid is String ? importedKid : name,
      version: importedKid is String ? importedKid.split('/').last : null,
      type: actual,
      fingerprint: material.digest,
    );
  }

  static String _base64Url(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static BigInt _unsigned(String base64UrlText) {
    final bytes = base64Url.decode(base64Url.normalize(base64UrlText));
    var value = BigInt.zero;
    for (final b in Uint8List.fromList(bytes)) {
      value = (value << 8) | BigInt.from(b);
    }
    return value;
  }
}
