# Tom Core Secrets Providers Azure API Reference: tom_core_secrets_providers/azure.dart

Azure Key Vault as a secrets provider for Tom servers: the provider, the
credential interface its bearer token comes from, three credentials, the two
constants a Key Vault token is requested with, and a Key Vault key as a
key-encryption key for field encryption. One library,
`package:tom_core_secrets_providers/azure.dart`.

For the reference syntax, configuration, the credentials' behaviour, the Key
Vault key's settings and the error keys, see [azure_secrets.md](../azure_secrets.md);
for the framework side (`TomSecrets`, `TomSecretsProvider`, `TomSecretPayload`,
`TomSecretsException`, `TomSecretsConfiguration`, `TomKeyEncryptionKeyKinds`),
`tom_core_secrets`'
[API summary](../../../../core/tom_core_secrets/doc/api/api_summary_secrets.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomAzureKeyVaultSecretsProvider](#tomazurekeyvaultsecretsprovider)
  - [TomAzureKeyVaultKeyEncryptionKey](#tomazurekeyvaultkeyencryptionkey)
  - [TomAzureManagedHsmKeyImporter](#tomazuremanagedhsmkeyimporter)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Source: `lib/src/azure/`.

| File | Declares |
| --- | --- |
| `azure/azure_key_vault_key.dart` | `TomAzureKeyVaultKeyEncryptionKey` |
| `azure/azure_managed_hsm_key_importer.dart` | `TomAzureManagedHsmKeyImporter` |
| `azure/azure_secrets_provider.dart` | `TomAzureKeyVaultSecretsProvider` |

The provider is registered with `TomSecrets.register` and answers every
reference `secret:azure:<name>[/<version>][#<field>]`.
`TomAzureKeyVaultKeyEncryptionKey` is registered in `TomKeyEncryptionKeyKinds` as
the key kind `azure-keyvault` and reaches the vault through the provider's
`call`.

The bearer token comes from a `TomAzureCredential` of
`tom_core_cloud_credentials` — `TomAzureClientSecretCredential`,
`TomAzureWorkloadIdentityCredential`, `TomAzureManagedIdentityCredential`,
`TomAzureStaticTokenCredential`, with `tomAzureKeyVaultScope`,
`tomAzureKeyVaultResource` and `tomAzureScopeOf` — which `azure.dart`
re-exports, so a server names them through this library. They are documented
in that package's API summary (`api_summary_cloud_credentials.md`). A token
that cannot be obtained (`cloud_credentials.azure.token_failed`) reaches the
caller as `secrets.azure.token_failed`.

## Class Hierarchy

```text
TomWritableSecretsProvider  (tom_core_secrets)
    └── TomAzureKeyVaultSecretsProvider  (implements)

TomKeyEncryptionKey  (tom_core_secrets)
    └── TomAzureKeyVaultKeyEncryptionKey  (implements)

TomKeyImporter  (key_import.dart)
    └── TomAzureManagedHsmKeyImporter  (implements)
```

## Classes

### Constructors

```dart
TomAzureStaticTokenCredential(this.value)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `value` | `String` | The token. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `token` | `Future<String> token(http.Client client)` | Answers `value`. |
| `invalidate` | `void invalidate()` | Does nothing: a static token cannot be renewed. |

### TomAzureKeyVaultSecretsProvider

A `TomSecretsProvider` over the Azure Key Vault REST API.

- **Implements:** `TomWritableSecretsProvider` (from `tom_core_secrets`)

#### Constructors

```dart
TomAzureKeyVaultSecretsProvider({
  required this.vaultUri,
  required this.credential,
  this.apiVersion = '7.4',
  this.name = 'azure',
  this.writer = 'tom',
  http.Client? httpClient,
})
```

`httpClient` defaults to a `TomResilientClient` (the kernel's) over a new
`http.Client`, so every call runs under its destination's timeout, retry,
circuit-breaker and bulkhead policies; it is used for the token requests as
well and closed by `close`.

#### Factory Constructors

```dart
factory TomAzureKeyVaultSecretsProvider.fromConfiguration({
  TomSecretsConfiguration? config,
  Map<String, String>? environment,
})
```

| Factory | Description |
| --- | --- |
| `fromConfiguration` | Builds the provider from the `secrets.azure` key of `config` (the active provider when omitted): `vaultUri`, `tenantId`, `clientId`, `clientSecret`, `managedIdentity`. The first four fall back to `AZURE_KEYVAULT_URL`, `AZURE_TENANT_ID`, `AZURE_CLIENT_ID`, `AZURE_CLIENT_SECRET` in `environment` (none when omitted). `managedIdentity: true` takes `TomAzureCredential.fromEnvironment` over `environment` with `clientId` as `AZURE_CLIENT_ID` (AKS workload identity when its variables are set, else a `TomAzureManagedIdentityCredential`), else a complete service principal a `TomAzureClientSecretCredential`. Throws `secrets.azure.config.missing_vault` or `secrets.azure.config.missing_credentials`. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `configurationKey` | `String` | The configuration key the settings are read from, `secrets.azure` (a `const`). |
| `binaryContentType` | `String` | `application/octet-stream;base64`: the content type of a secret `putSecret` wrote from bytes, whose value is their base64 (a `const`). |
| `secretName` | `RegExp` | A secret name Key Vault takes: `[0-9a-zA-Z-]`, 1 to 127 characters. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `vaultUri` | `Uri` | The vault's URI, `https://<name>.vault.azure.net/`. |
| `credential` | `TomAzureCredential` | Where the bearer token comes from. |
| `apiVersion` | `String` | The Key Vault REST API version requested. |
| `name` | `String` | The provider name references use; `azure` by default. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `fetch` | `Future<TomSecretPayload> fetch(TomSecretReference reference)` | The whole secret at the reference's path (`path` below); Reads `secrets/<path>` — a name, or `name/version` — and answers its `value`, with the last segment of its `id` as the payload version. Throws `secrets.fetch.failed` for an answer without a value. |
| `call` | `Future<Map<String, Object?>> call(String method, String resource, {Map<String, Object?>? body, String? path, bool write = false})` | Calls the vault at `resource` (relative to `vaultUri`, or an absolute `nextLink`, with `api-version`) with the bearer token and answers the decoded body; with `write`, failures are `secrets.write.*` (`.denied` for 401/403). After a `401` it invalidates the token and retries once. Throws `secrets.fetch.not_found` on `404`, `secrets.fetch.failed` for an unreachable vault or any other status `>= 300`; `path` names the secret in a failure. Public so a test or a tool sets secrets through the same client. |
| `putSecret` | `Future<TomSecretWritten> putSecret(String path, Object value, {Map<String, String> labels = const {}})` | The new current version (`PUT secrets/<name>` with tags; names `[0-9a-zA-Z-]`); labels with the writer's. A `List<int>` is stored as its base64 with the content type `binaryContentType`; byte fields are refused. See [writing_secrets.md](../writing_secrets.md). |
| `deleteSecret` | `Future<bool> deleteSecret(String path)` | Deletes it; whether there was one. |
| `listSecrets` | `Future<List<TomSecretListing>> listSecrets({Map<String, String> labels = const {}, String prefix = ''})` | By labels and prefix, every page. |
| `close` | `Future<void> close()` | Closes the HTTP client. |

### TomAzureKeyVaultKeyEncryptionKey

A key-encryption key for field encryption whose key never leaves Key Vault: a
data key is wrapped with the vault's `wrapkey` and unwrapped with `unwrapkey`,
under the vault key `keyName` at `keyVersion` (or its current version), with
`algorithm`. None of the algorithms takes associated data, so what is wrapped
is a frame binding the data key's id (`framed`), and the stored wrapped key
records the key version that wrapped it — the version's length in one byte, the
version, the vault's wrapped bytes — so a key rotated in Key Vault still
unwraps older data keys. Requests go through `provider` and so use its vault
and credential.

- **Implements:** `TomKeyEncryptionKey` (from `tom_core_secrets`)

#### Constructors

```dart
TomAzureKeyVaultKeyEncryptionKey({
  required this.id,
  required this.provider,
  required this.keyName,
  this.keyVersion,
  this.algorithm = 'RSA-OAEP-256',
})
```

#### Static Constants

| Constant | Type | Value | Description |
| --- | --- | --- | --- |
| `kind` | `String` | `'azure-keyvault'` | The kind of a `fieldEncryption.keys` entry this key is built for. |
| `algorithms` | `List<String>` | `['RSA-OAEP-256', 'RSA-OAEP', 'A256KW']` | The wrapping algorithms the key accepts; `A256KW` for an AES key on a Managed HSM. |
| `dataKeyLength` | `int` | `32` | The length of a field-encryption data key. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `register` | `static void register({TomSecretsConfiguration? config, Map<String, String>? environment})` | Registers the kind `azure-keyvault` with `TomKeyEncryptionKeyKinds.register`. The entries of that kind share one `TomAzureKeyVaultSecretsProvider.fromConfiguration(config:, environment:)`, built when the first entry is. |
| `fromSettings` | `static TomAzureKeyVaultKeyEncryptionKey fromSettings(String id, Map<String, Object?> settings, {required TomAzureKeyVaultSecretsProvider provider})` | The key `id` an entry's `settings` describe, through `provider`: `keyName` (required), `keyVersion` (default the current version), `algorithm` (default `RSA-OAEP-256`). Throws `secrets.kek.config.invalid` without a `keyName` or for an algorithm not in `algorithms`. |
| `framed` | `static Uint8List framed(List<int> dataKey, String keyId)` | What is wrapped for `dataKey` of `keyId`: the id's length in one byte, the id's UTF-8 bytes, the data key, zero-padded to a multiple of eight bytes. Throws `secrets.kek.failed` for an id longer than 255 bytes. |
| `unframed` | `static List<int>? unframed(List<int> frame, String keyId, int keyLength)` | The data key, `keyLength` bytes, that `frame` holds for `keyId`; `null` when the frame records another id or is too short. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The key's id, recorded with every data key it wraps. |
| `provider` | `TomAzureKeyVaultSecretsProvider` | The Key Vault secrets provider requests go through. |
| `keyName` | `String` | The vault key that wraps. |
| `keyVersion` | `String?` | The key version that wraps; `null` for the key's current version, read from the vault once. |
| `algorithm` | `String` | The wrapping algorithm. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `wrap` | `Future<List<int>> wrap(List<int> dataKey, {required String keyId})` | `POST keys/<keyName>/<version>/wrapkey` with the frame of `dataKey` and `keyId`; answers the version's length in one byte, the version and the wrapped bytes. |
| `unwrap` | `Future<List<int>> unwrap(List<int> wrapped, {required String keyId})` | `POST keys/<keyName>/<version>/unwrapkey` under the version `wrapped` records; answers the data key. Throws `secrets.kek.failed` for a wrapped key that names no version or whose frame records another id. |

Both throw `secrets.kek.failed` when the vault cannot be reached or refuses.

### TomAzureManagedHsmKeyImporter

A `TomKeyImporter` into Azure Key Vault Managed HSM by its "bring your own key"
import: the material is wrapped in memory for the key-exchange key `kekName`
(an `RSA-HSM` key with the operation `import`) with `CKM_RSA_AES_KEY_WRAP` —
RSA-OAEP SHA-1, as the BYOK specification prescribes, and AES-KWP — put into a
BYOK blob (`schema_version` `1.0.0`, header `kid` / `dir` /
`CKM_RSA_AES_KEY_WRAP`) and imported with `PUT keys/<name>` (`key_hsm`,
`oct-HSM`, `RSA-HSM` or `EC-HSM`). The requests go through `hsm`'s client and
its Entra ID credential. Only a Managed HSM imports AES keys this way; the
JSON Web Key import in clear is not used. It also re-exports `key_import.dart`: `TomKeyImporter`, `TomImportKeyType`, `TomImportedKey`, `TomTenantKeyGeneration`, `TomGeneratedTenantKey` ([API](api_summary_key_import.md)).

- **Implements:** `TomKeyImporter`

#### Constructors

```dart
TomAzureManagedHsmKeyImporter({required this.hsm, required this.kekName})
```

#### Static Constants

| Constant | Type | Value | Description |
| --- | --- | --- | --- |
| `generator` | `String` | `'Tom tom_core_secrets_providers'` | What the BYOK blob names as its maker. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `hsm` | `TomAzureKeyVaultSecretsProvider` | The client of the HSM (its `vaultUri` the HSM's URI). |
| `kekName` | `String` | The key-exchange key the material is wrapped for. |
| `service` | `String` | `azure-managed-hsm`. |
| `supportedTypes` | `Set<TomImportKeyType>` | Every type. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `importKey` | `Future<TomImportedKey> importKey(String name, TomProtectedValue material, {TomImportKeyType? type})` | Imports `material` as the key `name`; answers its `kid` and version. Throws `secrets.key_import.failed` when the key-exchange key is no RSA key, the provider's `secrets.write.*` / `secrets.fetch.*` when the HSM refuses. |

## Global Functions and Constants

None. `tomAzureKeyVaultScope` and `tomAzureKeyVaultResource` are
`tom_core_cloud_credentials`', re-exported.
