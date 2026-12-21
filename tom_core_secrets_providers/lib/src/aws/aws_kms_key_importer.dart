/// Importing a key into AWS KMS.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart'
    show OAEPEncoding, ParametersWithRandom, PublicKeyParameter, RSAEngine;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

import '../key_import/key_import.dart';
import 'aws_json_api.dart';

/// A [TomKeyImporter] into AWS KMS: a KMS key of origin `EXTERNAL` is
/// created (`CreateKey`), its import parameters fetched
/// (`GetParametersForImport`: an RSA 3072 wrapping key and an import token,
/// wrapping algorithm `RSA_AES_KEY_WRAP_SHA_256`), the material wrapped for
/// that key in memory and imported (`ImportKeyMaterial`, not expiring), and
/// the alias `alias/<name>` set (`CreateAlias`). Requests are signed with
/// Signature Version 4 with credentials from `credentials` — the workload
/// identity a [TomAwsCredentialsSource] answers.
///
/// An AES-256 key becomes a `SYMMETRIC_DEFAULT` key for encryption, an RSA or
/// EC key one for signing.
///
/// [wrappingAlgorithm] chooses KMS's import form: `RSA_AES_KEY_WRAP_SHA_256`
/// (the default; every key type) or `RSAES_OAEP_SHA_256` (the material
/// encrypted with RSA-OAEP directly; AES and EC keys only, as KMS refuses it
/// for RSA material) for a KMS that lacks the first, as LocalStack does.
class TomAwsKmsKeyImporter implements TomKeyImporter {
  /// Imports into KMS in [region]; [endpoint] defaults to the region's
  /// public KMS endpoint (set it for a VPC endpoint or an emulator).
  TomAwsKmsKeyImporter({
    required String region,
    required TomAwsCredentialsSource credentials,
    Uri? endpoint,
    http.Client? httpClient,
    DateTime Function()? clock,
    this.wrappingAlgorithm = rsaAesKeyWrapSha256,
  }) : assert(
         wrappingAlgorithm == rsaAesKeyWrapSha256 ||
             wrappingAlgorithm == rsaesOaepSha256,
         'wrappingAlgorithm is $rsaAesKeyWrapSha256 or $rsaesOaepSha256',
       ),
       _api = TomAwsJsonApi(
         region: region,
         credentials: credentials,
         endpoint: endpoint ?? Uri.parse('https://kms.$region.amazonaws.com/'),
         service: 'kms',
         targetPrefix: 'TrentService',
         label: 'AWS KMS',
         notFoundTypes: const ['NotFoundException'],
         provider: 'aws-kms',
         httpClient: httpClient ?? TomResilientClient(http.Client()),
         clock: clock ?? DateTime.now,
       );

  /// KMS's `RSA_AES_KEY_WRAP_SHA_256`: RSA-OAEP of an AES key, then AES-KWP.
  static const String rsaAesKeyWrapSha256 = 'RSA_AES_KEY_WRAP_SHA_256';

  /// KMS's `RSAES_OAEP_SHA_256`: the material encrypted with RSA-OAEP.
  static const String rsaesOaepSha256 = 'RSAES_OAEP_SHA_256';

  /// The import form: [rsaAesKeyWrapSha256] or [rsaesOaepSha256].
  final String wrappingAlgorithm;

  final TomAwsJsonApi _api;

  @override
  String get service => 'aws-kms';

  @override
  Set<TomImportKeyType> get supportedTypes => TomImportKeyType.values.toSet();

  static const Map<TomImportKeyType, (String, String)> _specs = {
    TomImportKeyType.aes256: ('SYMMETRIC_DEFAULT', 'ENCRYPT_DECRYPT'),
    TomImportKeyType.rsa2048: ('RSA_2048', 'SIGN_VERIFY'),
    TomImportKeyType.rsa3072: ('RSA_3072', 'SIGN_VERIFY'),
    TomImportKeyType.rsa4096: ('RSA_4096', 'SIGN_VERIFY'),
    TomImportKeyType.ecP256: ('ECC_NIST_P256', 'SIGN_VERIFY'),
    TomImportKeyType.ecP384: ('ECC_NIST_P384', 'SIGN_VERIFY'),
  };

