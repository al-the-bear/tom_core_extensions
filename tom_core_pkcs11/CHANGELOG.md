# Changelog

## 0.1.0

- **PKCS #11 HSMs as key-encryption keys:** `TomPkcs11KeyEncryptionKey`, an
  AES key on an HSM's token used through `CKM_AES_GCM` (a fresh IV, the data
  key's id as the additional authenticated data), reached with the token's
  user PIN held in a `TomProtectedValue`; registered as the kind `pkcs11` that
  takes a credential (`register`), so tom_core_server's tenant key-encryption
  key keeps the PIN in the tenant's own data source. Failures are
  `secrets.kek.failed` with a status: 401 a PIN refused, 404 a key gone, 403 a
  key that may not, 400 a wrapped key that does not unwrap, 503 a module,
  token or device that does not answer.
- **A minimal `dart:ffi` binding** (`TomPkcs11Module`, `TomPkcs11Session`,
  `TomPkcs11Exception`, `TomPkcs11Codes`): a token by its label, the user
  login, a secret key by its label, AES-GCM, and generating and destroying an
  AES key to provision a token.
- Tested against SoftHSM2 in a Linux container (`tool/run_pkcs11_tests.sh`).
