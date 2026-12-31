/// Kubernetes Secrets as a secrets provider: references
/// `secret:kubernetes:[<namespace>/]<name>[#<key>]` read through the API
/// server with the pod's service-account token, or from a Secret mounted as
/// files; written (through the API server) with labels.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

/// A [TomSecretsProvider] over Kubernetes Secrets, which can be written
/// through the API server ([TomWritableSecretsProvider]).
///
/// A path is `[<namespace>/]<name>` (the provider's [namespace] when it
/// names none); a Secret is a map of keys, so a reference's `#<key>` picks
/// one, and a Secret of exactly one key answers it without. The version is
/// the Secret's `resourceVersion`.
///
/// - **Through the API server** ([TomKubernetesSecretsProvider.new],
///   [TomKubernetesSecretsProvider.inCluster]): the token is read again for
///   every request — a projected service-account token rotates. The service
///   account needs `get` on Secrets to read, and `create`, `update`,
///   `delete`, `list` to write.
/// - **From mounted files** ([TomKubernetesSecretsProvider.mounted]): a
///   Secret mounted as a volume under `<root>/<name>/` (one file per key),
///   read-only — no API access needed. Writes and listings are refused
///   (`secrets.write.unsupported`).
///
/// A write's value is a `String` (stored under the key `value`) or a
/// `Map<String, String>` (one key each); its labels replace the Secret's,
/// with [TomWritableSecretsProvider.writerLabel] set to [writer]. Labels
/// follow Kubernetes' rules (a value of at most 63 of letters, digits,
/// `-`, `_`, `.`, starting and ending with a letter or digit), checked before
/// anything is sent (`secrets.write.invalid`).
class TomKubernetesSecretsProvider implements TomWritableSecretsProvider {
  /// A provider through the API server at [apiServer], authorized by the
  /// token [token] answers, in [namespace] by default, over [httpClient]
  /// (carrying the cluster's certificate authority).
  TomKubernetesSecretsProvider({
    required Uri apiServer,
    required Future<String> Function() token,
    this.namespace = 'default',
    this.name = 'kubernetes',
    this.writer = 'tom',
    http.Client? httpClient,
  }) : _apiServer = apiServer,
       _token = token,
       _http = httpClient ?? http.Client(),
       mountRoot = null;

  /// A provider in the pod it runs in: the API server from
  /// `KUBERNETES_SERVICE_HOST` / `KUBERNETES_SERVICE_PORT`, the token,
  /// namespace and certificate authority from [serviceAccountDir] (the
  /// mounted service account, `/var/run/secrets/kubernetes.io/serviceaccount`).
  /// [httpClient] replaces the client that trusts that authority (a test).
  factory TomKubernetesSecretsProvider.inCluster({
    Map<String, String>? environment,
    String serviceAccountDir = defaultServiceAccountDir,
    String name = 'kubernetes',
    String writer = 'tom',
    http.Client? httpClient,
  }) {
    final env = environment ?? Platform.environment;
    final host = env['KUBERNETES_SERVICE_HOST'] ?? '';
    if (host.isEmpty) {
      throw TomSecretsException(
        'secrets.kubernetes.config.not_in_cluster',
        'KUBERNETES_SERVICE_HOST is not set: not running in a Kubernetes '
            'pod.',
      );
    }
    final port = env['KUBERNETES_SERVICE_PORT'] ?? '443';
    final namespaceFile = File('$serviceAccountDir/namespace');
    final namespace = namespaceFile.existsSync()
        ? namespaceFile.readAsStringSync().trim()
        : 'default';
    http.Client client;
    if (httpClient != null) {
      client = httpClient;
    } else {
      final context = SecurityContext(withTrustedRoots: false)
        ..setTrustedCertificates('$serviceAccountDir/ca.crt');
      client = IOClient(HttpClient(context: context));
    }
    final authority = host.contains(':') ? '[$host]' : host;
    return TomKubernetesSecretsProvider(
      apiServer: Uri.parse('https://$authority:$port/'),
      token: () async =>
          (await File('$serviceAccountDir/token').readAsString()).trim(),
      namespace: namespace,
      name: name,
      writer: writer,
      httpClient: client,
    );
  }

