# Tom Core Secrets Providers Key Import API Reference: tom_core_secrets_providers/key_import.dart

Importing keys into key services, wrapped so they never travel in clear, and
generating a tenant key held by a key service and by the recovery shares of
its keepers. One library, `package:tom_core_secrets_providers/key_import.dart`,
which `aws.dart`, `azure.dart`, `gcp.dart`, `vault.dart` and the barrel
re-export; each of those libraries adds its service's importer.

For how the import works per service, its permissions and tests, see
[key_import.md](../key_import.md); the key wrap, the recovery shares and the
key files are `tom_crypto`'s (`TomRsaAesKeyWrap`, `TomShamir`,
`TomRecoveryShare`, `TomKeyFiles`).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Enums](#enums)
  - [TomImportKeyType](#tomimportkeytype)
- [Classes](#classes)
  - [TomImportedKey](#tomimportedkey)
  - [TomKeyImporter](#tomkeyimporter)
  - [TomGeneratedTenantKey](#tomgeneratedtenantkey)
  - [TomTenantKeyGeneration](#tomtenantkeygeneration)

## Overview

Source: `lib/src/key_import/`.

| File | Declares |
| --- | --- |
| `key_import/key_import.dart` | `TomImportKeyType`, `TomImportedKey`, `TomKeyImporter`, `TomGeneratedTenantKey`, `TomTenantKeyGeneration` |

The importers: `TomAwsKmsKeyImporter` ([AWS](api_summary_aws.md#tomawskmskeyimporter)),
`TomVaultTransitKeyImporter` ([Vault](api_summary_vault.md#tomvaulttransitkeyimporter)),
`TomGcpKmsKeyImporter` ([GCP](api_summary_gcp.md#tomgcpkmskeyimporter)) and
`TomAzureManagedHsmKeyImporter` ([Azure](api_summary_azure.md#tomazuremanagedhsmkeyimporter)).

## Class Hierarchy

```text
TomImportKeyType  (enum)
TomImportedKey  (final)
TomKeyImporter  (interface)
    ├── TomAwsKmsKeyImporter  (aws.dart)
    ├── TomVaultTransitKeyImporter  (vault.dart)
    ├── TomGcpKmsKeyImporter  (gcp.dart)
    └── TomAzureManagedHsmKeyImporter  (azure.dart)
TomGeneratedTenantKey  (final)
TomTenantKeyGeneration  (abstract final, static members only)
```

## Enums

### TomImportKeyType

The kinds of key an importer takes: an AES-256 key (32 raw bytes) or an RSA or
EC private key (its PKCS #8 `PrivateKeyInfo` DER, as `TomKeyFiles` opens it).

| Value | Description |
| --- | --- |
| `aes256` | AES-256: 32 bytes. |
| `rsa2048` | RSA, 2048-bit modulus. |
| `rsa3072` | RSA, 3072-bit modulus. |
| `rsa4096` | RSA, 4096-bit modulus. |
| `ecP256` | EC on P-256. |
| `ecP384` | EC on P-384. |

| Member | Signature | Description |
| --- | --- | --- |
| `isAsymmetric` | `bool get isAsymmetric` | Whether the key is a private key in PKCS #8. |
| `of` | `static TomImportKeyType of(Uint8List material)` | The type of `material`. Throws `secrets.key_import.unsupported_key` for anything but the types above. |

## Classes

### TomImportedKey

A key a key service now holds: where, under which id, and the SHA-256
fingerprint of the material — never the material.

#### Constructors

```dart
const TomImportedKey({
  required this.service,
  required this.keyId,
  required this.type,
  required this.fingerprint,
  this.version,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `service` | `String` | The key service, `TomKeyImporter.service`. |
| `keyId` | `String` | The service's id of the key: an ARN, a Vault key name, a crypto key's resource name, a Key Vault key id. |
| `version` | `String?` | The service's version of the imported material, where it has one. |
| `type` | `TomImportKeyType` | What was imported. |
| `fingerprint` | `String` | The SHA-256 of the material, in hex (`TomProtectedValue.digest`). |

### TomKeyImporter

A key service a key is imported into through its wrapped import: the material
is wrapped in memory for the service's import key (`TomRsaAesKeyWrap`) and only
the wrapped form is sent.

| Member | Signature | Description |
| --- | --- | --- |
| `service` | `String get service` | `aws-kms`, `vault-transit`, `gcp-kms`, `azure-managed-hsm`. |
| `supportedTypes` | `Set<TomImportKeyType> get supportedTypes` | The key types the service imports. |
| `importKey` | `Future<TomImportedKey> importKey(String name, TomProtectedValue material, {TomImportKeyType? type})` | Imports `material` as the new key `name`; the caller disposes `material`. `type` defaults to `TomImportKeyType.of` the material. Failures are `secrets.key_import.*` or the provider's `secrets.write.*` / `secrets.fetch.*`. |

### TomGeneratedTenantKey

What `TomTenantKeyGeneration.generate` answers.

| Member | Signature | Description |
| --- | --- | --- |
| `imported` | `TomImportedKey imported` | The key in the key service. |
| `fingerprint` | `String get fingerprint` | The key's SHA-256 fingerprint, all that is kept of it. |
| `shares` | `List<TomRecoveryShare> shares` | The recovery shares, one per keeper: `text` with its `checkCode`. |
| `disposeShares` | `void disposeShares()` | Wipes the shares once handed out. |

### TomTenantKeyGeneration

A tenant's key made where only its holder and its keepers have it.

| Method | Signature | Description |
| --- | --- | --- |
| `generate` | `static Future<TomGeneratedTenantKey> generate(TomKeyImporter holder, String name, {int shares = 5, int threshold = 3})` | Generates an AES-256 key, imports it into `holder` as `name`, splits it into `shares` recovery shares of which `threshold` restore it, keeps its fingerprint and disposes the key. A failed import throws before any share exists. |
| `recover` | `static TomProtectedValue recover(Iterable<TomRecoveryShare> shares, {required String fingerprint})` | Restores a generated key from its saved recovery shares (each read back with `TomRecoveryShare.parse(text, checkCode:)`), checked against the fingerprint kept; the caller disposes it. `crypto.shamir.too_few_shares`, `crypto.shamir.wrong_secret`. |
| `recoverInto` | `static Future<TomImportedKey> recoverInto(TomKeyImporter holder, String name, Iterable<TomRecoveryShare> shares, {required String fingerprint})` | `recover`, then imports the key into `holder` as `name`; the restored key is disposed when the import is done. |
| `importFile` | `static Future<TomImportedKey> importFile(TomKeyImporter holder, String name, List<int> file, [TomProtectedValue? passphrase])` | Opens the uploaded `file` (`TomKeyFiles.openKey`, which disposes `passphrase`): the private key of an encrypted PKCS #8 or PKCS #12 file, or the AES key of a PKCS #12 secret bag, a JSON Web Key `oct` or 32 raw bytes. Imports it into `holder`; the opened key is disposed when the import is done. |
