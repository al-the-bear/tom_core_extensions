/// Writing to AWS Secrets Manager and Parameter Store against fakes of
/// their JSON APIs: a put creates or adds a version, tags follow the labels
/// with the writer's always set, a listing filters by labels and prefix, a
/// delete says whether there was a secret, and a refusal for want of
/// permission is `secrets.write.denied`.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/aws.dart';

Future<TomAwsCredentials> _keys() async =>
    const TomAwsCredentials(accessKeyId: 'AKIA', secretAccessKey: 's');

http.Response _ok(Object body) => http.Response(jsonEncode(body), 200);

http.Response _error(String type, [int status = 400]) =>
    http.Response(jsonEncode({'__type': type, 'message': type}), status);

Matcher _key(String key) =>
    throwsA(isA<TomSecretsException>().having((e) => e.key, 'key', key));

/// Secrets Manager in memory: name → (value, versions, tags).
class _FakeSecretsManager {
  final Map<String, String> values = {};

  /// The `SecretBinary` (base64) of a secret written as bytes.
  final Map<String, String> binaries = {};
  final Map<String, Map<String, String>> tags = {};
  final Map<String, int> versions = {};
  final Set<String> denied = {};
  final List<String> actions = [];

  /// Stores a put's value: its `SecretString`, or its `SecretBinary`.
  void _store(String id, Map<String, dynamic> body) {
    final binary = body['SecretBinary'] as String?;
    if (binary == null) {
      binaries.remove(id);
      values[id] = body['SecretString'] as String;
    } else {
      binaries[id] = binary;
      values[id] = '';
    }
  }

  MockClient get client => MockClient((request) async {
    final action = request.headers['x-amz-target']!.split('.').last;
    actions.add(action);
    if (denied.contains(action)) return _error('AccessDeniedException');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final id = (body['SecretId'] ?? body['Name']) as String?;
    switch (action) {
      case 'GetSecretValue':
        if (!values.containsKey(id)) return _error('ResourceNotFoundException');
        return _ok({
          if (binaries.containsKey(id))
            'SecretBinary': binaries[id]
          else
            'SecretString': values[id],
          'VersionId': 'v${versions[id]}',
        });
      case 'PutSecretValue':
        if (!values.containsKey(id)) return _error('ResourceNotFoundException');
        _store(id!, body);
        versions[id] = versions[id]! + 1;
        return _ok({'VersionId': 'v${versions[id]}'});
      case 'CreateSecret':
        _store(id!, body);
        versions[id] = 1;
        tags[id] = {
          for (final t in body['Tags'] as List)
            t['Key'] as String: t['Value'] as String,
        };
        return _ok({'VersionId': 'v1'});
      case 'DescribeSecret':
        return _ok({
          'Tags': [
            for (final e in (tags[id] ?? {}).entries)
              {'Key': e.key, 'Value': e.value},
          ],
        });
      case 'TagResource':
        for (final t in body['Tags'] as List) {
          tags[id]![t['Key'] as String] = t['Value'] as String;
        }
        return _ok({});
      case 'UntagResource':
        for (final k in body['TagKeys'] as List) {
          tags[id]!.remove(k);
        }
        return _ok({});
      case 'DeleteSecret':
        if (values.remove(id) == null) {
          return _error('ResourceNotFoundException');
        }
        tags.remove(id);
        return _ok({});
      case 'ListSecrets':
        final names = values.keys.toList()..sort();
        final start = int.tryParse('${body['NextToken'] ?? 0}') ?? 0;
        final page = names.skip(start).take(2).toList();
        return _ok({
          'SecretList': [
            for (final n in page)
              {
                'Name': n,
                'Tags': [
                  for (final e in (tags[n] ?? {}).entries)
                    {'Key': e.key, 'Value': e.value},
                ],
                'LastChangedDate': 1765965600.5,
              },
          ],
          if (start + 2 < names.length) 'NextToken': '${start + 2}',
        });
    }
    return _error('UnknownOperationException');
  });
}

/// Parameter Store in memory.
class _FakeParameterStore {
  final Map<String, String> values = {};
  final Map<String, String> types = {};
  final Map<String, Map<String, String>> tags = {};
  final Map<String, int> versions = {};
  final Set<String> denied = {};