  /// A read-only provider over Secrets mounted as files under [root]: the
  /// Secret `<name>` is the directory `<root>/<name>`, one file per key.
  TomKubernetesSecretsProvider.mounted(
    String root, {
    this.name = 'kubernetes',
    this.writer = 'tom',
  }) : mountRoot = root,
       namespace = '',
       _apiServer = null,
       _token = null,
       _http = null;

  /// Where a pod's service account is mounted.
  static const String defaultServiceAccountDir =
      '/var/run/secrets/kubernetes.io/serviceaccount';

  /// The key a `String` value is stored under.
  static const String valueKey = 'value';

  /// The namespace of a path that names none.
  final String namespace;

  /// The root of mounted Secrets, or `null` through the API server.
  final String? mountRoot;

  @override
  final String name;

  @override
  final String writer;

  final Uri? _apiServer;
  final Future<String> Function()? _token;
  final http.Client? _http;

  /// A label value Kubernetes takes.
  static final RegExp labelValue = RegExp(
    r'^(([A-Za-z0-9][-A-Za-z0-9_.]{0,61})?[A-Za-z0-9])?$',
  );

  /// A label key Kubernetes takes: an optional DNS prefix and `/`, then a
  /// name like a value (not empty).
  static final RegExp labelKey = RegExp(
    r'^([a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?/)?[A-Za-z0-9]([-A-Za-z0-9_.]{0,61}[A-Za-z0-9])?$',
  );

  /// The annotation recording which annotation keys this provider wrote
  /// (comma-separated; a key holds no comma), so a later [putSecret]
  /// replaces exactly those and keeps everyone else's. Never written by a
  /// caller, and left out of a listing's annotations.
  static const String annotationsRecord = 'tom-writer/annotations';

  /// The most an object's annotations may hold, keys and values together:
  /// Kubernetes' limit, 256 KiB.
  static const int annotationsLimit = 256 * 1024;

  /// A Secret name Kubernetes takes (a DNS subdomain).
  static final RegExp secretName = RegExp(
    r'^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$',
  );

  (String, String) _split(String path) {
    final slash = path.indexOf('/');
    return slash < 0
        ? (namespace, path)
        : (path.substring(0, slash), path.substring(slash + 1));
  }

  String _resource(String ns, [String? secret]) =>
      'api/v1/namespaces/$ns/secrets${secret == null ? '' : '/$secret'}';

  @override
  Future<TomSecretPayload> fetch(TomSecretReference reference) async {
    final root = mountRoot;
    if (root != null) return _fetchMounted(root, reference.path);
    final (ns, secret) = _split(reference.path);
    final body = await call('GET', _resource(ns, secret), path: reference.path);
    final data = _decodeData(body['data'], reference.path);
    final metadata = body['metadata'];
    final version = metadata is Map ? metadata['resourceVersion'] : null;
    return _payloadOf(data, version is String ? version : null);
  }

  TomSecretPayload _payloadOf(Map<String, String> data, String? version) =>
      data.length == 1 && data.containsKey(valueKey)
      ? TomSecretPayload(data[valueKey]!, version: version)
      : TomSecretPayload(data, version: version);

