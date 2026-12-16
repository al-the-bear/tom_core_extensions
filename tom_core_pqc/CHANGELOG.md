# Changelog

## 0.1.0

- **Post-quantum device signatures for Tom servers.**
  `TomPqcSignatures.install()` registers `TomMlDsa65Signature` (`ml-dsa-65`)
  and `TomMlDsa65Ed25519Signature` (`ml-dsa-65-ed25519`, RFC 10073, both
  halves required) with tom_crypto's `TomSignatures`, so tom_core_server's
  device-key sign-in and key-signed requests accept them. Built on tom_pqc,
  whose build hook keeps these algorithms out of tom_crypto and
  tom_core_server.
