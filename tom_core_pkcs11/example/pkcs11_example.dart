// A tenant's key wrapped by an AES key on a PKCS #11 HSM: the `pkcs11` kind
// registered, the key built from its settings and the token's PIN, a data key
// wrapped and unwrapped.
//
// Needs a PKCS #11 module and a token with an AES key labelled `acme-kek`:
//
//   TOM_PKCS11_MODULE=/usr/lib/softhsm/libsofthsm2.so \
//   TOM_PKCS11_TOKEN=acme TOM_PKCS11_PIN=1234 \
//   dart run example/pkcs11_example.dart
//
// `tool/run_pkcs11_tests.sh` runs the same against SoftHSM2 in a container.

import 'dart:io';

import 'package:tom_core_pkcs11/tom_core_pkcs11.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_crypto/protected_value.dart';

Future<void> main() async {
  final module = Platform.environment['TOM_PKCS11_MODULE'];
  if (module == null) {
    print('Set TOM_PKCS11_MODULE to a PKCS #11 library to run the example.');
    return;
  }
  final token = Platform.environment['TOM_PKCS11_TOKEN'] ?? 'acme';
  final pin = TomProtectedValue.of(
    Platform.environment['TOM_PKCS11_PIN'] ?? '1234',
  );

  TomPkcs11KeyEncryptionKey.register();
  final key = await TomKeyEncryptionKeyKinds.factoryFor('pkcs11')!('acme-kek', {
    'module': module,
    'tokenLabel': token,
    'keyLabel': 'acme-kek',
    // Handed over when the key is built, never stored with the settings.
    TomKeyEncryptionKeyKinds.credentialSetting: pin,
  });

  final dataKey = List<int>.generate(32, (i) => i);
  final wrapped = await key.wrap(dataKey, keyId: 'data-key-1');
  final back = await key.unwrap(wrapped, keyId: 'data-key-1');
  print('wrapped     : ${wrapped.length} bytes'); // 60
  print('unwrapped ok: ${back.join(',') == dataKey.join(',')}'); // true
  pin.dispose();
}
