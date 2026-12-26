# Native cryptography for Tom servers

## Table of Contents

- [Overview](#overview)
- [Installing](#installing)
- [Argon2: what libsodium computes](#argon2-what-libsodium-computes)
- [Signatures: what BoringSSL computes](#signatures-what-boringssl-computes)
- [Building a program that uses it](#building-a-program-that-uses-it)
- [Measurements](#measurements)
- [Error keys](#error-keys)

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomNativeCrypto` | abstract final class | Loads libsodium and BoringSSL and installs the engine and the signer behind tom_crypto |
| `TomSodiumArgon2Engine` | class | A `TomArgon2Engine` over libsodium's `crypto_pwhash` |
| `TomBoringJwsSigner` | class | A `TomJwsSigner` over BoringSSL: RS256 and ES256 |
| `TomNativeCryptoException` | class | A native computation failed |

tom_crypto computes Argon2 (pointycastle) and RS256/ES256 (dart_jsonwebtoken)
in pure Dart. It has two seams for a native implementation, and this package
fills them:

- `TomPasswordHasher.globalSettingArgon2Engine` — every Argon2 derivation of
  `TomPasswordHasher` (hashing, verifying, rehashing) asks the engine first;
- `TomJws.globalSettingSigner` — token minting (`TomServerJwtToken.getJWT`)
  signs through `TomJws.algorithm`, and tom_core_server's `verifyBearerToken`
  verifies through `TomJws.verifySignature`.

An engine or a signer answers `null` for what it does not compute, and that is
computed in Dart. The results are the same bytes either way, so installing,
uninstalling or never installing this package changes no stored hash and no
token. tom_crypto itself contains no native code, so web builds and every
program that does not use this package build unchanged.

## Installing

```dart
await TomNativeCrypto.install();
```

once, before anything hashes a password or touches a token — in a server, at
the start of `main`. `install()` initialises libsodium (asynchronously, once)
and installs the engine and the signer; calling it again installs the same
instances. It throws what loading a native library throws when the bundle's
libraries are missing, so a server that asked for native cryptography does
not start silently without it. `TomServer.start()` logs
`Password hashing: native; RS256/ES256 token signing: native.` — or
`pure Dart` for either that is not installed.

`TomNativeCrypto.isInstalled` says whether both are installed;
`TomNativeCrypto.uninstall()` removes them (test support).

## Argon2: what libsodium computes

`TomSodiumArgon2Engine.derive` computes a `TomArgon2Request` when:

- the variant is Argon2id or Argon2i (not Argon2d);
- the version is 1.3;
- the lanes are 1 — libsodium computes one lane only;
- the salt is 16 bytes (tom_crypto's default salt length);
- the output is between libsodium's bounds (16 bytes and more);
- the passes and the memory are within libsodium's bounds, and Argon2i has at
  least three passes.

Anything else answers `null`. That covers the hashes tom_crypto made before
1.8, whose default had four lanes: they verify in Dart, and `verifyAndRehash`
replaces them with a hash under tom_crypto's current default (64 MiB, two
passes, one lane) at the next sign-in, which libsodium then computes.

The password bytes arrive already encoded (UTF-8 of the NFKC form) and, when a
pepper is installed, already HMAC'd under it: the engine sees exactly the bytes
pointycastle would.

## Signatures: what BoringSSL computes

`TomBoringJwsSigner` signs and verifies:

- **RS256** — RSA PKCS#1 v1.5 with SHA-256, with a `dart_jsonwebtoken`
  `RSAPrivateKey` (sign) or `RSAPublicKey` (verify) of any size;
- **ES256** — ECDSA over P-256 with SHA-256, with an `ECPrivateKey` or
  `ECPublicKey` on P-256 (`prime256v1` / `secp256r1`). The signature is JWS's
  raw `r ‖ s`, 64 bytes; a signature of another length does not verify.

Every other algorithm (HS256, RS384, ES384, EdDSA, …) and a key of the wrong
kind for the algorithm answer `null`, and dart_jsonwebtoken computes them.

**Keys.** A `dart_jsonwebtoken` key is converted to a BoringSSL key on first
use — the RSA modulus, exponents, primes and CRT parameters, or the EC private
scalar and the public point — and the converted key is kept with the key
object (an `Expando`), so the server's one signing key is converted once per
process. The BoringSSL key is freed by a native finalizer when the
`dart_jsonwebtoken` key is collected.

**Verification.** `verifyBearerToken` checks the header's algorithm and key id
first, then asks `TomJws.verifySignature`. When the signer verifies the
signature, the server checks the issuer and the audience itself, exactly as
`JWT.verify` checks them (`invalid issuer`, `invalid audience`); when it
declines, `JWT.verify` checks everything in Dart.

## Building a program that uses it

libsodium and BoringSSL ship through Dart build hooks:

- the `sodium` package compiles libsodium from the source it bundles, with
  `configure` and `make` — a build machine needs a C toolchain;
- the `boring` package downloads a prebuilt BoringSSL for Linux x64/arm64,
  macOS, Windows, Android and iOS — a build needs network access once.

`dart run` and `dart test` run the hooks themselves. An executable is built
with `dart build cli -t bin/<entry>.dart`, which writes
`build/cli/<os>_<arch>/bundle/` with the executable in `bin/` and the two
libraries in `lib/`; the executable loads them from `../lib`, whatever its
name and working directory. `dart compile exe` refuses a program whose packages
have build hooks.

The advanced sample's Dockerfile builds its servers this way: `build-essential`
in the build stage, `dart build cli`, the bundle copied whole, and a `scratch`
runtime image with the Dart image's `/runtime` — the C library is all
libsodium and BoringSSL link against.

## Measurements

`tool/bench.dart` measures every figure against twice the reference
implementations Tom UAM measured on the same machine
(`tom_uam/tom_specs/phase2_solution_blueprint/spikes/crypto_bench/results.md`):

```bash
dart build cli -t tool/bench.dart -o build/bench
build/bench/bundle/bin/bench
```

or `dart test --run-skipped --tags benchmark`, which fails when a figure misses
its target. On mbp (Apple Silicon), AOT:

| Operation | Native | Target | Pure Dart |
| --- | --- | --- | --- |
| Argon2id, 19 MiB, t=2, p=1 | 15–17 ms | 60 ms | 191 ms |
| Argon2id, 64 MiB, t=2, p=1 | ~60 ms | 100 ms | ~600 ms |
| RS256 sign, RSA 3072 | 1.5 ms | 3.4 ms | 5.2 ms |
| RS256 sign, RSA 2048 | 0.5–0.6 ms | 1.2 ms | 1.8 ms |
| RS256 verify, RSA 2048 | 0.014 ms | 0.03 ms | 0.11 ms |
| ES256 sign | 0.044 ms | 0.086 ms | 4.5 ms |
| ES256 verify | 0.09 ms | 0.112 ms | 6.4 ms |

The ES256 signing target is twice BoringSSL's own figure (0.043 ms, called
from C on the same machine): OpenSSL 3.3 signs P-256 in 0.019 ms, and BoringSSL
was chosen over the host's OpenSSL because it ships with the package.

## Error keys

| Key | Raised when |
| --- | --- |
| `native_crypto.error.boringssl` | BoringSSL refused to convert a key or could not complete a signature (`TomNativeCryptoException`). The message ends with BoringSSL's own error texts (e.g. `error:04000065:RSA routines:OPENSSL_internal:BAD_E_VALUE`); the parameters are `operation` and `boringssl`, the list of those texts. A signature that does not verify is `false`, not an error. |
