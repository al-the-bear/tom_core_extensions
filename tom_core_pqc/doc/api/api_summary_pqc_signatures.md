# Tom Core PQC API Reference: tom_core_pqc.dart

ML-DSA-65 and the composite ML-DSA-65 + Ed25519 as tom_crypto
`TomSignatureAlgorithm`s, and the call that registers them. One library,
`package:tom_core_pqc/tom_core_pqc.dart`.

For how they reach a server's device-key sign-in, the composite's two halves
and building, see [pqc_signatures.md](../pqc_signatures.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomPqcSignatures](#tompqcsignatures)
  - [TomMlDsa65Signature](#tommldsa65signature)
  - [TomMlDsa65Ed25519Signature](#tommldsa65ed25519signature)

## Overview

Source: `lib/src/`.

| File | Declares |
| ---- | -------- |
| `pqc_signatures.dart` | `TomMlDsa65Signature`, `TomMlDsa65Ed25519Signature`, `TomPqcSignatures` |

## Class Hierarchy

```text
TomPqcSignatures                  (abstract final, static)
TomSignatureAlgorithm             (tom_crypto, abstract)
    ├── TomMlDsa65Signature           (implements)
    └── TomMlDsa65Ed25519Signature    (implements)
```

## Classes

### TomPqcSignatures

Installs the post-quantum algorithms.

- **Extends:** none (abstract final)

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `install` | `static void install()` | Registers `TomMlDsa65Signature` and `TomMlDsa65Ed25519Signature` with `TomSignatures`; calling it again changes nothing. |

### TomMlDsa65Signature

ML-DSA-65 (FIPS 204): 1952-byte public keys, 3309-byte signatures, verified by
tom_pqc's `MlDsa65.verify` with an empty context.

- **Implements:** `TomSignatureAlgorithm`

#### Constructors

```dart
const TomMlDsa65Signature()
```

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `name` | `String` | *(override, getter)* `ml-dsa-65` (`TomSignatures.mlDsa65`). |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `verify` | `Future<bool> verify(Uint8List publicKey, Uint8List message, Uint8List signature)` | *(override)* Whether `signature` is a valid ML-DSA-65 signature of `message` under `publicKey`; malformed input is `false`. |

### TomMlDsa65Ed25519Signature

The composite ML-DSA-65 + Ed25519 (RFC 10073): the two public keys and the two
signatures concatenated, ML-DSA-65's first, verified by tom_pqc's
`MlDsa65Ed25519.verify` with an empty context. Both halves must verify.

- **Implements:** `TomSignatureAlgorithm`

#### Constructors

```dart
const TomMlDsa65Ed25519Signature()
```

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `name` | `String` | *(override, getter)* `ml-dsa-65-ed25519` (`TomSignatures.mlDsa65Ed25519`). |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `verify` | `Future<bool> verify(Uint8List publicKey, Uint8List message, Uint8List signature)` | *(override)* Whether both halves of `signature` verify `message` under `publicKey`; malformed input is `false`. |
