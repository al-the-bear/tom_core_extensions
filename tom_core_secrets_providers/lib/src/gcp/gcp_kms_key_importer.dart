/// Importing a key into Google Cloud KMS.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

import '../key_import/key_import.dart';
import 'gcp_kms_key.dart';

/// A [TomKeyImporter] into Google Cloud KMS, under the key ring [keyRing]
/// (`projects/<p>/locations/<l>/keyRings/<r>`): an import job with
/// `RSA_OAEP_3072_SHA256_AES_256` is created and waited for until it is
/// active, a crypto key `<name>` is created without a version
/// (`skipInitialVersionCreation`, `importOnly`), and the material, wrapped
/// for the job's public key in memory, is imported as its first version
/// (`cryptoKeyVersions:import`, field `wrappedKey`). Requests carry a bearer
/// token from [token] — the workload's service account, through the metadata
/// server or a service-account credential.
///
/// An AES-256 key becomes a `GOOGLE_SYMMETRIC_ENCRYPTION` key, an RSA key an
/// `RSA_SIGN_PSS_<bits>_SHA256` key, an EC key an `EC_SIGN_P256_SHA256` or
/// `EC_SIGN_P384_SHA384` key.
class TomGcpKmsKeyImporter implements TomKeyImporter {
  /// Imports under [keyRing] with [protectionLevel] (`SOFTWARE` or `HSM`).
  TomGcpKmsKeyImporter({
    required this.keyRing,
    required this.token,
    this.protectionLevel = 'SOFTWARE',
    Uri? endpoint,
    http.Client? httpClient,
    this.pollInterval = const Duration(seconds: 2),
    this.activationTimeout = const Duration(minutes: 5),
  }) : endpoint = endpoint ?? TomGcpKmsKeyEncryptionKey.defaultEndpoint,
       _http = httpClient ?? TomResilientClient(http.Client());

  /// The key ring the keys are created in.
  final String keyRing;

  /// Where the bearer token comes from, asked for every request.
  final TomGcpTokenSource token;

  /// `SOFTWARE` or `HSM`.
  final String protectionLevel;

  /// The Cloud KMS endpoint.
  final Uri endpoint;

  /// How often a pending import job is looked at.
  final Duration pollInterval;

  /// How long an import job may take to become active.
  final Duration activationTimeout;

  final http.Client _http;

  @override
  String get service => 'gcp-kms';

  @override
  Set<TomImportKeyType> get supportedTypes => TomImportKeyType.values.toSet();

  static const Map<TomImportKeyType, (String, String)> _algorithms = {
    TomImportKeyType.aes256: ('ENCRYPT_DECRYPT', 'GOOGLE_SYMMETRIC_ENCRYPTION'),
    TomImportKeyType.rsa2048: ('ASYMMETRIC_SIGN', 'RSA_SIGN_PSS_2048_SHA256'),
    TomImportKeyType.rsa3072: ('ASYMMETRIC_SIGN', 'RSA_SIGN_PSS_3072_SHA256'),
    TomImportKeyType.rsa4096: ('ASYMMETRIC_SIGN', 'RSA_SIGN_PSS_4096_SHA256'),
    TomImportKeyType.ecP256: ('ASYMMETRIC_SIGN', 'EC_SIGN_P256_SHA256'),
    TomImportKeyType.ecP384: ('ASYMMETRIC_SIGN', 'EC_SIGN_P384_SHA384'),
  };

