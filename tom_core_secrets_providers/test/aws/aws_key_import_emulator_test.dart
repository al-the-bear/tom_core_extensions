/// Key import into LocalStack's KMS, started by
/// `tool/run_aws_emulator_tests.sh`: a generated AES-256 key is imported and
/// encrypts and decrypts under its alias, and the EC key of a PKCS #12 file
/// is imported as `ECC_NIST_P256`. LocalStack (3.8 and 4.4 alike) refuses
/// `RSA_AES_KEY_WRAP_SHA_256` ("Unsupported padding"), so these imports use
/// `RSAES_OAEP_SHA_256`, and RSA material — which KMS imports only in the
/// first form — is not imported here; its wrap is the one Vault Transit
/// imports in `test/vault/vault_key_import_emulator_test.dart`. Skips itself
/// when nothing answers at `AWS_TEST_ENDPOINT`.
@Tags(['emulator'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_secrets_providers/aws.dart';
import 'package:tom_crypto/tom_crypto.dart';

final _endpoint = Uri.parse(
  Platform.environment['AWS_TEST_ENDPOINT'] ?? 'http://127.0.0.1:14566/',
);

const _passphrase = 'tenant key passphrase';

Uint8List _fixture(String name) =>
    File('test/fixtures/key_files/$name').readAsBytesSync();

TomAwsKmsKeyImporter _importer() => TomAwsKmsKeyImporter(
  region: 'us-east-1',
  credentials: () async =>
      const TomAwsCredentials(accessKeyId: 'test', secretAccessKey: 'test'),
  endpoint: _endpoint,
  wrappingAlgorithm: TomAwsKmsKeyImporter.rsaesOaepSha256,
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

void main() async {
  final reachable = await _reachable();
  final skip = reachable
      ? null
      : 'No LocalStack KMS at $_endpoint — run tool/run_aws_emulator_tests.sh';
  final run = DateTime.now().millisecondsSinceEpoch;

  test(
    'a generated AES-256 key is imported and encrypts under its alias',
    () async {
      final importer = _importer();
      final imported = await importer.importKey(
        'imported-aes-$run',
        TomProtectedValue.fromBytes(TomSecureBytes.generate(32)),
      );
      expect(imported.keyId, startsWith('arn:aws:kms:'));
      final described = await importer.call('DescribeKey', {
        'KeyId': 'alias/imported-aes-$run',
      });
      final metadata = described['KeyMetadata']! as Map;
      expect(metadata['Origin'], 'EXTERNAL');
      expect(metadata['KeyState'], 'Enabled');
      final sealed = await importer.call('Encrypt', {
        'KeyId': 'alias/imported-aes-$run',
        'Plaintext': base64.encode(utf8.encode('tenant data')),
      });
      final opened = await importer.call('Decrypt', {
        'CiphertextBlob': sealed['CiphertextBlob'],
      });
      expect(
        utf8.decode(base64.decode(opened['Plaintext']! as String)),
        'tenant data',
      );
    },
    skip: skip,
  );

  test('the tenant key generation imports into KMS', () async {
    final generated = await TomTenantKeyGeneration.generate(
      _importer(),
      'tenant-$run',
    );
    expect(generated.shares, hasLength(5));
    expect(generated.imported.service, 'aws-kms');
  }, skip: skip);

  test('the EC key of a PKCS #12 file is imported as ECC_NIST_P256', () async {
    final importer = _importer();
    await TomTenantKeyGeneration.importFile(
      importer,
      'imported-ec-$run',
      _fixture('ec_nocerts.p12'),
      TomProtectedValue.of(_passphrase),
    );
    final described = await importer.call('DescribeKey', {
      'KeyId': 'alias/imported-ec-$run',
    });
    expect((described['KeyMetadata']! as Map)['KeySpec'], 'ECC_NIST_P256');
  }, skip: skip);
}
