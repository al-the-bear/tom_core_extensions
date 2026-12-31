/// Google Cloud Secret Manager against a fake of its REST API: versions read
/// (latest or named), a put creating the secret with labels or adding a
/// version, labels outside Secret Manager's alphabet refused before sending,
/// listing by labels and prefix over pages, delete, and refusal without
/// permission.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/gcp.dart';

Matcher _key(String key) =>
    throwsA(isA<TomSecretsException>().having((e) => e.key, 'key', key));

/// Secret Manager in memory: secret → labels, versions.
class _FakeSecretManager {
  final Map<String, Map<String, String>> labels = {};
  final Map<String, List<String>> versions = {};

  /// The payload of each version as sent (base64), bytes and all.
  final Map<String, List<String>> payloads = {};
  bool readOnly = false;
  final List<String> tokens = [];

  http.Response _json(int status, Object body) =>
      http.Response(jsonEncode(body), status);

  MockClient get client => MockClient((request) async {
    tokens.add(request.headers['authorization']!);
    final path = request.url.path;
    const base = '/v1/projects/demo/secrets';
    if (!path.startsWith(base)) return _json(404, {});
    if (readOnly && request.method != 'GET') {
      return _json(403, {
        'error': {'status': 'PERMISSION_DENIED'},
      });
    }
    final rest = path.substring(base.length);
    final body = request.body.isEmpty
        ? const <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    if (rest.isEmpty && request.method == 'POST') {
      final id = request.url.queryParameters['secretId']!;
      labels[id] = (body['labels'] as Map).cast<String, String>();
      versions[id] = [];
      return _json(200, {'name': 'projects/demo/secrets/$id'});
    }
    if (rest.isEmpty && request.method == 'GET') {
      final ids = labels.keys.toList()..sort();
      final start =
          int.tryParse(request.url.queryParameters['pageToken'] ?? '') ?? 0;
      return _json(200, {
        'secrets': [
          for (final id in ids.skip(start).take(2))
            {
              'name': 'projects/demo/secrets/$id',
              'labels': labels[id],
              'createTime': '2026-12-17T10:00:00Z',
            },
        ],
        if (start + 2 < ids.length) 'nextPageToken': '${start + 2}',
      });
    }
    final match = RegExp(r'^/([^/:]+)(.*)$').firstMatch(rest)!;
    final id = match.group(1)!;
    final tail = match.group(2)!;
    if (!labels.containsKey(id)) return _json(404, {});
    if (tail.isEmpty && request.method == 'PATCH') {
      expect(request.url.queryParameters['updateMask'], 'labels');
      labels[id] = (body['labels'] as Map).cast<String, String>();
      return _json(200, {'name': 'projects/demo/secrets/$id'});
    }
    if (tail.isEmpty && request.method == 'DELETE') {
      labels.remove(id);
      versions.remove(id);
      return _json(200, {});
    }
    if (tail == ':addVersion') {
      final data = (body['payload'] as Map)['data'] as String;
      payloads.putIfAbsent(id, () => []).add(data);
      versions[id]!.add(utf8.decode(base64.decode(data), allowMalformed: true));
      return _json(200, {
        'name': 'projects/demo/secrets/$id/versions/${versions[id]!.length}',
      });
    }
    final access = RegExp(r'^/versions/([^:]+):access$').firstMatch(tail);
    if (access != null) {
      final all = versions[id]!;
      final which = access.group(1) == 'latest'
          ? all.length
          : int.parse(access.group(1)!);
      if (which < 1 || which > all.length) return _json(404, {});
      return _json(200, {
        'name': 'projects/demo/secrets/$id/versions/$which',
        'payload': {
          'data':
              payloads[id]?[which - 1] ??
              base64.encode(utf8.encode(all[which - 1])),
        },
      });
    }
    return _json(404, {});
  });
}

