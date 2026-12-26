# Changelog

## 0.1.2

- **Fixed: RS256 signing with an OpenSSL 3 key.** The signer handed BoringSSL
  pointycastle's `RSAPrivateKey.publicExponent`, which inverts `d` modulo
  (p−1)(q−1) and is wrong for about every second key whose private exponent was
  reduced modulo λ(n), as `openssl genpkey` writes them with OpenSSL 3.
  BoringSSL then refused to sign (`BAD_E_VALUE`), so a server whose key file
  came from OpenSSL 3 failed every login. The exponent is now tom_crypto
  1.19.0's `RsaKeyHelper.publicExponentOf`.
- **Changed:** a `TomNativeCryptoException` names BoringSSL's own error texts,
  in its message and its `boringssl` parameter, instead of discarding them.

## 0.1.1

- **Fixed: a converted key is reused only for what it was converted for.**
  `TomBoringJwsSigner` caches the BoringSSL form of a key per key object; a
  cache hit answered any request, so a key converted for RS256 signed an RS384
  or ES256 request with an RS256 signature, and a private key converted for
  signing verified. It now declines what a first conversion declines.
- Tests and the example use key pairs of their own instead of tom_crypto's
  former sample keys.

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
