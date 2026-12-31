/// Google Cloud Secret Manager as a secrets provider: references
/// `secret:gcp:<secret>[/<version>][#<field>]` read through the REST API
/// (`versions/latest` unless a version is named), and written as new
/// versions with labels.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

import 'gcp_kms_key.dart';

/// A [TomSecretsProvider] over Google Cloud Secret Manager, which can be
/// written ([TomWritableSecretsProvider]).
///
/// The bearer token comes from [token]: the workload's service account from
/// the metadata server (`TomGoogleMetadataCredential`) or a service-account
/// key (`TomGoogleServiceAccountCredential`), both of
/// `tom_core_cloud_credentials`.
///
/// Labels follow Secret Manager's rules — a key is a lower-case letter then
/// up to 62 of `a-z 0-9 _ -`, a value up to 63 of the same — and a label
/// outside them, the writer's included, is refused before anything is sent
/// (`secrets.write.invalid`).
class TomGcpSecretManagerProvider implements TomWritableSecretsProvider {
  /// The configuration key the provider's settings are read from.
  static const String configurationKey = 'secrets.gcp';

  /// Secret Manager's API.
  static final Uri defaultEndpoint = Uri.parse(
    'https://secretmanager.googleapis.com/',
  );

  /// A provider for the secrets of [project], authorized by [token].
  TomGcpSecretManagerProvider({
    required this.project,
    required this.token,
    Uri? endpoint,
    this.name = 'gcp',
    this.writer = 'tom',
    http.Client? httpClient,
  }) : endpoint = endpoint ?? defaultEndpoint,
       _http = httpClient ?? TomResilientClient(http.Client());

  /// A provider from the `secrets.gcp` configuration key:
  ///
  /// ```yaml
  /// secrets:
  ///   gcp:
  ///     project: my-project            # or GOOGLE_CLOUD_PROJECT
  ///     serviceAccountKeyFile: key.json # or GOOGLE_APPLICATION_CREDENTIALS;
  ///                                     # neither: the metadata server
  /// ```
  factory TomGcpSecretManagerProvider.fromConfiguration({
    TomSecretsConfiguration? config,
    Map<String, String>? environment,
  }) {
    final provider = config ?? TomSecretsConfiguration.current;
    final env = environment ?? const {};
    final secrets = provider.exists('secrets') ? provider.get('secrets') : null;
    final raw = secrets is Map ? secrets['gcp'] : null;
    final settings = raw is Map ? raw : const {};
    String? setting(String key, String variable) {
      final value = settings[key] ?? env[variable];
      return value == null || '$value'.isEmpty ? null : '$value';
    }

    final project = setting('project', 'GOOGLE_CLOUD_PROJECT');
    if (project == null) {
      throw TomSecretsException(
        'secrets.gcp.config.missing_project',
        "The GCP secrets provider needs a project: 'secrets.gcp.project' or "
            'GOOGLE_CLOUD_PROJECT.',
      );
    }
    final keyFile = setting(
      'serviceAccountKeyFile',
      'GOOGLE_APPLICATION_CREDENTIALS',
    );
    final TomGcpTokenSource token;
    if (keyFile != null) {
      final String json;
      try {
        json = File(keyFile).readAsStringSync();
      } on Object catch (e) {
        throw TomSecretsException(
          'secrets.gcp.config.unreadable_key',
          'The service-account key file $keyFile cannot be read.',
          rootException: e,
        );
      }
      token = TomGoogleServiceAccountCredential.fromJson(
        json,
        scope: TomGoogleServiceAccountCredential.cloudPlatformScope,
      ).token;
    } else {
      token = TomGoogleMetadataCredential(environment: env).source;
    }
    final endpoint = settings['endpoint'];
    return TomGcpSecretManagerProvider(
      project: project,
      token: token,
      endpoint: endpoint is String && endpoint.isNotEmpty
          ? Uri.parse(endpoint)
          : null,
    );
  }

  /// The project whose secrets are read and written.
  final String project;

  /// The bearer token of each request.
  final TomGcpTokenSource token;

  /// Where requests go.
  final Uri endpoint;

  @override
  final String name;

  @override
  final String writer;

  final http.Client _http;

