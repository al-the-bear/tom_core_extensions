# Tom Core PQC API Reference: Index

The API summary of `tom_core_pqc` — ML-DSA-65 and the composite ML-DSA-65 +
Ed25519 for Tom servers, registered with tom_crypto's `TomSignatures`. The
registry and its `TomSignatureAlgorithm` contract are tom_crypto's.

## Quick Navigation

| Module Reference | Module Guide | Description |
| --- | --- | --- |
| [PQC signatures](api_summary_pqc_signatures.md) | [Guide](../pqc_signatures.md) | The installer and the two signature algorithms. |
| [Server identity](api_summary_server_identity.md) | [Guide](../server_identity.md) | The server identity's algorithm and the client's primitives. |

## PQC Signatures Module

### Classes

| Class | Description | Link |
| --- | --- | --- |
| `TomPqcSignatures` | Registers both algorithms with `TomSignatures`. | [→](api_summary_pqc_signatures.md#tompqcsignatures) |
| `TomMlDsa65Signature` | ML-DSA-65 as a `TomSignatureAlgorithm`. | [→](api_summary_pqc_signatures.md#tommldsa65signature) |
| `TomMlDsa65Ed25519Signature` | The composite ML-DSA-65 + Ed25519 as a `TomSignatureAlgorithm`. | [→](api_summary_pqc_signatures.md#tommldsa65ed25519signature) |
| `TomMlDsa65Signer` | An ML-DSA-65 `TomSigner`. | [→](api_summary_pqc_signatures.md#tommldsa65signer) |
| `TomMlDsa65Ed25519Signer` | A composite ML-DSA-65 + Ed25519 `TomSigner`. | [→](api_summary_pqc_signatures.md#tommldsa65ed25519signer) |

## Server Identity Module

### Classes

| Class | Description | Link |
| --- | --- | --- |
| `TomPqcServerIdentity` | The composite key with one-time keys as the kernel's `TomServerIdentityAlgorithm`. | [→](api_summary_server_identity.md#tompqcserveridentity) |
| `TomPqcServerIdentityCrypto` | The client's primitives. | [→](api_summary_server_identity.md#tompqcserveridentitycrypto) |
| `TomPqcIdentitySigningKey` | A composite identity key. | [→](api_summary_server_identity.md#tompqcidentitysigningkey) |
| `TomPqcOneTimeKey` | An ML-KEM-768 + X25519 one-time key. | [→](api_summary_server_identity.md#tompqconetimekey) |
