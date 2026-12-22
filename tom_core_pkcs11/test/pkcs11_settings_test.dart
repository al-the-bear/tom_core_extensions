/// The `pkcs11` key kind without an HSM: its settings, its registration as a
/// kind that takes a credential, and what each failure is reported as.
library;

import 'package:test/test.dart';
import 'package:tom_core_pkcs11/tom_core_pkcs11.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_crypto/protected_value.dart';

Matcher _failedWith(int status) => throwsA(
  isA<TomSecretsException>()
      .having((e) => e.key, 'key', 'secrets.kek.failed')
      .having((e) => e.parameters?['status'], 'status', status),
);

void main() {
  final settings = {
    'module': '/no/such/libpkcs11.so',
    'tokenLabel': 'acme',
    'keyLabel': 'acme-kek',
  };

  test('P11-1: registers `pkcs11` as a kind that takes a credential', () async {
    TomPkcs11KeyEncryptionKey.register();
    expect(TomKeyEncryptionKeyKinds.takesCredential('pkcs11'), isTrue);
    final key = await TomKeyEncryptionKeyKinds.factoryFor('pkcs11')!('k', {
      ...settings,
      TomKeyEncryptionKeyKinds.credentialSetting: TomProtectedValue.of('1234'),
    });
    expect(key, isA<TomPkcs11KeyEncryptionKey>());
    expect((key as TomPkcs11KeyEncryptionKey).tokenLabel, 'acme');
  });

  test('P11-2: a setting missing is refused', () {
    for (final missing in ['module', 'tokenLabel', 'keyLabel']) {
      expect(
        () => TomPkcs11KeyEncryptionKey.fromSettings(
          'k',
          Map.of(settings)..remove(missing),
        ),
        throwsA(
          isA<TomSecretsException>().having(
            (e) => e.key,
            'key',
            'secrets.kek.config.invalid',
          ),
        ),
        reason: missing,
      );
    }
  });

  test('P11-3: without a PIN the key refuses (401); a module that does not '
      'load does not answer (503)', () async {
    final noPin = TomPkcs11KeyEncryptionKey.fromSettings('k', settings);
    await expectLater(noPin.wrap([1, 2, 3], keyId: 'd'), _failedWith(401));
    final noModule = TomPkcs11KeyEncryptionKey.fromSettings('k', {
      ...settings,
      TomKeyEncryptionKeyKinds.credentialSetting: TomProtectedValue.of('1234'),
    });
    await expectLater(noModule.wrap([1, 2, 3], keyId: 'd'), _failedWith(503));
  });

  test('P11-4: each PKCS #11 failure maps to what it means', () {
    int status(int code) =>
        TomPkcs11KeyEncryptionKey.statusOf(TomPkcs11Exception('C_X', code));
    expect(status(TomPkcs11Codes.pinIncorrect), 401);
    expect(status(TomPkcs11Codes.pinLocked), 401);
    expect(status(TomPkcs11Codes.keyHandleInvalid), 404);
    expect(status(TomPkcs11Codes.keyFunctionNotPermitted), 403);
    expect(status(TomPkcs11Codes.encryptedDataInvalid), 400);
    expect(status(TomPkcs11Codes.tokenNotPresent), 503);
    expect(status(TomPkcs11Codes.generalError), 503);
    expect(
      TomPkcs11KeyEncryptionKey.statusOf(
        const TomPkcs11Exception('C_Decrypt', TomPkcs11Codes.generalError),
      ),
      400,
      reason: 'SoftHSM2 reports a GCM tag that does not verify so',
    );
    expect(status(TomPkcs11Codes.deviceError), 503);
    expect(
      TomPkcs11Exception('C_Login', TomPkcs11Codes.pinIncorrect).toString(),
      contains('CKR_PIN_INCORRECT'),
    );
  });
}
