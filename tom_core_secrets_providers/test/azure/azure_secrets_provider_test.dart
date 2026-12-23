/// The Azure provider without a vault: configuration, credentials, and the
/// answers it maps.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_secrets_providers/azure.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

Matcher _refused(String key) =>
    throwsA(isA<TomSecretsException>().having((e) => e.key, 'key', key));

final _vault = Uri.parse('https://my-vault.vault.azure.net/');

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('fromConfiguration', () {
    test('a service principal from the configuration', () {
      final provider = TomAzureKeyVaultSecretsProvider.fromConfiguration(
        config: TomSecretsConfiguration.from({
          'secrets': {
            'azure': {
              'vaultUri': 'https://my-vault.vault.azure.net/',
              'tenantId': 't',
              'clientId': 'c',
              'clientSecret': 's',
            },
          },
        }),
      );
      expect(provider.vaultUri, _vault);
      expect(provider.credential, isA<TomAzureClientSecretCredential>());
    });

    test('the Azure variables, and a managed identity on request', () {
      final principal = TomAzureKeyVaultSecretsProvider.fromConfiguration(
        config: TomSecretsConfiguration.from({}),
        environment: {
          'AZURE_KEYVAULT_URL': 'https://my-vault.vault.azure.net/',
          'AZURE_TENANT_ID': 't',
          'AZURE_CLIENT_ID': 'c',
          'AZURE_CLIENT_SECRET': 's',
        },
      );
      expect(principal.credential, isA<TomAzureClientSecretCredential>());
      final identity = TomAzureKeyVaultSecretsProvider.fromConfiguration(
        config: TomSecretsConfiguration.from({
          'secrets': {
            'azure': {'vaultUri': '$_vault', 'managedIdentity': true},
          },
        }),
      );
      expect(identity.credential, isA<TomAzureManagedIdentityCredential>());
    });

    test('a managed identity on AKS: the pod\'s workload identity when its '
        'variables are set, else the user-assigned identity AZURE_CLIENT_ID '
        'names', () {
      final config = TomSecretsConfiguration.from({
        'secrets': {
          'azure': {'vaultUri': '$_vault', 'managedIdentity': true},
        },
      });
      final pod = TomAzureKeyVaultSecretsProvider.fromConfiguration(
        config: config,
        environment: {
          'AZURE_FEDERATED_TOKEN_FILE': '/var/run/secrets/azure/tokens/t',
          'AZURE_CLIENT_ID': 'app-of-the-pod',
          'AZURE_TENANT_ID': 'contoso',
        },
      );
      final workload = pod.credential as TomAzureWorkloadIdentityCredential;
      expect(workload.clientId, 'app-of-the-pod');
      expect(workload.tenantId, 'contoso');
      expect(workload.scope, tomAzureKeyVaultScope);

      final node = TomAzureKeyVaultSecretsProvider.fromConfiguration(
        config: config,
        environment: {'AZURE_CLIENT_ID': 'user-assigned'},
      );
      expect(
        (node.credential as TomAzureManagedIdentityCredential).clientId,
        'user-assigned',
      );
    });

    test('a missing vault or credential is refused by name', () {
      expect(
        () => TomAzureKeyVaultSecretsProvider.fromConfiguration(
          config: TomSecretsConfiguration.from({}),
        ),
        _refused('secrets.azure.config.missing_vault'),
      );
      expect(
        () => TomAzureKeyVaultSecretsProvider.fromConfiguration(
          config: TomSecretsConfiguration.from({}),
          environment: {'AZURE_KEYVAULT_URL': '$_vault'},
        ),
        _refused('secrets.azure.config.missing_credentials'),
      );
    });
  });

  group('fetch', () {
    test(
      'reads the value and the version from the id, with a bearer',
      () async {
        late http.Request seen;
        final provider = TomAzureKeyVaultSecretsProvider(
          vaultUri: _vault,
          credential: TomAzureStaticTokenCredential('tok'),
          httpClient: MockClient((request) async {
            seen = request;
            return _json({
              'value': '{"password":"pw"}',
              'id': '${_vault}secrets/db/abc123',
            });
          }),
        );
        final payload = await provider.fetch(
          const TomSecretReference('azure', 'db'),
        );
        expect(seen.url.path, '/secrets/db');
        expect(seen.url.queryParameters['api-version'], '7.4');
        expect(seen.headers['authorization'], 'Bearer tok');
        expect(payload.version, 'abc123');
        expect(
          payload.valueOf(const TomSecretReference('azure', 'db', 'password')),
          'pw',
        );
      },
    );

    test('a 404 is not_found; another failure is failed', () async {
      for (final (status, key) in [
        (404, 'secrets.fetch.not_found'),
        (500, 'secrets.fetch.failed'),
      ]) {
        final provider = TomAzureKeyVaultSecretsProvider(
          vaultUri: _vault,
          credential: TomAzureStaticTokenCredential('tok'),
          httpClient: MockClient((_) async => _json({}, status)),
        );
        await expectLater(
          provider.fetch(const TomSecretReference('azure', 'db')),
          _refused(key),
        );
      }
    });

    test('a 401 drops the token and retries once with a fresh one', () async {
      var tokens = 0;
      final tokensSeen = <String?>[];
      final provider = TomAzureKeyVaultSecretsProvider(
        vaultUri: _vault,
        credential: TomAzureClientSecretCredential(
          tenantId: 't',
          clientId: 'c',
          clientSecret: 's',
        ),
        httpClient: MockClient((request) async {
          if (request.url.host == 'login.microsoftonline.com') {
            expect(request.url.path, '/t/oauth2/v2.0/token');
            expect(request.bodyFields['scope'], tomAzureKeyVaultScope);
            expect(request.bodyFields['grant_type'], 'client_credentials');
            tokens++;
            return _json({'access_token': 'tok-$tokens', 'expires_in': 3600});
          }
          tokensSeen.add(request.headers['authorization']);
          return tokensSeen.length == 1
              ? _json({}, 401)
              : _json({'value': 'v', 'id': '${_vault}secrets/db/1'});
        }),
      );
      expect(
        (await provider.fetch(const TomSecretReference('azure', 'db'))).data,
        'v',
      );
      expect(tokensSeen, ['Bearer tok-1', 'Bearer tok-2']);
    });
  });

  group('credentials', () {
    // The credentials themselves are tom_core_cloud_credentials' (its
    // azure_credentials_test.dart); here only how the provider reports them.
    test('a refused or unreachable token endpoint is token_failed', () async {
      // The credential's own failure (cloud_credentials.azure.token_failed)
      // reaches the caller as the provider's key.
      for (final client in [
        MockClient((_) async => _json({}, 400)),
        MockClient((_) async => throw const FormatException('x')),
      ]) {
        final provider = TomAzureKeyVaultSecretsProvider(
          vaultUri: Uri.parse('https://v.vault.azure.net/'),
          credential: TomAzureManagedIdentityCredential(),
          httpClient: client,
        );
        await expectLater(
          provider.fetch(const TomSecretReference('azure', 'db')),
          _refused('secrets.azure.token_failed'),
        );
      }
    });
  });
}
