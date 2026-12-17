# tom_core_pqc

Published on pub.dev as [`tom_core_pqc` 0.3.0](https://pub.dev/packages/tom_core_pqc).

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and published on pub.dev.

Post-quantum device signatures for Tom servers. One call registers two
algorithms with tom_crypto's signature registry, `TomSignatures`:

| Name | Algorithm | Public key, signature |
| --- | --- | --- |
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
  tom_core_pqc: ^0.3.0
```

**Building.** `dart run` and `dart test` run the build hook themselves; a C
compiler is needed (Xcode's command-line tools on macOS, `build-essential` on
Debian and Ubuntu). An executable is built with **`dart build cli`**, which
writes a bundle with the compiled library beside the executable; ship the
bundle whole.

## API

| Type | What it is |
| --- | --- |
| `TomPqcSignatures` | `install()` registers both algorithms; calling it again changes nothing |
| `TomMlDsa65Signature` | ML-DSA-65 as a `TomSignatureAlgorithm` |
| `TomMlDsa65Ed25519Signature` | The composite as a `TomSignatureAlgorithm` |
| `TomMlDsa65Signer` · `TomMlDsa65Ed25519Signer` | The signing side as tom_crypto `TomSigner`s: what signs a server's audit anchors and Merkle tree heads (`TomKeyAuditAnchorSigner`) |

Both verify with an empty context string, since the messages a Tom server has
devices sign carry their own domain label. A malformed key or signature is an
invalid signature, never an error.

The detail: [doc/pqc_signatures.md](doc/pqc_signatures.md); every member:
[doc/api/api_summary_pqc_signatures.md](doc/api/api_summary_pqc_signatures.md).

## The server's identity key

`TomPqcServerIdentity.install()` makes the composite ML-DSA-65 + Ed25519 key
(1984-byte public key) with ML-KEM-768 + X25519 one-time keys (1216 bytes)
the algorithm of tom_core_server's `TomServerIdentity`: the key a server makes
at its first start and its clients pin. A client checks the server's proof
and seals to its one-time key with `TomPqcServerIdentityCrypto`, passed to the
kernel's `TomServerIdentityTrust` and `tomSealToServer`.

```dart
TomPqcServerIdentity.install(); // before TomServer.start reads serverIdentity
```

| Type | What it is |
| --- | --- |
| `TomPqcServerIdentity` | The kernel's `TomServerIdentityAlgorithm`: the composite key and the one-time keys; `install()` |
| `TomPqcServerIdentityCrypto` | The kernel's `TomServerIdentityCrypto`: composite signatures with a context, encapsulation to the one-time key |
| `TomPqcIdentitySigningKey` · `TomPqcOneTimeKey` | The key pairs behind them |

The signature over an exchange carries its context as the composite's
application context, as the Tom Secrets Manager signs it: under its labels
(`TomServerIdentityFormat`) its key files, proofs, key-change statements, pin
files and sealed claims read and verify byte for byte, which the suite checks
against vectors its own code made. The detail:
[doc/server_identity.md](doc/server_identity.md); every member:
[doc/api/api_summary_server_identity.md](doc/api/api_summary_server_identity.md).

## Status

Unstable API; version numbers are publishing counters, not semver.
