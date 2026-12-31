/// AWS Secrets Manager, read over its JSON API and signed with Signature
/// Version 4.
///
/// A reference names the secret by name or ARN:
/// `secret:aws:prod/billing#password` reads field `password` of the JSON the
/// secret `prod/billing` holds; without a field the whole `SecretString` is
/// the value. The current version (`AWSCURRENT`) is read, so a rotation by
/// Secrets Manager reaches the server at the next refresh.
///
/// The request is signed with the framework's `TomAwsV4Signer` — the one the
/// S3 blob store uses — so no AWS SDK is needed. Credentials come from a
/// [TomAwsCredentialsSource]: [TomAwsSecretsProvider.fromConfiguration] reads
/// static keys from the configuration or the standard `AWS_*` variables, and a
/// deployment running on an instance or task role supplies a source that
/// fetches the role's temporary credentials.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

import 'aws_json_api.dart';

/// A [TomSecretsProvider] over AWS Secrets Manager.
class TomAwsSecretsProvider implements TomWritableSecretsProvider {
  /// The configuration key the provider's settings are read from.
  static const String configurationKey = 'secrets.aws';

  /// A provider for [region], signing with [credentials], registered as
  /// [name]. [endpoint] defaults to the region's public endpoint; set it for
  /// a VPC endpoint or an emulator.
  TomAwsSecretsProvider({
    required this.region,
    required this.credentials,
    Uri? endpoint,
    this.name = 'aws',
    this.writer = 'tom',
    this.recoveryWindowDays,
    http.Client? httpClient,
    DateTime Function()? clock,
  }) : endpoint =
           endpoint ??
           Uri.parse('https://secretsmanager.$region.amazonaws.com/'),
       _http = httpClient ?? TomResilientClient(http.Client()),
       _clock = clock ?? DateTime.now;

  /// Builds a provider from the `secrets.aws` configuration key, falling back
  /// to the standard AWS environment variables:
  ///
  /// ```yaml
  /// secrets:
  ///   aws:
  ///     region: eu-west-1          # or AWS_REGION / AWS_DEFAULT_REGION
  ///     accessKeyId: ...           # or AWS_ACCESS_KEY_ID
  ///     secretAccessKey: ...       # or AWS_SECRET_ACCESS_KEY
  ///     sessionToken: ...          # or AWS_SESSION_TOKEN (optional)
  ///     endpoint: http://localhost:4566   # optional
  /// ```
  factory TomAwsSecretsProvider.fromConfiguration({
    TomSecretsConfiguration? config,
    Map<String, String>? environment,
  }) {
    final provider = config ?? TomSecretsConfiguration.current;
    final env = environment ?? const {};
    final secrets = provider.exists('secrets') ? provider.get('secrets') : null;
    final raw = secrets is Map ? secrets['aws'] : null;
    final settings = raw is Map ? raw : const {};
    String? setting(String key, List<String> variables) {
      final value =
          settings[key] ??
          variables
              .map((v) => env[v])
              .firstWhere((v) => v != null && v.isNotEmpty, orElse: () => null);
      return value == null || '$value'.isEmpty ? null : '$value';
    }

    final region = setting('region', ['AWS_REGION', 'AWS_DEFAULT_REGION']);
    final accessKey = setting('accessKeyId', ['AWS_ACCESS_KEY_ID']);
    final secretKey = setting('secretAccessKey', ['AWS_SECRET_ACCESS_KEY']);
    if (region == null) {
      throw TomSecretsException(
        'secrets.aws.config.missing_region',
        "The AWS secrets provider needs a region: 'secrets.aws.region' or "
            'AWS_REGION.',
      );
    }
    if (accessKey == null || secretKey == null) {
      throw TomSecretsException(
        'secrets.aws.config.missing_credentials',
        'The AWS secrets provider needs an access key id and a secret access '
            'key; on a role, construct it with a credentials source instead.',
      );
    }
    final credentials = TomAwsCredentials(
      accessKeyId: accessKey,
      secretAccessKey: secretKey,
      sessionToken: setting('sessionToken', ['AWS_SESSION_TOKEN']),
    );
    final endpoint = setting('endpoint', ['AWS_ENDPOINT_URL_SECRETS_MANAGER']);
    return TomAwsSecretsProvider(
      region: region,
      credentials: () async => credentials,
      endpoint: endpoint == null ? null : Uri.parse(endpoint),
    );
  }

