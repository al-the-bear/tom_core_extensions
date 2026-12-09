/// What every key-encryption key held by a key-management service must do for
/// field encryption, run against each service's emulator.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

/// What the data keys of the test seal values with: the shared cipher of
/// field encryption, bound to an associated-data string as a column binds it.
const String _aad = 'patient.name';

Uint8List _seal(TomFieldKeyring keyring, String id, String plaintext) =>
    TomAesGcm.seal(keyring.materialOf(id)!, utf8.encode(plaintext), _aad);

String _open(TomFieldKeyring keyring, String id, Uint8List sealed) =>
    utf8.decode(TomAesGcm.open(keyring.materialOf(id)!, sealed, _aad));

/// Declares the contract for the key [create] builds, named [label] and
/// prefixed [prefix] in the test names.
void runKeyEncryptionKeyContract(
  String label,
  String prefix,
  Future<TomKeyEncryptionKey> Function(String id) create, {
  String? skip,
}) {
  group('$label as a key-encryption key', () {
    test('$prefix-1: a data key wraps and unwraps under its own id', () async {
      final kek = await create('kms');
      final dataKey = [for (var i = 0; i < 32; i++) i];
      final wrapped = await kek.wrap(dataKey, keyId: 'data-1');
      expect(wrapped, isNot(dataKey));
      expect(await kek.unwrap(wrapped, keyId: 'data-1'), dataKey);
    });

    test('$prefix-2: a wrapped key does not unwrap under another id '
        '(secrets.kek.failed)', () async {
      final kek = await create('kms');
      final wrapped = await kek.wrap(List.filled(32, 9), keyId: 'data-1');
      await expectLater(
        kek.unwrap(wrapped, keyId: 'data-2'),
        throwsA(
          isA<TomSecretsException>().having(
            (e) => e.key,
            'key',
            'secrets.kek.failed',
          ),
        ),
      );
    });

    test('$prefix-3: a keyring over it encrypts, rotates its data key, and '
        'rewraps keys of an application-held key under it', () async {
      final store = TomMemoryDataKeyStore();
      // A start on an application-held key...
      final aes = TomAesKeyEncryptionKey('aes-1', List.filled(32, 3));
      final start = TomFieldKeyring(store: store, keys: [aes]);
      await start.load();
      final first = await start.activeKeyId();
      final before = _seal(start, first, 'Ada');

      // ...moved to the service's key: it wraps from now on, and rewrap puts
      // every existing data key under it.
      final kek = await create('kms-1');
      final keyring = TomFieldKeyring(store: store, keys: [kek, aes]);
      await keyring.load();
      expect(await keyring.rewrap(), greaterThan(0));
      expect((await keyring.records()).map((r) => r.kekId).toSet(), {kek.id});
      final rotated = await keyring.rotateDataKey();
      expect(await keyring.activeKeyId(), rotated);
      final after = _seal(keyring, rotated, 'Grace');

      // A node holding only the service's key reads everything.
      final fresh = TomFieldKeyring(
        store: store,
        keys: [await create('kms-1')],
      );
      expect(await fresh.ensure([first, rotated]), isEmpty);
      expect(_open(fresh, first, before), 'Ada');
      expect(_open(fresh, rotated, after), 'Grace');
    });
  }, skip: skip);
}
