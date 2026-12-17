# Changelog

## 0.3.0

- **The server's identity key, post-quantum:** `TomPqcServerIdentity` (the
  kernel's `TomServerIdentityAlgorithm`: the composite ML-DSA-65 + Ed25519
  key, ML-KEM-768 + X25519 one-time keys; `install()` sets
  `TomServerIdentityAlgorithms.installed`) and `TomPqcServerIdentityCrypto`
  (the client's `TomServerIdentityCrypto`), with `TomPqcIdentitySigningKey`
  and `TomPqcOneTimeKey`. The Tom Secrets Manager's key files, proofs,
  statements, pin files and sealed claims read and verify byte for byte;
  the suite checks its vectors. Depends on `tom_core_kernel` and
  `tom_crypto` ^1.13.0.

## 0.2.0

- **Signers**: `TomMlDsa65Signer` and `TomMlDsa65Ed25519Signer`, tom_crypto
  1.11.0 `TomSigner`s over ML-DSA-65 and composite key pairs — what signs
  tom_core_server's audit anchors and Merkle log tree heads
  (`TomKeyAuditAnchorSigner`). tom_crypto ^1.11.0.

## 0.1.0

- **Post-quantum device signatures for Tom servers.**
  `TomPqcSignatures.install()` registers `TomMlDsa65Signature` (`ml-dsa-65`)
  and `TomMlDsa65Ed25519Signature` (`ml-dsa-65-ed25519`, RFC 10073, both
  halves required) with tom_crypto's `TomSignatures`, so tom_core_server's
  device-key sign-in and key-signed requests accept them. Built on tom_pqc,
  whose build hook keeps these algorithms out of tom_crypto and
  tom_core_server.
