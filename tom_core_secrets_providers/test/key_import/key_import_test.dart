/// The key importers of every supported key service, against fakes that
/// unwrap the import as the service does: a generated key and the keys of an
/// encrypted PKCS #8 and a PKCS #12 file reach each service intact, and
/// nothing the importer sent holds the key in clear. And the tenant-key
/// generation: imported, split 3 of 5, forgotten.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/tom_core_secrets_providers.dart';
import 'package:tom_crypto/tom_crypto.dart';

import 'fake_key_services.dart';

const _passphrase = 'tenant key passphrase';

Uint8List _fixture(String name) =>
    File('test/fixtures/key_files/$name').readAsBytesSync();

/// Whether any of [bodies] holds [material]: raw, or in hex, base64 or
/// base64url, at any alignment.
bool _leaks(List<Uint8List> bodies, Uint8List material) {
  final needles = <List<int>>[
    material,
    utf8.encode(_hex(material)),
    for (var shift = 0; shift < 3; shift++) ..._base64Cores(material, shift),
  ];
  return bodies.any(
    (body) => needles.any((needle) => _indexOf(body, needle) >= 0),
  );
}

/// The base64 and base64url characters that encode [bytes] from offset
/// [shift] on, whatever came before: the inner run, free of the edges.
List<List<int>> _base64Cores(Uint8List bytes, int shift) {
  final aligned = bytes.sublist(shift, shift + (bytes.length - shift) ~/ 3 * 3);
  final text = base64.encode(aligned);
  return [utf8.encode(text), utf8.encode(base64Url.encode(aligned))];
}

String _hex(List<int> bytes) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

int _indexOf(List<int> haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return i;
  }
  return -1;
}

final _services = <String, FakeKeyService Function()>{
  'aws-kms': FakeAwsKms.new,
  'vault-transit': FakeVaultTransit.new,
  'gcp-kms': FakeGcpKms.new,
  'azure-managed-hsm': FakeAzureManagedHsm.new,
};