  MockClient get client => MockClient((request) async {
    final action = request.headers['x-amz-target']!.split('.').last;
    if (denied.contains(action)) return _error('AccessDeniedException');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final name = (body['Name'] ?? body['ResourceId']) as String?;
    switch (action) {
      case 'GetParameter':
        if (!values.containsKey(name)) return _error('ParameterNotFound');
        expect(body['WithDecryption'], isTrue);
        return _ok({
          'Parameter': {
            'Name': name,
            'Value': values[name],
            'Version': versions[name],
          },
        });
      case 'PutParameter':
        expect(body['Overwrite'], isTrue);
        values[name!] = body['Value'] as String;
        types[name] = body['Type'] as String;
        versions[name] = (versions[name] ?? 0) + 1;
        return _ok({'Version': versions[name]});
      case 'ListTagsForResource':
        return _ok({
          'TagList': [
            for (final e in (tags[name] ?? {}).entries)
              {'Key': e.key, 'Value': e.value},
          ],
        });
      case 'AddTagsToResource':
        final into = tags.putIfAbsent(name!, () => {});
        for (final t in body['Tags'] as List) {
          into[t['Key'] as String] = t['Value'] as String;
        }
        return _ok({});
      case 'RemoveTagsFromResource':
        for (final k in body['TagKeys'] as List) {
          tags[name]?.remove(k);
        }
        return _ok({});
      case 'DeleteParameter':
        if (values.remove(name) == null) return _error('ParameterNotFound');
        tags.remove(name);
        return _ok({});
      case 'DescribeParameters':
        final filters = (body['ParameterFilters'] as List).cast<Map>();
        expect(
          filters.where((f) => '${f['Key']}'.startsWith('tag:')),
          isEmpty,
          reason: 'tags are filtered by the provider',
        );
        final out = <Map<String, Object?>>[];
        for (final n in values.keys.toList()..sort()) {
          final ok = filters.every((f) {
            final key = f['Key'] as String;
            final wanted = (f['Values'] as List).first as String;
            if (key == 'Name') return n.startsWith(wanted);
            return tags[n]?[key.substring(4)] == wanted;
          });
          if (ok) {
            out.add({
              'Name': n,
              'Version': versions[n],
              'LastModifiedDate': 1765965600,
            });
          }
        }
        return _ok({'Parameters': out});
    }
    return _error('InvalidAction');
  });
}

