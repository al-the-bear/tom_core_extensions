# Tom Core Secrets Providers GCP API Reference: tom_core_secrets_providers/gcp.dart

Google Cloud Secret Manager as a secrets provider (writable), and Google Cloud
KMS as a key-encryption key, for Tom servers. One library,
`package:tom_core_secrets_providers/gcp.dart`.

For how it wraps, its credentials, settings and error keys, see
[gcp_kms.md](../gcp_kms.md); for the framework side (`TomKeyEncryptionKey`,
`TomKeyEncryptionKeyKinds`, `TomSecretsException`), `tom_core_secrets`'
[API summary](../../../../core/tom_core_secrets/doc/api/api_summary_secrets.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomGcpSecretManagerProvider](#tomgcpsecretmanagerprovider)
  - [TomGcpKmsKeyEncryptionKey](#tomgcpkmskeyencryptionkey)
  - [TomGcpKmsKeyImporter](#tomgcpkmskeyimporter)
- [Typedefs](#typedefs)

## Overview

Source: `lib/src/gcp/`.

| File | Declares |
| --- | --- |
| `gcp/gcp_kms_key.dart` | `TomGcpTokenSource`, `TomGcpKmsKeyEncryptionKey` |
| `gcp/gcp_kms_key_importer.dart` | `TomGcpKmsKeyImporter` |
| `gcp/gcp_secret_manager_provider.dart` | `TomGcpSecretManagerProvider` |

`TomGcpKmsKeyEncryptionKey` is registered in `TomKeyEncryptionKeyKinds` as the
key kind `gcp-kms`.

## Class Hierarchy

```text
TomWritableSecretsProvider  (tom_core_secrets)
    └── TomGcpSecretManagerProvider  (implements)

TomKeyEncryptionKey  (tom_core_secrets)
    └── TomGcpKmsKeyEncryptionKey

TomKeyImporter  (key_import.dart)
    └── TomGcpKmsKeyImporter  (implements)
```

## Classes

### TomGcpSecretManagerProvider

A `TomSecretsProvider` over Google Cloud Secret Manager: references
`secret:gcp:<secret>[/<version>][#<field>]` (`latest` unless a version is
named). Guide: [gcp_secret_manager.md](../gcp_secret_manager.md).

- **Implements:** `TomWritableSecretsProvider` (from `tom_core_secrets`)

```dart
TomGcpSecretManagerProvider({
  required this.project,
  required this.token,
  Uri? endpoint,
  this.name = 'gcp',
  this.writer = 'tom',
  http.Client? httpClient,
})
factory TomGcpSecretManagerProvider.fromConfiguration({
  TomSecretsConfiguration? config,
  Map<String, String>? environment,
})
```

| Member | Signature | Description |
| --- | --- | --- |
| `configurationKey` · `defaultEndpoint` | static | `secrets.gcp`; `https://secretmanager.googleapis.com/`. |
| `labelKey` · `labelValue` · `secretId` | `static final RegExp` | What Secret Manager takes. |
| `project` · `token` · `endpoint` · `name` · `writer` | | The settings. |
| `fetch` | `Future<TomSecretPayload> fetch(TomSecretReference reference)` | `versions/<v>:access`, the payload as UTF-8 text, the version's number; `secrets.gcp.binary_not_text` otherwise. |
| `call` | `Future<Map<String, Object?>> call(String method, String resource, {Map<String, String> query, Map<String, Object?>? body, String? path, bool write = false})` | A Secret Manager request; failures keyed for a read or a write (`.denied` for 401/403). |
| `putSecret` | `Future<TomSecretWritten> putSecret(String path, Object value, {Map<String, String> labels = const {}})` | The new current version (`addVersion`, after creating the secret or setting its labels); labels with the writer's. Text and fields as UTF-8, a `List<int>` as the payload's bytes; byte fields are refused. See [writing_secrets.md](../writing_secrets.md). |
| `deleteSecret` | `Future<bool> deleteSecret(String path)` | Deletes it; whether there was one. |
| `listSecrets` | `Future<List<TomSecretListing>> listSecrets({Map<String, String> labels = const {}, String prefix = ''})` | By labels and prefix, every page. |
| `close` | `Future<void> close()` | Closes the HTTP client. |

### TomGcpKmsKeyEncryptionKey

A key-encryption key whose key never leaves Google Cloud KMS: `encrypt` and
`decrypt` of a symmetric crypto key through the REST API, the data key's id
bound as the additional authenticated data, a bearer token from a
`TomGcpTokenSource` asked before every call.

#### Constructors

```dart
TomGcpKmsKeyEncryptionKey({
  required String id,
  required String keyName,
  required TomGcpTokenSource token,
  Uri? endpoint,
  http.Client? httpClient,
})
```

Throws `secrets.kek.config.invalid` when `keyName` is not a crypto key's
resource name (`projects/<p>/locations/<l>/keyRings/<r>/cryptoKeys/<k>`).

#### Static Members

| Member | Description |
| --- | --- |
| `kind` | `'gcp-kms'`, the `fieldEncryption.keys` kind. |
| `defaultEndpoint` | `https://cloudkms.googleapis.com/`. |
| `keyNamePattern` | The crypto key resource name's pattern. |
| `register({environment})` | Registers the kind, its token from the metadata server (`TomGoogleMetadataCredential`). |
| `fromSettings(id, settings, {environment, token})` | The key a `fieldEncryption.keys` entry describes (`keyName` required, `endpoint`); `token` replaces the metadata server's token. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The key's id, as the keyring records it (override). |
| `keyName` | `String` | The crypto key that wraps. |
| `token` | `TomGcpTokenSource` | Where the bearer token comes from. |
| `endpoint` | `Uri` | The Cloud KMS endpoint. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `wrap` | `Future<List<int>> wrap(List<int> dataKey, {required String keyId})` | *(override)* `encrypt` with the id as the associated data; answers the ciphertext. |
| `unwrap` | `Future<List<int>> unwrap(List<int> wrapped, {required String keyId})` | *(override)* `decrypt` with the id as the associated data; another id is refused by Cloud KMS. |
| `call` | `Future<Map<String, Object?>> call(String method, Map<String, Object?> request)` | One call of the crypto key's `method`; throws `secrets.kek.failed` for anything but a success, with the status and Google's message. |
| `close` | `Future<void> close()` | Closes the HTTP client. |

### TomGcpKmsKeyImporter

A `TomKeyImporter` into Google Cloud KMS under `keyRing`
(`projects/<p>/locations/<l>/keyRings/<r>`): an import job
`tom-import-<name>` with `RSA_OAEP_3072_SHA256_AES_256`, waited for until it is
`ACTIVE`; a crypto key `<name>` without a first version (`importOnly`); the
material, wrapped in memory for the job's public key, imported as its version
(`cryptoKeyVersions:import`, field `wrappedKey`). Requests carry a bearer token
from `token`. It also re-exports `key_import.dart`: `TomKeyImporter`, `TomImportKeyType`, `TomImportedKey`, `TomTenantKeyGeneration`, `TomGeneratedTenantKey` ([API](api_summary_key_import.md)).

- **Implements:** `TomKeyImporter`

#### Constructors

```dart
TomGcpKmsKeyImporter({
  required this.keyRing,
  required this.token,
  this.protectionLevel = 'SOFTWARE',
  Uri? endpoint,
  http.Client? httpClient,
  this.pollInterval = const Duration(seconds: 2),
  this.activationTimeout = const Duration(minutes: 5),
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keyRing` | `String` | The key ring the keys are created in. |
| `token` | `TomGcpTokenSource` | Where the bearer token comes from, asked for every request. |
| `protectionLevel` | `String` | `SOFTWARE` or `HSM`. |
| `endpoint` | `Uri` | The Cloud KMS endpoint. |
| `pollInterval` | `Duration` | How often a pending import job is looked at. |
| `activationTimeout` | `Duration` | How long an import job may take to become active. |
| `service` | `String` | `gcp-kms`. |
| `supportedTypes` | `Set<TomImportKeyType>` | Every type. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `importKey` | `Future<TomImportedKey> importKey(String name, TomProtectedValue material, {TomImportKeyType? type})` | Imports `material` as the crypto key `name` (`GOOGLE_SYMMETRIC_ENCRYPTION`, `RSA_SIGN_PSS_<bits>_SHA256`, `EC_SIGN_P256_SHA256`, `EC_SIGN_P384_SHA384`); answers its resource name and version. Throws `secrets.key_import.failed` for a job that does not become active, a refusal or an unreachable endpoint. |
| `call` | `Future<Map<String, Object?>> call(String method, String resource, {Map<String, String>? query, Map<String, Object?>? body})` | Calls `v1/<resource>` with the bearer token — for a test or a tool. |
| `close` | `Future<void> close()` | Closes the HTTP client. |

## Typedefs

| Typedef | Definition | Description |
| --- | --- | --- |
| `TomGcpTokenSource` | `Future<String> Function()` | An OAuth 2.0 access token for Google Cloud, asked before each request. |
