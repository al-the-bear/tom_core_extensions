/// A key-encryption key held by Google Cloud KMS.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

/// Supplies an OAuth 2.0 access token for Google Cloud, asked before each
/// request: `TomGoogleMetadataCredential.source` (the workload's service
/// account), or a `TomGoogleServiceAccountCredential`'s `token`.
typedef TomGcpTokenSource = Future<String> Function();

/// A [TomKeyEncryptionKey] whose key never leaves Google Cloud KMS: a data
/// key is wrapped with the crypto key's `encrypt` and unwrapped with
/// `decrypt` (the REST API), under the symmetric crypto key [keyName]
/// (`projects/<p>/locations/<l>/keyRings/<r>/cryptoKeys/<k>`; KMS picks the
/// primary version to encrypt and the right one to decrypt).
///
/// The data key's id is bound into every call as the additional
/// authenticated data: KMS refuses to decrypt a wrapped key under any other
/// id, as the encryption context of `TomAwsKmsKeyEncryptionKey` does.
/// Requests carry a bearer token from [token] — no Google SDK.
///
/// In the `fieldEncryption` configuration it is the kind [kind]; see
/// [register].
class TomGcpKmsKeyEncryptionKey implements TomKeyEncryptionKey {
  /// The key [id] (as the keyring records it), wrapping under [keyName].
  /// [endpoint] defaults to [defaultEndpoint]; set it for a regional or
  /// private endpoint, or a test.
  TomGcpKmsKeyEncryptionKey({
    required this.id,
    required this.keyName,
    required this.token,
    Uri? endpoint,
    http.Client? httpClient,
  }) : endpoint = endpoint ?? defaultEndpoint,
       _http = httpClient ?? TomResilientClient(http.Client()) {
    if (!keyNamePattern.hasMatch(keyName)) {
      throw TomSecretsException(
        'secrets.kek.config.invalid',
        "The key-encryption key '$id' names '$keyName', not a crypto key "
            '(projects/<p>/locations/<l>/keyRings/<r>/cryptoKeys/<k>).',
        parameters: {'id': id, 'kind': kind},
      );
    }
  }

  /// The kind of a `fieldEncryption.keys` entry this key is built for.
  static const String kind = 'gcp-kms';

  /// The public Cloud KMS endpoint.
  static final Uri defaultEndpoint = Uri.parse(
    'https://cloudkms.googleapis.com/',
  );

  /// A crypto key's resource name.
  static final RegExp keyNamePattern = RegExp(
    r'^projects/[^/]+/locations/[^/]+/keyRings/[^/]+/cryptoKeys/[^/]+$',
  );

  /// Lets a `fieldEncryption.keys` entry of kind `gcp-kms` build its key:
  ///
  /// ```yaml
  /// fieldEncryption:
  ///   datasource: main
  ///   keys:
  ///     - id: kms-2026
  ///       kind: gcp-kms
  ///       keyName: projects/acme/locations/europe-west3/keyRings/tsm/cryptoKeys/field-keys
  ///       endpoint: https://cloudkms.googleapis.com/   # the default
  /// ```
  ///
  /// The token is the workload's service account's, from the metadata
  /// server (`TomGoogleMetadataCredential`; `GCE_METADATA_HOST` in
  /// [environment] names another).
  static void register({Map<String, String>? environment}) =>
      TomKeyEncryptionKeyKinds.register(
        kind,
        (id, settings) async =>
            fromSettings(id, settings, environment: environment),
      );

  /// The key [id] a `fieldEncryption.keys` entry's [settings] describe — see
  /// [register].
  static TomGcpKmsKeyEncryptionKey fromSettings(
    String id,
    Map<String, Object?> settings, {
    Map<String, String>? environment,
    TomGcpTokenSource? token,
  }) {
    final keyName = settings['keyName'];
    if (keyName is! String || keyName.isEmpty) {
      throw TomSecretsException(
        'secrets.kek.config.invalid',
        "The key-encryption key '$id' of kind `$kind` needs a `keyName`.",
        parameters: {'id': id, 'kind': kind},
      );
    }
    final endpoint = settings['endpoint'];
    return TomGcpKmsKeyEncryptionKey(
      id: id,
      keyName: keyName,
      token:
          token ??
          TomGoogleMetadataCredential(
            environment: environment ?? const {},
          ).source,
      endpoint: endpoint is String && endpoint.isNotEmpty
          ? Uri.parse(endpoint)
          : null,
    );
  }

  @override
  final String id;

  /// The crypto key that wraps.
  final String keyName;

  /// Where the bearer token comes from, asked for every request.
  final TomGcpTokenSource token;

  /// The Cloud KMS endpoint.
  final Uri endpoint;

  final http.Client _http;

  @override
  Future<List<int>> wrap(List<int> dataKey, {required String keyId}) async {
    final body = await call('encrypt', {
      'plaintext': base64.encode(dataKey),
      'additionalAuthenticatedData': base64.encode(utf8.encode(keyId)),
    });
    return base64.decode(body['ciphertext']! as String);
  }

  @override
  Future<List<int>> unwrap(List<int> wrapped, {required String keyId}) async {
    final body = await call('decrypt', {
      'ciphertext': base64.encode(wrapped),
      'additionalAuthenticatedData': base64.encode(utf8.encode(keyId)),
    });
    return base64.decode(body['plaintext']! as String);
  }

  /// Calls the crypto key's method [method] (`encrypt`, `decrypt`) with
  /// [request] and answers the decoded body. Throws `secrets.kek.failed` for
  /// anything but a success.
  Future<Map<String, Object?>> call(
    String method,
    Map<String, Object?> request,
  ) async {
    final uri = endpoint.resolve('v1/$keyName:$method');
    final String bearer;
    try {
      bearer = await token();
    } on Object catch (error) {
      throw TomSecretsException(
        'secrets.kek.failed',
        'No Google Cloud token for Cloud KMS $method: $error',
        parameters: {'kind': kind, 'id': id, 'action': method},
        rootException: error,
      );
    }
    final http.Response response;
    try {
      response = await _http.post(
        uri,
        headers: {
          'authorization': 'Bearer $bearer',
          'content-type': 'application/json',
        },
        body: jsonEncode(request),
      );
    } on Object catch (error) {
      throw TomSecretsException(
        'secrets.kek.failed',
        'Cloud KMS at $endpoint could not be reached for $method: $error',
        parameters: {'kind': kind, 'id': id, 'action': method},
        rootException: error,
      );
    }
    Map<String, Object?> decoded;
    try {
      decoded = response.body.isEmpty
          ? const <String, Object?>{}
          : (jsonDecode(response.body) as Map).cast<String, Object?>();
    } on Object {
      decoded = const {};
    }
    if (response.statusCode >= 300) {
      final error = decoded['error'];
      final message = error is Map ? error['message'] : null;
      final status = error is Map ? error['status'] : null;
      throw TomSecretsException(
        'secrets.kek.failed',
        'Cloud KMS refused $method with the key $keyName: '
            '${response.statusCode}${status == null ? '' : ' $status'}'
            '${message == null ? '' : ' — $message'}',
        parameters: {
          'kind': kind,
          'id': id,
          'action': method,
          'status': response.statusCode,
        },
      );
    }
    return decoded;
  }

  /// Closes the HTTP client.
  Future<void> close() async => _http.close();
}
