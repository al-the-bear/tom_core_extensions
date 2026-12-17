# The server's identity key, post-quantum

A Tom server's identity key (tom_core_server's `TomServerIdentity`) is a
signing key of the server's own that its clients pin; the client side is the
kernel's `TomServerIdentityTrust`. Both sides take their algorithms through
interfaces so neither links post-quantum code. This package fills them:

| Interface (kernel) | Here | What |
| --- | --- | --- |
| `TomServerIdentityAlgorithm` | `TomPqcServerIdentity` | The composite ML-DSA-65 + Ed25519 key (RFC 10073), and ML-KEM-768 + X25519 one-time keys (X-Wing) |
| `TomServerIdentityCrypto` | `TomPqcServerIdentityCrypto` | Verifying a composite signature with a context; encapsulating to a one-time key |

## Installing

```dart
TomPqcServerIdentity.install(); // sets TomServerIdentityAlgorithms.installed
await TomServer(config).start(); // reads the serverIdentity configuration
```

A client passes `const TomPqcServerIdentityCrypto()` to
`TomServerIdentityTrust` and `tomSealToServer`.

## The context

ML-DSA and the composite take an application context. The signature over an
identity exchange carries the exchange's context (`tom-server-identity-v1`;
`tsm-identity-v1` under the Tom Secrets Manager's labels), and a key-change
statement its own (`tom-server-identity-change-v1`), so a signature of one
kind never verifies as the other. This differs from the device signatures
(`TomPqcSignatures`), which sign with an empty context because the messages
carry their own label.

## The Tom Secrets Manager's formats

The Tom Secrets Manager built this exchange first. Under its labels
(`TomServerIdentityFormat` with `tsm-identity-v1`, `tsm-identity-change-v1`,
`tsm-claim-v1`) the framework:

- reads its service key file (`version`, `secretKey`, `publicKey`, `created`,
  `changes`) as a server identity;
- verifies its proofs, whose transcript is the same message;
- follows its key-change statements;
- reads its pin file and writes it back as the same text;
- opens its sealed claims.

`test/server_identity_test.dart` checks each against
`test/vectors/tsm_identity_vectors.json`, which the Tom Secrets Manager's own
code made (demo keys). The other direction — a framework proof, statement and
key file accepted by its code — was checked with its code when the vectors
were made.

## The tests

The suite also runs, with the real algorithms, what the Tom Secrets Manager's
`service_identity_test` and its relay's key tests check: the key made once and
kept (mode 0600), an unreadable file never replaced, the signature refused for
another nonce, start, one-time key, key or context, a sealed value opened only
by the holder of the one-time key, a rotation followed from any earlier key and
a forged statement refused, and a key wrapped by a key-encryption key.
