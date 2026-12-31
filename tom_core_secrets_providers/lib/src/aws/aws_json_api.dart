/// The AWS JSON 1.1 protocol both AWS stores speak — Secrets Manager and
/// Systems Manager — signed with Signature Version 4, and how their errors
/// become [TomSecretsException]s. Internal to the AWS library.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

/// One AWS JSON 1.1 service: where it is, how its target header is formed,
/// what it is called in messages, which error types mean "not there".
class TomAwsJsonApi {
  /// The API of [service] at [endpoint], signed for [region].
  TomAwsJsonApi({
    required this.region,
    required this.credentials,
    required this.endpoint,
    required this.service,
    required this.targetPrefix,
    required this.label,
    required this.notFoundTypes,
    required this.provider,
    required http.Client httpClient,
    required DateTime Function() clock,
  }) : _http = httpClient,
       _clock = clock;

  /// The region requests are signed for.
  final String region;

  /// The credentials of each request.
  final TomAwsCredentialsSource credentials;

  /// Where requests go.
  final Uri endpoint;

  /// The signing service: `secretsmanager`, `ssm`.
  final String service;

  /// The `x-amz-target` prefix: `secretsmanager`, `AmazonSSM`.
  final String targetPrefix;

  /// The store's name in messages.
  final String label;

  /// Error types (`__type` suffixes) meaning the secret is not there.
  final List<String> notFoundTypes;

  /// The provider's registered name, in parameters.
  final String provider;

  final http.Client _http;
  final DateTime Function() _clock;

  static final Random _random = Random.secure();

  /// An idempotency token for a write (`ClientRequestToken`).
  static String requestToken() =>
      List.generate(32, (_) => _random.nextInt(16).toRadixString(16)).join();

  /// Calls [action] with [request] and answers the decoded body.
  ///
  /// Failures, keyed for a read (`secrets.fetch.not_found`,
  /// `secrets.fetch.failed`) or, with [write], for a write
  /// (`secrets.write.not_found`, `secrets.write.denied`,
  /// `secrets.write.failed`).
  Future<Map<String, Object?>> call(
    String action,
    Map<String, Object?> request, {
    String? path,
    bool write = false,
  }) async {
    final payload = jsonEncode(request);
    final headers = <String, String>{
      'content-type': 'application/x-amz-json-1.1',
      'x-amz-target': '$targetPrefix.$action',
    };
    final signed =
        TomAwsV4Signer(
          credentials: await credentials(),
          region: region,
          service: service,
        ).signedHeaders(
          method: 'POST',
          uri: endpoint,
          headers: headers,
          payloadHash: sha256.convert(utf8.encode(payload)).toString(),
          now: _clock().toUtc(),
        );
    final operation = write ? 'write' : 'fetch';
    final http.Response response;
    try {
      // `host` was signed but is not sent: the client sets it from the URL.
      response = await _http.post(
        endpoint,
        headers: {
          for (final entry in signed.entries)
            if (entry.key != 'host') entry.key: entry.value,
        },
        body: payload,
      );
    } on Object catch (e) {
      throw TomSecretsException(
        'secrets.$operation.failed',
        '$label at $endpoint could not be reached: $e',
        parameters: {'provider': provider, 'path': ?path},
        rootException: e,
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
      final type = '${decoded['__type'] ?? ''}';
      // AWS's own explanation; it describes the request, never a secret.
      final message = decoded['message'] ?? decoded['Message'];
      if (notFoundTypes.any(type.endsWith)) {
        throw TomSecretsException(
          'secrets.$operation.not_found',
          '$label holds no secret ${path ?? ''}.',
          parameters: {'provider': provider, 'path': ?path},
        );
      }
      final denied =
          response.statusCode == 403 ||
          type.contains('AccessDenied') ||
          type.contains('UnrecognizedClient');
      throw TomSecretsException(
        write && denied ? 'secrets.write.denied' : 'secrets.$operation.failed',
        '$label refused $action${path == null ? '' : ' for $path'}: '
        '${response.statusCode} ${type.isEmpty ? '' : type}'
        '${message == null ? '' : ' — $message'}',
        parameters: {
          'provider': provider,
          'path': ?path,
          'status': response.statusCode,
        },
      );
    }
    return decoded;
  }

  /// A secret value as the store keeps text: a string as it is, a map of
  /// fields as JSON; bytes are refused ([tomSecretValueRefused]).
  /// [accepted] names the forms the store takes, for the refusal.
  static String textOf(
    Object value,
    String provider,
    String path, {
    Set<TomSecretValueForm> accepted = const {
      TomSecretValueForm.text,
      TomSecretValueForm.fields,
    },
  }) => switch (tomSecretValueForm(value)) {
    TomSecretValueForm.text => value as String,
    TomSecretValueForm.fields => jsonEncode(value),
    _ => throw tomSecretValueRefused(provider, path, value, accepted: accepted),
  };

  /// Seconds since the epoch as AWS writes a date, or `null`.
  static DateTime? dateOf(Object? seconds) => seconds is num
      ? DateTime.fromMillisecondsSinceEpoch(
          (seconds * 1000).round(),
          isUtc: true,
        )
      : null;
}
