/// Native Argon2id (libsodium) and native RS256/ES256 (BoringSSL) for Tom
/// servers, behind tom_crypto's `TomPasswordHasher` and `TomJws`.
///
/// `await TomNativeCrypto.install()` once at start-up. A program that uses this
/// package is built with `dart build cli`, not `dart compile exe`.
library;

export 'src/boring_jws_signer.dart'
    show TomBoringJwsSigner, TomNativeCryptoException;
export 'src/native_crypto.dart';
export 'src/sodium_argon2_engine.dart';
