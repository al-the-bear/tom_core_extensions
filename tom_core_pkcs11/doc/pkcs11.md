# PKCS #11 key-encryption keys

`TomPkcs11KeyEncryptionKey` is a `TomKeyEncryptionKey` (tom_core_secrets) whose
key never leaves a PKCS #11 HSM: an AES secret key on a token, used through the
module's AES-GCM. It is the kind `pkcs11`, registered as one that takes a
credential, so `tom_core_server`'s `TomTenantKeyEncryption` keeps the token's
user PIN in the tenant's own data source and hands it over when the key is
built.

## Contents

- [Wrapping a data key](#wrapping-a-data-key)
- [Settings](#settings)
- [The PIN](#the-pin)
- [Failures](#failures)
- [Importing a key](#importing-a-key)
- [Provisioning a token](#provisioning-a-token)
- [The binding](#the-binding)
- [Tests](#tests)

## Wrapping a data key

`wrap(dataKey, keyId:)` opens a session on the token, logs in as the user,
finds the AES key by its label and encrypts the data key with `CKM_AES_GCM`: a
fresh 12-byte IV, the data key's id as the additional authenticated data
(`tom-data-key:<id>`), a 128-bit tag. The wrapped form is the IV followed by
the ciphertext and its tag (12 + 32 + 16 bytes for a 32-byte data key).
`unwrap` decrypts it; a wrapped key given for another id does not verify. Each
call closes its session, and with the last session the login ends.

## Settings

| Setting | Meaning |
| --- | --- |
| `module` | The path of the PKCS #11 library, e.g. `/usr/lib/softhsm/libsofthsm2.so` |
| `tokenLabel` | The label of the token holding the key |
| `keyLabel` | The label of the AES key |

`fromSettings` refuses an entry without one of them
(`secrets.kek.config.invalid`). None of them is a credential: the reference a
tenant's key is recorded by carries them, never the PIN.

## The PIN

The PIN arrives under `TomKeyEncryptionKeyKinds.credentialSetting` as a
`TomProtectedValue` and is revealed only for `C_Login`: copied into native
memory, which is zeroed and freed when the call returns. The server keeps it as
the tenant's `hsmCredential` key material (`tom_tenant_key_material`, an
encrypted column), reads it again for each build of the key and keeps a new one
only once the data key is wrapped by the key it opens — see tom_core_server's
authentication guide, *An HSM reached with a credential*.

## Failures

Every failure is a `TomSecretsException` keyed `secrets.kek.failed`; its
`status` parameter says what it was, which `TomTenantKeyEncryption.classify`
reads (500 or more: unreachable, otherwise revoked):

| Status | PKCS #11 | Meaning |
| --- | --- | --- |
| 401 | `CKR_PIN_INCORRECT`, `CKR_PIN_LOCKED`, no PIN | The token refuses the PIN |
| 404 | `CKR_KEY_HANDLE_INVALID`, `CKR_OBJECT_HANDLE_INVALID`, no key with the label | The key is gone (revoked) |
| 403 | `CKR_KEY_FUNCTION_NOT_PERMITTED` | The key may not encrypt or decrypt |
| 400 | `CKR_ENCRYPTED_DATA_INVALID`; at `C_Decrypt` also `CKR_GENERAL_ERROR` and `CKR_ENCRYPTED_DATA_LEN_RANGE` | The wrapped key does not unwrap (SoftHSM2 answers a GCM tag that does not verify with `CKR_GENERAL_ERROR`) |
| 503 | anything else, a token not present, a library that does not load | The module, token or device does not answer |

## Importing a key

`TomPkcs11KeyImporter` is the `TomKeyImporter` (tom_core_secrets_providers)
for a token, so a tenant key generated, uploaded or recovered reaches an HSM
the way it reaches a cloud key service:

```dart
final importer = TomPkcs11KeyImporter(
  module: '/opt/hsm/lib/libpkcs11.so',
  tokenLabel: 'acme',
  pin: pin, // a TomProtectedValue
);
final generated = await TomTenantKeyGeneration.generate(importer, 'acme-kek');
// generated.shares go to the keepers; the key is now the token's `acme-kek`,
// usable as the tenant's key-encryption key of kind `pkcs11`.
```

The key never crosses into the module in clear:

1. The token's RSA unwrapping key (`wrappingKeyLabel`, default
   `tom-import-wrapping-key`) is found, or made on first use: RSA 3072, its
   private half sensitive, never extractable, unwrap and decrypt only. Its
   public modulus and exponent are read with `C_GetAttributeValue`.
2. The material, read only inside `TomProtectedValue.withRevealed`, is wrapped
   in memory with `TomRsaAesKeyWrap` — PKCS #11's `CKM_RSA_AES_KEY_WRAP`
   format: RSA-OAEP of a fresh AES-256 key, then the material with AES key
   wrap with padding (RFC 5649).
3. On the token, `C_UnwrapKey` with `CKM_RSA_PKCS_OAEP` unwraps the AES key as
   a session object that only unwraps, and `C_UnwrapKey` with
   `CKM_AES_KEY_WRAP_KWP` (or `CKM_AES_KEY_WRAP_PAD`, the name SoftHSM2 and
   older modules give it) unwraps the material under it into a token object
   labelled with the key's name — private, sensitive, never extractable. The
   session AES key is destroyed.

An AES-256 key becomes a secret key for encrypting and decrypting — a key of
the kind `pkcs11` from then on —, an RSA or EC private key (PKCS #8) a private
key for signing. The two steps are used rather than the single
`CKM_RSA_AES_KEY_WRAP` mechanism because more modules offer both of them.
RSA-OAEP is asked with SHA-256; a module that refuses those parameters
(`CKR_ARGUMENTS_BAD`, `CKR_MECHANISM_PARAM_INVALID` — SoftHSM2 takes SHA-1
only) is given SHA-1, nothing having been unwrapped before. A name the token
holds already is refused (`secrets.key_import.exists`); a refusal of the token
is `secrets.key_import.failed` with the status of the [failures](#failures).

## Provisioning a token

`TomPkcs11Module.open(path).withSession(token, pin, (s) => s.generateAesKey(label))`
generates an AES-256 key on the token — a token object, private, sensitive,
not extractable, for encrypting and decrypting only. `findSecretKey(label)`
finds one and `destroy(handle)` removes it, which revokes it for every tenant it
wraps.

## The binding

`TomPkcs11Module` loads the library once per process and path
(`C_GetFunctionList`, `C_Initialize` with `CKF_OS_LOCKING_OK`) and resolves the
functions it uses from the `CK_FUNCTION_LIST` by their PKCS #11 v2.40
positions. `CK_ULONG` is `UnsignedLong`, so the layout follows the platform's
`unsigned long`. `TomPkcs11Exception` carries the function and its `CK_RV`;
`TomPkcs11Codes` names the codes the key reads.

## Tests

- `test/pkcs11_settings_test.dart` (no HSM): the registration as a kind that
  takes a credential, the settings, a key without a PIN (401), a module that
  does not load (503), the status of each code.
- `test/pkcs11_hsm_test.dart` (tag `pkcs11`): against SoftHSM2 — a data key
  wrapped and unwrapped with its id bound, a wrong PIN, a destroyed key, an
  unknown token; and a tenant whose keys are wrapped by its HSM key with the PIN
  kept as its credential: it signs, stops when the key is destroyed, has the
  emergency key stand in, and goes back to its HSM once it answers for the
  stability period.
- `test/pkcs11_import_test.dart` (tag `pkcs11`): against SoftHSM2 — PI-1 a
  generated tenant key imported, a value the HSM encrypts under it opening in
  software with the key its recovery shares restore; PI-2 its value refused to
  be read; PI-3 the RSA key of an encrypted PKCS #8 file and of a PKCS #12
  file imported, a signature the HSM makes verifying with the file's public
  key; PI-4 the EC key of a PKCS #12 file likewise with ECDSA; PI-5 a key
  recovered from its shares onto the token equal to the one generated; PI-6 a
  name taken refused, a wrong PIN (401).

`tool/run_pkcs11_tests.sh` builds `tool/Dockerfile.softhsm` (a Dart SDK and
SoftHSM2), mounts `tom_ai` read-only, copies the package out of it (so the
host's `.dart_tool` stays as it is), makes a token `acme` with the PIN `1234`
and runs the tagged suite; a run in which every test skipped fails.