  @override
  Future<TomImportedKey> importKey(
    String name,
    TomProtectedValue material, {
    TomImportKeyType? type,
  }) async {
    final actual =
        type ?? material.withRevealed<TomImportKeyType>(TomImportKeyType.of);
    final direct = wrappingAlgorithm == rsaesOaepSha256;
    if (direct && !_directTypes.contains(actual)) {
      throw TomSecretsException(
        'secrets.key_import.unsupported_key',
        'AWS KMS imports an RSA key only with $rsaAesKeyWrapSha256.',
        parameters: {'service': service, 'type': actual.name},
      );
    }
    final (keySpec, keyUsage) = _specs[actual]!;
    final created = await _api.call('CreateKey', {
      'Origin': 'EXTERNAL',
      'KeySpec': keySpec,
      'KeyUsage': keyUsage,
      'Description': 'Imported by Tom: $name',
    }, write: true);
    final metadata = created['KeyMetadata'];
    final keyId = metadata is Map ? metadata['KeyId'] : null;
    final arn = metadata is Map ? metadata['Arn'] : null;
    if (keyId is! String) throw _failed(name, 'CreateKey answered no key id');
    final parameters = await _api.call('GetParametersForImport', {
      'KeyId': keyId,
      'WrappingAlgorithm': wrappingAlgorithm,
      'WrappingKeySpec': 'RSA_3072',
    }, write: true);
    final publicKey = parameters['PublicKey'];
    final importToken = parameters['ImportToken'];
    if (publicKey is! String || importToken is! String) {
      throw _failed(name, 'GetParametersForImport answered no wrapping key');
    }
    final recipient = tomImportKeyFromPem(
      tomPublicKeyPem(base64.decode(publicKey)),
    );
    final wrapped = direct
        ? material.withRevealed((bytes) => _oaepSha256(recipient, bytes))
        : tomWrapForImport(
            material,
            recipient,
            hash: TomOaepHash.sha256,
            supported: supportedTypes,
            service: service,
            type: actual,
          ).$1;
    await _api.call('ImportKeyMaterial', {
      'KeyId': keyId,
      'ImportToken': importToken,
      'EncryptedKeyMaterial': base64.encode(wrapped),
      'ExpirationModel': 'KEY_MATERIAL_DOES_NOT_EXPIRE',
    }, write: true);
    await _api.call('CreateAlias', {
      'AliasName': 'alias/$name',
      'TargetKeyId': keyId,
    }, write: true);
    return TomImportedKey(
      service: service,
      keyId: arn is String ? arn : keyId,
      type: actual,
      fingerprint: material.digest,
    );
  }

  static const Set<TomImportKeyType> _directTypes = {
    TomImportKeyType.aes256,
    TomImportKeyType.ecP256,
    TomImportKeyType.ecP384,
  };

  static List<int> _oaepSha256(RSAPublicKey recipient, Uint8List material) {
    final oaep = OAEPEncoding.withSHA256(RSAEngine())
      ..init(
        true,
        ParametersWithRandom(
          PublicKeyParameter<RSAPublicKey>(recipient),
          RsaKeyHelper.getSecureRandom(),
        ),
      );
    return oaep.process(material);
  }

  /// Calls the KMS action [action] — for a test or a tool administering keys
  /// through the same signed client.
  Future<Map<String, Object?>> call(
    String action,
    Map<String, Object?> request,
  ) => _api.call(action, request, write: true);

  TomSecretsException _failed(String name, String what) => TomSecretsException(
    'secrets.key_import.failed',
    'AWS KMS: $what for $name.',
    parameters: {'service': service, 'name': name},
  );
}
