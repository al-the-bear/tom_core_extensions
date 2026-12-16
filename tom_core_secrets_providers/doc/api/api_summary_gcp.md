# Tom Core Secrets Providers GCP API Reference: tom_core_secrets_providers/gcp.dart

Google Cloud KMS as a key-encryption key for Tom servers. One library,
`package:tom_core_secrets_providers/gcp.dart`.

For how it wraps, its credentials, settings and error keys, see
[gcp_kms.md](../gcp_kms.md); for the framework side (`TomKeyEncryptionKey`,
`TomKeyEncryptionKeyKinds`, `TomSecretsException`), `tom_core_secrets`'
[API summary](../../../../core/tom_core_secrets/doc/api/api_summary_secrets.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomGcpKmsKeyEncryptionKey](#tomgcpkmskeyencryptionkey)
- [Typedefs](#typedefs)

## Overview

Source: `lib/src/gcp/`.

| File | Declares |
| ---- | -------- |
| `gcp/gcp_kms_key.dart` | `TomGcpTokenSource`, `TomGcpKmsKeyEncryptionKey` |

`TomGcpKmsKeyEncryptionKey` is registered in `TomKeyEncryptionKeyKinds` as the
key kind `gcp-kms`.

## Class Hierarchy

```text
TomKeyEncryptionKey  (tom_core_secrets)
    └── TomGcpKmsKeyEncryptionKey
```

## Classes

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
