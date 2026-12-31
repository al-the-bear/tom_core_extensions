/// Kubernetes Secrets against a fake API server — read (a key by `#key`,
/// a single `value` key as the secret itself), created and replaced with
/// labels (the writer's always), labels Kubernetes refuses refused before
/// sending, listing by label selector and prefix over pages, delete,
/// refusal without permission, the in-cluster setup reading its token at
/// every request — and from a Secret mounted as files, read-only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/kubernetes.dart';

Matcher _key(String key) =>
    throwsA(isA<TomSecretsException>().having((e) => e.key, 'key', key));

/// The Secrets of an API server in memory: `<ns>/<name>` → object.
class _FakeApiServer {
  final Map<String, Map<String, dynamic>> secrets = {};
  final Set<String> deniedVerbs = {};
  final List<String> tokens = [];
  var _version = 100;

  http.Response _json(int status, Object body) =>
      http.Response(jsonEncode(body), status);

  MockClient get client => MockClient((request) async {
    tokens.add(request.headers['authorization']!);
    final m = RegExp(
      r'^/api/v1/namespaces/([^/]+)/secrets(?:/([^/]+))?$',
    ).firstMatch(request.url.path);
    if (m == null) return _json(404, {'reason': 'NotFound'});
    final ns = m.group(1)!;
    final name = m.group(2);
    final verb = switch ((request.method, name)) {
      ('GET', null) => 'list',
      ('GET', _) => 'get',
      ('POST', _) => 'create',
      ('PUT', _) => 'update',
      ('DELETE', _) => 'delete',
      _ => 'other',
    };
    if (deniedVerbs.contains(verb)) {
      return _json(403, {'reason': 'Forbidden'});
    }
    final body = request.body.isEmpty
        ? const <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    switch (verb) {
      case 'get':
        final s = secrets['$ns/$name'];
        return s == null ? _json(404, {'reason': 'NotFound'}) : _json(200, s);
      case 'create':
        final created = body['metadata']['name'] as String;
        if (secrets.containsKey('$ns/$created')) {
          return _json(409, {'reason': 'AlreadyExists'});
        }
        body['metadata']['resourceVersion'] = '${++_version}';
        body['metadata']['creationTimestamp'] = '2026-12-17T10:00:00Z';
        secrets['$ns/$created'] = body;
        return _json(201, body);
      case 'update':
        final current = secrets['$ns/$name'];
        if (current == null) return _json(404, {'reason': 'NotFound'});
        if (current['metadata']['resourceVersion'] !=
            body['metadata']['resourceVersion']) {
          return _json(409, {'reason': 'Conflict'});
        }
        body['metadata']['resourceVersion'] = '${++_version}';
        secrets['$ns/$name'] = body;
        return _json(200, body);
      case 'delete':
        return secrets.remove('$ns/$name') == null
            ? _json(404, {'reason': 'NotFound'})
            : _json(200, {'status': 'Success'});
      case 'list':
        final selector = request.url.queryParameters['labelSelector'];
        final wanted = {
          if (selector != null)
            for (final pair in selector.split(','))
              pair.split('=')[0]: pair.split('=')[1],
        };
        final names = [
          for (final e in secrets.entries)
            if (e.key.startsWith('$ns/') &&
                wanted.entries.every(
                  (w) =>
                      (e.value['metadata']['labels'] as Map?)?[w.key] ==
                      w.value,
                ))
              e.key,
        ]..sort();
        final start =
            int.tryParse(request.url.queryParameters['continue'] ?? '') ?? 0;
        return _json(200, {
          'items': [for (final n in names.skip(start).take(2)) secrets[n]],
          'metadata': {
            if (start + 2 < names.length) 'continue': '${start + 2}',
          },
        });
    }
    return _json(405, {});
  });
}