  /// A label key Secret Manager takes.
  static final RegExp labelKey = RegExp(r'^[a-z][a-z0-9_-]{0,62}$');

  /// A label value Secret Manager takes.
  static final RegExp labelValue = RegExp(r'^[a-z0-9_-]{0,63}$');

  /// A secret id Secret Manager takes.
  static final RegExp secretId = RegExp(r'^[A-Za-z0-9_-]{1,255}$');

  String get _secrets => 'v1/projects/$project/secrets';

  @override
  Future<TomSecretPayload> fetch(TomSecretReference reference) async {
    final path = reference.path;
    final slash = path.indexOf('/');
    final secret = slash < 0 ? path : path.substring(0, slash);
    final version = slash < 0 ? 'latest' : path.substring(slash + 1);
    final body = await call(
      'GET',
      '$_secrets/$secret/versions/$version:access',
      path: path,
    );
    final data = body['payload'] is Map
        ? (body['payload'] as Map)['data']
        : null;
    if (data is! String) {
      throw TomSecretsException(
        'secrets.fetch.failed',
        'Secret Manager answered $path without a payload.',
        parameters: {'provider': name, 'path': path},
      );
    }
    final String text;
    try {
      text = utf8.decode(base64.decode(data));
    } on FormatException {
      throw TomSecretsException(
        'secrets.gcp.binary_not_text',
        'The secret $path is binary and not UTF-8 text, so it cannot be a '
            'configuration value.',
        parameters: {'provider': name, 'path': path},
      );
    }
    final full = '${body['name'] ?? ''}';
    return TomSecretPayload(
      text,
      version: full.isEmpty ? null : full.substring(full.lastIndexOf('/') + 1),
    );
  }

  /// Adds [value] as a new version of the secret [path], creating the
  /// secret (automatic replication) with [labels] when there is none; an
  /// existing secret's labels are set to [labels]. The writer label is
  /// always set. Answers the new version's number.
  ///
  /// The payload is bytes: text and a map of fields (as JSON) are written as
  /// UTF-8, a `List<int>` as the bytes it holds. A map of byte fields is
  /// refused: a version holds one payload.
  @override
  Future<TomSecretWritten> putSecret(
    String path,
    Object value, {
    Map<String, String> labels = const {},
  }) async {
    if (!secretId.hasMatch(path)) {
      throw TomSecretsException(
        'secrets.write.invalid',
        'A Secret Manager secret id is 1 to 255 of letters, digits, _ and -, '
            'not "$path".',
        parameters: {'provider': name, 'path': path},
      );
    }
    final List<int> payload = switch (tomSecretValueForm(value)) {
      TomSecretValueForm.text => utf8.encode(value as String),
      TomSecretValueForm.fields => utf8.encode(jsonEncode(value)),
      TomSecretValueForm.bytes => value as List<int>,
      _ => throw tomSecretValueRefused(
        name,
        path,
        value,
        accepted: const {
          TomSecretValueForm.text,
          TomSecretValueForm.fields,
          TomSecretValueForm.bytes,
        },
      ),
    };
    final all = tomWriterLabels(labels, writer);
    _checkLabels(all, path);
    try {
      await call(
        'PATCH',
        '$_secrets/$path',
        query: {'updateMask': 'labels'},
        body: {'labels': all},
        path: path,
        write: true,
      );
    } on TomSecretsException catch (e) {
      if (e.key != 'secrets.write.not_found') rethrow;
      await call(
        'POST',
        _secrets,
        query: {'secretId': path},
        body: {
          'replication': {'automatic': <String, Object?>{}},
          'labels': all,
        },
        path: path,
        write: true,
      );
    }
    final added = await call(
      'POST',
      '$_secrets/$path:addVersion',
      body: {
        'payload': {'data': base64.encode(payload)},
      },
      path: path,
      write: true,
    );
    final full = '${added['name'] ?? ''}';
    return TomSecretWritten(
      path,
      version: full.isEmpty ? null : full.substring(full.lastIndexOf('/') + 1),
    );
  }

