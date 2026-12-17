# Tom Core PQC API Reference: Server Identity

The post-quantum algorithms of a server identity, in
`lib/src/server_identity.dart`: the composite ML-DSA-65 + Ed25519 identity key
and ML-KEM-768 + X25519 one-time keys, behind the kernel's
`TomServerIdentityAlgorithm` and `TomServerIdentityCrypto`.

## Table of Contents

- [Classes](#classes)
  - [TomPqcServerIdentity](#tompqcserveridentity)
  - [TomPqcServerIdentityCrypto](#tompqcserveridentitycrypto)
  - [TomPqcIdentitySigningKey](#tompqcidentitysigningkey)
  - [TomPqcOneTimeKey](#tompqconetimekey)
- [Constants](#constants)

## Classes

### TomPqcServerIdentity

The composite key with one-time keys (implements `TomServerIdentityAlgorithm`).

#### Constructors

```dart
const TomPqcServerIdentity()
```

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `algorithmName` | `static const String algorithmName = 'ml-dsa-65-ed25519'` | The name recorded in a key file. |
| `install` | `static void install()` | Sets `TomServerIdentityAlgorithms.installed`; calling it again changes nothing. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String` | *(override)* `algorithmName`. |
| `crypto` | `TomServerIdentityCrypto` | *(override)* `TomPqcServerIdentityCrypto`. |

#### Methods

| Method | Return Type | Description |
| --- | --- | --- |
| `generate()` | `Future<TomServerIdentitySigningKey>` | *(override)* A new composite key. |
| `fromSecretKey(Uint8List secretKey)` | `Future<TomServerIdentitySigningKey>` | *(override)* The key of a composite secret key; `FormatException` for another length. |
| `newOneTimeKey()` | `Future<TomServerOneTimeKey>` | *(override)* A new ML-KEM-768 + X25519 key. |

### TomPqcServerIdentityCrypto

The client's primitives (implements `TomServerIdentityCrypto`).

#### Constructors

```dart
const TomPqcServerIdentityCrypto()
```

#### Methods

| Method | Return Type | Description |
| --- | --- | --- |
| `verify({required Uint8List publicKey, required Uint8List message, required Uint8List signature, required Uint8List context})` | `Future<bool>` | *(override)* The composite signature with the context as its application context; a malformed key or signature is `false`. |
| `encapsulate(Uint8List publicKey)` | `Future<({Uint8List ciphertext, Uint8List sharedSecret})>` | *(override)* To an ML-KEM-768 + X25519 key. |

### TomPqcIdentitySigningKey

A composite identity key (implements `TomServerIdentitySigningKey`).

#### Constructors

```dart
TomPqcIdentitySigningKey(MlDsa65Ed25519KeyPair pair)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `pair` | `MlDsa65Ed25519KeyPair` | The key pair. |
| `publicKey` | `Uint8List` | *(override)* The public key. |

#### Methods

| Method | Return Type | Description |
| --- | --- | --- |
| `extractSecretKey()` | `Uint8List` | *(override)* A copy of the secret key. |
| `sign(Uint8List message, Uint8List context)` | `Future<Uint8List>` | *(override)* The composite signature with the context. |
| `dispose()` | `void` | *(override)* Wipes the secret key. |

### TomPqcOneTimeKey

An ML-KEM-768 + X25519 one-time key (implements `TomServerOneTimeKey`).

#### Constructors

```dart
TomPqcOneTimeKey(MlKem768X25519KeyPair pair)
```

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `generate` | `static Future<TomPqcOneTimeKey> generate()` | A new key. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `pair` | `MlKem768X25519KeyPair` | The key pair. |
| `publicKey` | `Uint8List` | *(override)* The public key. |

#### Methods

| Method | Return Type | Description |
| --- | --- | --- |
| `decapsulate(Uint8List ciphertext)` | `Future<Uint8List>` | *(override)* The 32-byte shared secret. |
| `dispose()` | `void` | *(override)* Wipes the secret key. |

## Constants

| Constant | Type | Description |
| --- | --- | --- |
| `tomPqcIdentityKeyLength` | `int` | The composite public key's length, 1984. |
| `tomPqcOneTimeKeyLength` | `int` | The one-time public key's length, 1216. |
