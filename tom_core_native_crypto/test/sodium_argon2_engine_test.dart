import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:test/test.dart';
import 'package:tom_core_native_crypto/tom_core_native_crypto.dart';
import 'package:tom_crypto/tom_crypto.dart';

/// The pointycastle (pure-Dart) result for [request] — the bytes tom_crypto
/// derived before a native engine existed.
Uint8List dartArgon2(TomArgon2Request request) {
  final generator = Argon2BytesGenerator()
    ..init(
      Argon2Parameters(
        switch (request.variant) {
          TomArgon2Variant.argon2d => Argon2Parameters.ARGON2_d,
          TomArgon2Variant.argon2i => Argon2Parameters.ARGON2_i,
          TomArgon2Variant.argon2id => Argon2Parameters.ARGON2_id,
        },
        request.salt,
        version: request.version,
        iterations: request.iterations,
        memory: request.memoryKiB,
        lanes: request.lanes,
        desiredKeyLength: request.keyLength,
      ),
    );
  final out = Uint8List(request.keyLength);
  generator.deriveKey(request.password, 0, out, 0);
  return out;
}

TomArgon2Request request({
  TomArgon2Variant variant = TomArgon2Variant.argon2id,
  int version = 0x13,
  int iterations = 2,
  int memoryKiB = 1024,
  int lanes = 1,
  int keyLength = 32,
  int saltLength = 16,
  String password = 'correct horse battery staple',
}) => TomArgon2Request(
  variant: variant,
  version: version,
  iterations: iterations,
  memoryKiB: memoryKiB,
  lanes: lanes,
  keyLength: keyLength,
  salt: Uint8List.fromList(List.generate(saltLength, (i) => i * 7)),
  password: Uint8List.fromList(utf8.encode(password)),
);

void main() {
  late TomSodiumArgon2Engine engine;

  setUpAll(() async {
    engine = TomSodiumArgon2Engine(await SodiumSumoInit.init());
  });

  group('derives the reference bytes', () {
    for (final (name, r) in [
      ('Argon2id, t=2, 1 MiB', request()),
      (
        'Argon2id, t=1, 8 MiB, 16 bytes',
        request(iterations: 1, memoryKiB: 8192, keyLength: 16),
      ),
      (
        'Argon2id, t=3, 4 MiB, 64 bytes',
        request(iterations: 3, memoryKiB: 4096, keyLength: 64),
      ),
      (
        'Argon2i, t=3, 1 MiB',
        request(variant: TomArgon2Variant.argon2i, iterations: 3),
      ),
      (
        'a password with characters above U+00FF',
        request(password: 'passĀword 世界'),
      ),
      ('an empty password', request(password: '')),
    ]) {
      test(name, () => expect(engine.derive(r), dartArgon2(r)));
    }
  });

  group('declines what libsodium cannot compute', () {
    for (final (name, r) in [
      ('more than one lane', request(lanes: 4)),
      ('Argon2d', request(variant: TomArgon2Variant.argon2d)),
      ('version 1.0', request(version: 0x10)),
      ('a salt that is not 16 bytes', request(saltLength: 32)),
      (
        'Argon2i with fewer than three passes',
        request(variant: TomArgon2Variant.argon2i, iterations: 2),
      ),
      ('an output shorter than 16 bytes', request(keyLength: 8)),
      ('less memory than libsodium allows', request(memoryKiB: 4)),
    ]) {
      test(name, () => expect(engine.derive(r), isNull));
    }
  });

  group('behind TomPasswordHasher', () {
    late String savedSpec;

    setUp(() async {
      savedSpec = TomPasswordHasher.globalSettingDefaultHashSpec;
      await TomNativeCrypto.install();
    });
    tearDown(() {
      TomNativeCrypto.uninstall();
      TomPasswordHasher.globalSettingDefaultHashSpec = savedSpec;
    });

    test('a hash made natively verifies in Dart, and the other way round', () {
      expect(TomNativeCrypto.isInstalled, isTrue);
      final (nativeHash, spec) = TomPasswordHasher.hashPassword('café');
      TomNativeCrypto.uninstall();
      expect(TomNativeCrypto.isInstalled, isFalse);
      expect(
        TomPasswordHasher.verifyPassword('café', nativeHash, spec),
        isTrue,
      );
      final (dartHash, _) = TomPasswordHasher.hashPassword('café');
      return TomNativeCrypto.install().then((_) {
        expect(
          TomPasswordHasher.verifyPassword('café', dartHash, spec),
          isTrue,
        );
        expect(
          TomPasswordHasher.verifyPassword('cafe', dartHash, spec),
          isFalse,
        );
      });
    });

    test(
      'a stored four-lane hash keeps verifying (in Dart) and is rehashed',
      () {
        TomPasswordHasher.globalSettingDefaultHashSpec =
            'Argon2;2id,13,1,1024,4,128;utf8-nfkc';
        final (oldHash, oldSpec) = TomPasswordHasher.hashPassword('old');
        TomPasswordHasher.globalSettingDefaultHashSpec = savedSpec;
        final result = TomPasswordHasher.verifyAndRehash(
          'old',
          oldHash,
          oldSpec,
        );
        expect(result.verified, isTrue);
        expect(result.newHashSpec, savedSpec);
      },
    );
  });
}
