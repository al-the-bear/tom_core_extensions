# Tom Core Native Crypto API Reference: Index

The API summary of `tom_core_native_crypto` — native Argon2 (libsodium) and
native RS256/ES256 (BoringSSL) for Tom servers, behind tom_crypto's
`TomPasswordHasher` and `TomJws`. The seams it fills (`TomArgon2Engine`,
`TomArgon2Request`, `TomJwsSigner`, `TomJws`, `TomPasswordPeppers`) are
tom_crypto's.

## Quick Navigation

| Module Reference | Module Guide | Description |
| ---------------- | ------------ | ----------- |
| [Native crypto](api_summary_native_crypto.md) | [Guide](../native_crypto.md) | The installer, the libsodium Argon2 engine, the BoringSSL JWS signer, and the exception. |

## Native Crypto Module

### Classes

| Class | Description | Link |
| ----- | ----------- | ---- |
| `TomNativeCrypto` | Loads libsodium and BoringSSL and installs them behind tom_crypto. | [→](api_summary_native_crypto.md#tomnativecrypto) |
| `TomSodiumArgon2Engine` | A `TomArgon2Engine` over libsodium's `crypto_pwhash`. | [→](api_summary_native_crypto.md#tomsodiumargon2engine) |
| `TomBoringJwsSigner` | A `TomJwsSigner` over BoringSSL: RS256 and ES256. | [→](api_summary_native_crypto.md#tomboringjwssigner) |
| `TomNativeCryptoException` | A native computation failed. | [→](api_summary_native_crypto.md#tomnativecryptoexception) |
