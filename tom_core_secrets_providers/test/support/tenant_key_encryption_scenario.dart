/// A tenant bringing its own key held in a key service: the scenario every
/// emulated key service runs (`tom_core_server`'s `TomTenantKeyEncryption`
/// over this package's key-encryption keys).
library;

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

/// What one key service offers the scenario.
class TenantKeyService {
  /// The service's hooks.
  TenantKeyService({
    required this.createKey,
    required this.keyFor,
    required this.rotate,
    required this.revoke,
    this.rewrapped,
  });

  /// Creates a tenant key in the service and answers its reference: kind, id
  /// and settings, no credential.
  final Future<TomTenantKekReference> Function(String name) createKey;

  /// Builds the key a reference names, reaching the service as the
  /// installation does.
  final Future<TomKeyEncryptionKey> Function(TomTenantKekReference reference)
  keyFor;

  /// Rotates the tenant's key in the service, answering the
  /// reference the tenant uses after it — the same one for a key that keeps
  /// its name across versions, a new one for a tenant moving to a new key.
  final Future<TomTenantKekReference> Function(TomTenantKekReference reference)
  rotate;

  /// Revokes the tenant's key in the service.
  final Future<void> Function(TomTenantKekReference reference) revoke;

  /// What a re-wrap is expected to have changed in the wrapped data key, when
  /// the service shows it (e.g. Vault's `vault:v2:` prefix).
  final Matcher? rewrapped;
}

/// Runs the scenario against [service], prefixing the test names with
/// [prefix].
void runTenantKeyEncryptionScenario(
  String prefix,
  TenantKeyService Function() service, {
  String? skip,
}) {
  group('$prefix: a tenant\'s own key', () {
    late TenantKeyService keys;
    late TomMemoryTenantKekStore store;
    late TomTenantKeyEncryption encryption;
    late List<TomTenantKekUnavailable> reports;
    var now = DateTime.utc(2026, 12, 21, 12);

    setUp(() {
      keys = service();
      store = TomMemoryTenantKekStore();
      reports = [];
      encryption = TomTenantKeyEncryption(
        store: store,
        keyFor: keys.keyFor,
        clock: () => now,
      );
      encryption.onUnavailable(reports.add);
    });

    /// Signs with the tenant's key opened from [sealed] and verifies the
    /// signature with its public half.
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

    test('$prefix-T1: the tenant\'s keys sign while its key is reachable, '
        'stop once it is revoked, and the revocation is reported', () async {
      final reference = await keys.createKey('acme-tenant-key');
      expect(reference.settings.keys.join(), isNot(contains('secret')));
      await encryption.enable('acme', reference);
      final material = TomTenantKeyMaterial.generate(TomJwtAlgorithm.es256);
      final keyId = material.toSigningKey().keyId;
      final sealed = await encryption.seal('acme', keyId, material.toJson());
      encryption.forget();
      await signsWith(sealed, keyId);
      expect(
        (await encryption.check('acme')).status,
        TomTenantKekStatus.available,
      );

      await keys.revoke(reference);
      await signsWith(sealed, keyId); // within the cache time
      now = now.add(encryption.cacheTime);
      await expectLater(
        signsWith(sealed, keyId),
        throwsA(
          isA<TomServerException>().having(
            (e) => e.key,
            'key',
            'tenant_kek.revoked',
          ),
        ),
      );
      expect(reports.last.tenant, 'acme');
      expect(reports.last.status, TomTenantKekStatus.revoked);
      expect(
        (await encryption.check('acme')).status,
        TomTenantKekStatus.revoked,
      );
    }, skip: skip);

    test('$prefix-T2: the cache renews in the background; a use does not '
        'wait for the key service', () async {
      final reference = await keys.createKey('acme-renewed-key');
      var calls = 0;
      encryption = TomTenantKeyEncryption(
        store: store,
        keyFor: (r) async {
          calls++;
          return keys.keyFor(r);
        },
        clock: () => now,
      );
      await encryption.enable('acme', reference);
      final material = TomTenantKeyMaterial.generate(TomJwtAlgorithm.eddsa);
      final keyId = material.toSigningKey().keyId;
      final sealed = await encryption.seal('acme', keyId, material.toJson());
      final afterEnable = calls;
      now = now.add(encryption.cacheTime - encryption.renewBefore);
      await encryption.renewDue();
      expect(calls, afterEnable + 1, reason: 'renewed in the background');
      now = now.add(encryption.cacheTime - const Duration(minutes: 1));
      await signsWith(sealed, keyId);
      expect(calls, afterEnable + 1, reason: 'the use did not call the KMS');
    }, skip: skip);

    test('$prefix-T3: a rotation of the tenant\'s key re-wraps, and the keys '
        'still open', () async {
      final reference = await keys.createKey('acme-rotated-key');
      await encryption.enable('acme', reference);
      final material = TomTenantKeyMaterial.generate(TomJwtAlgorithm.es256);
      final keyId = material.toSigningKey().keyId;
      final sealed = await encryption.seal('acme', keyId, material.toJson());
      final before = (await store.read('acme'))!.wrappedDataKey;
      final rotated = await keys.rotate(reference);
      await encryption.rewrap(
        'acme',
        to: rotated.id == reference.id ? null : rotated,
      );
      final after = (await store.read('acme'))!;
      expect(after.wrappedDataKey, isNot(before));
      expect(after.reference.id, rotated.id);
      if (keys.rewrapped case final expected?) {
        expect(String.fromCharCodes(after.wrappedDataKey), expected);
      }
      encryption.forget();
      await signsWith(sealed, keyId);
    }, skip: skip);
  });
}