  Future<TomSecretPayload> _fetchMounted(String root, String path) async {
    final dir = Directory('$root/$path');
    if (!await dir.exists()) {
      throw TomSecretsException(
        'secrets.fetch.not_found',
        'No Secret is mounted at $root/$path.',
        parameters: {'provider': name, 'path': path},
      );
    }
    final data = <String, String>{};
    await for (final entry in dir.list(followLinks: true)) {
      final key = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      // The kubelet's atomic writer keeps `..data` and `..<timestamp>`
      // beside the keys; they are not keys.
      if (key.startsWith('..')) continue;
      final file = File(entry.path);
      if (!await file.exists()) continue;
      try {
        data[key] = await file.readAsString();
      } on FileSystemException catch (e) {
        throw TomSecretsException(
          'secrets.fetch.failed',
          'The mounted Secret key $path/$key cannot be read as text.',
          parameters: {'provider': name, 'path': path},
          rootException: e,
        );
      }
    }
    return _payloadOf(data, null);
  }

  Map<String, String> _decodeData(Object? data, String path) {
    if (data is! Map) return const {};
    try {
      return {
        for (final e in data.entries)
          '${e.key}': utf8.decode(base64.decode('${e.value}')),
      };
    } on FormatException {
      throw TomSecretsException(
        'secrets.kubernetes.binary_not_text',
        'The Secret $path holds a key that is not UTF-8 text, so it cannot be '
            'a configuration value.',
        parameters: {'provider': name, 'path': path},
      );
    }
  }

  void _refuseMounted(String path) {
    if (mountRoot != null) {
      throw TomSecretsException(
        'secrets.write.unsupported',
        'A Kubernetes provider over mounted files cannot write or list.',
        parameters: {'provider': name, 'path': path},
      );
    }
  }

  /// Creates the Secret [path] (type `Opaque`) or replaces its data and
  /// labels, keeping its other metadata; a concurrent change is retried
  /// once. Answers the new `resourceVersion`.
  ///
  /// The data is bytes: a `String` or a map of text fields is written as its
  /// UTF-8, a `List<int>` or a `Map<String, List<int>>` as the bytes it holds
  /// (a PKCS #12 file, a keystore); a single value goes under [valueKey].
  ///
  /// [annotations] are written beside the labels: they replace the
  /// annotations an earlier put of this provider wrote (recorded in
  /// [annotationsRecord]) and keep every other one. Unlike a label, an
  /// annotation's value is any text (a reference with slashes, a version);
  /// its key is a label key, and the object's annotations together hold at
  /// most [annotationsLimit] bytes. With no [annotations] and none written
  /// before, the Secret's annotations stay as they are.
  @override
  Future<TomSecretWritten> putSecret(
    String path,
    Object value, {
    Map<String, String> labels = const {},
    Map<String, String> annotations = const {},
  }) async {
    _refuseMounted(path);
    final (ns, secret) = _split(path);
    if (!secretName.hasMatch(secret)) {
      throw TomSecretsException(
        'secrets.write.invalid',
        'A Secret name is lower-case letters, digits, - and . (at most 253), '
            'not "$secret".',
        parameters: {'provider': name, 'path': path},
      );
    }
    // A Secret's data is bytes: text is written as its UTF-8, bytes as they
    // are; a single value goes under [valueKey].
    final Map<String, List<int>> data = switch (tomSecretValueForm(value)) {
      TomSecretValueForm.text => {valueKey: utf8.encode(value as String)},
      TomSecretValueForm.fields => {
        for (final e in (value as Map<String, String>).entries)
          e.key: utf8.encode(e.value),
      },
      TomSecretValueForm.bytes => {valueKey: value as List<int>},
      TomSecretValueForm.byteFields => value as Map<String, List<int>>,
      null => throw tomSecretValueRefused(name, path, value),
    };
    final all = tomWriterLabels(labels, writer);
    for (final e in all.entries) {
      if (!labelKey.hasMatch(e.key) || !labelValue.hasMatch(e.value)) {
        throw TomSecretsException(
          'secrets.write.invalid',
          'Kubernetes takes the label "${e.key}": "${e.value}" only as '
              'letters, digits, -, _ and . (at most 63, starting and ending '
              'with a letter or digit).',
          parameters: {'provider': name, 'path': path},
        );
      }
    }
    for (final key in annotations.keys) {
      if (!labelKey.hasMatch(key) || key == annotationsRecord) {
        throw TomSecretsException(
          'secrets.write.invalid',
          key == annotationsRecord
              ? 'The annotation "$key" is the provider\'s own record.'
              : 'Kubernetes takes the annotation key "$key" only as a label '
                    'key: an optional DNS prefix and /, then letters, digits, '
                    '-, _ and . (at most 63).',
          parameters: {'provider': name, 'path': path},
        );
      }
    }
    final encoded = {
      for (final e in data.entries) e.key: base64.encode(e.value),
    };
    for (var attempt = 0; ; attempt++) {
      Map<String, Object?>? existing;
      try {
        existing = await call(
          'GET',
          _resource(ns, secret),
          path: path,
          write: true,
        );
      } on TomSecretsException catch (e) {
        if (e.key != 'secrets.write.not_found') rethrow;
      }
      try {
        final Map<String, Object?> written;
        if (existing == null) {
          written = await call(
            'POST',
            _resource(ns),
            body: {
              'apiVersion': 'v1',
              'kind': 'Secret',
              'type': 'Opaque',
              'metadata': {
                'name': secret,
                'namespace': ns,
                'labels': all,
                'annotations': ?_annotations(path, const {}, annotations),
              },
              'data': encoded,
            },
            path: path,
            write: true,
          );
        } else {
          final metadata = Map<String, Object?>.of(
            (existing['metadata'] as Map? ?? const {}).cast<String, Object?>(),
          )..['labels'] = all;
          final merged = _annotations(
            path,
            metadata['annotations'] as Map? ?? const {},
            annotations,
          );
          if (merged != null) metadata['annotations'] = merged;
          written = await call(
            'PUT',
            _resource(ns, secret),
            body: {...existing, 'metadata': metadata, 'data': encoded}
              ..remove('stringData'),
            path: path,
            write: true,
          );
        }
        final metadata = written['metadata'];
        final version = metadata is Map ? metadata['resourceVersion'] : null;
        return TomSecretWritten(path, version: version as String?);
      } on TomSecretsException catch (e) {
        if (e.key != 'secrets.write.conflict' || attempt > 0) rethrow;
      }
    }
  }

