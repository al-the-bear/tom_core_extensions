/// Key import into a Vault dev server's Transit engine, started by
/// `tool/run_vault_emulator_tests.sh`: a generated AES-256 key, imported
/// exportable, is exported back and compared; the RSA key of an encrypted
/// PKCS #8 file and of a PKCS #12 file is imported and its public key
/// compared with the file's; an EC key is imported as `ecdsa-p256`. Skips
/// itself when no Vault answers at `VAULT_TEST_ADDR`.
@Tags(['emulator'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_secrets_providers/vault.dart';
import 'package:tom_crypto/tom_crypto.dart';

final _address = Uri.parse(
  Platform.environment['VAULT_TEST_ADDR'] ?? 'http://127.0.0.1:18200',
);

const _passphrase = 'tenant key passphrase';

Uint8List _fixture(String name) =>
    File('test/fixtures/key_files/$name').readAsBytesSync();

Future<Map<String, Object?>> _admin(
  String method,
  String path, [
  Object? body,
]) async {
  final request = http.Request(method, _address.resolve('/v1/$path'))
    ..headers['x-vault-token'] = 'root';
  if (body != null) {
    request.headers['content-type'] = 'application/json';
    request.body = jsonEncode(body);
  }
  final response = await http.Response.fromStream(await request.send());
  return response.body.isEmpty
      ? const {}
      : (jsonDecode(response.body) as Map).cast<String, Object?>();
}

Future<bool> _reachable() async {
  try {
    final response = await http
        .get(_address.resolve('/v1/sys/health'))
        .timeout(const Duration(seconds: 2));
    return response.statusCode == 200;
  } on Object {
    return false;
  }
}

BigInt _modulusOfPkcs8(Uint8List der) {
  final pem =
      '-----BEGIN PRIVATE KEY-----\n${base64.encode(der)}\n'
      '-----END PRIVATE KEY-----\n';
  return RsaKeyHelper.parsePrivateKeyFromPem(pem).modulus!;
}

void main() async {
  final reachable = await _reachable();
  final skip = reachable
      ? null
      : 'No Vault at $_address — run tool/run_vault_emulator_tests.sh';
  final run = DateTime.now().millisecondsSinceEpoch;

  setUpAll(() async {
    if (!reachable) return;
    await _admin('POST', 'sys/mounts/transit', {'type': 'transit'});
  });

  TomVaultTransitKeyImporter importer() => TomVaultTransitKeyImporter(
    vault: TomVaultSecretsProvider(
      address: _address,
      auth: TomVaultTokenAuth('root'),
    ),
    exportable: true,
  );

  test('a generated AES-256 key exports back as it was imported', () async {
    final key = TomSecureBytes.generate(32);
    final name = 'imported-aes-$run';
    final imported = await importer().importKey(
      name,
      TomProtectedValue.fromBytes(Uint8List.fromList(key)),
    );
    expect(imported.type, TomImportKeyType.aes256);
    final exported = await _admin('GET', 'transit/export/encryption-key/$name');
    final keys = (exported['data']! as Map)['keys']! as Map;
    expect(base64.decode(keys['1']! as String), key);
  }, skip: skip);

  test('the tenant key generation imports into Vault', () async {
    final generated = await TomTenantKeyGeneration.generate(
      importer(),
      'tenant-$run',
    );
    final exported = await _admin(
      'GET',
      'transit/export/encryption-key/tenant-$run',
    );
    final keys = (exported['data']! as Map)['keys']! as Map;
    final held = base64.decode(keys['1']! as String);
    final restored = TomShamir.combine([
      generated.shares[4],
      generated.shares[1],
      generated.shares[2],
    ], expectedDigest: generated.fingerprint);
    expect(restored.withRevealed(Uint8List.fromList), held);
  }, skip: skip);

  test('a generated key is recovered from its saved shares into Vault: the '
      'key Vault holds is the one generated', () async {
    final generated = await TomTenantKeyGeneration.generate(
      importer(),
      'tenant-lost-$run',
    );
    final saved = [
      for (final share in generated.shares) (share.text, share.checkCode),
    ];
    generated.disposeShares();
    await TomTenantKeyGeneration.recoverInto(
      importer(),
      'tenant-recovered-$run',
      [
        for (final i in [3, 0, 2])
          TomRecoveryShare.parse(saved[i].$1, checkCode: saved[i].$2),
      ],
      fingerprint: generated.fingerprint,
    );
    Future<List<int>> exported(String name) async {
      final answer = await _admin('GET', 'transit/export/encryption-key/$name');
      final keys = (answer['data']! as Map)['keys']! as Map;
      return base64.decode(keys['1']! as String);
    }

    expect(
      await exported('tenant-recovered-$run'),
      await exported('tenant-lost-$run'),
    );
  }, skip: skip);

  for (final file in ['rsa_pbes2_aes256.pem', 'rsa_aes256.p12']) {
    test(
      'the RSA key of $file is imported; Vault holds its public key',
      () async {
        final name = 'imported-${file.replaceAll('.', '-')}-$run';
        final imported = await TomTenantKeyGeneration.importFile(
          importer(),
          name,
          _fixture(file),
          TomProtectedValue.of(_passphrase),
        );
        expect(imported.type, TomImportKeyType.rsa2048);
        final key = await _admin('GET', 'transit/keys/$name');
        final data = key['data']! as Map;
        expect(data['type'], 'rsa-2048');
        final versions = data['keys']! as Map;
        final pem = (versions['1']! as Map)['public_key']! as String;
        expect(
          RsaKeyHelper.parsePublicKeyFromPem(pem).modulus,
          _modulusOfPkcs8(_fixture('rsa_plain.der')),
        );
      },
      skip: skip,
    );
  }

  test('the EC key of a PKCS #12 file is imported as ecdsa-p256', () async {
    final name = 'imported-ec-$run';
    await TomTenantKeyGeneration.importFile(
      importer(),
      name,
      _fixture('ec_nocerts.p12'),
      TomProtectedValue.of(_passphrase),
    );
    final key = await _admin('GET', 'transit/keys/$name');
    expect((key['data']! as Map)['type'], 'ecdsa-p256');
  }, skip: skip);
}
