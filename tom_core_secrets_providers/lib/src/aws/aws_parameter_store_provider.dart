/// AWS Systems Manager Parameter Store as a secrets provider: references
/// `secret:ssm:<parameter name>[#<field>]` (`secret:ssm:/prod/billing/db`)
/// read with `GetParameter` and decryption, written as `SecureString`
/// parameters with tags.
library;

import 'package:http/http.dart' as http;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

import 'aws_json_api.dart';

/// A [TomSecretsProvider] over AWS Systems Manager Parameter Store, which
/// can be written ([TomWritableSecretsProvider]).
///
/// A parameter is read with `WithDecryption`, so a `SecureString` answers
/// its plain text; its version is the parameter's version number. A write
/// puts a `SecureString` (encrypted with [kmsKeyId], or the account's
/// `aws/ssm` key) and keeps its tags in step with the labels, the writer tag
/// always set.
class TomAwsParameterStoreProvider implements TomWritableSecretsProvider {
  /// The configuration key the provider's settings are read from.
  static const String configurationKey = 'secrets.ssm';

  /// A provider for [region] signing with what [credentials] answers.
  TomAwsParameterStoreProvider({
    required this.region,
    required this.credentials,
    Uri? endpoint,
    this.name = 'ssm',
    this.writer = 'tom',
    this.kmsKeyId,
    http.Client? httpClient,
    DateTime Function()? clock,
  }) : endpoint = endpoint ?? Uri.parse('https://ssm.$region.amazonaws.com/'),
       _http = httpClient ?? TomResilientClient(http.Client()),
       _clock = clock ?? DateTime.now;

