/// A key-encryption key held by a PKCS #11 HSM.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_crypto/protected_value.dart';

import 'pkcs11_module.dart';

/// A [TomKeyEncryptionKey] whose key never leaves a PKCS #11 HSM: the AES
/// secret key labelled [keyLabel] on the token labelled [tokenLabel] of the
/// module at [module], used through AES-GCM (`CKM_AES_GCM`) — a data key is
/// encrypted with a fresh 12-byte IV and the data key's id bound as the
/// additional authenticated data, so a wrapped key cannot be passed off as
/// another. The wrapped form is the IV followed by the ciphertext and its
/// 16-byte tag.
///
/// An HSM reached this way cannot trust a workload identity: the user PIN of
/// the token is its credential, held in a [TomProtectedValue] and revealed
/// only for each login. Registered as the kind [kind] with
/// `takesCredential`, so `tom_core_server`'s tenant key-encryption key keeps
/// the PIN in the tenant's own data source and hands it over here when the
/// key is built.
///
/// Every failure is a [TomSecretsException] keyed `secrets.kek.failed` whose
/// `status` says what it was: 401 a PIN the token refuses (or none), 404 a key
/// that is gone (revoked), 403 a key that may not do this, 400 a wrapped key
/// that does not unwrap, 503 a module, token or device that does not answer.
class TomPkcs11KeyEncryptionKey implements TomKeyEncryptionKey {
  /// The key [id] (as the keyring records it), labelled [keyLabel] on
  /// [tokenLabel] of the module at [module], logging in with [pin].
  TomPkcs11KeyEncryptionKey({
    required this.id,
    required this.module,
    required this.tokenLabel,
    required this.keyLabel,
    required TomProtectedValue? pin,
  }) : _pin = pin;

  /// The kind of a key reference or `fieldEncryption.keys` entry this key is
  /// built for.
  static const String kind = 'pkcs11';

  /// Lets an entry of kind `pkcs11` build its key from its settings —
  /// `module` (the PKCS #11 library's path), `tokenLabel`, `keyLabel` — and
  /// the credential handed over under
  /// `TomKeyEncryptionKeyKinds.credentialSetting`:
  ///
  /// ```yaml
  /// kind: pkcs11
  /// module: /usr/lib/softhsm/libsofthsm2.so
  /// tokenLabel: acme
  /// keyLabel: acme-kek
  /// ```
  static void register() => TomKeyEncryptionKeyKinds.register(
    kind,
    (id, settings) async => fromSettings(id, settings),
    takesCredential: true,
  );

  /// The key [id] [settings] describe. Throws `secrets.kek.config.invalid`
  /// without `module`, `tokenLabel` or `keyLabel`.
  static TomPkcs11KeyEncryptionKey fromSettings(
    String id,
    Map<String, Object?> settings,
  ) {
    String required(String name) {
      final value = settings[name];
      if (value is String && value.isNotEmpty) return value;
      throw TomSecretsException(
        'secrets.kek.config.invalid',
        "The key-encryption key '$id' of kind `$kind` needs a `$name`.",
        parameters: {'id': id, 'kind': kind},
      );
    }

    final credential = settings[TomKeyEncryptionKeyKinds.credentialSetting];
    return TomPkcs11KeyEncryptionKey(
      id: id,
      module: required('module'),
      tokenLabel: required('tokenLabel'),
      keyLabel: required('keyLabel'),
      pin: credential is TomProtectedValue ? credential : null,
    );
  }

  @override
  final String id;

  /// The PKCS #11 library's path.
  final String module;

  /// The label of the token holding the key.
  final String tokenLabel;

  /// The label of the key.
  final String keyLabel;

  final TomProtectedValue? _pin;

  static final Random _random = Random.secure();

  static Uint8List _aad(String keyId) =>
      Uint8List.fromList(utf8.encode('tom-data-key:$keyId'));

  @override
  Future<List<int>> wrap(List<int> dataKey, {required String keyId}) async {
    final iv = Uint8List.fromList([
      for (var i = 0; i < 12; i++) _random.nextInt(256),
    ]);
    final sealed = _withKey(
      'wrap',
      (session, key) => session.encryptGcm(key, iv, _aad(keyId), dataKey),
    );
    return Uint8List.fromList([...iv, ...sealed]);
  }

  @override
  Future<List<int>> unwrap(List<int> wrapped, {required String keyId}) async {
    if (wrapped.length < 12 + 16) {
      throw TomSecretsException(
        'secrets.kek.failed',
        'A wrapped key of the PKCS #11 key $keyLabel is too short.',
        parameters: {'kind': kind, 'id': id, 'action': 'unwrap', 'status': 400},
      );
    }
    final bytes = Uint8List.fromList(wrapped);
    return _withKey(
      'unwrap',
      (session, key) => session.decryptGcm(
        key,
        bytes.sublist(0, 12),
        _aad(keyId),
        bytes.sublist(12),
      ),
    );
  }

  Uint8List _withKey(
    String action,
    Uint8List Function(TomPkcs11Session session, int key) use,
  ) {
    final pin = _pin;
    if (pin == null || pin.isDisposed) {
      throw _failed(action, 401, 'no PIN for the token $tokenLabel');
    }
    try {
      return pin.withRevealed(
        (bytes) => TomPkcs11Module.open(module).withSession(tokenLabel, bytes, (
          session,
        ) {
          final key = session.findSecretKey(keyLabel);
          if (key == null) {
            throw TomPkcs11Exception(
              'C_FindObjects',
              TomPkcs11Codes.keyHandleInvalid,
              'no key labelled "$keyLabel"',
            );
          }
          return use(session, key);
        }),
      );
    } on TomPkcs11Exception catch (error) {
      throw _failed(action, statusOf(error), '$error', error);
    }
  }

  /// The status a failure [error] stands for (see the class). `C_Decrypt`
  /// runs after the login and the key were found: there a general error is a
  /// tag that does not verify — SoftHSM2 answers it so —, not a device that
  /// fails.
  static int statusOf(TomPkcs11Exception error) => switch (error.code) {
    TomPkcs11Codes.generalError || TomPkcs11Codes.encryptedDataLenRange
        when error.function == 'C_Decrypt' =>
      400,
    TomPkcs11Codes.pinIncorrect || TomPkcs11Codes.pinLocked => 401,
    TomPkcs11Codes.keyHandleInvalid ||
    TomPkcs11Codes.objectHandleInvalid => 404,
    TomPkcs11Codes.keyFunctionNotPermitted => 403,
    TomPkcs11Codes.encryptedDataInvalid => 400,
    _ => 503,
  };

  TomSecretsException _failed(
    String action,
    int status,
    String reason, [
    Object? root,
  ]) => TomSecretsException(
    'secrets.kek.failed',
    'The PKCS #11 key $keyLabel on $tokenLabel failed to $action: $reason',
    parameters: {'kind': kind, 'id': id, 'action': action, 'status': status},
    rootException: root,
  );
}
