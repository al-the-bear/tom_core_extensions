/// The post-quantum algorithms in tom_crypto's registry, and a device signing
/// in with each through tom_core_server's device-key sign-in — Ed25519,
/// ML-DSA-65, the composite ML-DSA-65 + Ed25519 — with a composite whose one
/// half is wrong refused.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_pqc/tom_core_pqc.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_pqc/tom_pqc.dart';

/// A device key: its algorithm, public key and signer.
class _Device {
  _Device(this.keyId, this.algorithm, this.publicKey, this.sign);

  final String keyId;
  final String algorithm;
  final Uint8List publicKey;
  final Future<Uint8List> Function(Uint8List message) sign;
}

Future<_Device> _ed25519(String keyId) async {
  final seed = TomEd25519Signature.generateSeed();
  return _Device(
    keyId,
    TomSignatures.ed25519,
    TomEd25519Signature.publicKeyOf(seed),
    (m) async => TomEd25519Signature.sign(seed, m),
  );
}

Future<_Device> _mlDsa65(String keyId) async {
  final pair = MlDsa65.generateKeyPair();
  return _Device(
    keyId,
    TomSignatures.mlDsa65,
    pair.publicKey,
    (m) async => MlDsa65.sign(m, pair.secretKey),
  );
}

Future<_Device> _composite(String keyId) async {
  final pair = await MlDsa65Ed25519.generateKeyPair();
  return _Device(
    keyId,
    TomSignatures.mlDsa65Ed25519,
    pair.publicKey,
    (m) => MlDsa65Ed25519.sign(m, pair.secretKey),
  );
}

TomPrincipal _principal(String username) => TomPrincipal(
  authenticated: true,
  context: {},
  user: TomUser(id: username, username: username, attributes: {}),
  aci: TomAccessControlInformation(roles: const ['device']),
);

TomAuthenticationMessage _message(String password) => TomAuthenticationMessage()
  ..client = 'device'
  ..password = password
  ..clientLanguage = 'en'
  ..clientCountry = 'US'
  ..clientTimezone = 'UTC';

