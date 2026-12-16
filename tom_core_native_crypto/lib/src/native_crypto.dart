/// One call that installs the native engine and signer.
library;

import 'package:sodium/sodium_sumo.dart';
import 'package:tom_crypto/tom_crypto.dart';

import 'boring_jws_signer.dart';
import 'sodium_argon2_engine.dart';

/// Installs libsodium's Argon2 and BoringSSL's RS256/ES256 behind tom_crypto.
///
/// ```dart
/// Future<void> main(List<String> args) async {
///   await TomNativeCrypto.install();
///   // configure and start the server
/// }
/// ```
///
/// After it, `TomPasswordHasher` derives one-lane Argon2i/Argon2id hashes
/// through libsodium and every RS256/ES256 token is signed and verified
/// through BoringSSL; everything else is computed in Dart, with the same
/// result. A program that uses this package is built with `dart build cli`
/// (`dart compile exe` refuses packages with build hooks), and ships the
/// bundle's `lib/` beside its executable.
abstract final class TomNativeCrypto {
  static TomSodiumArgon2Engine? _engine;
  static TomBoringJwsSigner? _signer;

  /// Whether [install] has installed the engine and the signer.
  static bool get isInstalled =>
      _engine != null &&
      identical(TomPasswordHasher.globalSettingArgon2Engine, _engine) &&
      identical(TomJws.globalSettingSigner, _signer);

  /// Loads libsodium and BoringSSL and installs them as
  /// `TomPasswordHasher.globalSettingArgon2Engine` and
  /// `TomJws.globalSettingSigner`. Calling it again installs the ones already
  /// loaded.
  ///
  /// Throws what loading a native library throws when the bundle's libraries
  /// are missing — a program built with `dart compile exe` from an older
  /// recipe, or a container image that left `lib/` behind — so a server that
  /// asked for native cryptography does not start without it.
  static Future<void> install() async {
    final engine = _engine ??= TomSodiumArgon2Engine(
      await SodiumSumoInit.init(),
    );
    final signer = _signer ??= TomBoringJwsSigner();
    TomPasswordHasher.globalSettingArgon2Engine = engine;
    TomJws.globalSettingSigner = signer;
  }

  /// Removes what [install] installed; tom_crypto computes everything in Dart
  /// again. Test support.
  static void uninstall() {
    if (identical(TomPasswordHasher.globalSettingArgon2Engine, _engine)) {
      TomPasswordHasher.globalSettingArgon2Engine = null;
    }
    if (identical(TomJws.globalSettingSigner, _signer)) {
      TomJws.globalSettingSigner = null;
    }
  }
}
