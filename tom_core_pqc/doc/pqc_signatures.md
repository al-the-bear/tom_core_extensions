# Post-Quantum Device Signatures

`tom_core_pqc` adds ML-DSA-65 and the composite ML-DSA-65 + Ed25519 to
tom_crypto's signature registry, so a Tom server signs devices in by
post-quantum keys.

## Table of Contents

- [The Registry](#the-registry)
- [The Algorithms](#the-algorithms)
- [The Signers](#the-signers)
- [In a Server](#in-a-server)
- [Building](#building)
- [Verification](#verification)

## The Registry

tom_crypto's `TomSignatures` verifies a raw signature by the name of its
algorithm: `TomSignatures.verify(name, publicKey, message, signature)`, `false`
for an algorithm that is not registered. Ed25519 is built in.
`TomPqcSignatures.install()` registers this package's two algorithms under
`TomSignatures.mlDsa65` and `TomSignatures.mlDsa65Ed25519`; a second call
registers the same two again and changes nothing.

## The Algorithms

| Class | Name | Verifies with |
| ----- | ---- | ------------- |
| `TomMlDsa65Signature` | `ml-dsa-65` | tom_pqc's `MlDsa65.verify` (FIPS 204, mldsa-native) |
| `TomMlDsa65Ed25519Signature` | `ml-dsa-65-ed25519` | tom_pqc's `MlDsa65Ed25519.verify` (RFC 10073) |

**The composite.** Its public key is ML-DSA-65's followed by Ed25519's, its
signature likewise. Both halves are computed over one representative of the
message, and **both must verify**: a signature with either half wrong, or with
one half taken from another key's composite, is refused. That is what keeps a
composite key safe if either algorithm is broken.

**The context string.** Both verify with an empty application context. The
texts a Tom server has devices sign begin with their own domain label —
`tom-key-challenge-v1` for a sign-in challenge, `tom-key-request-v1` for a
signed request — so a signature made for anything else never verifies.

**Malformed input** — a key or a signature of the wrong length — is an invalid
signature, never an error.

## The Signers

The private side of the two algorithms, as tom_crypto `TomSigner`s — what
signs a server's audit anchors and the signed tree heads of its Merkle log
(`TomKeyAuditAnchorSigner`), or any other message a `TomSignatures`
verification checks:

| Class | Algorithm | Over |
| ----- | --------- | ---- |
| `TomMlDsa65Signer` | `ml-dsa-65` | an `MlDsa65KeyPair` (`TomMlDsa65Signer.generate()` for a fresh one) |
| `TomMlDsa65Ed25519Signer` | `ml-dsa-65-ed25519` | an `MlDsa65Ed25519KeyPair` (`await TomMlDsa65Ed25519Signer.generate()`) |

Both sign with the empty context the algorithms verify with; neither disposes
the key pair it was given.

```dart
TomPqcSignatures.install();
final signer = TomKeyAuditAnchorSigner(
  await TomMlDsa65Ed25519Signer.generate(),
  keyId: 'audit-pq-1',
);
final verifier = TomKeyAuditAnchorVerifier({'audit-pq-1': signer.publicKey});
```

## In a Server

The application installs the algorithms once and names each device key's
algorithm in its key directory:

```dart
TomPqcSignatures.install();
TomAuthenticationServer.globalSettingUserAuthenticationService =
    TomKeyChallengeAuthenticationService(directory: myDeviceKeys);
```

```dart
class MyDeviceKeys implements TomDeviceKeyDirectory {
  @override
  Future<TomDeviceKey?> lookup(String keyId) async => TomDeviceKey(
    keyId: keyId,
    publicKey: publicKeyOf(keyId),          // the composite's 1984 bytes
    algorithm: TomSignatures.mlDsa65Ed25519,
    principal: principalOf(keyId),
    tenant: tenantOf(keyId),
  );
}
```

A device asks `beginKeyChallenge(keyId)`, signs the challenge's `message` and
answers through `authenticateKeyChallenge`; see tom_core_server's
authentication guide.

## Building

tom_pqc compiles the vendored C code through a Dart build hook. `dart run` and
`dart test` run it; a C compiler is needed. An executable is built with
`dart build cli` — `dart compile exe` refuses packages with build hooks — and
the bundle it writes is shipped whole. This is why the algorithms are a
package of their own rather than part of tom_crypto or tom_core_server.

## Verification

`test/pqc_signatures_test.dart` installs the algorithms and signs devices in
through tom_core_server's `TomAuthenticationServer`: the registry holding both
beside Ed25519 (PQC-01), malformed keys and signatures invalid (PQC-02), a
device signing in with each of Ed25519, ML-DSA-65 and the composite, with the
tenant claim set (PQC-03), another key's signature refused for each (PQC-04),
a composite with its ML-DSA-65 half wrong, its Ed25519 half wrong, or its
ML-DSA-65 half taken from another composite refused (PQC-05), and an ML-DSA-65
key refused while the algorithms are not installed (PQC-06).
`test/pqc_signers_test.dart` has each signer sign what the registry verifies
and nothing else, sign tom_core_server audit anchors (`verifyAgainstAnchor`
matched) and its Merkle log's signed tree heads, refused under another key.
`test/example_test.dart` runs the example.

```bash
dart run example/pqc_signatures_example.dart
```
