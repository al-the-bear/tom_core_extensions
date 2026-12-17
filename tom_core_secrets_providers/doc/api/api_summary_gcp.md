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
- [Typedefs](#typedefs)

## Overview

Source: `lib/src/gcp/`.

| File | Declares |
| ---- | -------- |
| `gcp/gcp_kms_key.dart` | `TomGcpTokenSource`, `TomGcpKmsKeyEncryptionKey` |
| `gcp/gcp_secret_manager_provider.dart` | `TomGcpSecretManagerProvider` |

`TomGcpKmsKeyEncryptionKey` is registered in `TomKeyEncryptionKeyKinds` as the
key kind `gcp-kms`.

## Class Hierarchy

```text
TomWritableSecretsProvider  (tom_core_secrets)
    └── TomGcpSecretManagerProvider  (implements)

TomKeyEncryptionKey  (tom_core_secrets)
    └── TomGcpKmsKeyEncryptionKey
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
| ------ | --------- | ----------- |
| `configurationKey` · `defaultEndpoint` | static | `secrets.gcp`; `https://secretmanager.googleapis.com/`. |
| `labelKey` · `labelValue` · `secretId` | `static final RegExp` | What Secret Manager takes. |
| `project` · `token` · `endpoint` · `name` · `writer` | | The settings. |
| `fetch` | `Future<TomSecretPayload> fetch(TomSecretReference reference)` | `versions/<v>:access`, the payload as UTF-8 text, the version's number; `secrets.gcp.binary_not_text` otherwise. |
| `call` | `Future<Map<String, Object?>> call(String method, String resource, {Map<String, String> query, Map<String, Object?>? body, String? path, bool write = false})` | A Secret Manager request; failures keyed for a read or a write (`.denied` for 401/403). |
| `putSecret` | `Future<TomSecretWritten> putSecret(String path, Object value, {Map<String, String> labels = const {}})` | The new current version (`addVersion`, after creating the secret or setting its labels); labels with the writer's. See [writing_secrets.md](../writing_secrets.md). |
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
| ------ | ----------- |
| `kind` | `'gcp-kms'`, the `fieldEncryption.keys` kind. |
| `defaultEndpoint` | `https://cloudkms.googleapis.com/`. |
| `keyNamePattern` | The crypto key resource name's pattern. |
| `register({environment})` | Registers the kind, its token from the metadata server (`TomGoogleMetadataCredential`). |
| `fromSettings(id, settings, {environment, token})` | The key a `fieldEncryption.keys` entry describes (`keyName` required, `endpoint`); `token` replaces the metadata server's token. |

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `id` | `String` | The key's id, as the keyring records it (override). |
| `keyName` | `String` | The crypto key that wraps. |
| `token` | `TomGcpTokenSource` | Where the bearer token comes from. |
| `endpoint` | `Uri` | The Cloud KMS endpoint. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `wrap` | `Future<List<int>> wrap(List<int> dataKey, {required String keyId})` | *(override)* `encrypt` with the id as the associated data; answers the ciphertext. |
| `unwrap` | `Future<List<int>> unwrap(List<int> wrapped, {required String keyId})` | *(override)* `decrypt` with the id as the associated data; another id is refused by Cloud KMS. |
| `call` | `Future<Map<String, Object?>> call(String method, Map<String, Object?> request)` | One call of the crypto key's `method`; throws `secrets.kek.failed` for anything but a success, with the status and Google's message. |
| `close` | `Future<void> close()` | Closes the HTTP client. |

## Typedefs

| Typedef | Definition | Description |
| ------- | ---------- | ----------- |
| `TomGcpTokenSource` | `Future<String> Function()` | An OAuth 2.0 access token for Google Cloud, asked before each request. |
