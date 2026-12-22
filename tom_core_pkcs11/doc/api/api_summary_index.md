# Tom Core PKCS #11 API Reference: Index

API summary for `tom_core_pkcs11` — PKCS #11 HSMs as key-encryption keys for Tom
servers: the key kind `pkcs11` and the minimal `dart:ffi` binding it is built
on. One library, `package:tom_core_pkcs11/tom_core_pkcs11.dart`. The interface
it implements (`TomKeyEncryptionKey`, `TomKeyEncryptionKeyKinds`) is
`tom_core_secrets`'.

## Quick Navigation

| Module Reference | Module Guide | Description |
| --- | --- | --- |
| [PKCS #11](api_summary_pkcs11.md) | [Guide](../pkcs11.md) | An AES key on an HSM's token as a key-encryption key, and the binding to the module. |

## Classes

| Class | Description | Link |
| --- | --- | --- |
| `TomPkcs11KeyEncryptionKey` | A key-encryption key whose key never leaves a PKCS #11 HSM, kind `pkcs11`. | [→](api_summary_pkcs11.md#tompkcs11keyencryptionkey) |
| `TomPkcs11KeyImporter` | Imports a key onto a PKCS #11 token, wrapped. | [→](api_summary_pkcs11.md#tompkcs11keyimporter) |
| `TomPkcs11Module` | A loaded PKCS #11 module. | [→](api_summary_pkcs11.md#tompkcs11module) |
| `TomPkcs11Session` | An open session of a module, logged in as the user. | [→](api_summary_pkcs11.md#tompkcs11session) |
| `TomPkcs11Exception` | A PKCS #11 call that did not answer `CKR_OK`. | [→](api_summary_pkcs11.md#tompkcs11exception) |
| `TomPkcs11Codes` | The `CK_RV` values the binding names. | [→](api_summary_pkcs11.md#tompkcs11codes) |
| `TomPkcs11Classes` | The `CKO_` object classes the binding names. | [→](api_summary_pkcs11.md#tompkcs11classes) |
| `TomPkcs11Attributes` | The `CKA_` attributes the binding reads. | [→](api_summary_pkcs11.md#tompkcs11attributes) |
| `TomPkcs11Mechanisms` | The signing mechanisms the binding names. | [→](api_summary_pkcs11.md#tompkcs11mechanisms) |
| `TomPkcs11KeyKind` | What a key unwrapped onto the token is (enum). | [→](api_summary_pkcs11.md#tompkcs11keykind) |
