# Changelog

## 0.1.0

- **Native Argon2 and native RS256/ES256 for Tom servers.**
  `TomNativeCrypto.install()` loads libsodium and BoringSSL (shipped through
  build hooks) and installs `TomSodiumArgon2Engine` as tom_crypto's
  `TomPasswordHasher.globalSettingArgon2Engine` and `TomBoringJwsSigner` as
  `TomJws.globalSettingSigner`. Argon2id/Argon2i with one lane are computed by
  libsodium, RS256 and ES256 signatures by BoringSSL; everything else is left
  to Dart, with the same bytes and tokens. Measured on mbp: Argon2id at the
  OWASP minimum 15–17 ms (Dart 191 ms), RS256/3072 signing 1.5 ms (5.2 ms),
  ES256 signing 0.044 ms (4.5 ms). A program using it is built with
  `dart build cli`.