void main() {
  group('Secrets Manager', () {
    late _FakeSecretsManager fake;
    late TomAwsSecretsProvider provider;
    setUp(() {
      fake = _FakeSecretsManager();
      provider = TomAwsSecretsProvider(
        region: 'eu-central-1',
        credentials: _keys,
        writer: 'tsm-host1',
        httpClient: fake.client,
      );
    });

    test('AWSW-01: a put creates, a second adds a version; tags follow the '
        'labels with the writer', () async {
      final first = await provider.putSecret(
        'prod/db',
        {'user': 'u', 'password': 'p1'},
        labels: {'app': 'billing', 'old': 'x'},
      );
      expect(first.version, 'v1');
      expect(jsonDecode(fake.values['prod/db']!), {
        'user': 'u',
        'password': 'p1',
      });
      expect(fake.tags['prod/db'], {
        'app': 'billing',
        'old': 'x',
        'tom-writer': 'tsm-host1',
      });
      final second = await provider.putSecret(
        'prod/db',
        'plain',
        labels: {'app': 'billing'},
      );
      expect(second.version, 'v2');
      expect(fake.tags['prod/db'], {
        'app': 'billing',
        'tom-writer': 'tsm-host1',
      });
      final read = await provider.fetch(
        const TomSecretReference('aws', 'prod/db'),
      );
      expect(read.data, 'plain');
      expect(read.version, 'v2');
      expect(
        jsonDecode(jsonEncode({'user': 'u', 'password': 'p1'})),
        isNotNull,
      );
    });

    test('AWSW-01b: a value that is bytes is the SecretBinary; byte fields '
        'are refused', () async {
      final der = [0x30, 0x82, 0xff, 0x00];
      await provider.putSecret('prod/cert', der, labels: {'app': 'billing'});
      expect(base64.decode(fake.binaries['prod/cert']!), der);
      expect(fake.tags['prod/cert']!['tom-writer'], 'tsm-host1');
      await provider.putSecret('prod/cert', utf8.encode('pem'));
      expect(fake.versions['prod/cert'], 2);
      final read = await provider.fetch(
        const TomSecretReference('aws', 'prod/cert'),
      );
      expect(read.data, 'pem', reason: 'reads are unchanged: text');
      await provider.putSecret('prod/cert', der);
      await expectLater(
        provider.fetch(const TomSecretReference('aws', 'prod/cert')),
        _key('secrets.aws.binary_not_text'),
      );
      await expectLater(
        provider.putSecret('prod/pair', {
          'cert': [1],
        }),
        _key('secrets.write.invalid'),
      );
    });

    test('AWSW-02: listing by labels and prefix over pages; delete', () async {
      await provider.putSecret('prod/a', 'A', labels: {'app': 'one'});
      await provider.putSecret('prod/b', 'B', labels: {'app': 'two'});
      await provider.putSecret('dev/c', 'C', labels: {'app': 'one'});
      fake.values['foreign'] = 'F';
      final mine = await provider.listSecrets(
        labels: {'tom-writer': 'tsm-host1'},
      );
      expect(mine.map((l) => l.path), ['dev/c', 'prod/a', 'prod/b']);
      final one = await provider.listSecrets(
        labels: {'app': 'one'},
        prefix: 'prod/',
      );
      expect(one.single.path, 'prod/a');
      expect(one.single.writer, 'tsm-host1');
      expect(one.single.updated, DateTime.utc(2025, 12, 17, 10, 0, 0, 500));
      expect(await provider.deleteSecret('prod/a'), isTrue);
      expect(await provider.deleteSecret('prod/a'), isFalse);
      expect(fake.actions.where((a) => a == 'DeleteSecret'), hasLength(2));
    });

    test('AWSW-03: refused without permission; an invalid value', () async {
      fake.denied.add('CreateSecret');
      await expectLater(
        provider.putSecret('prod/x', 'v'),
        _key('secrets.write.denied'),
      );
      fake.denied.add('DeleteSecret');
      await expectLater(
        provider.deleteSecret('prod/x'),
        _key('secrets.write.denied'),
      );
      await expectLater(
        provider.putSecret('prod/x', 7),
        _key('secrets.write.invalid'),
      );
      fake.denied.add('GetSecretValue');
      await expectLater(
        provider.fetch(const TomSecretReference('aws', 'prod/x')),
        _key('secrets.fetch.failed'),
      );
    });
  });

  group('Parameter Store', () {
    late _FakeParameterStore fake;
    late TomAwsParameterStoreProvider provider;
    setUp(() {
      fake = _FakeParameterStore();
      provider = TomAwsParameterStoreProvider(
        region: 'eu-central-1',
        credentials: _keys,
        writer: 'tsm-host1',
        httpClient: fake.client,
      );
    });

    test('SSM-01: reads a decrypted parameter with its version', () async {
      fake.values['/prod/token'] = 'tok';
      fake.versions['/prod/token'] = 4;
      final read = await provider.fetch(
        const TomSecretReference('ssm', '/prod/token'),
      );
      expect(read.data, 'tok');
      expect(read.version, '4');
      await expectLater(
        provider.fetch(const TomSecretReference('ssm', '/prod/missing')),
        _key('secrets.fetch.not_found'),
      );
    });

    test('SSM-02: a put is a SecureString with tags; a second keeps the '
        'labels in step', () async {
      final first = await provider.putSecret(
        '/prod/db',
        {'password': 'p'},
        labels: {'app': 'billing', 'old': 'x'},
      );
      expect(first.version, '1');
      expect(fake.types['/prod/db'], 'SecureString');
      expect(fake.values['/prod/db'], '{"password":"p"}');
      await provider.putSecret('/prod/db', 'q', labels: {'app': 'billing'});
      expect(fake.tags['/prod/db'], {
        'app': 'billing',
        'tom-writer': 'tsm-host1',
      });
      expect(fake.versions['/prod/db'], 2);
      final read = await provider.fetch(
        const TomSecretReference('ssm', '/prod/db'),
      );
      expect(read.data, 'q');
    });

    test('SSM-02b: a parameter holds text: bytes are refused before '
        'sending', () async {
      await expectLater(
        provider.putSecret('/prod/cert', [0x30, 0x82]),
        throwsA(
          isA<TomSecretsException>()
              .having((e) => e.key, 'key', 'secrets.write.invalid')
              .having((e) => e.parameters!['form'], 'form', 'bytes'),
        ),
      );
      expect(fake.values, isEmpty);
    });

    test('SSM-03: listing by tag filters and prefix; delete', () async {
      await provider.putSecret('/prod/a', 'A', labels: {'app': 'one'});
      await provider.putSecret('/prod/b', 'B', labels: {'app': 'two'});
      await provider.putSecret('/dev/c', 'C', labels: {'app': 'one'});
      final one = await provider.listSecrets(labels: {'app': 'one'});
      expect(one.map((l) => l.path), ['/dev/c', '/prod/a']);
      expect(one.first.labels['tom-writer'], 'tsm-host1');
      expect(one.first.version, '1');
      final prod = await provider.listSecrets(prefix: '/prod/');
      expect(prod.map((l) => l.path), ['/prod/a', '/prod/b']);
      expect(await provider.deleteSecret('/prod/a'), isTrue);
      expect(await provider.deleteSecret('/prod/a'), isFalse);
    });

    test('SSM-04: refused without permission', () async {
      fake.denied.add('PutParameter');
      await expectLater(
        provider.putSecret('/x', 'v'),
        _key('secrets.write.denied'),
      );
      fake.denied.add('DescribeParameters');
      await expectLater(provider.listSecrets(), _key('secrets.write.denied'));
    });

    test('SSM-05: from the configuration', () {
      final configured = TomAwsParameterStoreProvider.fromConfiguration(
        config: _Config({}),
        environment: {
          'AWS_REGION': 'eu-west-1',
          'AWS_ACCESS_KEY_ID': 'a',
          'AWS_SECRET_ACCESS_KEY': 'b',
        },
      );
      expect(configured.endpoint.host, 'ssm.eu-west-1.amazonaws.com');
      expect(
        () => TomAwsParameterStoreProvider.fromConfiguration(
          config: _Config({}),
          environment: const {},
        ),
        throwsA(
          isA<TomSecretsException>().having(
            (e) => e.key,
            'key',
            'secrets.ssm.config.missing_region',
          ),
        ),
      );
      expect(
        () => TomAwsParameterStoreProvider.fromConfiguration(
          config: _Config({}),
          environment: const {'AWS_REGION': 'eu-west-1'},
        ),
        throwsA(
          isA<TomSecretsException>().having(
            (e) => e.key,
            'key',
            'secrets.ssm.config.missing_credentials',
          ),
        ),
      );
    });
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
