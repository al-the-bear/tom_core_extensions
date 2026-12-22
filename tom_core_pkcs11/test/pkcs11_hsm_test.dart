/// The `pkcs11` key kind against a real PKCS #11 module — SoftHSM2 in a
/// Linux container, started by `tool/run_pkcs11_tests.sh` — and a tenant whose
/// keys are wrapped by an HSM key reached with a PIN kept in its key material:
/// it signs, stops when the HSM key is revoked, has the emergency key stand
/// in, and goes back to its HSM once it answers again.
///
/// Skips itself where `TOM_PKCS11_MODULE` names no module; the token
/// `TOM_PKCS11_TOKEN` (default `acme`) must be initialized with the user PIN
/// `TOM_PKCS11_PIN` (default `1234`).
@Tags(['pkcs11'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:test/test.dart';
import 'package:tom_core_pkcs11/tom_core_pkcs11.dart';
import 'package:tom_core_server/tom_core_server.dart';

final String? _module = Platform.environment['TOM_PKCS11_MODULE'];
final String _token = Platform.environment['TOM_PKCS11_TOKEN'] ?? 'acme';
final String _pin = Platform.environment['TOM_PKCS11_PIN'] ?? '1234';

Uint8List _pinBytes([String pin = '']) =>
    Uint8List.fromList(utf8.encode(pin.isEmpty ? _pin : pin));

TomProtectedValue _protected(String text) =>
    TomProtectedValue.fromBytes(Uint8List.fromList(utf8.encode(text)));

/// Provisions an AES key labelled [label] on the token.
void _generate(String label) => TomPkcs11Module.open(
  _module!,
).withSession(_token, _pinBytes(), (s) => s.generateAesKey(label));

/// Revokes the key labelled [label]: destroyed on the token.
void _destroy(String label) =>
    TomPkcs11Module.open(_module!).withSession(_token, _pinBytes(), (s) {
      final key = s.findSecretKey(label);
      if (key != null) s.destroy(key);
    });

Matcher _failedWith(int status) => throwsA(
  isA<TomSecretsException>()
      .having((e) => e.key, 'key', 'secrets.kek.failed')
      .having((e) => e.parameters?['status'], 'status', status),
);

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

void main() {
  final skip = _module == null || !File(_module!).existsSync()
      ? 'No PKCS #11 module (TOM_PKCS11_MODULE) — run '
            'tool/run_pkcs11_tests.sh'
      : null;
  final run = DateTime.now().microsecondsSinceEpoch;
  TomPkcs11KeyEncryptionKey key(String label, String pin) =>
      TomPkcs11KeyEncryptionKey(
        id: label,
        module: _module ?? '',
        tokenLabel: _token,
        keyLabel: label,
        pin: _protected(pin),
      );

  group('the HSM key', () {
    test(
      'HSM-1: wraps and unwraps a data key; the data key\'s id is bound',
      () async {
        final label = 'kek-$run-1';
        _generate(label);
        final hsm = key(label, _pin);
        final dataKey = List<int>.generate(32, (i) => i);
        final wrapped = await hsm.wrap(dataKey, keyId: 'd1');
        expect(wrapped, hasLength(12 + 32 + 16));
        expect(await hsm.unwrap(wrapped, keyId: 'd1'), dataKey);
        await expectLater(hsm.unwrap(wrapped, keyId: 'd2'), _failedWith(400));
      },
      skip: skip,
    );

    test('HSM-2: a wrong PIN is refused (401), a revoked key (404), an '
        'unknown token does not answer (503)', () async {
      final label = 'kek-$run-2';
      _generate(label);
      final wrapped = await key(label, _pin).wrap([1, 2, 3], keyId: 'd');
      await expectLater(
        key(label, '0000').unwrap(wrapped, keyId: 'd'),
        _failedWith(401),
      );
      _destroy(label);
      await expectLater(
        key(label, _pin).unwrap(wrapped, keyId: 'd'),
        _failedWith(404),
      );
      await expectLater(
        TomPkcs11KeyEncryptionKey(
          id: 'x',
          module: _module ?? '',
          tokenLabel: 'no-such-token',
          keyLabel: label,
          pin: _protected(_pin),
        ).wrap([1], keyId: 'd'),
        _failedWith(503),
      );
    }, skip: skip);
  });

  group('a tenant whose keys are wrapped by its HSM', () {
    late TomTenantKeyEncryption encryption;
    late TomMemoryTenantKekMaterialStore materials;
    late List<TomTenantKekUnavailable> reports;
    var now = DateTime.utc(2026, 12, 21, 12);

    setUp(() {
      TomPkcs11KeyEncryptionKey.register();
      materials = TomMemoryTenantKekMaterialStore();
      reports = [];
      encryption = TomTenantKeyEncryption(
        store: TomMemoryTenantKekStore(),
        materials: materials,
        clock: () => now,
      )..onUnavailable(reports.add);
    });

    Future<void> signsWith(String sealed, String keyId) async {
      final material = TomTenantKeyMaterial.fromJson(
        await encryption.open('acme', keyId, sealed),
      ).toSigningKey();
      final token = jwt
          .JWT({'sub': 'alice'})
          .sign(
            material.signingKey,
            algorithm: material.publicKey.algorithm.algorithm,
          );
      jwt.JWT.verify(token, material.publicKey.verificationKey);
    }

    test('HSM-3: signs with the PIN kept as its HSM credential, and stops '
        'when the HSM key is revoked', () async {
      final label = 'tenant-$run-3';
      _generate(label);
      final reference = TomTenantKekReference(
        kind: TomPkcs11KeyEncryptionKey.kind,
        id: label,
        settings: {'module': _module, 'tokenLabel': _token, 'keyLabel': label},
      );
      await encryption.enable('acme', reference, credential: _protected(_pin));
      expect(
        jsonEncode(reference.toJson()),
        isNot(contains(_pin)),
        reason: 'the PIN is kept apart, never with the reference',
      );
      final pin = await materials.read(
        'acme',
        TomTenantKekMaterialKind.hsmCredential,
      );
      expect(pin!.value.reveal(), _pin);
      final material = TomTenantKeyMaterial.generate(TomJwtAlgorithm.es256);
      final keyId = material.toSigningKey().keyId;
      final sealed = await encryption.seal('acme', keyId, material.toJson());
      encryption.forget();
      await signsWith(sealed, keyId);

      _destroy(label);
      encryption.forget();
      await expectLater(
        signsWith(sealed, keyId),
        _throwsKey('tenant_kek.revoked'),
      );
      expect(reports.last.status, TomTenantKekStatus.revoked);
      expect(
        (await encryption.check('acme')).status,
        TomTenantKekStatus.revoked,
      );
    }, skip: skip);

    test('HSM-4: the emergency key stands in while the HSM key is gone; the '
        'tenant goes back to its HSM once it answers for the stability '
        'period', () async {
      final label = 'tenant-$run-4';
      _generate(label);
      await encryption.enable(
        'acme',
        TomTenantKekReference(
          kind: TomPkcs11KeyEncryptionKey.kind,
          id: label,
          settings: {
            'module': _module,
            'tokenLabel': _token,
            'keyLabel': label,
          },
        ),
        credential: _protected(_pin),
      );
      _destroy(label);
      encryption.forget();
      await encryption.setTemporaryKey('acme');
      final material = TomTenantKeyMaterial.generate(TomJwtAlgorithm.es256);
      final keyId = material.toSigningKey().keyId;
      final sealed = await encryption.seal('acme', keyId, material.toJson());
      encryption.forget();
      await signsWith(sealed, keyId);

      const stability = Duration(hours: 1);
      expect(
        await encryption.tryReturn('acme', stability: stability),
        TomTenantKekReturn.ownKeyFailing,
      );
      _generate(label); // the tenant's HSM has its key again
      expect(
        await encryption.tryReturn('acme', stability: stability),
        TomTenantKekReturn.waiting,
      );
      now = now.add(stability);
      expect(
        await encryption.tryReturn('acme', stability: stability),
        TomTenantKekReturn.returned,
      );
      encryption.forget();
      await signsWith(sealed, keyId);
      _destroy(label);
      encryption.forget();
      await expectLater(
        signsWith(sealed, keyId),
        _throwsKey('tenant_kek.revoked'),
        reason: 'the keys made under the emergency key are the HSM\'s now',
      );
    }, skip: skip);
  });
}
