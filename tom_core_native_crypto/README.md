# tom_core_native_crypto

Published on pub.dev as [`tom_core_native_crypto` 0.1.2](https://pub.dev/packages/tom_core_native_crypto).

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and published on pub.dev.

Native password hashing and native token signing for Tom servers:

| What | Library | Behind |
| --- | --- | --- |
| Argon2id and Argon2i, one lane | libsodium (`crypto_pwhash`, through package `sodium`) | tom_crypto's `TomPasswordHasher.globalSettingArgon2Engine` |
| RS256 and ES256, signing and verification | BoringSSL (through package `boring`, the bindings `package:webcrypto` is built on) | tom_crypto's `TomJws.globalSettingSigner` — token minting and `tom_core_server`'s `verifyBearerToken` |

One call installs both:

```dart
import 'package:tom_core_native_crypto/tom_core_native_crypto.dart';

Future<void> main(List<String> args) async {
  await TomNativeCrypto.install();
  // configure and start the server
}
```

Nothing else changes: the hash specifications, the stored hashes and the
tokens are the same, and whatever the native code cannot compute — a hash
with more than one lane, HS256, another curve — is computed in Dart.
`TomServer.start()` logs which implementation is in use.

## Why

Measured on an Apple Silicon core (mbp), AOT-compiled, with `tool/bench.dart`:

| Operation | Pure Dart (tom_crypto) | Native (this package) | Target: twice the reference |
| --- | --- | --- | --- |
| Argon2id, OWASP minimum (19 MiB, t=2, p=1) | 191 ms | 15–17 ms | 60 ms (reference argon2 30 ms) |
| Argon2id, tom_crypto's default (64 MiB, t=2, p=1) | ~600 ms | ~60 ms | the 50–100 ms band |
| RS256 sign, RSA 3072 | 5.2 ms | 1.5 ms | 3.4 ms (OpenSSL 1.7 ms) |
| RS256 sign, RSA 2048 | 1.8 ms | 0.5–0.6 ms | 1.2 ms (OpenSSL 0.6 ms) |
| ES256 sign | 4.5 ms | 0.044 ms | 0.086 ms — BoringSSL's own figure is 0.043 ms from C; OpenSSL's is 0.019 ms |
| ES256 verify | 6.4 ms | 0.09 ms | 0.112 ms (OpenSSL 0.056 ms) |

A password verification in Dart takes most of a 200 ms sign-in budget and
cannot be tuned into the usual 50–100 ms band; natively it can. ES256 in Dart
is dearer than RS256; natively it is by far the cheapest.

## Installation

```yaml
dependencies:
  tom_core_server: ^1.16.0
  tom_core_native_crypto: ^0.1.2
```

Dart SDK `^3.13.3`.

**Building.** libsodium and BoringSSL ship through Dart *build hooks*:

- libsodium is compiled from the source the `sodium` package bundles, with
  `configure` and `make`, so a build machine needs a C toolchain (Xcode's
  command-line tools on macOS, `build-essential` on Debian and Ubuntu);
- BoringSSL is downloaded prebuilt for Linux x64/arm64, macOS, Windows,
  Android and iOS, so a build needs network access the first time.

`dart run` and `dart test` run the hooks themselves. An executable is built
with **`dart build cli`** — `dart compile exe` refuses packages with build
hooks — which writes a bundle: the executable in `bin/` and the two libraries
in `lib/`, loaded from `../lib` relative to the executable. Ship the bundle
whole; the advanced sample's Dockerfile
(`tom_core_samples/advanced_deploy/Dockerfile`) shows it on a `scratch` image.

## What it computes, and what it leaves to Dart

`TomSodiumArgon2Engine` computes Argon2id and Argon2i, version 1.3, with **one
lane**, a 16-byte salt and an output of 16 bytes or more (Argon2i with three
passes or more). Every other request answers `null`, and `TomPasswordHasher`
computes it in Dart: a hash made with tom_crypto's default before 1.8 (four
lanes) keeps verifying, more slowly, until its next sign-in rehashes it under
the current default. The bytes libsodium derives are the reference
implementation's, the same pointycastle derives — the test suite checks them
against each other.

`TomBoringJwsSigner` signs and verifies RS256 with an RSA key of any size and
ES256 with a P-256 key, the ES256 signature as JWS's raw `r ‖ s`. A key is
converted to a BoringSSL key once, on first use, and kept with the
`dart_jsonwebtoken` key object. HS256, the other RSA and EC algorithms, and a
key of the wrong kind answer `null` and are computed in Dart.

A failure BoringSSL reports while converting a key or signing is a
`TomNativeCryptoException` (`native_crypto.error.boringssl`) naming BoringSSL's
own error texts; a signature that does not verify is `false`, never an
exception. An RSA key's public exponent is computed from its private one
(tom_crypto's `RsaKeyHelper.publicExponentOf`), so keys written by OpenSSL 3
sign as pointycastle's own do.

## API

| Type | What it is |
| --- | --- |
| `TomNativeCrypto` | `install()` loads libsodium and BoringSSL and installs both; `isInstalled`, `uninstall()` |
| `TomSodiumArgon2Engine` | The `TomArgon2Engine` over libsodium |
| `TomBoringJwsSigner` | The `TomJwsSigner` over BoringSSL |
| `TomNativeCryptoException` | A native computation failed |

The detail: [doc/native_crypto.md](doc/native_crypto.md); every member:
[doc/api/api_summary_native_crypto.md](doc/api/api_summary_native_crypto.md).

## Measuring

```bash
buildkit :bench                          # every figure, as [PERF] lines
testkit :test --profile benchmark        # fails when a figure misses its target
```

`buildkit :bench` compiles `tool/bench.dart` AOT (`dart build cli`, into
`build/bench/`) and runs it; the benchmark test is skipped in a plain test run.
Run either on an idle machine.

## Status

Unstable API; version numbers are publishing counters, not semver.