void main() {
  group('through the API server', () {
    late _FakeApiServer api;
    late TomKubernetesSecretsProvider provider;
    setUp(() {
      api = _FakeApiServer();
      provider = TomKubernetesSecretsProvider(
        apiServer: Uri.parse('https://10.0.0.1:443/'),
        token: () async => 'sa-token',
        namespace: 'tsm',
        writer: 'tsm-host1',
        httpClient: api.client,
      );
    });

    test('K8S-01: a put creates a Secret with labels; a map is its keys, a '
        'string the key value', () async {
      final created = await provider.putSecret(
        'db',
        {'user': 'u', 'password': 'p1'},
        labels: {'app': 'billing'},
      );
      expect(created.version, '101');
      final stored = api.secrets['tsm/db']!;
      expect(stored['type'], 'Opaque');
      expect(stored['metadata']['labels'], {
        'app': 'billing',
        'tom-writer': 'tsm-host1',
      });
      expect(
        utf8.decode(base64.decode(stored['data']['password'] as String)),
        'p1',
      );
      final read = await provider.fetch(
        const TomSecretReference('kubernetes', 'db'),
      );
      expect(read.version, '101');
      expect(
        read.valueOf(const TomSecretReference('kubernetes', 'db', 'password')),
        'p1',
      );
      await provider.putSecret('other/token', 'tok');
      final token = await provider.fetch(
        const TomSecretReference('kubernetes', 'other/token'),
      );
      expect(token.data, 'tok', reason: 'a single value key is the secret');
      expect(api.tokens.toSet(), {'Bearer sa-token'});
    });

    test('K8S-02: a second put replaces data and labels, keeping other '
        'metadata', () async {
      await provider.putSecret('db', {'a': '1'}, labels: {'app': 'billing'});
      api.secrets['tsm/db']!['metadata']['annotations'] = {'note': 'kept'};
      final replaced = await provider.putSecret('db', {'b': '2'});
      expect(replaced.version, '102');
      final stored = api.secrets['tsm/db']!;
      expect((stored['data'] as Map).keys, ['b']);
      expect(stored['metadata']['labels'], {'tom-writer': 'tsm-host1'});
      expect(stored['metadata']['annotations'], {'note': 'kept'});
    });

    test('K8S-02b: a value that is bytes is written as the bytes, with the '
        'labels and annotations of any put', () async {
      // A PKCS #12 file starts with these bytes; 0xff is no UTF-8.
      final p12 = [0x30, 0x82, 0x0a, 0xff, 0x00, 0x80];
      await provider.putSecret(
        'tls',
        {'keystore.p12': p12, 'password': utf8.encode('changeit')},
        labels: {'app': 'billing'},
        annotations: {'tsm.example/source': 'a/b/c'},
      );
      final stored = api.secrets['tsm/tls']!;
      expect(base64.decode(stored['data']['keystore.p12'] as String), p12);
      expect(
        utf8.decode(base64.decode(stored['data']['password'] as String)),
        'changeit',
      );
      expect(stored['metadata']['labels'], {
        'app': 'billing',
        'tom-writer': 'tsm-host1',
      });
      expect(
        (stored['metadata']['annotations'] as Map)['tsm.example/source'],
        'a/b/c',
      );

      await provider.putSecret('cert', Uint8List.fromList([0x30, 0x82]));
      final cert = api.secrets['tsm/cert']!;
      expect(
        base64.decode(
          cert['data'][TomKubernetesSecretsProvider.valueKey] as String,
        ),
        [0x30, 0x82],
        reason: 'a single byte value goes under the value key',
      );

      // Reads are unchanged: text, and a key that is no UTF-8 is refused.
      await expectLater(
        provider.fetch(const TomSecretReference('kubernetes', 'tls')),
        _key('secrets.kubernetes.binary_not_text'),
      );
      await expectLater(
        provider.putSecret('bad', [256]),
        _key('secrets.write.invalid'),
      );
    });

    test('K8S-03: names and labels Kubernetes refuses are refused before '
        'sending', () async {
      await expectLater(
        provider.putSecret('Bad_Name', 'v'),
        _key('secrets.write.invalid'),
      );
      await expectLater(
        provider.putSecret('db', 'v', labels: {'app': 'has space'}),
        _key('secrets.write.invalid'),
      );
      await expectLater(
        provider.putSecret('db', 'v', labels: {'-bad': 'x'}),
        _key('secrets.write.invalid'),
      );
      expect(api.tokens, isEmpty);
    });

    test('K8S-04: listing by label selector and prefix over pages; '
        'delete', () async {
      await provider.putSecret('prod-a', 'A', labels: {'app': 'one'});
      await provider.putSecret('prod-b', 'B', labels: {'app': 'two'});
      await provider.putSecret('dev-c', 'C', labels: {'app': 'one'});
      await provider.putSecret('other/x', 'X', labels: {'app': 'one'});
      final one = await provider.listSecrets(labels: {'app': 'one'});
      expect(one.map((l) => l.path), ['tsm/dev-c', 'tsm/prod-a']);
      expect(one.first.writer, 'tsm-host1');
      expect(one.first.updated, DateTime.utc(2026, 12, 17, 10));
      expect((await provider.listSecrets(prefix: 'prod-')).map((l) => l.path), [
        'tsm/prod-a',
        'tsm/prod-b',
      ]);
      expect(
        (await provider.listSecrets(prefix: 'other/')).map((l) => l.path),
        ['other/x'],
      );
      expect(await provider.deleteSecret('prod-a'), isTrue);
      expect(await provider.deleteSecret('prod-a'), isFalse);
    });

    test('K8S-05: refused without permission', () async {
      api.deniedVerbs.addAll({'create', 'delete', 'list'});
      await expectLater(
        provider.putSecret('db', 'v'),
        _key('secrets.write.denied'),
      );
      await expectLater(
        provider.deleteSecret('db'),
        _key('secrets.write.denied'),
      );
      await expectLater(provider.listSecrets(), _key('secrets.write.denied'));
      api.deniedVerbs.add('get');
      await expectLater(
        provider.fetch(const TomSecretReference('kubernetes', 'db')),
        _key('secrets.fetch.failed'),
      );
    });

    test('K8S-08: a key that is not text is refused as a configuration '
        'value', () async {
      api.secrets['tsm/blob'] = {
        'metadata': {'name': 'blob', 'resourceVersion': '7'},
        'data': {
          'key': base64.encode([0xff, 0xfe, 0x00]),
        },
      };
      await expectLater(
        provider.fetch(const TomSecretReference('kubernetes', 'blob')),
        _key('secrets.kubernetes.binary_not_text'),
      );
    });

    test('K8S-09: annotations are written beside the labels, replace the '
        "ones the provider wrote and keep everyone else's; a listing answers "
        'them', () async {
      const reference = 'tom-secrets-manager/reference';
      const version = 'tom-secrets-manager/version';
      await provider.putSecret(
        'db',
        'v1',
        labels: {'app': 'billing'},
        annotations: {
          reference: 'local:[env:prod]fleet/Db/Main#password',
          version: '2026-12-24T10:00:00Z r1',
        },
      );
      final created = api.secrets['tsm/db']!['metadata'];
      expect(created['annotations'], {
        reference: 'local:[env:prod]fleet/Db/Main#password',
        version: '2026-12-24T10:00:00Z r1',
        TomKubernetesSecretsProvider.annotationsRecord: '$reference,$version',
      });

      // Someone else annotates the Secret; the next put replaces only the
      // provider's own annotations (the version, the dropped reference).
      api.secrets['tsm/db']!['metadata']['annotations']['note'] = 'kept';
      await provider.putSecret(
        'db',
        'v2',
        annotations: {version: '2026-12-25T08:00:00Z r2'},
      );
      expect(api.secrets['tsm/db']!['metadata']['annotations'], {
        'note': 'kept',
        version: '2026-12-25T08:00:00Z r2',
        TomKubernetesSecretsProvider.annotationsRecord: version,
      });

      final listed = await provider.listSecrets(prefix: 'db');
      expect(listed.single.annotations, {
        'note': 'kept',
        version: '2026-12-25T08:00:00Z r2',
      }, reason: 'the record is the provider\'s own, not listed');

      // A put without annotations removes the provider's and its record.
      await provider.putSecret('db', 'v3');
      expect(api.secrets['tsm/db']!['metadata']['annotations'], {
        'note': 'kept',
      });
    });

    test('K8S-10: annotation keys Kubernetes refuses, the record key and '
        'annotations over 256 KiB are refused before sending', () async {
      for (final annotations in <Map<String, String>>[
        {'has space': 'x'},
        {'a/b/c': 'x'},
        {TomKubernetesSecretsProvider.annotationsRecord: 'x'},
        {'big': 'x' * (TomKubernetesSecretsProvider.annotationsLimit + 1)},
      ]) {
        await expectLater(
          provider.putSecret('db', 'v', annotations: annotations),
          _key('secrets.write.invalid'),
          reason: '${annotations.keys}',
        );
      }
      expect(api.secrets, isEmpty);
    });
  });

  group('in the cluster', () {
    late Directory scratch;
    setUp(() => scratch = Directory.systemTemp.createTempSync('tom_k8s_sa_'));
    tearDown(() => scratch.deleteSync(recursive: true));

    test('K8S-06: the namespace from the service account, the token read at '
        'every request', () async {
      File('${scratch.path}/namespace').writeAsStringSync('tsm\n');
      File('${scratch.path}/token').writeAsStringSync('token-1\n');
      final api = _FakeApiServer();
      final provider = TomKubernetesSecretsProvider.inCluster(
        environment: {
          'KUBERNETES_SERVICE_HOST': '10.96.0.1',
          'KUBERNETES_SERVICE_PORT': '443',
        },
        serviceAccountDir: scratch.path,
        httpClient: api.client,
      );
      expect(provider.namespace, 'tsm');
      await provider.putSecret('db', 'v');
      File('${scratch.path}/token').writeAsStringSync('token-2');
      await provider.fetch(const TomSecretReference('kubernetes', 'db'));
      expect(api.tokens.first, 'Bearer token-1');
      expect(api.tokens.last, 'Bearer token-2');
      expect(api.secrets.keys, ['tsm/db']);
      expect(
        () => TomKubernetesSecretsProvider.inCluster(environment: const {}),
        throwsA(
          isA<TomSecretsException>().having(
            (e) => e.key,
            'key',
            'secrets.kubernetes.config.not_in_cluster',
          ),
        ),
      );
    });
  });

  group('mounted files', () {
    late Directory root;
    setUp(() {
      root = Directory.systemTemp.createTempSync('tom_k8s_mount_');
      // As the kubelet lays a Secret volume out: the keys are links into
      // the current `..data`, a timestamped folder beside them.
      final data = Directory('${root.path}/db/..2026_12_17_10_00_00.000')
        ..createSync(recursive: true);
      File('${data.path}/user').writeAsStringSync('u');
      File('${data.path}/password').writeAsStringSync('p1');
      Link('${root.path}/db/..data').createSync(data.path);
      Link('${root.path}/db/user').createSync('${root.path}/db/..data/user');
      Link(
        '${root.path}/db/password',
      ).createSync('${root.path}/db/..data/password');
      Directory('${root.path}/token').createSync();
      File('${root.path}/token/value').writeAsStringSync('tok');
    });
    tearDown(() => root.deleteSync(recursive: true));

    test('K8S-07: a mounted Secret reads as its keys, read-only', () async {
      final provider = TomKubernetesSecretsProvider.mounted(root.path);
      final db = await provider.fetch(
        const TomSecretReference('kubernetes', 'db'),
      );
      expect(db.data, {'user': 'u', 'password': 'p1'});
      expect(
        (await provider.fetch(
          const TomSecretReference('kubernetes', 'token'),
        )).data,
        'tok',
      );
      await expectLater(
        provider.fetch(const TomSecretReference('kubernetes', 'missing')),
        _key('secrets.fetch.not_found'),
      );
      await expectLater(
        provider.putSecret('db', 'v'),
        _key('secrets.write.unsupported'),
      );
      await expectLater(
        provider.deleteSecret('db'),
        _key('secrets.write.unsupported'),
      );
      await expectLater(
        provider.listSecrets(),
        _key('secrets.write.unsupported'),
      );
    });
  });
}
