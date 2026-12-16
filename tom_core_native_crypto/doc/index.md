# tom_core_native_crypto — documentation

The catalogue of this package's documentation. The package
[README](../README.md) says what the package is for, how a server installs it
and how a program using it is built; the pages below carry the detail.

| Document | Covers |
| -------- | ------ |
| [native_crypto.md](native_crypto.md) | How the engine and the signer sit behind tom_crypto, what each computes and declines, the key conversion and its lifetime, building with `dart build cli`, the measurements and how to repeat them, the error key |
| [api/api_summary_index.md](api/api_summary_index.md) | The index of the API summary |
| [api/api_summary_native_crypto.md](api/api_summary_native_crypto.md) | Every public type and member, with signatures |

**Elsewhere in the workspace:** tom_crypto's README (*Native Argon2 and native
token signing*, *Peppers*) describes the seams this package fills;
tom_core_server's authentication guide describes `verifyBearerToken` and the
pepper configuration.
