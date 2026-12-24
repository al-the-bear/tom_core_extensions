# Key import and tenant keys

A key that a key service is to hold is imported through the service's
**wrapped import**: the importer fetches the service's import key, wraps the
key for it in memory and sends only the wrapped form. The key itself is a
`TomProtectedValue` (`tom_crypto`) from the moment it exists and is read only
inside `withRevealed`, which zeroes its bytes when the wrap returns. Library:
`package:tom_core_secrets_providers/key_import.dart`, re-exported by `aws.dart`,
`azure.dart`, `gcp.dart`, `vault.dart` and the barrel; the API is
[api/api_summary_key_import.md](api/api_summary_key_import.md).

## Contents

- [What can be imported](#what-can-be-imported)
- [The importers](#the-importers)
- [A tenant key](#a-tenant-key)
- [A key from a file](#a-key-from-a-file)
- [Permissions](#permissions)
- [Error keys](#error-keys)
- [Tests](#tests)

## What can be imported

`TomImportKeyType`: an AES-256 key (32 raw bytes), or an RSA (2048, 3072, 4096
bits) or EC (P-256, P-384) private key as its PKCS #8 `PrivateKeyInfo` DER —
what `TomKeyFiles.open` answers. `TomImportKeyType.of` reads the type off the
material; an importer takes it explicitly too.

## The importers

Every service takes the same wrap, PKCS #11's `CKM_RSA_AES_KEY_WRAP`
(`TomRsaAesKeyWrap`): a fresh AES-256 key encrypted with RSA-OAEP for the
service's import key, followed by the material wrapped with AES-KWP (RFC 5649)
under that AES key. They differ in the OAEP hash and in what surrounds it.

| Service | Class (library) | Import key | OAEP hash | Calls | The key becomes |
| --- | --- | --- | --- | --- | --- |
| AWS KMS | `TomAwsKmsKeyImporter` (`aws.dart`) | `GetParametersForImport`, RSA 3072, with an import token | SHA-256 | `CreateKey` (origin `EXTERNAL`), `GetParametersForImport`, `ImportKeyMaterial` (not expiring), `CreateAlias` `alias/<name>` | `SYMMETRIC_DEFAULT` for encryption; `RSA_*`, `ECC_NIST_*` for signing |
| Vault Transit | `TomVaultTransitKeyImporter` (`vault.dart`) | `GET <mount>/wrapping_key`, RSA 4096 | SHA-256 | `POST <mount>/keys/<name>/import` | `aes256-gcm96`, `rsa-<bits>`, `ecdsa-p256` / `-p384` |
| Google Cloud KMS | `TomGcpKmsKeyImporter` (`gcp.dart`) | an import job `RSA_OAEP_3072_SHA256_AES_256`, waited for until `ACTIVE` | SHA-256 | `importJobs` create and get, `cryptoKeys` create (`importOnly`, no first version), `cryptoKeyVersions:import` (`wrappedKey`) | `GOOGLE_SYMMETRIC_ENCRYPTION`; `RSA_SIGN_PSS_<bits>_SHA256`, `EC_SIGN_P256_SHA256`, `EC_SIGN_P384_SHA384` |
| Azure Managed HSM | `TomAzureManagedHsmKeyImporter` (`azure.dart`) | the key-exchange key `kekName` (`RSA-HSM`, operation `import`) | SHA-1, as the BYOK specification prescribes | `GET keys/<kek>`, `PUT keys/<name>` with `key_hsm`: the BYOK blob (`schema_version` `1.0.0`, header `kid`, `alg` `dir`, `enc` `CKM_RSA_AES_KEY_WRAP`) | `oct-HSM`, `RSA-HSM`, `EC-HSM` |

Each importer reaches its service as the provider of its library does — the
workload identity of `tom_core_cloud_credentials` (an AWS credentials source,
an Entra ID credential, a Google token source) or Vault's token or AppRole.

Two importers live in other packages, because they need code this package does
not depend on: `tom_core_pkcs11`'s `TomPkcs11KeyImporter` (a PKCS #11 token),
and the Tom Secrets Manager's `TomTsmKeyImporter`
(`package:tom_secrets_provider/tenant_keys.dart`). The latter imports an
AES-256 key into a tenant's vault through the tenant key service's wrapped
import: CKM_RSA_AES_KEY_WRAP with SHA-256 for the vault's RSA-3072 import key,
the key pending until confirmed. It takes no RSA or EC key: of an uploaded
file, only an AES-256 key reaches it (below).

**AWS KMS's direct form.** `wrappingAlgorithm: TomAwsKmsKeyImporter.rsaesOaepSha256`
imports with `RSAES_OAEP_SHA_256`: the material encrypted with RSA-OAEP
directly, still never in clear. KMS takes it for AES and EC keys and refuses
it for RSA keys, which the importer refuses before any request. It is the form
for a KMS that lacks `RSA_AES_KEY_WRAP_SHA_256` — LocalStack 3.8 and 4.4 answer
that one "Unsupported padding".

**Azure.** Only a Managed HSM imports an AES key by BYOK; a Key Vault Premium
vault takes RSA and EC keys. A standard vault's import of a JSON Web Key in
clear is not offered: the key would travel in clear inside TLS.

```dart
final importer = TomVaultTransitKeyImporter(vault: vaultProvider);
final imported = await importer.importKey('tenant-acme', key);
// imported.keyId, imported.fingerprint — never the key
```

## A tenant key

`TomTenantKeyGeneration.generate(holder, name)` generates an AES-256 key,
imports it into `holder`, splits it into five recovery shares of which any
three restore it (`shares:`, `threshold:`), keeps only its SHA-256 fingerprint
and disposes the key. A failed import throws before any share exists.

```dart
final generated = await TomTenantKeyGeneration.generate(
  TomAwsKmsKeyImporter(region: 'eu-central-1', credentials: workloadIdentity),
  'tenant-acme',
);
for (final share in generated.shares) {
  handToKeeper(share.text, share.checkCode); // one share per person
}
generated.disposeShares();
store(generated.imported.keyId, generated.fingerprint);
```

A share is written as text — its threshold, total, index, set id and value,
`TomRecoveryShare.text` — with a check code of four identity words;
`TomRecoveryShare.parse(text, checkCode:)` refuses a mistyped one, and
`TomShamir.combine(shares, expectedDigest: fingerprint)` restores the key and
checks it (`tom_crypto`'s
[crypto.md](../../../basics/tom_crypto/doc/crypto.md#recovery-shares-key-wrap-and-key-files)).

## Recovering a generated key

The keepers save their shares — each share's text and its check code. When the
key service has lost the key, or the tenant moves to another, any three of them
restore it: `TomTenantKeyGeneration.recover(shares, fingerprint:)` answers the
key (a `TomProtectedValue`) after checking it against the fingerprint kept at
generation, and `recoverInto(holder, name, shares, fingerprint:)` imports it
into a key service at once, wrapped like any import. A share mistyped is
refused when it is read back (`TomRecoveryShare.parse(text, checkCode:)`,
`crypto.shamir.check_code_mismatch`); fewer than three are refused
(`crypto.shamir.too_few_shares`), and shares of another key do not pass the
fingerprint (`crypto.shamir.wrong_secret`).

```dart
final shares = [
  for (final (text, words) in typedByKeepers)
    TomRecoveryShare.parse(text, checkCode: words),
];
await TomTenantKeyGeneration.recoverInto(
  importer,
  'tenant-acme',
  shares,
  fingerprint: keptFingerprint,
);
```

## A key from a file

`TomTenantKeyGeneration.importFile(holder, name, file, [passphrase])` opens an
uploaded key file in memory with tom_crypto's `TomKeyFiles.openKey` and imports
its one key. The passphrase is used once and disposed, and the opened key is
disposed when the import is done.

| The file | Needs the passphrase | The key imported |
| --- | --- | --- |
| An encrypted PKCS #8 key, PEM or DER | yes | Its RSA or EC private key |
| A PKCS #12 file with one private key | yes | That private key |
| A PKCS #12 file with one secret key (a `secretBag`, as Java's `keytool -genseckey` writes it) | yes | That AES key |
| A JSON Web Key `{"kty": "oct", "k": ...}` | no | Its AES key |
| 32 raw bytes | no | That AES-256 key |

The holder takes what it imports: an AES-256 key goes to every service, a
private key to the services that import one, which the Tom Secrets Manager,
holding AES-256 keys only, does not. A key it does not take is refused
(`secrets.key_import.unsupported_key`). A plain, unencrypted PKCS #8 file is
refused (`crypto.key_file.not_encrypted`), so is a PKCS #12 file holding more
than one key (`crypto.key_file.several_keys`) and a protected file without its
passphrase (`crypto.key_file.passphrase_required`).

## Permissions

| Service | What the workload needs |
| --- | --- |
| AWS KMS | `kms:CreateKey`, `kms:GetParametersForImport`, `kms:ImportKeyMaterial`, `kms:CreateAlias` (on the alias and the key) |
| Vault Transit | `read` on `<mount>/wrapping_key`, `create` / `update` on `<mount>/keys/+/import` |
| Google Cloud KMS | `cloudkms.importJobs.create`, `.get`, `cloudkms.cryptoKeys.create`, `cloudkms.cryptoKeyVersions.create` on the key ring (`roles/cloudkms.importer` and `roles/cloudkms.admin`) |
| Azure Managed HSM | `keys/read` on the key-exchange key, `keys/import/action` (the Managed HSM Crypto User role, or a local role with those data actions) |

## Error keys

| Key | Raised when |
| --- | --- |
| `secrets.key_import.unsupported_key` | The material is no key of a supported type, or the service (or AWS KMS's direct form) does not import that type. |
| `secrets.key_import.failed` | The service answered without an import key, key or version; a Cloud KMS import job did not become active within `activationTimeout`; a Cloud KMS call failed or had no token. |
| `secrets.write.*`, `secrets.fetch.*` | AWS KMS, Vault or the HSM refused or could not be reached, as their providers' calls report it. |

## Tests

- `test/key_import/key_import_test.dart`: every importer against a fake of its
  service that unwraps the import with its own key, as the service does — a
  generated key and the keys of an encrypted PKCS #8 file and of two PKCS #12
  files reach every service intact, and no request body holds the key in clear
  (raw, hex, base64 or base64url at any alignment); the tenant-key generation
  and the recovery from three saved shares (two, a mistyped share and a wrong
  fingerprint refused).
- `test/vault/vault_key_import_emulator_test.dart` (`tool/run_vault_emulator_tests.sh`):
  a generated key imported into a Vault dev server and exported back
  identical; a generated key recovered from three of its saved shares into
  another Transit key, which exports identical to it; the RSA keys of an
  encrypted PKCS #8 and a PKCS #12 file imported,
  Vault's public key equal to the file's; an EC key imported as `ecdsa-p256`.
- `test/aws/aws_key_import_emulator_test.dart` (`tool/run_aws_emulator_tests.sh`):
  a generated key and an EC key imported into LocalStack's KMS in the direct
  form, the AES key encrypting and decrypting under its alias.
- Google Cloud KMS has no emulator, and Lowkey Vault (the Azure emulator)
  answers a BYOK import (`key_hsm`) with 400, so those two run against the
  fakes.