  @override
  Future<TomImportedKey> importKey(
    String name,
    TomProtectedValue material, {
    TomImportKeyType? type,
  }) async {
    final actual =
        type ?? material.withRevealed<TomImportKeyType>(TomImportKeyType.of);
    final (purpose, algorithm) = _algorithms[actual]!;
    final jobId = 'tom-import-$name';
    var job = await call(
      'POST',
      '$keyRing/importJobs',
      query: {'importJobId': jobId},
      body: {
        'importMethod': 'RSA_OAEP_3072_SHA256_AES_256',
        'protectionLevel': protectionLevel,
      },
    );
    final deadline = DateTime.now().add(activationTimeout);
    while (job['state'] != 'ACTIVE') {
      if (job['state'] == 'EXPIRED' || !DateTime.now().isBefore(deadline)) {
        throw _failed(name, 'the import job did not become active');
      }
      await Future<void>.delayed(pollInterval);
      job = await call('GET', '$keyRing/importJobs/$jobId');
    }
    final publicKey = job['publicKey'];
    final pem = publicKey is Map ? publicKey['pem'] : null;
    if (pem is! String) throw _failed(name, 'the import job has no public key');
    final (wrapped, _) = tomWrapForImport(
      material,
      tomImportKeyFromPem(pem),
      hash: TomOaepHash.sha256,
      supported: supportedTypes,
      service: service,
      type: actual,
    );
    final key = await call(
      'POST',
      '$keyRing/cryptoKeys',
      query: {'cryptoKeyId': name, 'skipInitialVersionCreation': 'true'},
      body: {
        'purpose': purpose,
        'importOnly': true,
        'versionTemplate': {
          'algorithm': algorithm,
          'protectionLevel': protectionLevel,
        },
      },
    );
    final keyName = key['name'] is String
        ? key['name']! as String
        : '$keyRing/cryptoKeys/$name';
    final version = await call(
      'POST',
      '$keyName/cryptoKeyVersions:import',
      body: {
        'algorithm': algorithm,
        'importJob': job['name'] ?? '$keyRing/importJobs/$jobId',
        'wrappedKey': base64.encode(wrapped),
      },
    );
    final versionName = version['name'];
    return TomImportedKey(
      service: service,
      keyId: keyName,
      version: versionName is String ? versionName.split('/').last : null,
      type: actual,
      fingerprint: material.digest,
    );
  }

  /// Calls the REST resource [resource] (relative to `v1/`) with [method]
  /// and answers the decoded body — for a test or a tool administering keys
  /// through the same client. Throws `secrets.key_import.failed` for
  /// anything but a success.
  Future<Map<String, Object?>> call(
    String method,
    String resource, {
    Map<String, String>? query,
    Map<String, Object?>? body,
  }) async {
    final target = endpoint.resolve('v1/$resource');
    final uri = query == null ? target : target.replace(queryParameters: query);
    final String bearer;
    try {
      bearer = await token();
    } on Object catch (error) {
      throw TomSecretsException(
        'secrets.key_import.failed',
        'No Google Cloud token for Cloud KMS: $error',
        parameters: {'service': service, 'resource': resource},
        rootException: error,
      );
    }
    final request = http.Request(method, uri)
      ..headers['authorization'] = 'Bearer $bearer';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _http.send(request));
    } on Object catch (error) {
      throw TomSecretsException(
        'secrets.key_import.failed',
        'Cloud KMS at $endpoint could not be reached: $error',
        parameters: {'service': service, 'resource': resource},
        rootException: error,
      );
    }
    Map<String, Object?> decoded;
    try {
      decoded = response.body.isEmpty
          ? const <String, Object?>{}
          : (jsonDecode(response.body) as Map).cast<String, Object?>();
    } on FormatException {
      decoded = const {};
    }
    if (response.statusCode >= 300) {
      final error = decoded['error'];
      final message = error is Map ? error['message'] : null;
      throw TomSecretsException(
        'secrets.key_import.failed',
        'Cloud KMS refused $method $resource: ${response.statusCode}'
            '${message == null ? '' : ' — $message'}',
        parameters: {
          'service': service,
          'resource': resource,
          'status': response.statusCode,
        },
      );
    }
    return decoded;
  }

  /// Closes the HTTP client.
  Future<void> close() async => _http.close();

  TomSecretsException _failed(String name, String what) => TomSecretsException(
    'secrets.key_import.failed',
    'Cloud KMS: $what for $name.',
    parameters: {'service': service, 'name': name},
  );
}
