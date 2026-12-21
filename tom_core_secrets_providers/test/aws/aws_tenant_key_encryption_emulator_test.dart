/// A tenant's own key in AWS KMS (LocalStack, started by
/// `tool/run_aws_emulator_tests.sh`): its keys sign while the key is
/// enabled, stop once it is disabled, and re-wrap when the tenant moves to a
/// new key. Skips itself when nothing answers at `AWS_TEST_ENDPOINT`.
@Tags(['emulator'])
library;

import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_secrets_providers/aws.dart';
import 'package:tom_core_server/tom_core_server.dart';

import '../support/tenant_key_encryption_scenario.dart';

final _endpoint = Uri.parse(
  Platform.environment['AWS_TEST_ENDPOINT'] ?? 'http://127.0.0.1:14566/',
);

/// The installation's credentials — never part of a tenant's reference.
TomAwsKmsKeyEncryptionKey _installationKey(String id, String kmsKeyId) =>
    TomAwsKmsKeyEncryptionKey(
      id: id,
      kmsKeyId: kmsKeyId,
      region: 'us-east-1',
      credentials: () async =>
          const TomAwsCredentials(accessKeyId: 'test', secretAccessKey: 'test'),
      endpoint: _endpoint,
    );

Future<bool> _reachable() async {
  try {
    final response = await http
        .get(_endpoint.resolve('/_localstack/health'))
        .timeout(const Duration(seconds: 2));
    return response.statusCode == 200 && response.body.contains('"kms"');
  } on Object {
    return false;
  }
}

Future<TomTenantKekReference> _create(String name) async {
  final created = await _installationKey(
    'admin',
    'none',
  ).call('CreateKey', {'Description': 'tenant key $name'});
  final kmsKeyId = (created['KeyMetadata']! as Map)['KeyId']! as String;
  return TomTenantKekReference(
    kind: TomAwsKmsKeyEncryptionKey.kind,
    id: name,
    settings: {'kmsKeyId': kmsKeyId, 'region': 'us-east-1'},
  );
}

void main() async {
  final reachable = await _reachable();
  runTenantKeyEncryptionScenario(
    'AWS-KMS',
    () => TenantKeyService(
      createKey: _create,
      keyFor: (reference) async => _installationKey(
        reference.id,
        reference.settings['kmsKeyId']! as String,
      ),
      // A tenant rotating to a new KMS key.
      rotate: (reference) => _create('${reference.id}-2'),
      revoke: (reference) => _installationKey(
        'admin',
        'none',
      ).call('DisableKey', {'KeyId': reference.settings['kmsKeyId']}),
    ),
    skip: reachable
        ? null
        : 'No LocalStack KMS at $_endpoint — run '
              'tool/run_aws_emulator_tests.sh',
  );
}
