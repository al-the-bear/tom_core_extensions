# Tom Core Secrets Providers AWS API Reference: tom_core_secrets_providers/aws.dart

AWS Secrets Manager and Systems Manager Parameter Store as secrets providers
for Tom servers — both writable — and AWS KMS as a key-encryption key for field
encryption. One
library, `package:tom_core_secrets_providers/aws.dart`.

For the reference syntax, configuration, credentials, signing, the KMS key's
settings and the error keys, see [aws_secrets.md](../aws_secrets.md);
for the framework side (`TomSecrets`, `TomSecretsProvider`, `TomSecretPayload`,
`TomSecretsException`, `TomSecretsConfiguration`, `TomKeyEncryptionKeyKinds`),
`tom_core_secrets`'
[API summary](../../../../core/tom_core_secrets/doc/api/api_summary_secrets.md);
for `TomAwsCredentials`, `TomAwsCredentialsSource` and `TomAwsV4Signer`,
`tom_core_cloud_credentials`'
[API summary](../../../../core/tom_core_cloud_credentials/doc/api/api_summary_cloud_credentials.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomAwsSecretsProvider](#tomawssecretsprovider)
  - [TomAwsParameterStoreProvider](#tomawsparameterstoreprovider)
  - [TomAwsKmsKeyEncryptionKey](#tomawskmskeyencryptionkey)
  - [TomAwsKmsKeyImporter](#tomawskmskeyimporter)

## Overview

Source: `lib/src/aws/`.

| File | Declares |
| --- | --- |
| `aws/aws_secrets_provider.dart` | `TomAwsSecretsProvider` |
| `aws/aws_parameter_store_provider.dart` | `TomAwsParameterStoreProvider` |
| `aws/aws_json_api.dart` | the JSON 1.1 call both providers share (internal, not exported) |
| `aws/aws_kms_key.dart` | `TomAwsKmsKeyEncryptionKey` |
| `aws/aws_kms_key_importer.dart` | `TomAwsKmsKeyImporter` |

The provider is registered with `TomSecrets.register` and answers every
reference `secret:aws:<secret name or ARN>[#<field>]`. Requests are signed with
`tom_core_cloud_credentials`' `TomAwsV4Signer`; `TomAwsCredentials` and the
credentials source `TomAwsCredentialsSource` are that package's types.
`TomAwsKmsKeyEncryptionKey` is registered in `TomKeyEncryptionKeyKinds` as the
key kind `aws-kms` and signs its KMS calls the same way, with the provider's
credentials.

## Class Hierarchy

```text
TomWritableSecretsProvider  (tom_core_secrets)
    ├── TomAwsSecretsProvider  (implements)
    └── TomAwsParameterStoreProvider  (implements)

TomKeyEncryptionKey  (tom_core_secrets)
    └── TomAwsKmsKeyEncryptionKey  (implements)

TomKeyImporter  (key_import.dart)
    └── TomAwsKmsKeyImporter  (implements)
```

## Classes

### TomAwsSecretsProvider

A `TomSecretsProvider` over AWS Secrets Manager.

- **Implements:** `TomWritableSecretsProvider` (from `tom_core_secrets`)

#### Constructors

```dart
TomAwsSecretsProvider({
  required this.region,
  required this.credentials,
  Uri? endpoint,
  this.name = 'aws',
  this.writer = 'tom',
  this.recoveryWindowDays,
  http.Client? httpClient,
  DateTime Function()? clock,
})
```

`endpoint` defaults to `https://secretsmanager.<region>.amazonaws.com/`;
`httpClient` to a `TomResilientClient` (the kernel's) over a new `http.Client`,
so every call runs under the endpoint's timeout, circuit breaker and bulkhead,
closed by `close`; `clock` to
`DateTime.now`, the signing time.

#### Factory Constructors

```dart
factory TomAwsSecretsProvider.fromConfiguration({
  TomSecretsConfiguration? config,
  Map<String, String>? environment,
})
```

| Factory | Description |
| --- | --- |
| `fromConfiguration` | Builds the provider from the `secrets.aws` key of `config` (the active provider when omitted): `region`, `accessKeyId`, `secretAccessKey`, `sessionToken`, `endpoint`. Each falls back to `AWS_REGION` then `AWS_DEFAULT_REGION`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `AWS_ENDPOINT_URL_SECRETS_MANAGER` in `environment` (none when omitted). The credentials source answers one fixed `TomAwsCredentials`. Throws `secrets.aws.config.missing_region` or `secrets.aws.config.missing_credentials`. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `configurationKey` | `String` | The configuration key the settings are read from, `secrets.aws` (a `const`). |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `region` | `String` | The region the secrets live in, and the signature's region. |
| `credentials` | `TomAwsCredentialsSource` | Where each request's credentials come from. |
| `endpoint` | `Uri` | The Secrets Manager endpoint. |
| `name` | `String` | The provider name references use; `aws` by default. |
| `writer` | `String` | Who it writes as (the `tom-writer` tag). |
| `recoveryWindowDays` | `int?` | How long a deleted secret stays recoverable; `null` deletes at once. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `fetch` | `Future<TomSecretPayload> fetch(TomSecretReference reference)` | The whole secret at the reference's path (`path` below); `GetSecretValue` for the secret id `path`: the `SecretString`, else the `SecretBinary` decoded as UTF-8, with the `VersionId` as the payload version. Throws `secrets.aws.binary_not_text` for a binary that is not text, `secrets.fetch.failed` for an answer with neither. |
| `call` | `Future<Map<String, Object?>> call(String action, Map<String, Object?> request, {String? path, bool write = false})` | Calls the Secrets Manager action `action` with `request`, signed with SigV4, and answers the decoded body. `path` names the secret in a failure. Throws `secrets.fetch.not_found` for a `ResourceNotFoundException`, `secrets.fetch.failed` for an unreachable endpoint or any other status `>= 300`, carrying AWS's error type and message; with `write`, `secrets.write.not_found`, `.denied` (`AccessDeniedException`, 403) and `.failed`. Public so a test or a tool administers secrets through the same signed client. |
| `putSecret` | `Future<TomSecretWritten> putSecret(String path, Object value, {Map<String, String> labels = const {}})` | The new current version (`PutSecretValue`, or `CreateSecret` with tags; tags kept in step); labels with the writer's. Text and fields are its `SecretString`, a `List<int>` its `SecretBinary`; byte fields are refused. See [writing_secrets.md](../writing_secrets.md). |
| `deleteSecret` | `Future<bool> deleteSecret(String path)` | Deletes it; whether there was one. |
| `listSecrets` | `Future<List<TomSecretListing>> listSecrets({Map<String, String> labels = const {}, String prefix = ''})` | By labels and prefix, every page. |

| `close` | `Future<void> close()` | Closes the HTTP client. |

### TomAwsParameterStoreProvider

A `TomSecretsProvider` over Systems Manager Parameter Store: references
`secret:ssm:<parameter name>[#<field>]`, read with decryption; written as
`SecureString`.

- **Implements:** `TomWritableSecretsProvider` (from `tom_core_secrets`)

```dart
TomAwsParameterStoreProvider({
  required this.region,
  required this.credentials,
  Uri? endpoint,
  this.name = 'ssm',
  this.writer = 'tom',
  this.kmsKeyId,
  http.Client? httpClient,
  DateTime Function()? clock,
})
factory TomAwsParameterStoreProvider.fromConfiguration({
  TomSecretsConfiguration? config,
  Map<String, String>? environment,
})
```

`endpoint` defaults to `https://ssm.<region>.amazonaws.com/`.
`fromConfiguration` reads `secrets.ssm` (`region`, `accessKeyId`,
`secretAccessKey`, `sessionToken`, `endpoint`), falling back to `AWS_REGION` /
`AWS_DEFAULT_REGION`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`,
`AWS_SESSION_TOKEN`, `AWS_ENDPOINT_URL_SSM`; throws
`secrets.ssm.config.missing_region` or `.missing_credentials`.

| Member | Signature | Description |
| --- | --- | --- |
| `configurationKey` | `static const String` | `secrets.ssm`. |
| `region` · `credentials` · `endpoint` · `name` · `writer` | | As for `TomAwsSecretsProvider`. |
| `kmsKeyId` | `String?` | The KMS key a written `SecureString` is encrypted with; `null`: `aws/ssm`. |
| `fetch` | `Future<TomSecretPayload> fetch(TomSecretReference reference)` | `GetParameter` with decryption; the version is the parameter's version number. |
| `call` | `Future<Map<String, Object?>> call(String action, Map<String, Object?> request, {String? path, bool write = false})` | The `AmazonSSM.<action>` call, keyed as `TomAwsSecretsProvider.call`. |
| `putSecret` | `Future<TomSecretWritten> putSecret(String path, Object value, {Map<String, String> labels = const {}})` | The new current version (`PutParameter` as `SecureString`; tags kept in step); labels with the writer's. Bytes are refused: a parameter holds text. See [writing_secrets.md](../writing_secrets.md). |
| `deleteSecret` | `Future<bool> deleteSecret(String path)` | Deletes it; whether there was one. |
| `listSecrets` | `Future<List<TomSecretListing>> listSecrets({Map<String, String> labels = const {}, String prefix = ''})` | By labels and prefix, every page. |
| `close` | `Future<void> close()` | Closes the HTTP client. |

### TomAwsKmsKeyEncryptionKey

A key-encryption key for field encryption whose key never leaves AWS KMS: a
data key is wrapped with KMS `Encrypt` and unwrapped with `Decrypt` (the
`TrentService` JSON 1.1 API), signed with `TomAwsV4Signer` for the service
`kms`, under the encryption context `{"tom-data-key": <data key id>}`.

- **Implements:** `TomKeyEncryptionKey` (from `tom_core_secrets`)

#### Constructors

```dart
TomAwsKmsKeyEncryptionKey({
  required this.id,
  required this.kmsKeyId,
  required this.region,
  required this.credentials,
  Uri? endpoint,
  http.Client? httpClient,
  DateTime Function()? clock,
})
```

`endpoint` defaults to `https://kms.<region>.amazonaws.com/`; `httpClient` to a
`TomResilientClient` over a new `http.Client`, closed by `close`; `clock` to
`DateTime.now`, the signing time.

#### Static Constants

| Constant | Type | Value | Description |
| --- | --- | --- | --- |
| `kind` | `String` | `'aws-kms'` | The kind of a `fieldEncryption.keys` entry this key is built for. |
| `contextKey` | `String` | `'tom-data-key'` | The encryption-context key the data key's id is bound under. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `register` | `static void register({TomSecretsConfiguration? config, Map<String, String>? environment})` | Registers the kind `aws-kms` with `TomKeyEncryptionKeyKinds.register`; each entry of that kind is built by `fromSettings` with `config` and `environment`. |
| `fromSettings` | `static TomAwsKmsKeyEncryptionKey fromSettings(String id, Map<String, Object?> settings, {TomSecretsConfiguration? config, Map<String, String>? environment})` | The key `id` an entry's `settings` describe: `kmsKeyId` (required), `region` (default the provider's), `endpoint` (default `AWS_ENDPOINT_URL_KMS` in `environment`, else the regional endpoint). The region and credentials come from `TomAwsSecretsProvider.fromConfiguration(config:, environment:)`. Throws `secrets.kek.config.invalid` without a `kmsKeyId`, and the provider's own refusals without a region or credentials. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The key's id, recorded with every data key it wraps. |
| `kmsKeyId` | `String` | The KMS key that wraps: a key id, an ARN or an alias. |
| `region` | `String` | The region the KMS key lives in. |
| `credentials` | `TomAwsCredentialsSource` | Where the credentials come from, asked for every request. |
| `endpoint` | `Uri` | The KMS endpoint. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `wrap` | `Future<List<int>> wrap(List<int> dataKey, {required String keyId})` | KMS `Encrypt` of `dataKey` under `kmsKeyId` with the encryption context of `keyId`; answers the `CiphertextBlob`. |
| `unwrap` | `Future<List<int>> unwrap(List<int> wrapped, {required String keyId})` | KMS `Decrypt` of `wrapped` with the encryption context of `keyId`; answers the `Plaintext`. A key wrapped for another id is refused by KMS, `secrets.kek.failed`. |
| `call` | `Future<Map<String, Object?>> call(String action, Map<String, Object?> request)` | Calls the KMS action `action` (`x-amz-target: TrentService.<action>`) with `request`, signed with SigV4, and answers the decoded body. Throws `secrets.kek.failed` for an unreachable endpoint or any status `>= 300`, carrying KMS's error type and message. Public so a test or a tool administers keys through the same signed client. |
| `close` | `Future<void> close()` | Closes the HTTP client. |

### TomAwsKmsKeyImporter

A `TomKeyImporter` into AWS KMS: `CreateKey` (origin `EXTERNAL`; `SYMMETRIC_DEFAULT`
for encryption, or `RSA_*` / `ECC_NIST_*` for signing), `GetParametersForImport`
(an RSA 3072 wrapping key and an import token), `ImportKeyMaterial` with the
material wrapped in memory (not expiring), and `CreateAlias` `alias/<name>`;
requests signed with SigV4 and the credentials of a `TomAwsCredentialsSource`. It also re-exports `key_import.dart`: `TomKeyImporter`, `TomImportKeyType`, `TomImportedKey`, `TomTenantKeyGeneration`, `TomGeneratedTenantKey` ([API](api_summary_key_import.md)).

- **Implements:** `TomKeyImporter`

#### Constructors

```dart
TomAwsKmsKeyImporter({
  required String region,
  required TomAwsCredentialsSource credentials,
  Uri? endpoint,
  http.Client? httpClient,
  DateTime Function()? clock,
  this.wrappingAlgorithm = rsaAesKeyWrapSha256,
})
```

#### Static Constants

| Constant | Type | Value | Description |
| --- | --- | --- | --- |
| `rsaAesKeyWrapSha256` | `String` | `'RSA_AES_KEY_WRAP_SHA_256'` | RSA-OAEP of an AES key, then AES-KWP; every key type. |
| `rsaesOaepSha256` | `String` | `'RSAES_OAEP_SHA_256'` | The material encrypted with RSA-OAEP; AES and EC keys only. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `wrappingAlgorithm` | `String` | The import form. |
| `service` | `String` | `aws-kms`. |
| `supportedTypes` | `Set<TomImportKeyType>` | Every type. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `importKey` | `Future<TomImportedKey> importKey(String name, TomProtectedValue material, {TomImportKeyType? type})` | Imports `material` as a new KMS key with the alias `alias/<name>`; answers its ARN. Throws `secrets.key_import.unsupported_key` for an RSA key in the direct form (before any request), `secrets.key_import.failed` for an answer without a key or wrapping key, `secrets.write.*` when KMS refuses. |
| `call` | `Future<Map<String, Object?>> call(String action, Map<String, Object?> request)` | Calls the KMS action `action` through the same signed client — for a test or a tool. |
