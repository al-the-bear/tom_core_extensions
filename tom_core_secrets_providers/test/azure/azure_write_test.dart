/// Writing to Azure Key Vault against a fake of its REST API: a put sets a
/// new version with tags (the writer's always), names outside Key Vault's
/// alphabet refused, listing by tags and prefix over `nextLink` pages,
/// delete, and refusal without permission.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/azure.dart';

Matcher _key(String key) =>
    throwsA(isA<TomSecretsException>().having((e) => e.key, 'key', key));

class _FakeVault {
  final Map<String, List<String>> versions = {};

  /// The content type of each secret's last version, when one was sent.
  final Map<String, String?> contentTypes = {};
  final Map<String, Map<String, String>> tags = {};
  bool readOnly = false;

  http.Response _json(int status, Object? body) =>
      http.Response(jsonEncode(body), status);

  MockClient get client => MockClient((request) async {
    expect(request.url.queryParameters['api-version'], '7.4');
    final segments = request.url.pathSegments;
    if (readOnly && request.method != 'GET') {
      return _json(403, {
        'error': {'code': 'Forbidden'},
      });
    }
    if (segments.length == 1 && request.method == 'GET') {
      final names = versions.keys.toList()..sort();
      final start =
          int.tryParse(request.url.queryParameters[r'$skiptoken'] ?? '') ?? 0;
      final next = Uri.parse('https://v.vault.azure.net/secrets').replace(
        queryParameters: {'api-version': '7.4', r'$skiptoken': '${start + 2}'},
      );
      return _json(200, {
        'value': [
          for (final n in names.skip(start).take(2))
            {
              'id': 'https://v.vault.azure.net/secrets/$n',
              'tags': tags[n],
              'attributes': {'updated': 1765965600},
            },
        ],
        'nextLink': start + 2 < names.length ? '$next' : null,
      });
    }
    final name = segments[1];
    switch (request.method) {
      case 'PUT':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        versions.putIfAbsent(name, () => []).add(body['value'] as String);
        contentTypes[name] = body['contentType'] as String?;
        tags[name] = (body['tags'] as Map).cast<String, String>();
        return _json(200, {
          'id':
              'https://v.vault.azure.net/secrets/$name/'
              'ver${versions[name]!.length}',
          'value': body['value'],
        });
      case 'GET':
        if (!versions.containsKey(name)) return _json(404, {});
        return _json(200, {
          'id':
              'https://v.vault.azure.net/secrets/$name/'
              'ver${versions[name]!.length}',
          'value': versions[name]!.last,
        });
      case 'DELETE':
        if (versions.remove(name) == null) return _json(404, {});
        tags.remove(name);
        return _json(200, {});
    }
    return _json(405, {});
  });
}

void main() {
  late _FakeVault fake;
  late TomAzureKeyVaultSecretsProvider provider;
  setUp(() {
    fake = _FakeVault();
    provider = TomAzureKeyVaultSecretsProvider(
      vaultUri: Uri.parse('https://v.vault.azure.net/'),
      credential: TomAzureStaticTokenCredential('t'),
      writer: 'tsm-host1',
      httpClient: fake.client,
    );
  });

  test('AZW-01: a put is a new version with tags; it reads back', () async {
    final first = await provider.putSecret(
      'db-password',
      'p1',
      labels: {'app': 'billing'},
    );
    expect(first.version, 'ver1');
    expect(fake.tags['db-password'], {
      'app': 'billing',
      'tom-writer': 'tsm-host1',
    });
    final second = await provider.putSecret('db-password', {'password': 'p2'});
    expect(second.version, 'ver2');
    expect(fake.tags['db-password'], {'tom-writer': 'tsm-host1'});
    final read = await provider.fetch(
      const TomSecretReference('azure', 'db-password'),
    );
    expect(read.version, 'ver2');
    expect(
      read.valueOf(
        const TomSecretReference('azure', 'db-password', 'password'),
      ),
      'p2',
    );
    await expectLater(
      provider.putSecret('bad_name', 'v'),
      _key('secrets.write.invalid'),
    );
  });

  test('AZW-01b: a value that is bytes is stored as base64 with a content '
      'type; byte fields are refused', () async {
    final der = [0x30, 0x82, 0xff, 0x00];
    await provider.putSecret('tls-cert', der, labels: {'app': 'billing'});
    expect(base64.decode(fake.versions['tls-cert']!.single), der);
    expect(
      fake.contentTypes['tls-cert'],
      TomAzureKeyVaultSecretsProvider.binaryContentType,
    );
    expect(fake.tags['tls-cert']!['tom-writer'], 'tsm-host1');
    final read = await provider.fetch(
      const TomSecretReference('azure', 'tls-cert'),
    );
    expect(read.data, base64.encode(der), reason: 'a read is the stored text');
    await provider.putSecret('tls-cert', 'pem');
    expect(fake.contentTypes['tls-cert'], isNull);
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

  test('AZW-02: listing by tags and prefix over pages; delete', () async {
    await provider.putSecret('prod-a', 'A', labels: {'app': 'one'});
    await provider.putSecret('prod-b', 'B', labels: {'app': 'two'});
    await provider.putSecret('dev-c', 'C', labels: {'app': 'one'});
    final one = await provider.listSecrets(labels: {'app': 'one'});
    expect(one.map((l) => l.path), ['dev-c', 'prod-a']);
    expect(one.first.writer, 'tsm-host1');
    expect(one.first.updated, DateTime.utc(2025, 12, 17, 10));
    expect((await provider.listSecrets(prefix: 'prod-')).length, 2);
    expect(await provider.deleteSecret('prod-a'), isTrue);
    expect(await provider.deleteSecret('prod-a'), isFalse);
  });

  test('AZW-03: refused without permission', () async {
    fake.readOnly = true;
    await expectLater(
      provider.putSecret('x', 'v'),
      _key('secrets.write.denied'),
    );
    await expectLater(provider.deleteSecret('x'), _key('secrets.write.denied'));
  });
}
