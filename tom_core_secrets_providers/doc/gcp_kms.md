# Google Cloud KMS (`gcp.dart`)

`package:tom_core_secrets_providers/gcp.dart` offers a Google Cloud KMS
crypto key as a **key-encryption key**: `TomGcpKmsKeyEncryptionKey`
implements `TomKeyEncryptionKey` of `tom_core_secrets`, so `tom_core_server`'s
field-level encryption (the kind `gcp-kms`), or any program that keeps a
data key wrapped, can keep its key in Cloud KMS. There is no Google secrets
provider in this package.

## A tenant's own key

The same key kind serves a tenant that brings its own key: `tom_core_server`'s
`TomTenantKeyEncryption` builds the tenant's key from a `TomTenantKekReference`
of kind `gcp-kms` whose settings are the key's resource settings — no credential; the key service
is reached with the installation's identity, which the tenant grants wrap and
unwrap on its key. See [`tom_core_server/doc/authentication.md`](../../../core/tom_core_server/doc/authentication.md#a-tenants-own-key-encryption-key).

## How it wraps

A data key is wrapped with the crypto key's REST method `encrypt` and
unwrapped with `decrypt`:

```text
POST https://cloudkms.googleapis.com/v1/projects/<p>/locations/<l>/keyRings/<r>/cryptoKeys/<k>:encrypt
Authorization: Bearer <token>
{"plaintext": "<base64>", "additionalAuthenticatedData": "<base64 of the data key id>"}
-> {"name": ".../cryptoKeyVersions/<n>", "ciphertext": "<base64>"}
```

The data key's id is the **additional authenticated data** of both calls, so
Cloud KMS refuses to decrypt a wrapped key under any other id, as the
encryption context does for `TomAwsKmsKeyEncryptionKey`. The crypto key must
be a symmetric `ENCRYPT_DECRYPT` key; Cloud KMS picks its primary version to
encrypt and the version that encrypted to decrypt, so a rotated key still
unwraps what earlier versions wrapped.

## Credentials

Every request carries a bearer token from a **token source**
(`TomGcpTokenSource`, `Future<String> Function()`), asked before each call:

- `TomGoogleMetadataCredential(environment: Platform.environment).source`
  (`tom_core_cloud_credentials`): the service account the workload runs as
  on Compute Engine, GKE (workload identity) or Cloud Run, from the metadata
  server, with no key file; `GCE_METADATA_HOST` names another metadata
  server;
- a `TomGoogleServiceAccountCredential`'s `token`, from a key file, scoped to
  `cloudPlatformScope`.

The service account needs `roles/cloudkms.cryptoKeyEncrypterDecrypter` on the
crypto key, and nothing else.

## Configuration

```dart
import 'package:tom_core_secrets_providers/gcp.dart';

TomGcpKmsKeyEncryptionKey.register(environment: Platform.environment);
```

```yaml
fieldEncryption:
  datasource: main
  keys:
    - id: kms-2026
      kind: gcp-kms
      keyName: projects/acme/locations/europe-west3/keyRings/tsm/cryptoKeys/field-keys
      endpoint: https://cloudkms.googleapis.com/   # the default
```

| Setting | Required | Meaning |
| --- | --- | --- |
| `keyName` | yes | the crypto key's resource name |
| `endpoint` | no | a regional or private endpoint, or a test's fake; default `https://cloudkms.googleapis.com/` |

`register` builds the key with the metadata server's token;
`fromSettings(..., token:)` takes another token source.

## Error keys

| Key | When |
| --- | --- |
| `secrets.kek.config.invalid` | no `keyName`, or one that is not a crypto key's resource name |
| `secrets.kek.failed` | no token, Cloud KMS unreachable, or it refused the call (the status and Google's message are in the text): a refused token (`UNAUTHENTICATED`), no permission (`PERMISSION_DENIED`), another data key id (`INVALID_ARGUMENT`) |

## Tests

`test/gcp/gcp_kms_key_test.dart` runs the key-encryption-key contract
against a fake Cloud KMS in the test's process that speaks the REST shape
above, with the token checked and the associated data binding the id. There
is no Cloud KMS emulator; nothing reaches Google.
