# tom_core_pqc — documentation

The catalogue of this package's documentation. The package
[README](../README.md) says what the package is for, how a server installs it
and how a program using it is built; the pages below carry the detail.

| Document | Covers |
| --- | --- |
| [pqc_signatures.md](pqc_signatures.md) | The two algorithms, how they sit in tom_crypto's registry and reach a server's device-key sign-in, the composite's two halves, the context string, building, the tests |
| [server_identity.md](server_identity.md) | The server's identity key with the composite key and ML-KEM-768 + X25519 one-time keys: install, the client's primitives, the Tom Secrets Manager's formats and the vectors |
| [api/api_summary_index.md](api/api_summary_index.md) | The index of the API summary |
| [api/api_summary_pqc_signatures.md](api/api_summary_pqc_signatures.md) | Every public type and member of the signatures, with signatures |
| [api/api_summary_server_identity.md](api/api_summary_server_identity.md) | Every public type and member of the server identity |

**Elsewhere in the workspace:** tom_crypto's README (*Device signatures*)
describes the registry; tom_core_server's authentication guide describes the
device-key sign-in and the signed requests.
