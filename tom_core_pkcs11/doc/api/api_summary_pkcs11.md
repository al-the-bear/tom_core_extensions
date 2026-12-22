# Tom Core PKCS #11 API Reference: tom_core_pkcs11.dart

PKCS #11 HSMs as key-encryption keys: `TomPkcs11KeyEncryptionKey`, the kind
`pkcs11`, and the `dart:ffi` binding to a PKCS #11 module it is built on. For
how a data key is wrapped, the PIN, the failures and the tests, see
[pkcs11.md](../pkcs11.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomPkcs11KeyEncryptionKey](#tompkcs11keyencryptionkey)
  - [TomPkcs11KeyImporter](#tompkcs11keyimporter)
  - [TomPkcs11Module](#tompkcs11module)
  - [TomPkcs11Session](#tompkcs11session)
  - [TomPkcs11Exception](#tompkcs11exception)
  - [TomPkcs11Codes](#tompkcs11codes)
  - [TomPkcs11Classes](#tompkcs11classes)
  - [TomPkcs11Attributes](#tompkcs11attributes)
  - [TomPkcs11Mechanisms](#tompkcs11mechanisms)
- [Enums](#enums)
  - [TomPkcs11KeyKind](#tompkcs11keykind)

## Overview

Source: `lib/src/`.

| File | Declares |
| --- | --- |
| `pkcs11_key_encryption_key.dart` | `TomPkcs11KeyEncryptionKey` |
| `pkcs11_key_importer.dart` | `TomPkcs11KeyImporter` |
| `pkcs11_module.dart` | `TomPkcs11Module`, `TomPkcs11Session`, `TomPkcs11Exception`, `TomPkcs11Codes`, `TomPkcs11Classes`, `TomPkcs11Attributes`, `TomPkcs11Mechanisms`, `TomPkcs11KeyKind` |

## Class Hierarchy

```text
TomKeyEncryptionKey  (tom_core_secrets)
    └── TomPkcs11KeyEncryptionKey  (implements)

TomKeyImporter  (tom_core_secrets_providers)
    └── TomPkcs11KeyImporter  (implements)

Exception
    └── TomPkcs11Exception  (implements)

TomPkcs11Module
TomPkcs11Session
TomPkcs11Codes, TomPkcs11Classes, TomPkcs11Attributes,
TomPkcs11Mechanisms  (abstract final, constants only)
TomPkcs11KeyKind  (enum)
```

## Classes

### TomPkcs11KeyEncryptionKey

A key-encryption key whose key never leaves a PKCS #11 HSM: the AES key
`keyLabel` on the token `tokenLabel` of the module at `module`, used through
`CKM_AES_GCM` with a fresh IV and the data key's id as the additional
authenticated data; the wrapped form is the IV, the ciphertext and its tag. The
token's user PIN is its credential. Failures are `TomSecretsException`
`secrets.kek.failed` with a `status` (401, 404, 403, 400, 503).

- **Implements:** `TomKeyEncryptionKey` (from `tom_core_secrets`)

#### Constructors

```dart
TomPkcs11KeyEncryptionKey({
  required this.id,
  required this.module,
  required this.tokenLabel,
  required this.keyLabel,
  required TomProtectedValue? pin,
})
```

#### Static Constants

| Constant | Type | Value | Description |
| --- | --- | --- | --- |
| `kind` | `String` | `'pkcs11'` | The kind this key is built for. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `register` | `static void register()` | Registers the kind `pkcs11` with `TomKeyEncryptionKeyKinds.register(..., takesCredential: true)`. |
| `fromSettings` | `static TomPkcs11KeyEncryptionKey fromSettings(String id, Map<String, Object?> settings)` | The key `settings` describe — `module`, `tokenLabel`, `keyLabel`, the PIN under `TomKeyEncryptionKeyKinds.credentialSetting`; `secrets.kek.config.invalid` without one of the three. |
| `statusOf` | `static int statusOf(TomPkcs11Exception error)` | The status a failure stands for: 401 PIN, 404 key gone, 403 not permitted, 400 does not unwrap (at `C_Decrypt` also a general error), 503 otherwise. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The key's id, recorded with every data key it wraps. |
| `module` | `String` | The PKCS #11 library's path. |
| `tokenLabel` | `String` | The label of the token holding the key. |
| `keyLabel` | `String` | The label of the key. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `wrap` | `Future<List<int>> wrap(List<int> dataKey, {required String keyId})` | The data key encrypted on the HSM: IV, ciphertext, tag. |
| `unwrap` | `Future<List<int>> unwrap(List<int> wrapped, {required String keyId})` | The data key `wrapped` holds for `keyId`. |

### TomPkcs11KeyImporter

A `TomKeyImporter` (tom_core_secrets_providers) onto a PKCS #11 token: the
material wrapped in memory for the token's RSA unwrapping key
`wrappingKeyLabel` (made on first use) with `TomRsaAesKeyWrap`, then unwrapped
on the token in two `C_UnwrapKey` steps — the AES key with `CKM_RSA_PKCS_OAEP`
as a session object, the material under it with AES key wrap with padding — into
a private, sensitive, never extractable token object labelled with the key's
name. `TomTenantKeyGeneration.generate`, `importFile` and `recoverInto` take it
as their holder.

- **Implements:** `TomKeyImporter` (from `tom_core_secrets_providers`)

#### Constructors

```dart
TomPkcs11KeyImporter({
  required this.module,
  required this.tokenLabel,
  required TomProtectedValue pin,
  this.wrappingKeyLabel = defaultWrappingKeyLabel,
  this.wrappingKeyBits = 3072,
  this.oaepHash = TomOaepHash.sha256,
})
```

#### Static Constants

| Constant | Type | Value | Description |
| --- | --- | --- | --- |
| `defaultWrappingKeyLabel` | `String` | `'tom-import-wrapping-key'` | The label of the token's RSA unwrapping key unless one is named. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `module` | `String` | The PKCS #11 library's path. |
| `tokenLabel` | `String` | The token keys are imported onto. |
| `wrappingKeyLabel` | `String` | The label of the token's RSA unwrapping key. |
| `wrappingKeyBits` | `int` | Its size, when it is made. |
| `oaepHash` | `TomOaepHash` | The RSA-OAEP hash; with SHA-256 a module that refuses its parameters (SoftHSM2) is given SHA-1. |
| `service` | `String` | `pkcs11`. |
| `supportedTypes` | `Set<TomImportKeyType>` | Every type: AES-256 as a secret key, RSA and EC as private keys. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `importKey` | `Future<TomImportedKey> importKey(String name, TomProtectedValue material, {TomImportKeyType? type})` | Imports `material` as the token object `name`; `keyId` is `<tokenLabel>/<name>`. Throws `secrets.key_import.exists` for a name the token holds, `secrets.key_import.failed` (with the status of `TomPkcs11KeyEncryptionKey.statusOf`) when the token refuses, `secrets.key_import.unsupported_key` for no supported key. |

### TomPkcs11Module

A loaded PKCS #11 module, initialized once per process and path.

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `open` | `static TomPkcs11Module open(String path)` | The module at `path`, loaded and initialized on first use; `TomPkcs11Exception` when it does not load or initialize. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `path` | `String` | Where the module was loaded from. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `slotOf` | `int slotOf(String tokenLabel)` | The slot holding the token `tokenLabel`; `CKR_TOKEN_NOT_PRESENT` when none does. |
| `withSession` | `T withSession<T>(String tokenLabel, Uint8List pin, T Function(TomPkcs11Session session) body)` | Runs `body` in a read-write session on the token, logged in as the user with `pin`; the session is closed afterwards. |

### TomPkcs11Session

An open session of a module, logged in as the user.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `findSecretKey` | `int? findSecretKey(String label)` | The handle of the secret key `label`, or `null`. |
| `findObject` | `int? findObject(int objectClass, String label)` | The handle of the object of `objectClass` (`TomPkcs11Classes`) labelled `label`, or `null`. |
| `generateRsaUnwrappingKeyPair` | `({int publicKey, int privateKey}) generateRsaUnwrappingKeyPair(String label, {int bits = 3072})` | An RSA key pair on the token for unwrapping imports: the private key sensitive, not extractable, unwrap and decrypt only. |
| `attributeValue` | `Uint8List attributeValue(int handle, int type)` | The value of attribute `type` (`TomPkcs11Attributes`) of `handle`; refused for a sensitive one. |
| `unwrapRsaOaepAesKey` | `int unwrapRsaOaepAesKey(int unwrappingKey, Uint8List wrapped, {bool sha256 = true})` | An AES key encrypted with RSA-OAEP, unwrapped as a session object that only unwraps; the caller destroys it. |
| `unwrapAesKwp` | `int unwrapAesKwp(int unwrappingKey, Uint8List wrapped, String label, TomPkcs11KeyKind kind)` | Key material wrapped with AES key wrap with padding, unwrapped into a token object `label` of `kind`; tries `CKM_AES_KEY_WRAP_KWP`, then `CKM_AES_KEY_WRAP_PAD`. |
| `sign` | `Uint8List sign(int key, int mechanism, List<int> data, {int maxLength = 1024})` | `data` signed with `key` by `mechanism` (`TomPkcs11Mechanisms`). |
| `generateAesKey` | `int generateAesKey(String label)` | Generates an AES-256 key `label` on the token: private, sensitive, not extractable, encrypt and decrypt only; answers its handle. |
| `destroy` | `void destroy(int handle)` | Destroys the object `handle`. |
| `encryptGcm` | `Uint8List encryptGcm(int key, Uint8List iv, Uint8List aad, List<int> plaintext)` | AES-GCM under `key`, `iv` and `aad`: the ciphertext with its 16-byte tag. |
| `decryptGcm` | `Uint8List decryptGcm(int key, Uint8List iv, Uint8List aad, List<int> ciphertext)` | The plaintext; a tag that does not verify fails. |

### TomPkcs11Exception

A PKCS #11 call that did not answer `CKR_OK`.

- **Implements:** `Exception`

#### Constructors

```dart
const TomPkcs11Exception(this.function, this.code, [this.detail])
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `function` | `String` | The PKCS #11 function, e.g. `C_Login`. |
| `code` | `int` | Its `CK_RV`; `-1` for a failure before any call. |
| `detail` | `String?` | What else is known. |
| `codeName` | `String` | The code's `CKR_` name, or its hex (getter). |

### TomPkcs11Codes

The `CK_RV` values the binding names (constants): `ok`, `generalError`,
`deviceError`, `deviceRemoved`, `keyHandleInvalid`, `keyFunctionNotPermitted`,
`objectHandleInvalid`, `pinIncorrect`, `pinLocked`, `tokenNotPresent`,
`userAlreadyLoggedIn`, `alreadyInitialized`, `encryptedDataInvalid`,
`encryptedDataLenRange`, `argumentsBad`, `mechanismInvalid`,
`mechanismParamInvalid`, `wrappedKeyInvalid`, `unwrappingKeyHandleInvalid`.

### TomPkcs11Classes

The `CKO_` object classes the binding names (constants): `publicKey`,
`privateKey`, `secretKey`.

### TomPkcs11Attributes

The `CKA_` attributes the binding reads (constants): `label`, `modulus`,
`publicExponent`, `ecParams`, `valueLen`.

### TomPkcs11Mechanisms

The `CKM_` signing mechanisms the binding names (constants): `sha256RsaPkcs`
(RSA PKCS #1 v1.5 over SHA-256), `ecdsa` (over a digest the caller gives).

## Enums

### TomPkcs11KeyKind

What a key unwrapped onto the token is (enum): `aes` (encrypt, decrypt),
`rsaPrivate` (sign, decrypt), `ecPrivate` (sign); each a token object, private,
sensitive, never extractable.