void main() {
  late _FakeSecretManager fake;
  late TomGcpSecretManagerProvider provider;
  setUp(() {
    fake = _FakeSecretManager();
    provider = TomGcpSecretManagerProvider(
      project: 'demo',
      token: () async => 'gcp-token',
      writer: 'tsm-host1',
      httpClient: fake.client,
    );
  });

  test('GSM-01: a put creates the secret with labels and adds versions; '
      'latest and a named version read back', () async {
    final first = await provider.putSecret(
      'db-password',
      'p1',
      labels: {'app': 'billing'},
    );
    expect(first.version, '1');
    expect(fake.labels['db-password'], {
      'app': 'billing',
      'tom-writer': 'tsm-host1',
    });
    final second = await provider.putSecret(
      'db-password',
      {'password': 'p2'},
      labels: {'app': 'billing', 'env': 'prod'},
    );
    expect(second.version, '2');
    expect(fake.labels['db-password'], {
      'app': 'billing',
      'env': 'prod',
      'tom-writer': 'tsm-host1',
    });
    final latest = await provider.fetch(
      const TomSecretReference('gcp', 'db-password'),
    );
    expect(latest.version, '2');
    expect(
      latest.valueOf(
        const TomSecretReference('gcp', 'db-password', 'password'),
      ),
      'p2',
    );
    final one = await provider.fetch(
      const TomSecretReference('gcp', 'db-password/1'),
    );
    expect(one.data, 'p1');
    expect(one.version, '1');
    expect(fake.tokens.toSet(), {'Bearer gcp-token'});
    await expectLater(
      provider.fetch(const TomSecretReference('gcp', 'nothing')),
      _key('secrets.fetch.not_found'),
    );
  });

  test('GSM-01b: a value that is bytes is the payload as it is; byte fields '
      'are refused', () async {
    final p12 = [0x30, 0x82, 0xff, 0x00];
    await provider.putSecret('keystore', p12, labels: {'app': 'billing'});
    expect(base64.decode(fake.payloads['keystore']!.single), p12);
    expect(fake.labels['keystore']!['tom-writer'], 'tsm-host1');
    await expectLater(
      provider.fetch(const TomSecretReference('gcp', 'keystore')),
      throwsA(
        isA<TomSecretsException>().having(
          (e) => e.key,
          'key',
          endsWith('binary_not_text'),
        ),
      ),
      reason: 'reads are unchanged: text',
    );
    await expectLater(
      provider.putSecret('pair', {
        'cert': [1],
      }),
      throwsA(
        isA<TomSecretsException>().having(
          (e) => e.key,
          'key',
          'secrets.write.invalid',
        ),
      ),
    );
  });

  test('GSM-02: labels and ids outside the alphabet are refused before '
      'sending', () async {
    await expectLater(
      provider.putSecret('x', 'v', labels: {'App': 'billing'}),
      _key('secrets.write.invalid'),
    );
    await expectLater(
      TomGcpSecretManagerProvider(
        project: 'demo',
        token: () async => 't',
        writer: 'TSM Host',
        httpClient: fake.client,
      ).putSecret('x', 'v'),
      _key('secrets.write.invalid'),
    );
    await expectLater(
      provider.putSecret('bad/id', 'v'),
      _key('secrets.write.invalid'),
    );
    expect(fake.tokens, isEmpty);
  });

  test('GSM-03: listing by labels and prefix over pages; delete', () async {
    await provider.putSecret('prod-a', 'A', labels: {'app': 'one'});
    await provider.putSecret('prod-b', 'B', labels: {'app': 'two'});
    await provider.putSecret('dev-c', 'C', labels: {'app': 'one'});
    final one = await provider.listSecrets(labels: {'app': 'one'});
    expect(one.map((l) => l.path), ['dev-c', 'prod-a']);
    expect(one.first.updated, DateTime.utc(2026, 12, 17, 10));
    expect((await provider.listSecrets(prefix: 'prod-')).map((l) => l.path), [
      'prod-a',
      'prod-b',
    ]);
    expect(await provider.deleteSecret('prod-a'), isTrue);
    expect(await provider.deleteSecret('prod-a'), isFalse);
  });

  test('GSM-04: refused without permission', () async {
    await provider.putSecret('kept', 'v');
    fake.readOnly = true;
    await expectLater(
      provider.putSecret('kept', 'w'),
      _key('secrets.write.denied'),
    );
    await expectLater(
      provider.deleteSecret('kept'),
      _key('secrets.write.denied'),
    );
    expect(
      (await provider.fetch(const TomSecretReference('gcp', 'kept'))).data,
      'v',
    );
  });

  test('GSM-05: a binary secret is refused as a configuration value', () async {
    final binary = TomGcpSecretManagerProvider(
      project: 'demo',
      token: () async => 't',
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'name': 'projects/demo/secrets/blob/versions/1',
            'payload': {
              'data': base64.encode([0xff, 0xfe, 0x00]),
            },
          }),
          200,
        ),
      ),
    );
    await expectLater(
      binary.fetch(const TomSecretReference('gcp', 'blob')),
      _key('secrets.gcp.binary_not_text'),
    );
  });

  test('GSM-06: from the configuration', () {
    final metadata = TomGcpSecretManagerProvider.fromConfiguration(
      config: _Config({}),
      environment: {'GOOGLE_CLOUD_PROJECT': 'demo'},
    );
    expect(metadata.project, 'demo');
    expect(
      () => TomGcpSecretManagerProvider.fromConfiguration(
        config: _Config({}),
        environment: const {},
      ),
      throwsA(
        isA<TomSecretsException>().having(
          (e) => e.key,
          'key',
          'secrets.gcp.config.missing_project',
        ),
      ),
    );
    final missing = '${Directory.systemTemp.path}/tom_gsm_no_such_key.json';
    expect(
      () => TomGcpSecretManagerProvider.fromConfiguration(
        config: _Config({
          'secrets': {
            'gcp': {'project': 'demo', 'serviceAccountKeyFile': missing},
          },
        }),
      ),
      throwsA(
        isA<TomSecretsException>().having(
          (e) => e.key,
          'key',
          'secrets.gcp.config.unreadable_key',
        ),
      ),
    );
  });
}

class _Config implements TomSecretsConfiguration {
  _Config(this.values);

  final Map<String, Object?> values;

  @override
  bool exists(String key) => values.containsKey(key);

  @override
  Object? get(String key) => values[key];
}
