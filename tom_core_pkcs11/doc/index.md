# tom_core_pkcs11 — documentation

The catalogue of this package's documentation. The package
[README](../README.md) says what the package is for and how a server registers
the kind; the pages below carry the detail.

| Document | Covers |
| --- | --- |
| [pkcs11.md](pkcs11.md) | How a data key is wrapped, the settings, the PIN's handling, the failures and their statuses, provisioning a token, the binding, the SoftHSM2 suite |
| [api/api_summary_index.md](api/api_summary_index.md) | The index of the API summary |
| [api/api_summary_pkcs11.md](api/api_summary_pkcs11.md) | Every public type and member, with signatures |

**Elsewhere in the workspace:** tom_core_secrets' guide (*Key-encryption keys*)
describes the kinds and the credential they may take; tom_core_server's
authentication guide (*A tenant's own key-encryption key*) describes how a
tenant's HSM credential is kept.
