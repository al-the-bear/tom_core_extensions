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
  - [TomPkcs11Module](#tompkcs11module)
  - [TomPkcs11Session](#tompkcs11session)
  - [TomPkcs11Exception](#tompkcs11exception)
  - [TomPkcs11Codes](#tompkcs11codes)

## Overview

Source: `lib/src/`.

| File | Declares |
| --- | --- |
| `pkcs11_key_encryption_key.dart` | `TomPkcs11KeyEncryptionKey` |
| `pkcs11_module.dart` | `TomPkcs11Module`, `TomPkcs11Session`, `TomPkcs11Exception`, `TomPkcs11Codes` |

## Class Hierarchy

```text
TomKeyEncryptionKey  (tom_core_secrets)
    └── TomPkcs11KeyEncryptionKey  (implements)

Exception
    └── TomPkcs11Exception  (implements)

TomPkcs11Module
TomPkcs11Session
TomPkcs11Codes  (abstract final, constants only)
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
`encryptedDataLenRange`.
