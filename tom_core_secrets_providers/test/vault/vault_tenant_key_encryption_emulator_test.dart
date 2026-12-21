/// A tenant's own key in Vault Transit (a dev server, started by
/// `tool/run_vault_emulator_tests.sh`): its keys sign while the key exists,
/// stop once it is deleted, and re-wrap under the new version after the
/// tenant rotates it. Skips itself when no Vault answers at `VAULT_TEST_ADDR`.
@Tags(['emulator'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_secrets_providers/vault.dart';
import 'package:tom_core_server/tom_core_server.dart';

import '../support/tenant_key_encryption_scenario.dart';

final _address = Uri.parse(
  Platform.environment['VAULT_TEST_ADDR'] ?? 'http://127.0.0.1:18200',
);

Future<int> _admin(String method, String path, [Object? body]) async {
  final request = http.Request(method, _address.resolve('/v1/$path'))
    ..headers['x-vault-token'] = 'root';
  if (body != null) {
    request.headers['content-type'] = 'application/json';
    request.body = jsonEncode(body);
  }
  return (await request.send()).statusCode;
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

/// The installation's access to Vault — never part of a tenant's reference.
final _installation = TomVaultSecretsProvider(
  address: _address,
  auth: TomVaultTokenAuth('root'),
);

void main() async {
  final reachable = await _reachable();
  setUpAll(() async {
    if (reachable) {
      await _admin('POST', 'sys/mounts/transit', {'type': 'transit'});
    }
  });
  runTenantKeyEncryptionScenario(
    'VAULT-TRANSIT',
    () => TenantKeyService(
      createKey: (name) async {
        final keyName = '$name-${DateTime.now().microsecondsSinceEpoch}';
        await _admin('POST', 'transit/keys/$keyName', {'type': 'aes256-gcm96'});
        return TomTenantKekReference(
          kind: TomVaultTransitKeyEncryptionKey.kind,
          id: name,
          settings: {'keyName': keyName},
        );
      },
      keyFor: (reference) async => TomVaultTransitKeyEncryptionKey(
        id: reference.id,
        provider: _installation,
        keyName: reference.settings['keyName']! as String,
      ),
      rotate: (reference) async {
        await _admin(
          'POST',
          'transit/keys/${reference.settings['keyName']}/rotate',
        );
        return reference;
      },
      revoke: (reference) async {
        final keyName = reference.settings['keyName'];
        await _admin('POST', 'transit/keys/$keyName/config', {
          'deletion_allowed': true,
        });
        await _admin('DELETE', 'transit/keys/$keyName');
      },
      rewrapped: startsWith('vault:v2:'),
    ),
    skip: reachable
        ? null
        : 'No Vault at $_address — run tool/run_vault_emulator_tests.sh',
  );
}