void main() {
  group('the key type of material', () {
    test('32 bytes are an AES-256 key', () {
      expect(TomImportKeyType.of(Uint8List(32)), TomImportKeyType.aes256);
    });

    test('a PKCS #8 RSA 2048 key and a P-256 key', () {
      expect(
        TomImportKeyType.of(_fixture('rsa_plain.der')),
        TomImportKeyType.rsa2048,
      );
      expect(
        TomImportKeyType.of(_fixture('ec_plain.der')),
        TomImportKeyType.ecP256,
      );
    });

    test('anything else is refused', () {
      for (final bytes in [Uint8List(16), Uint8List(300), Uint8List(0)]) {
        expect(
          () => TomImportKeyType.of(bytes),
          throwsA(
            isA<TomSecretsException>().having(
              (e) => e.key,
              'key',
              'secrets.key_import.unsupported_key',
            ),
          ),
        );
      }
    });
  });

  for (final MapEntry(key: name, value: make) in _services.entries) {
    group(name, () {
      test('imports a generated AES-256 key, wrapped', () async {
        final fake = make();
        final key = TomSecureBytes.generate(32);
        final material = TomProtectedValue.fromBytes(Uint8List.fromList(key));
        final imported = await fake.importer.importKey('tenant-a', material);
        expect(fake.imported, key);
        expect(_leaks(fake.bodies, key), isFalse);
        expect(imported.service, name);
        expect(imported.type, TomImportKeyType.aes256);
        expect(imported.fingerprint, material.digest);
        expect(imported.keyId, isNotEmpty);
      });

      for (final (file, plain, type) in [
        ('rsa_pbes2_aes256.pem', 'rsa_plain.der', TomImportKeyType.rsa2048),
        ('rsa_aes256.p12', 'rsa_plain.der', TomImportKeyType.rsa2048),
        ('ec_nocerts.p12', 'ec_plain.der', TomImportKeyType.ecP256),
      ]) {
        test('imports the key of $file, wrapped', () async {
          final fake = make();
          final imported = await TomTenantKeyGeneration.importFile(
            fake.importer,
            'uploaded',
            _fixture(file),
            TomProtectedValue.of(_passphrase),
          );
          final expected = _fixture(plain);
          expect(fake.imported, expected);
          expect(_leaks(fake.bodies, expected), isFalse);
          expect(imported.type, type);
          expect(
            imported.fingerprint,
            TomProtectedValue.fromBytes(Uint8List.fromList(expected)).digest,
          );
        });
      }

      for (final (file, passphrase) in [
        ('aes256_secret.p12', _passphrase),
        ('aes256_secret.jwk.json', null),
        ('aes256_secret.key', null),
      ]) {
        test('imports the AES-256 key of $file, wrapped', () async {
          final fake = make();
          final imported = await TomTenantKeyGeneration.importFile(
            fake.importer,
            'uploaded-secret',
            _fixture(file),
            passphrase == null ? null : TomProtectedValue.of(passphrase),
          );
          final expected = _fixture('aes256_secret.key');
          expect(fake.imported, expected);
          expect(_leaks(fake.bodies, expected), isFalse);
          expect(imported.type, TomImportKeyType.aes256);
        });
      }
    });
  }

  group('what each service is told', () {
    test('AWS KMS: an EXTERNAL key of the type, with its alias', () async {
      final fake = FakeAwsKms();
      final imported = await fake.importer.importKey(
        'tenant-a',
        TomProtectedValue.fromBytes(TomSecureBytes.generate(32)),
      );
      expect(fake.importedType, 'SYMMETRIC_DEFAULT');
      expect(fake.alias, 'alias/tenant-a');
      expect(imported.keyId, 'arn:aws:kms:eu-central-1:1:key/k-1');
    });

    test('AWS KMS, RSAES_OAEP_SHA_256: AES and EC keys encrypted directly, '
        'never in clear; an RSA key refused before any request', () async {
      for (final (material, type) in [
        (TomSecureBytes.generate(32), 'SYMMETRIC_DEFAULT'),
        (_fixture('ec_plain.der'), 'ECC_NIST_P256'),
      ]) {
        final fake = FakeAwsKms(
          wrappingAlgorithm: TomAwsKmsKeyImporter.rsaesOaepSha256,
        );
        await fake.importer.importKey(
          'direct',
          TomProtectedValue.fromBytes(Uint8List.fromList(material)),
        );
        expect(fake.askedAlgorithm, 'RSAES_OAEP_SHA_256');
        expect(fake.importedType, type);
        expect(fake.imported, material);
        expect(_leaks(fake.bodies, material), isFalse);
      }
      final fake = FakeAwsKms(
        wrappingAlgorithm: TomAwsKmsKeyImporter.rsaesOaepSha256,
      );
      await expectLater(
        fake.importer.importKey(
          'rsa',
          TomProtectedValue.fromBytes(_fixture('rsa_plain.der')),
        ),
        throwsA(
          isA<TomSecretsException>().having(
            (e) => e.key,
            'key',
            'secrets.key_import.unsupported_key',
          ),
        ),
      );
      expect(fake.bodies, isEmpty);
    });

    test('Vault Transit: aes256-gcm96 and ecdsa-p256', () async {
      final fake = FakeVaultTransit();
      await fake.importer.importKey(
        'a',
        TomProtectedValue.fromBytes(TomSecureBytes.generate(32)),
      );
      expect(fake.importedType, 'aes256-gcm96');
      await fake.importer.importKey(
        'b',
        TomProtectedValue.fromBytes(_fixture('ec_plain.der')),
      );
      expect(fake.importedType, 'ecdsa-p256');
    });

    test('Cloud KMS: the pending job is waited for; version 1', () async {
      final fake = FakeGcpKms();
      final imported = await fake.importer.importKey(
        'tenant-a',
        TomProtectedValue.fromBytes(TomSecureBytes.generate(32)),
      );
      expect(fake.polls, 1);
      expect(fake.importedType, 'GOOGLE_SYMMETRIC_ENCRYPTION');
      expect(
        imported.keyId,
        'projects/p/locations/europe-west3/keyRings/tenants/cryptoKeys/tenant-a',
      );
      expect(imported.version, '1');
    });

    test('Managed HSM: a BYOK blob for the key-exchange key', () async {
      final fake = FakeAzureManagedHsm();
      final imported = await fake.importer.importKey(
        'tenant-a',
        TomProtectedValue.fromBytes(TomSecureBytes.generate(32)),
      );
      expect(fake.importedType, 'oct-HSM');
      expect(fake.blob!['schema_version'], '1.0.0');
      expect(fake.blob!['header'], {
        'kid': 'https://tenants.managedhsm.example/keys/kek/v1',
        'alg': 'dir',
        'enc': 'CKM_RSA_AES_KEY_WRAP',
      });
      expect(imported.version, 'v7');
    });
  });

  group('tenant key generation', () {
    test('imports the key, answers 5 shares of which any 3 restore it, '
        'keeps its fingerprint', () async {
      final fake = FakeVaultTransit();
      final generated = await TomTenantKeyGeneration.generate(
        fake.importer,
        'tenant-a',
      );
      expect(generated.shares, hasLength(5));
      expect(
        generated.fingerprint,
        TomProtectedValue.fromBytes(Uint8List.fromList(fake.imported!)).digest,
      );
      for (final chosen in [
        [0, 1, 2],
        [0, 2, 4],
        [1, 3, 4],
        [2, 3, 4],
      ]) {
        final restored = TomShamir.combine([
          for (final i in chosen)
            TomRecoveryShare.parse(
              generated.shares[i].text,
              checkCode: generated.shares[i].checkCode,
            ),
        ], expectedDigest: generated.fingerprint);
        expect(restored.withRevealed(Uint8List.fromList), fake.imported);
      }
      expect(
        () => TomShamir.combine(generated.shares.take(2)),
        throwsA(isA<TomShamirException>()),
      );
      expect(_leaks(fake.bodies, fake.imported!), isFalse);
      generated.disposeShares();
      expect(() => generated.shares.first.text, throwsStateError);
    });

    test(
      'a generated key is recovered from 3 of its saved shares and '
      'imported again; from 2, or with a mistyped share, it is not',
      () async {
        final fake = FakeVaultTransit();
        final generated = await TomTenantKeyGeneration.generate(
          fake.importer,
          'tenant-a',
        );
        final original = fake.imported!;
        // What the keepers saved: each share's text and its check code.
        final saved = [
          for (final share in generated.shares) (share.text, share.checkCode),
        ];
        generated.disposeShares();
        TomRecoveryShare read(int i) =>
            TomRecoveryShare.parse(saved[i].$1, checkCode: saved[i].$2);

        final restored = TomTenantKeyGeneration.recover([
          read(4),
          read(0),
          read(2),
        ], fingerprint: generated.fingerprint);
        expect(restored.withRevealed(Uint8List.fromList), original);
        restored.dispose();

        final again = FakeVaultTransit();
        final imported = await TomTenantKeyGeneration.recoverInto(
          again.importer,
          'tenant-a-recovered',
          [read(1), read(3), read(4)],
          fingerprint: generated.fingerprint,
        );
        expect(again.imported, original);
        expect(imported.fingerprint, generated.fingerprint);
        expect(_leaks(again.bodies, original), isFalse);

        expect(
          () => TomTenantKeyGeneration.recover([
            read(0),
            read(1),
          ], fingerprint: generated.fingerprint),
          throwsA(
            isA<TomShamirException>().having(
              (e) => e.key,
              'key',
              'crypto.shamir.too_few_shares',
            ),
          ),
        );
        final text = saved[3].$1;
        final at = text.length - 10;
        expect(
          () => TomRecoveryShare.parse(
            text.substring(0, at) +
                (text[at] == 'a' ? 'b' : 'a') +
                text.substring(at + 1),
            checkCode: saved[3].$2,
          ),
          throwsA(isA<TomShamirException>()),
        );
        expect(
          () => TomTenantKeyGeneration.recover([
            read(0),
            read(1),
            read(2),
          ], fingerprint: '00' * 32),
          throwsA(
            isA<TomShamirException>().having(
              (e) => e.key,
              'key',
              'crypto.shamir.wrong_secret',
            ),
          ),
        );
      },
    );

    test('a failed import leaves no share', () async {
      final failing = _FailingImporter();
      await expectLater(
        TomTenantKeyGeneration.generate(failing, 'tenant-a'),
        throwsA(isA<TomSecretsException>()),
      );
      expect(failing.material!.isDisposed, isTrue);
    });

    test('the key is disposed once imported and split', () async {
      final recording = _RecordingImporter();
      await TomTenantKeyGeneration.generate(recording, 'tenant-a');
      expect(recording.material!.isDisposed, isTrue);
    });
  });
}

class _FailingImporter implements TomKeyImporter {
  TomProtectedValue? material;

  @override
  String get service => 'failing';

  @override
  Set<TomImportKeyType> get supportedTypes => {TomImportKeyType.aes256};

  @override
  Future<TomImportedKey> importKey(
    String name,
    TomProtectedValue material, {
    TomImportKeyType? type,
  }) async {
    this.material = material;
    throw TomSecretsException('secrets.key_import.failed', 'refused');
  }
}

class _RecordingImporter implements TomKeyImporter {
  TomProtectedValue? material;

  @override
  String get service => 'recording';

  @override
  Set<TomImportKeyType> get supportedTypes => {TomImportKeyType.aes256};

  @override
  Future<TomImportedKey> importKey(
    String name,
    TomProtectedValue material, {
    TomImportKeyType? type,
  }) async {
    this.material = material;
    return TomImportedKey(
      service: service,
      keyId: name,
      type: TomImportKeyType.aes256,
      fingerprint: material.digest,
    );
  }
}