  void _checkLabels(Map<String, String> labels, String path) {
    for (final e in labels.entries) {
      if (!labelKey.hasMatch(e.key) || !labelValue.hasMatch(e.value)) {
        throw TomSecretsException(
          'secrets.write.invalid',
          'Secret Manager takes the label "${e.key}": "${e.value}" only as '
              'lower-case letters, digits, _ and - (a key starting with a '
              'letter, each at most 63).',
          parameters: {'provider': name, 'path': path},
        );
      }
    }
  }

  /// Deletes the secret [path] with every version.
  @override
  Future<bool> deleteSecret(String path) async {
    try {
      await call('DELETE', '$_secrets/$path', path: path, write: true);
      return true;
    } on TomSecretsException catch (e) {
      if (e.key == 'secrets.write.not_found') return false;
      rethrow;
    }
  }

  /// The secrets whose labels hold every entry of [labels] and whose id
  /// starts with [prefix]; every page.
  @override
  Future<List<TomSecretListing>> listSecrets({
    Map<String, String> labels = const {},
    String prefix = '',
  }) async {
    final out = <TomSecretListing>[];
    String? next;
    do {
      final page = await call(
        'GET',
        _secrets,
        query: {'pageSize': '250', 'pageToken': ?next},
        write: true,
      );
      for (final item in (page['secrets'] as List? ?? const [])) {
        if (item is! Map) continue;
        final full = '${item['name']}';
        final id = full.substring(full.lastIndexOf('/') + 1);
        final itemLabels = {
          for (final e in ((item['labels'] as Map?) ?? const {}).entries)
            '${e.key}': '${e.value}',
        };
        if (!id.startsWith(prefix) || !tomLabelsMatch(itemLabels, labels)) {
          continue;
        }
        out.add(
          TomSecretListing(
            path: id,
            labels: itemLabels,
            updated: DateTime.tryParse('${item['createTime']}')?.toUtc(),
          ),
        );
      }
      next = page['nextPageToken'] as String?;
    } while (next != null && next.isNotEmpty);
    return out;
  }

  /// Calls Secret Manager: [method] on [resource] (relative to the
  /// endpoint) with [query] and a JSON [body]. Failures are keyed for a
  /// read (`secrets.fetch.not_found` / `.failed`) or, with [write], a write
  /// (`secrets.write.not_found` / `.denied` / `.failed`).
  Future<Map<String, Object?>> call(
    String method,
    String resource, {
    Map<String, String> query = const {},
    Map<String, Object?>? body,
    String? path,
    bool write = false,
  }) async {
    final operation = write ? 'write' : 'fetch';
    final uri = endpoint
        .resolve(resource)
        .replace(queryParameters: query.isEmpty ? null : query);
    final http.Response response;
    try {
      final request = http.Request(method, uri)
        ..headers['authorization'] = 'Bearer ${await token()}'
        ..headers['accept'] = 'application/json';
      if (body != null) {
        request
          ..headers['content-type'] = 'application/json'
          ..body = jsonEncode(body);
      }
      response = await http.Response.fromStream(await _http.send(request));
    } on TomSecretsException {
      rethrow;
    } on Object catch (e) {
      throw TomSecretsException(
        'secrets.$operation.failed',
        'Secret Manager could not be reached: $e',
        parameters: {'provider': name, 'path': ?path},
        rootException: e,
      );
    }
    Map<String, Object?> decoded;
    try {
      decoded = response.body.isEmpty
          ? const {}
          : (jsonDecode(response.body) as Map).cast<String, Object?>();
    } on Object {
      decoded = const {};
    }
    if (response.statusCode == 404) {
      throw TomSecretsException(
        'secrets.$operation.not_found',
        'Secret Manager holds no secret ${path ?? resource}.',
        parameters: {'provider': name, 'path': ?path},
      );
    }
    if (response.statusCode >= 300) {
      final error = decoded['error'] is Map ? decoded['error'] as Map : null;
      final denied = response.statusCode == 401 || response.statusCode == 403;
      throw TomSecretsException(
        write && denied ? 'secrets.write.denied' : 'secrets.$operation.failed',
        'Secret Manager refused $method ${path ?? resource}: '
        '${response.statusCode}'
        '${error?['status'] == null ? '' : ' ${error!['status']}'}',
        parameters: {
          'provider': name,
          'path': ?path,
          'status': response.statusCode,
        },
      );
    }
    return decoded;
  }

  @override
  Future<void> close() async => _http.close();
}