void main() {
  final server = TomAuthenticationServer();
  late TomMemoryDeviceKeyDirectory directory;
  late TomAuthenticationService saved;
  late bool savedProtection;

  setUpAll(() async {
    // A pair of the suite's own: tom_crypto's published sample pair is
    // refused outside development mode.
    final pair = await RsaKeyHelper.computeRSAKeyPair(
      RsaKeyHelper.getSecureRandom(),
    );
    TomJwtConfiguration.defaultSignConfiguration = TomJwtConfiguration(
      SecretKey('tom-core-pqc-test-suite-secret'),
      JWTAlgorithm.HS256,
      pair.privateKey as RSAPrivateKey,
      pair.publicKey as RSAPublicKey,
    );
  });

  setUp(() {
    TomSignatures.reset();
    TomPqcSignatures.install();
    TomMemoryKeyChallengeStore.shared.clear();
    directory = TomMemoryDeviceKeyDirectory();
    saved = TomAuthenticationServer.globalSettingUserAuthenticationService;
    savedProtection = TomResourceKeyProtection.globalSettingProtectionDefault;
    TomResourceKeyProtection.globalSettingProtectionDefault = false;
    TomAuthenticationServer.globalSettingUserAuthenticationService =
        TomKeyChallengeAuthenticationService(directory: directory);
  });

  tearDown(() {
    TomSignatures.reset();
    TomAuthenticationServer.globalSettingUserAuthenticationService = saved;
    TomResourceKeyProtection.globalSettingProtectionDefault = savedProtection;
  });

  void enrol(_Device device) => directory.add(
    TomDeviceKey(
      keyId: device.keyId,
      publicKey: device.publicKey,
      algorithm: device.algorithm,
      principal: _principal('device-${device.keyId}'),
      tenant: 'acme',
    ),
  );

  Future<TomAuthenticationResult> signIn(
    _Device device, {
    Uint8List Function(Uint8List signature)? tamper,
  }) async {
    final challenge = await server.beginKeyChallenge(device.keyId);
    var signature = await device.sign(challenge.message);
    if (tamper != null) signature = tamper(signature);
    return server.authenticateKeyChallenge(
      _message(
        TomKeyChallengeCredential(
          keyId: device.keyId,
          challenge: challenge.challenge,
          signature: base64Url.encode(signature),
        ).toSubmission(),
      ),
    );
  }

  group('the registry', () {
    test('PQC-01: install registers both algorithms beside Ed25519', () {
      expect(TomSignatures.names, {
        TomSignatures.ed25519,
        TomSignatures.mlDsa65,
        TomSignatures.mlDsa65Ed25519,
      });
      TomPqcSignatures.install();
      expect(TomSignatures.names, hasLength(3), reason: 'idempotent');
    });

    test(
      'PQC-02: malformed keys and signatures are invalid, not errors',
      () async {
        for (final name in [
          TomSignatures.mlDsa65,
          TomSignatures.mlDsa65Ed25519,
        ]) {
          expect(
            await TomSignatures.verify(
              name,
              Uint8List(10),
              Uint8List.fromList([1, 2, 3]),
              Uint8List(10),
            ),
            isFalse,
            reason: name,
          );
        }
      },
    );
  });

  group('signing a device in', () {
    for (final (label, make) in [
      ('Ed25519', _ed25519),
      ('ML-DSA-65', _mlDsa65),
      ('ML-DSA-65 + Ed25519', _composite),
    ]) {
      test('PQC-03: $label signs in, with the tenant claim', () async {
        final device = await make('key-$label');
        enrol(device);
        final result = await signIn(device);
        expect(result.error, isEmpty, reason: label);
        expect(
          TomClientJwtToken(result.authenticationToken).payload?['tenant'],
          'acme',
        );
      });

      test('PQC-04: $label — another key\'s signature is refused', () async {
        final device = await make('key-$label');
        final other = await make('other-$label');
        enrol(device);
        final impostor = _Device(
          device.keyId,
          device.algorithm,
          device.publicKey,
          other.sign,
        );
        expect(
          (await signIn(impostor)).error,
          'login.error.device-key.invalid',
        );
      });
    }

    test(
      'PQC-05: a composite signature with either half wrong is refused',
      () async {
        final device = await _composite('composite');
        enrol(device);
        const mlDsaLength = MlDsa65.signatureLength;
        // A flipped byte in the ML-DSA-65 half, then in the Ed25519 half.
        for (final at in [10, mlDsaLength + 10]) {
          final result = await signIn(
            device,
            tamper: (s) => Uint8List.fromList(s)..[at] ^= 0x01,
          );
          expect(result.error, 'login.error.device-key.invalid', reason: '$at');
        }
        // The ML-DSA-65 half of another key's composite, with this Ed25519 half.
        final other = await _composite('other');
        final challenge = await server.beginKeyChallenge(device.keyId);
        final mine = await device.sign(challenge.message);
        final theirs = await other.sign(challenge.message);
        final spliced = Uint8List.fromList([
          ...theirs.sublist(0, mlDsaLength),
          ...mine.sublist(mlDsaLength),
        ]);
        final result = await server.authenticateKeyChallenge(
          _message(
            TomKeyChallengeCredential(
              keyId: device.keyId,
              challenge: challenge.challenge,
              signature: base64Url.encode(spliced),
            ).toSubmission(),
          ),
        );
        expect(result.error, 'login.error.device-key.invalid');
        // And the untouched composite still signs in.
        expect((await signIn(device)).error, isEmpty);
      },
    );

    test('PQC-06: without install, an ML-DSA-65 key never signs in', () async {
      TomSignatures.reset();
      final device = await _mlDsa65('unregistered');
      enrol(device);
      expect((await signIn(device)).error, 'login.error.device-key.invalid');
    });
  });
}