  /// A provider from the `secrets.ssm` configuration key, falling back to
  /// the variables AWS's SDKs read:
  ///
  /// ```yaml
  /// secrets:
  ///   ssm:
  ///     region: eu-central-1     # or AWS_REGION / AWS_DEFAULT_REGION
  ///     accessKeyId: ...         # or AWS_ACCESS_KEY_ID
  ///     secretAccessKey: ...     # or AWS_SECRET_ACCESS_KEY
  ///     sessionToken: ...        # or AWS_SESSION_TOKEN
  ///     endpoint: ...            # or AWS_ENDPOINT_URL_SSM
  /// ```
  factory TomAwsParameterStoreProvider.fromConfiguration({
    TomSecretsConfiguration? config,
    Map<String, String>? environment,
  }) {
    final provider = config ?? TomSecretsConfiguration.current;
    final env = environment ?? const {};
    final secrets = provider.exists('secrets') ? provider.get('secrets') : null;
    final raw = secrets is Map ? secrets['ssm'] : null;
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
        'secrets.ssm.config.missing_region',
        "The Parameter Store provider needs a region: 'secrets.ssm.region' or "
            'AWS_REGION.',
      );
    }
    if (accessKey == null || secretKey == null) {
      throw TomSecretsException(
        'secrets.ssm.config.missing_credentials',
        'The Parameter Store provider needs an access key id and a secret '
            'access key; on a role, construct it with a credentials source '
            'instead.',
      );
    }
    final credentials = TomAwsCredentials(
      accessKeyId: accessKey,
      secretAccessKey: secretKey,
      sessionToken: setting('sessionToken', ['AWS_SESSION_TOKEN']),
    );
    final endpoint = setting('endpoint', ['AWS_ENDPOINT_URL_SSM']);
    return TomAwsParameterStoreProvider(
      region: region,
      credentials: () async => credentials,
      endpoint: endpoint == null ? null : Uri.parse(endpoint),
    );
  }

  /// The region requests are signed for.
  final String region;

  /// The credentials of each request.
  final TomAwsCredentialsSource credentials;

  /// Where requests go.
  final Uri endpoint;

  @override
  final String name;

  @override
  final String writer;

  /// The KMS key a written `SecureString` is encrypted with, or `null` for
  /// the account's `aws/ssm` key.
  final String? kmsKeyId;

  final http.Client _http;
  final DateTime Function() _clock;

  late final TomAwsJsonApi _api = TomAwsJsonApi(
    region: region,
    credentials: credentials,
    endpoint: endpoint,
    service: 'ssm',
    targetPrefix: 'AmazonSSM',
    label: 'Parameter Store',
    notFoundTypes: const ['ParameterNotFound', 'InvalidResourceId'],
    provider: name,
    httpClient: _http,
    clock: _clock,
  );

  /// Calls the Systems Manager action [action] with [request]; public so a
  /// test or a tool can administer parameters through the same signed
  /// client.
  Future<Map<String, Object?>> call(
    String action,
    Map<String, Object?> request, {
    String? path,
    bool write = false,
  }) => _api.call(action, request, path: path, write: write);

  @override
  Future<TomSecretPayload> fetch(TomSecretReference reference) async {
    final path = reference.path;
    final body = await call('GetParameter', {
      'Name': path,
      'WithDecryption': true,
    }, path: path);
    final parameter = body['Parameter'];
    final value = parameter is Map ? parameter['Value'] : null;
    if (value is! String) {
      throw TomSecretsException(
        'secrets.fetch.failed',
        'Parameter Store answered $path without a value.',
        parameters: {'provider': name, 'path': path},
      );
    }
    final version = (parameter as Map)['Version'];
    return TomSecretPayload(
      value,
      version: version == null ? null : '$version',
    );
  }

  /// Puts [value] as a `SecureString` (overwriting), then sets the
  /// parameter's tags to [labels] with the writer tag. Answers the new
  /// version number. A parameter holds text: a value that is bytes is
  /// refused.
  @override
  Future<TomSecretWritten> putSecret(
    String path,
    Object value, {
    Map<String, String> labels = const {},
  }) async {
    final text = TomAwsJsonApi.textOf(value, name, path);
    final put = await call(
      'PutParameter',
      {
        'Name': path,
        'Value': text,
        'Type': 'SecureString',
        'Overwrite': true,
        'KeyId': ?kmsKeyId,
      },
      path: path,
      write: true,
    );
    final tags = tomWriterLabels(labels, writer);
    final current = await _tags(path);
    final stale = [
      for (final key in current.keys)
        if (!tags.containsKey(key)) key,
    ];
    if (stale.isNotEmpty) {
      await call(
        'RemoveTagsFromResource',
        {'ResourceType': 'Parameter', 'ResourceId': path, 'TagKeys': stale},
        path: path,
        write: true,
      );
    }
    await call(
      'AddTagsToResource',
      {
        'ResourceType': 'Parameter',
        'ResourceId': path,
        'Tags': [
          for (final e in tags.entries) {'Key': e.key, 'Value': e.value},
        ],
      },
      path: path,
      write: true,
    );
    final version = put['Version'];
    return TomSecretWritten(path, version: version == null ? null : '$version');
  }

  Future<Map<String, String>> _tags(String path) async {
    final listed = await call(
      'ListTagsForResource',
      {'ResourceType': 'Parameter', 'ResourceId': path},
      path: path,
      write: true,
    );
    return {
      for (final t in (listed['TagList'] as List? ?? const []))
        if (t is Map) '${t['Key']}': '${t['Value'] ?? ''}',
    };
  }

  @override
  Future<bool> deleteSecret(String path) async {
    try {
      await call('DeleteParameter', {'Name': path}, path: path, write: true);
      return true;
    } on TomSecretsException catch (e) {
      if (e.key == 'secrets.write.not_found') return false;
      rethrow;
    }
  }

  /// The parameters whose name begins with [prefix] (filtered by Parameter
  /// Store) and whose tags hold every entry of [labels] (filtered here, each
  /// parameter's tags read: the `tag:` filter is not served by every
  /// Parameter Store, LocalStack's among them); every page.
  @override
  Future<List<TomSecretListing>> listSecrets({
    Map<String, String> labels = const {},
    String prefix = '',
  }) async {
    final out = <TomSecretListing>[];
    String? next;
    do {
      final page = await call('DescribeParameters', {
        'MaxResults': 50,
        'NextToken': ?next,
        'ParameterFilters': [
          if (prefix.isNotEmpty)
            {
              'Key': 'Name',
              'Option': 'BeginsWith',
              'Values': [prefix],
            },
        ],
      }, write: true);
      for (final item in (page['Parameters'] as List? ?? const [])) {
        if (item is! Map) continue;
        final parameter = '${item['Name']}';
        final tags = await _tags(parameter);
        if (!parameter.startsWith(prefix) || !tomLabelsMatch(tags, labels)) {
          continue;
        }
        out.add(
          TomSecretListing(
            path: parameter,
            labels: tags,
            version: item['Version'] == null ? null : '${item['Version']}',
            updated: TomAwsJsonApi.dateOf(item['LastModifiedDate']),
          ),
        );
      }
      next = page['NextToken'] as String?;
    } while (next != null && next.isNotEmpty);
    return out;
  }

  @override
  Future<void> close() async => _http.close();
}
