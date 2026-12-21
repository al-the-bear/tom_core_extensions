/// A tenant's own key in Azure Key Vault (Lowkey Vault, started by
/// `tool/run_azure_emulator_tests.sh`), reached with the installation's
/// managed identity: its keys sign while the key exists, stop once it is
/// deleted, and re-wrap under the new version after the tenant rotates it.
@Tags(['emulator'])
library;

import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:test/test.dart';
import 'package:tom_core_secrets_providers/azure.dart';
import 'package:tom_core_server/tom_core_server.dart';

import '../support/tenant_key_encryption_scenario.dart';

final _vault = Uri.parse(
  Platform.environment['AZURE_TEST_VAULT'] ?? 'https://localhost:18443/',
);
final _identity = Uri.parse(
  Platform.environment['AZURE_TEST_IDENTITY'] ??
      'http://localhost:18080/metadata/identity/oauth2/token',
);

http.Client _client() =>
    IOClient(HttpClient()..badCertificateCallback = (_, _, _) => true);

/// The installation's managed identity — never part of a tenant's
/// reference.
TomAzureKeyVaultSecretsProvider _installation() =>
    TomAzureKeyVaultSecretsProvider(
      vaultUri: _vault,
      credential: TomAzureManagedIdentityCredential(endpoint: _identity),
      httpClient: _client(),
    );

Future<bool> _reachable() async {
  final client = _client();
  try {
    final response = await client
        .get(_vault.resolve('secrets/none?api-version=7.4'))
        .timeout(const Duration(seconds: 3));
    return response.statusCode == 401;
  } on Object {
    return false;
  } finally {
    client.close();
  }
}

Future<void> _createVersion(String keyName) => _installation().call(
  'POST',
  'keys/$keyName/create',
  body: {
    'kty': 'RSA',
    'key_size': 2048,
    'key_ops': ['wrapKey', 'unwrapKey', 'encrypt', 'decrypt'],
  },
);

void main() async {
  final reachable = await _reachable();
  runTenantKeyEncryptionScenario(
    'AZURE-KV',
    () => TenantKeyService(
      createKey: (name) async {
        final keyName = '$name-${DateTime.now().microsecondsSinceEpoch}';
        await _createVersion(keyName);
        return TomTenantKekReference(
          kind: TomAzureKeyVaultKeyEncryptionKey.kind,
          id: name,
          settings: {'keyName': keyName},
        );
      },
      keyFor: (reference) async => TomAzureKeyVaultKeyEncryptionKey(
        id: reference.id,
        provider: _installation(),
        keyName: reference.settings['keyName']! as String,
      ),
      rotate: (reference) async {
        await _createVersion(reference.settings['keyName']! as String);
        return reference;
      },
      revoke: (reference) async {
        await _installation().call(
          'DELETE',
          'keys/${reference.settings['keyName']}',
        );
      },
    ),
    skip: reachable
        ? null
        : 'No Lowkey Vault at $_vault — run tool/run_azure_emulator_tests.sh',
  );
}
