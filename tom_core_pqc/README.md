# tom_core_pqc

Published on pub.dev as [`tom_core_pqc` 0.2.0](https://pub.dev/packages/tom_core_pqc).

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and published on pub.dev.

Post-quantum device signatures for Tom servers. One call registers two
algorithms with tom_crypto's signature registry, `TomSignatures`:

| Name | Algorithm | Public key, signature |
| ---- | --------- | --------------------- |
| `ml-dsa-65` | ML-DSA-65 (FIPS 204) | 1952 bytes, 3309 bytes |
| `ml-dsa-65-ed25519` | The composite ML-DSA-65 + Ed25519 (RFC 10073): both halves must verify | 1984 bytes, 3373 bytes |

```dart
import 'package:tom_core_pqc/tom_core_pqc.dart';

Future<void> main(List<String> args) async {
  TomPqcSignatures.install();
  // configure and start the server
}
```

From then on everything in a Tom server that verifies through the registry
accepts them: a device key's answer to a sign-in challenge
(`TomKeyChallengeAuthentication`, `TomAuthenticationServer.authenticateKeyChallenge`)
and a key-signed request (`TomKeySignedRequests`). A device key names its
algorithm in the `TomDeviceKey` the application's `TomDeviceKeyDirectory`
answers. Ed25519 needs no package: tom_crypto has it built in.

## Why a package of its own

The algorithms come from `tom_pqc`, which compiles the vendored mldsa-native C
code through a Dart build hook. A package with a build hook makes every
program that depends on it, however indirectly, unbuildable with
`dart compile exe` — so the algorithms are not in tom_crypto or
tom_core_server, and only a server that accepts post-quantum keys carries
them.

## Installation

```yaml
dependencies:
  tom_core_server: ^1.22.0
  tom_core_pqc: ^0.2.0
```

**Building.** `dart run` and `dart test` run the build hook themselves; a C
compiler is needed (Xcode's command-line tools on macOS, `build-essential` on
Debian and Ubuntu). An executable is built with **`dart build cli`**, which
writes a bundle with the compiled library beside the executable; ship the
bundle whole.

## API

| Type | What it is |
| ---- | ---------- |
| `TomPqcSignatures` | `install()` registers both algorithms; calling it again changes nothing |
| `TomMlDsa65Signature` | ML-DSA-65 as a `TomSignatureAlgorithm` |
| `TomMlDsa65Ed25519Signature` | The composite as a `TomSignatureAlgorithm` |
| `TomMlDsa65Signer` · `TomMlDsa65Ed25519Signer` | The signing side as tom_crypto `TomSigner`s: what signs a server's audit anchors and Merkle tree heads (`TomKeyAuditAnchorSigner`) |

Both verify with an empty context string, since the messages a Tom server has
devices sign carry their own domain label. A malformed key or signature is an
invalid signature, never an error.

The detail: [doc/pqc_signatures.md](doc/pqc_signatures.md); every member:
[doc/api/api_summary_pqc_signatures.md](doc/api/api_summary_pqc_signatures.md).

## Status

Unstable API; version numbers are publishing counters, not semver.