  /// The region the secrets live in.
  final String region;

  /// Where the credentials come from.
  final TomAwsCredentialsSource credentials;

  /// The Secrets Manager endpoint.
  final Uri endpoint;

  @override
  final String name;

  /// Who this provider writes as: every secret it writes is tagged
  /// [TomWritableSecretsProvider.writerLabel] with it.
  @override
  final String writer;

  /// How many days a deleted secret stays recoverable (7–30); `null`
  /// deletes it at once, without recovery — what a synchroniser wants, so a
  /// secret can be written again under its name.
  final int? recoveryWindowDays;

  final http.Client _http;
  final DateTime Function() _clock;

  @override
  Future<TomSecretPayload> fetch(TomSecretReference reference) async {
    final path = reference.path;
    final body = await call('GetSecretValue', {'SecretId': path}, path: path);
    final string = body['SecretString'];
    final binary = body['SecretBinary'];
    final version = body['VersionId'] as String?;
    if (string is String) return TomSecretPayload(string, version: version);
    if (binary is String) {
      try {
        return TomSecretPayload(
          utf8.decode(base64.decode(binary)),
          version: version,
        );
      } on FormatException {
        throw TomSecretsException(
          'secrets.aws.binary_not_text',
          'The secret $path is binary and not UTF-8 text, so it cannot be a '
              'configuration value.',
          parameters: {'provider': name, 'path': path},
        );
      }
    }
    throw TomSecretsException(
      'secrets.fetch.failed',
      'Secrets Manager answered $path with neither SecretString nor '
          'SecretBinary.',
      parameters: {'provider': name, 'path': path},
    );
  }

  late final TomAwsJsonApi _api = TomAwsJsonApi(
    region: region,
    credentials: credentials,
    endpoint: endpoint,
    service: 'secretsmanager',
    targetPrefix: 'secretsmanager',
    label: 'Secrets Manager',
    notFoundTypes: const ['ResourceNotFoundException'],
    provider: name,
    httpClient: _http,
    clock: _clock,
  );

  /// Calls the Secrets Manager action [action] with [request] and answers the
  /// decoded body. Public so a test or a tool can administer secrets through
  /// the same signed client. Failures are keyed for a read, or with [write]
  /// for a write (`secrets.write.denied` when refused for permission).
  Future<Map<String, Object?>> call(
    String action,
    Map<String, Object?> request, {
    String? path,
    bool write = false,
  }) => _api.call(action, request, path: path, write: write);

  /// Puts [value] as the new current version of the secret [path] (its name
  /// or ARN), creating it with [labels] as tags when there is none; an
  /// existing secret's tags are set to [labels] (keys not named removed).
  /// The writer tag is always set. Answers the new `VersionId`.
  ///
  /// Text and a map of fields (as JSON) are its `SecretString`; a
  /// `List<int>` is its `SecretBinary`. A map of byte fields is refused: a
  /// secret holds one binary value.
  @override
  Future<TomSecretWritten> putSecret(
    String path,
    Object value, {
    Map<String, String> labels = const {},
  }) async {
    final secret = tomSecretValueForm(value) == TomSecretValueForm.bytes
        ? {'SecretBinary': base64.encode(value as List<int>)}
        : {
            'SecretString': TomAwsJsonApi.textOf(
              value,
              name,
              path,
              accepted: const {
                TomSecretValueForm.text,
                TomSecretValueForm.fields,
                TomSecretValueForm.bytes,
              },
            ),
          };
    final tags = tomWriterLabels(labels, writer);
    try {
      final put = await call(
        'PutSecretValue',
        {
          'SecretId': path,
          ...secret,
          'ClientRequestToken': TomAwsJsonApi.requestToken(),
        },
        path: path,
        write: true,
      );
      await _setTags(path, tags);
      return TomSecretWritten(path, version: put['VersionId'] as String?);
    } on TomSecretsException catch (e) {
      if (e.key != 'secrets.write.not_found') rethrow;
    }
    final created = await call(
      'CreateSecret',
      {
        'Name': path,
        ...secret,
        'ClientRequestToken': TomAwsJsonApi.requestToken(),
        'Tags': [
          for (final e in tags.entries) {'Key': e.key, 'Value': e.value},
        ],
      },
      path: path,
      write: true,
    );
    return TomSecretWritten(path, version: created['VersionId'] as String?);
  }