  /// The annotations a put leaves on the object: [existing] without the
  /// keys [annotationsRecord] names, then [written] and a record of its
  /// keys; `null` when nothing is to change (no [written], no record).
  Map<String, String>? _annotations(
    String path,
    Map<Object?, Object?> existing,
    Map<String, String> written,
  ) {
    final recorded = existing[annotationsRecord];
    if (written.isEmpty && recorded == null) return null;
    final previous = recorded is String && recorded.isNotEmpty
        ? recorded.split(',').toSet()
        : const <String>{};
    final result = <String, String>{
      for (final e in existing.entries)
        if (e.key != annotationsRecord && !previous.contains(e.key))
          '${e.key}': '${e.value}',
      ...written,
      if (written.isNotEmpty)
        annotationsRecord: (written.keys.toList()..sort()).join(','),
    };
    final size = result.entries.fold<int>(
      0,
      (sum, e) => sum + utf8.encode(e.key).length + utf8.encode(e.value).length,
    );
    if (size > annotationsLimit) {
      throw TomSecretsException(
        'secrets.write.invalid',
        'The Secret\'s annotations would hold $size bytes; Kubernetes takes '
            'at most $annotationsLimit.',
        parameters: {'provider': name, 'path': path},
      );
    }
    return result;
  }

  @override
  Future<bool> deleteSecret(String path) async {
    _refuseMounted(path);
    final (ns, secret) = _split(path);
    try {
      await call('DELETE', _resource(ns, secret), path: path, write: true);
      return true;
    } on TomSecretsException catch (e) {
      if (e.key == 'secrets.write.not_found') return false;
      rethrow;
    }
  }

