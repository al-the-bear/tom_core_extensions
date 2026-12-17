/// Azure Key Vault, read over its REST API with a Microsoft Entra ID token.
///
/// A reference names the secret, and optionally its version:
/// `secret:azure:db-password` reads the current version, and
/// `secret:azure:db-password/<version>` a fixed one. A secret whose value is a
/// JSON object can be read a field at a time: `secret:azure:db#password`.
///
/// The token comes from a [TomAzureCredential] of
/// `tom_core_cloud_credentials` (re-exported by `azure.dart`):
///
///  * [TomAzureClientSecretCredential] — a service principal's client id and
///    secret, exchanged at Entra ID's token endpoint;
///  * [TomAzureManagedIdentityCredential] — the identity of the VM, container
///    or App Service the server runs on, from the platform's local endpoint;
///  * [TomAzureStaticTokenCredential] — a token obtained elsewhere.
///
/// A token is reused until five minutes before it expires, and a `401` from
/// Key Vault drops it and retries once with a fresh one. A token that cannot
/// be obtained is `secrets.azure.token_failed`.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

/// A [TomSecretsProvider] over Azure Key Vault.
class TomAzureKeyVaultSecretsProvider implements TomSecretsProvider {
  /// The configuration key the provider's settings are read from.
  static const String configurationKey = 'secrets.azure';

  /// A provider reading the vault at [vaultUri] with [credential], registered
  /// as [name].
  TomAzureKeyVaultSecretsProvider({
    required this.vaultUri,
    required this.credential,
    this.apiVersion = '7.4',
    this.name = 'azure',
    http.Client? httpClient,
  }) : _http = httpClient ?? TomResilientClient(http.Client());

  /// Builds a provider from the `secrets.azure` configuration key, falling
  /// back to the variables Azure's SDKs read:
  ///
  /// ```yaml
  /// secrets:
  ///   azure:
  ///     vaultUri: https://my-vault.vault.azure.net/   # or AZURE_KEYVAULT_URL
  ///     tenantId: ...         # or AZURE_TENANT_ID   } a service principal
  ///     clientId: ...         # or AZURE_CLIENT_ID   }
  ///     clientSecret: ...     # or AZURE_CLIENT_SECRET }
  ///     managedIdentity: true # the host's identity instead
  /// ```
  factory TomAzureKeyVaultSecretsProvider.fromConfiguration({
    TomSecretsConfiguration? config,
    Map<String, String>? environment,
  }) {
    final provider = config ?? TomSecretsConfiguration.current;
    final env = environment ?? const {};
    final secrets = provider.exists('secrets') ? provider.get('secrets') : null;
    final raw = secrets is Map ? secrets['azure'] : null;
    final settings = raw is Map ? raw : const {};
    String? setting(String key, String variable) {
      final value = settings[key] ?? env[variable];
      return value == null || '$value'.isEmpty ? null : '$value';
    }

    final vault = setting('vaultUri', 'AZURE_KEYVAULT_URL');
    if (vault == null) {
      throw TomSecretsException(
        'secrets.azure.config.missing_vault',
        "The Azure secrets provider needs a vault: 'secrets.azure.vaultUri' "
            'or AZURE_KEYVAULT_URL.',
      );
    }
    final tenant = setting('tenantId', 'AZURE_TENANT_ID');
    final clientId = setting('clientId', 'AZURE_CLIENT_ID');
    final secret = setting('clientSecret', 'AZURE_CLIENT_SECRET');
    final TomAzureCredential credential;
    if (settings['managedIdentity'] == true) {
      credential = TomAzureManagedIdentityCredential(
        clientId: clientId,
        environment: env,
      );
    } else if (tenant != null && clientId != null && secret != null) {
      credential = TomAzureClientSecretCredential(
        tenantId: tenant,
        clientId: clientId,
        clientSecret: secret,
      );
    } else {
      throw TomSecretsException(
        'secrets.azure.config.missing_credentials',
        'The Azure secrets provider needs a service principal (tenantId, '
            'clientId, clientSecret) or managedIdentity: true.',
      );
    }
    return TomAzureKeyVaultSecretsProvider(
      vaultUri: Uri.parse(vault),
      credential: credential,
    );
  }

  /// The vault's URI.
  final Uri vaultUri;

  /// Where the bearer token comes from.
  final TomAzureCredential credential;

  /// The Key Vault REST API version requested.
  final String apiVersion;

  @override
  final String name;

  final http.Client _http;

  @override
  Future<TomSecretPayload> fetch(TomSecretReference reference) async {
    final path = reference.path;
    final body = await call('GET', 'secrets/$path', path: path);
    final value = body['value'];
    if (value is! String) {
      throw TomSecretsException(
        'secrets.fetch.failed',
        'Key Vault answered $path without a value.',
        parameters: {'provider': name, 'path': path},
      );
    }
    final id = body['id'];
    return TomSecretPayload(
      value,
      version: id is String ? id.substring(id.lastIndexOf('/') + 1) : null,
    );
  }

  /// Calls the vault's REST API at [resource] and answers the decoded body.
  /// Public so a test or a tool can set secrets through the same client.
  Future<Map<String, Object?>> call(
    String method,
    String resource, {
    Map<String, Object?>? body,
    String? path,
  }) async {
    for (var attempt = 0; ; attempt++) {
      final uri = vaultUri
          .resolve(resource)
          .replace(queryParameters: {'api-version': apiVersion});
      final String token;
      try {
        token = await credential.token(_http);
      } on TomCloudCredentialException catch (e) {
        throw TomSecretsException(
          'secrets.azure.token_failed',
          'The Key Vault token could not be obtained: $e',
          parameters: {'provider': name, 'status': ?e.statusCode},
          rootException: e,
        );
      }
      final request = http.Request(method, uri)
        ..headers['authorization'] = 'Bearer $token'
        ..headers['accept'] = 'application/json';
      if (body != null) {
        request.headers['content-type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final http.Response response;
      try {
        response = await http.Response.fromStream(await _http.send(request));
      } on Object catch (e) {
        throw TomSecretsException(
          'secrets.fetch.failed',
          'Key Vault at $vaultUri could not be reached: $e',
          parameters: {'provider': name, 'path': ?path},
          rootException: e,
        );
      }
      if (response.statusCode == 401 && attempt == 0) {
        credential.invalidate();
        continue;
      }
      if (response.statusCode == 404) {
        throw TomSecretsException(
          'secrets.fetch.not_found',
          'Key Vault holds no secret ${path ?? resource}.',
          parameters: {'provider': name, 'path': ?path},
        );
      }
      if (response.statusCode >= 300) {
        throw TomSecretsException(
          'secrets.fetch.failed',
          'Key Vault answered ${path ?? resource} with '
              '${response.statusCode}.',
          parameters: {
            'provider': name,
            'path': ?path,
            'status': response.statusCode,
          },
        );
      }
      return response.body.isEmpty
          ? const {}
          : (jsonDecode(response.body) as Map).cast<String, Object?>();
    }
  }

  @override
  Future<void> close() async => _http.close();
}