  Future<void> _setTags(String path, Map<String, String> tags) async {
    final described = await call(
      'DescribeSecret',
      {'SecretId': path},
      path: path,
      write: true,
    );
    final current = _tagsOf(described['Tags']);
    final stale = [
      for (final key in current.keys)
        if (!tags.containsKey(key)) key,
    ];
    if (stale.isNotEmpty) {
      await call(
        'UntagResource',
        {'SecretId': path, 'TagKeys': stale},
        path: path,
        write: true,
      );
    }
    final changed = {
      for (final e in tags.entries)
        if (current[e.key] != e.value) e.key: e.value,
    };
    if (changed.isNotEmpty) {
      await call(
        'TagResource',
        {
          'SecretId': path,
          'Tags': [
            for (final e in changed.entries) {'Key': e.key, 'Value': e.value},
          ],
        },
        path: path,
        write: true,
      );
    }
  }

  /// Deletes the secret [path]: at once without recovery, or recoverable
  /// for [recoveryWindowDays] when set. A secret deleted a moment before may
  /// still be answered as deleted again (true): Secrets Manager removes it
  /// asynchronously.
  @override
  Future<bool> deleteSecret(String path) async {
    try {
      await call(
        'DeleteSecret',
        {
          'SecretId': path,
          if (recoveryWindowDays == null)
            'ForceDeleteWithoutRecovery': true
          else
            'RecoveryWindowInDays': recoveryWindowDays,
        },
        path: path,
        write: true,
      );
      return true;
    } on TomSecretsException catch (e) {
      if (e.key == 'secrets.write.not_found') return false;
      rethrow;
    }
  }

  /// The secrets whose tags hold every entry of [labels] and whose name
  /// starts with [prefix]; every page of `ListSecrets`.
  @override
  Future<List<TomSecretListing>> listSecrets({
    Map<String, String> labels = const {},
    String prefix = '',
  }) async {
    final out = <TomSecretListing>[];
    String? next;
    do {
      final page = await call('ListSecrets', {
        'MaxResults': 100,
        'NextToken': ?next,
        if (prefix.isNotEmpty)
          'Filters': [
            {
              'Key': 'name',
              'Values': [prefix],
            },
          ],
      }, write: true);
      for (final item in (page['SecretList'] as List? ?? const [])) {
        if (item is! Map) continue;
        final secretName = '${item['Name']}';
        final tags = _tagsOf(item['Tags']);
        if (!secretName.startsWith(prefix) || !tomLabelsMatch(tags, labels)) {
          continue;
        }
        out.add(
          TomSecretListing(
            path: secretName,
            labels: tags,
            updated: TomAwsJsonApi.dateOf(
              item['LastChangedDate'] ?? item['CreatedDate'],
            ),
          ),
        );
      }
      next = page['NextToken'] as String?;
    } while (next != null && next.isNotEmpty);
    return out;
  }

  static Map<String, String> _tagsOf(Object? tags) => {
    for (final t in (tags as List? ?? const []))
      if (t is Map) '${t['Key']}': '${t['Value'] ?? ''}',
  };

  @override
  Future<void> close() async => _http.close();
}