  /// The Secrets of the namespace [prefix] names (`<namespace>/...`, else
  /// the provider's [namespace]) whose labels hold every entry of [labels]
  /// — selected by the API server (`labelSelector`) — and whose path
  /// `<namespace>/<name>` starts with [prefix].
  @override
  Future<List<TomSecretListing>> listSecrets({
    Map<String, String> labels = const {},
    String prefix = '',
  }) async {
    _refuseMounted(prefix);
    final slash = prefix.indexOf('/');
    final ns = slash < 0 ? namespace : prefix.substring(0, slash);
    final wanted = slash < 0 ? '$ns/$prefix' : prefix;
    final out = <TomSecretListing>[];
    String? next;
    do {
      final page = await call(
        'GET',
        _resource(ns),
        query: {
          if (labels.isNotEmpty)
            'labelSelector': [
              for (final e in labels.entries) '${e.key}=${e.value}',
            ].join(','),
          'limit': '250',
          'continue': ?next,
        },
        write: true,
      );
      for (final item in (page['items'] as List? ?? const [])) {
        if (item is! Map || item['metadata'] is! Map) continue;
        final metadata = item['metadata'] as Map;
        final path = '$ns/${metadata['name']}';
        final itemLabels = {
          for (final e in ((metadata['labels'] as Map?) ?? const {}).entries)
            '${e.key}': '${e.value}',
        };
        if (!path.startsWith(wanted) || !tomLabelsMatch(itemLabels, labels)) {
          continue;
        }
        out.add(
          TomSecretListing(
            path: path,
            labels: itemLabels,
            annotations: {
              for (final e
                  in ((metadata['annotations'] as Map?) ?? const {}).entries)
                if (e.key != annotationsRecord) '${e.key}': '${e.value}',
            },
            version: metadata['resourceVersion'] as String?,
            updated: DateTime.tryParse(
              '${metadata['creationTimestamp']}',
            )?.toUtc(),
          ),
        );
      }
      final meta = page['metadata'];
      final token = meta is Map ? meta['continue'] : null;
      next = token is String && token.isNotEmpty ? token : null;
    } while (next != null);
    return out;
  }

  /// Calls the API server: [method] on [resource] with [query] and a JSON
  /// [body]. Failures are keyed for a read or, with [write], a write
  /// (`secrets.write.denied` for 401/403, `secrets.write.conflict` for 409,
  /// `secrets.write.not_found`).
  Future<Map<String, Object?>> call(
    String method,
    String resource, {
    Map<String, String> query = const {},
    Map<String, Object?>? body,
    String? path,
    bool write = false,
  }) async {
    final operation = write ? 'write' : 'fetch';
    final uri = _apiServer!
        .resolve(resource)
        .replace(queryParameters: query.isEmpty ? null : query);
    final http.Response response;
    try {
      final request = http.Request(method, uri)
        ..headers['authorization'] = 'Bearer ${await _token!()}'
        ..headers['accept'] = 'application/json';
      if (body != null) {
        request
          ..headers['content-type'] = 'application/json'
          ..body = jsonEncode(body);
      }
      response = await http.Response.fromStream(await _http!.send(request));
    } on Object catch (e) {
      throw TomSecretsException(
        'secrets.$operation.failed',
        'The Kubernetes API server could not be reached: $e',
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
        'The cluster holds no Secret ${path ?? resource}.',
        parameters: {'provider': name, 'path': ?path},
      );
    }
    if (response.statusCode >= 300) {
      final denied = response.statusCode == 401 || response.statusCode == 403;
      final key = !write
          ? 'secrets.fetch.failed'
          : denied
          ? 'secrets.write.denied'
          : response.statusCode == 409
          ? 'secrets.write.conflict'
          : 'secrets.write.failed';
      throw TomSecretsException(
        key,
        'The Kubernetes API server refused $method ${path ?? resource}: '
        '${response.statusCode}'
        '${decoded['reason'] == null ? '' : ' ${decoded['reason']}'}',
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
  Future<void> close() async => _http?.close();
}
