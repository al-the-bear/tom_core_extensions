# Tom Core Native Crypto API Reference: tom_core_native_crypto.dart

Native Argon2 (libsodium) and native RS256/ES256 (BoringSSL) for Tom servers,
installed behind tom_crypto's `TomPasswordHasher` and `TomJws`. One library,
`package:tom_core_native_crypto/tom_core_native_crypto.dart`.

For what each computes and declines, the build, and the measurements, see
[native_crypto.md](../native_crypto.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomNativeCrypto](#tomnativecrypto)
  - [TomSodiumArgon2Engine](#tomsodiumargon2engine)
  - [TomBoringJwsSigner](#tomboringjwssigner)
  - [TomNativeCryptoException](#tomnativecryptoexception)

## Overview

Source: `lib/src/`.

| File | Declares |
| ---- | -------- |
| `native_crypto.dart` | `TomNativeCrypto` |
| `sodium_argon2_engine.dart` | `TomSodiumArgon2Engine` |
| `boring_jws_signer.dart` | `TomBoringJwsSigner`, `TomNativeCryptoException` |

## Class Hierarchy

```text
TomNativeCrypto              (abstract final, static)
TomArgon2Engine              (tom_crypto, abstract)
    └── TomSodiumArgon2Engine    (implements)
TomJwsSigner                 (tom_crypto, abstract)
    └── TomBoringJwsSigner       (implements)
TomBaseException             (tom_basics)
    └── TomNativeCryptoException (extends)
```

## Classes

### TomNativeCrypto

Installs libsodium's Argon2 and BoringSSL's RS256/ES256 behind tom_crypto.
Not constructible.

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `isInstalled` | `bool` | *(getter)* Whether `install` has installed the engine and the signer and both are still the installed ones. |

#### Static Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `install` | `static Future<void> install()` | Loads libsodium (once) and BoringSSL and installs them as `TomPasswordHasher.globalSettingArgon2Engine` and `TomJws.globalSettingSigner`. Calling it again installs the instances already loaded. Throws what loading a native library throws when the bundle's libraries are missing. |
| `uninstall` | `static void uninstall()` | Removes what `install` installed. Test support. |

### TomSodiumArgon2Engine

A `TomArgon2Engine` over libsodium's `crypto_pwhash` (the sumo build): Argon2id
and Argon2i, version 1.3, one lane, a 16-byte salt.

- **Implements:** `TomArgon2Engine`

#### Constructors

```dart
TomSodiumArgon2Engine(SodiumSumo sodium)
```

*(an initialised libsodium, `await SodiumSumoInit.init()`)*

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `supportedVersion` | `int` | `0x13` — the Argon2 version libsodium computes. |
| `argon2iMinimumIterations` | `int` | `3` — the fewest passes libsodium accepts for Argon2i. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `derive` | `Uint8List? derive(TomArgon2Request request)` | *(override)* The derived key, or `null` for Argon2d, version 1.0, more than one lane, a salt that is not 16 bytes, an output, a pass count or a memory size outside libsodium's bounds, or Argon2i with fewer than three passes. |

### TomBoringJwsSigner

A `TomJwsSigner` over BoringSSL: RS256 with an RSA key of any size, ES256 with
a P-256 key (the signature as raw `r ‖ s`). A `dart_jsonwebtoken` key is
converted once and kept with the key object.

- **Implements:** `TomJwsSigner`

#### Constructors

```dart
TomBoringJwsSigner()
```

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `sign` | `Uint8List? sign(String algorithm, jwt.JWTKey key, Uint8List body)` | *(override)* The signature, or `null` for another algorithm than RS256/ES256 or a key of the wrong kind (a public key, another curve). Throws `TomNativeCryptoException` when BoringSSL refuses the key. |
| `verify` | `bool? verify(String algorithm, jwt.JWTKey key, Uint8List body, Uint8List signature)` | *(override)* Whether the signature verifies; `null` as for `sign`. A malformed signature is `false`. |

### TomNativeCryptoException

A native computation failed — a key BoringSSL refuses, or an operation it
could not complete. Key: `native_crypto.error.boringssl`, with the
`operation` parameter.

- **Extends:** `TomBaseException`

#### Constructors

```dart
TomNativeCryptoException(
  String key,
  String defaultUserMessage, {
  Map<String, dynamic>? parameters,
  Object? rootException,
})
```
