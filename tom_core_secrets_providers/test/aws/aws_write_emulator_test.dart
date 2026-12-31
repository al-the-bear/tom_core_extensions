/// Writing to Secrets Manager and Parameter Store against LocalStack,
/// started by `testkit :test --profile aws`: put, read back, a second
/// version, tags with the writer's, listing by labels, delete. Skips itself
/// when nothing answers at `AWS_TEST_ENDPOINT` (default
/// `http://127.0.0.1:14566/`). LocalStack does not enforce IAM, so the
/// refusal without permission is the fakes' (`aws_write_test.dart`).
@Tags(['emulator'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/aws.dart';

final _endpoint = Uri.parse(
  Platform.environment['AWS_TEST_ENDPOINT'] ?? 'http://127.0.0.1:14566/',
);

Future<TomAwsCredentials> _keys() async =>
    const TomAwsCredentials(accessKeyId: 'test', secretAccessKey: 'test');

Future<bool> _reachable() async {
  try {
    final response = await http
        .get(_endpoint.resolve('/_localstack/health'))
        .timeout(const Duration(seconds: 2));
    return response.statusCode == 200;
  } on Object {
    return false;
  }
}

void main() async {
  final reachable = await _reachable();
  final skip = reachable
      ? null
      : 'No LocalStack at $_endpoint — run testkit :test --profile aws';
  // Unique per run, so a run against a long-lived LocalStack sees its own.
  final run = Random().nextInt(1 << 30).toRadixString(36);

  test('AWSW-E1: Secrets Manager — put, version, tags, list, delete', () async {
    final provider = TomAwsSecretsProvider(
      region: 'us-east-1',
      credentials: _keys,
      endpoint: _endpoint,
      writer: 'tsm-e2e',
    );
    final path = 'sync-$run/db';
    final first = await provider.putSecret(
      path,
      {'password': 'p1'},
      labels: {'app': 'billing', 'run': run},
    );
    expect(first.version, isNotNull);
    final second = await provider.putSecret(
      path,
      {'password': 'p2'},
      labels: {'run': run},
    );
    expect(second.version, isNot(first.version));
    final read = await provider.fetch(TomSecretReference('aws', path));
    expect(read.version, second.version);
    expect(read.valueOf(TomSecretReference('aws', path, 'password')), 'p2');
    final listed = await provider.listSecrets(
      labels: {'run': run},
      prefix: 'sync-$run/',
    );
    expect(listed.single.path, path);
    expect(listed.single.labels, {'run': run, 'tom-writer': 'tsm-e2e'});
    expect(await provider.deleteSecret(path), isTrue);
    // Secrets Manager removes a deleted secret asynchronously, so a second
    // delete may still succeed; the secret is gone all the same.
    await expectLater(
      provider.fetch(TomSecretReference('aws', path)),
      throwsA(isA<TomSecretsException>()),
    );
    expect(await provider.listSecrets(labels: {'run': run}), isEmpty);
  }, skip: skip);

  test('AWSW-E1b: Secrets Manager — a value that is bytes is its '
      'SecretBinary', () async {
    final provider = TomAwsSecretsProvider(
      region: 'us-east-1',
      credentials: _keys,
      endpoint: _endpoint,
      writer: 'tsm-e2e',
    );
    final path = 'sync-$run/cert';
    await provider.putSecret(path, utf8.encode('first'), labels: {'run': run});
    expect(
      (await provider.fetch(TomSecretReference('aws', path))).data,
      'first',
      reason: 'created as binary, read back as its text',
    );
    // Only the creation is checked here: LocalStack 3.8 stores a later
    // PutSecretValue's SecretBinary wrongly and answers GetSecretValue with
    // a 500, though the request is the same base64 blob CreateSecret takes.
    // A new version of bytes is AWSW-01b's, on the fake.
    expect(await provider.deleteSecret(path), isTrue);
  }, skip: skip);

  test('AWSW-E2: Parameter Store — put, version, tags, list, delete', () async {
    final provider = TomAwsParameterStoreProvider(
      region: 'us-east-1',
      credentials: _keys,
      endpoint: _endpoint,
      writer: 'tsm-e2e',
    );
    final path = '/sync-$run/token';
    final first = await provider.putSecret(
      path,
      'tok-1',
      labels: {'app': 'billing', 'run': run},
    );
    expect(first.version, '1');
    final second = await provider.putSecret(
      path,
      'tok-2',
      labels: {'run': run},
    );
    expect(second.version, '2');
    final read = await provider.fetch(TomSecretReference('ssm', path));
    expect(read.data, 'tok-2');
    expect(read.version, '2');
    final listed = await provider.listSecrets(labels: {'run': run});
    expect(listed.single.path, path);
    expect(listed.single.labels, {'run': run, 'tom-writer': 'tsm-e2e'});
    expect(await provider.deleteSecret(path), isTrue);
    expect(await provider.deleteSecret(path), isFalse);
    await expectLater(
      provider.fetch(TomSecretReference('ssm', path)),
      throwsA(
        isA<TomSecretsException>().having(
          (e) => e.key,
          'key',
          'secrets.fetch.not_found',
        ),
      ),
    );
  }, skip: skip);
}
