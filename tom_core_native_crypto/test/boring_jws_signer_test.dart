import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;
import 'package:test/test.dart';
import 'package:tom_core_native_crypto/tom_core_native_crypto.dart';
import 'package:tom_crypto/tom_crypto.dart';

import 'support/keys.dart';

void main() {
  final signer = TomBoringJwsSigner();
  final body = Uint8List.fromList(
    utf8.encode('eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiJhIn0'),
  );

  group('RS256', () {
    final (private, public) = rsaKeyPair();

    test('a native signature is the Dart signature (PKCS#1 v1.5 is '
        'deterministic) and verifies both ways', () {
      final native = signer.sign('RS256', private, body)!;
      expect(native, jwt.JWTAlgorithm.RS256.sign(private, body));
      expect(jwt.JWTAlgorithm.RS256.verify(public, body, native), isTrue);
      expect(signer.verify('RS256', public, body, native), isTrue);
    });

    test('an OpenSSL 3 key, whose d is reduced modulo lambda(n), signs '
        'natively as in Dart', () {
      final pem = File('test/fixtures/openssl3_lambda_private.pem')
          .readAsStringSync();
      final key = jwt.RSAPrivateKey(pem);
      // pointycastle's exponent for this key is wrong; the signer must not
      // hand it to BoringSSL.
      expect(key.key.publicExponent, isNot(BigInt.from(65537)));
      final native = signer.sign('RS256', key, body)!;
      expect(native, jwt.JWTAlgorithm.RS256.sign(key, body));
      final public = jwt.RSAPublicKey.raw(RsaKeyHelper.publicKeyOf(key.key));
      expect(signer.verify('RS256', public, body, native), isTrue);
    });

    test('a signing failure names BoringSSL\'s own reason', () {
      // A 384-bit key is too small for a SHA-256 PKCS #1 v1.5 signature.
      final (tiny, _) = rsaKeyPairOf(384);
      expect(
        () => signer.sign('RS256', tiny, body),
        throwsA(
          isA<TomNativeCryptoException>()
              .having((e) => e.key, 'key', 'native_crypto.error.boringssl')
              .having(
                (e) => e.defaultUserMessage,
                'message',
                matches(RegExp(r'RS256 sign: error:[0-9A-F]+:RSA')),
              ),
        ),
      );
    });

    test('a 3072-bit key signs and verifies', () {
      final (private3072, public3072) = rsaKeyPairOf(3072);
      final native = signer.sign('RS256', private3072, body)!;
      expect(native, hasLength(384));
      expect(jwt.JWTAlgorithm.RS256.verify(public3072, body, native), isTrue);
    });

    test('a tampered body or signature does not verify', () {
      final native = signer.sign('RS256', private, body)!;
      final other = Uint8List.fromList([...body, 0x2e]);
      expect(signer.verify('RS256', public, other, native), isFalse);
      final forged = Uint8List.fromList(native)..[0] ^= 1;
      expect(signer.verify('RS256', public, body, forged), isFalse);
      expect(signer.verify('RS256', public, body, Uint8List(3)), isFalse);
    });
  });

  group('ES256', () {
    final (private, public) = ecKeyPair();

    test('a native signature is r || s and verifies in Dart and natively', () {
      final native = signer.sign('ES256', private, body)!;
      expect(native, hasLength(64));
      expect(jwt.JWTAlgorithm.ES256.verify(public, body, native), isTrue);
      expect(signer.verify('ES256', public, body, native), isTrue);
    });

    test('a Dart signature verifies natively', () {
      final dart = jwt.JWTAlgorithm.ES256.sign(private, body);
      expect(signer.verify('ES256', public, body, dart), isTrue);
    });

    test('a tampered body, signature or length does not verify', () {
      final native = signer.sign('ES256', private, body)!;
      final other = Uint8List.fromList([...body, 0x2e]);
      expect(signer.verify('ES256', public, other, native), isFalse);
      final forged = Uint8List.fromList(native)..[10] ^= 1;
      expect(signer.verify('ES256', public, body, forged), isFalse);
      expect(signer.verify('ES256', public, body, native.sublist(1)), isFalse);
      final (_, stranger) = ecKeyPair();
      expect(signer.verify('ES256', stranger, body, native), isFalse);
    });
  });

  group('declines what it does not compute', () {
    final (rsaPrivate, rsaPublic) = rsaKeyPair();
    final (ecPrivate, ecPublic) = ecKeyPair();

    test('another algorithm', () {
      final secret = jwt.SecretKey('s3cret');
      expect(signer.sign('HS256', secret, body), isNull);
      expect(signer.sign('RS384', rsaPrivate, body), isNull);
      expect(signer.verify('ES384', ecPublic, body, Uint8List(96)), isNull);
    });

    test('a key of the wrong kind', () {
      expect(signer.sign('RS256', ecPrivate, body), isNull);
      expect(signer.sign('ES256', rsaPrivate, body), isNull);
      expect(signer.sign('RS256', rsaPublic, body), isNull);
      expect(signer.verify('RS256', rsaPrivate, body, Uint8List(256)), isNull);
    });

    test('a key converted once is not reused for another algorithm or '
        'role', () {
      // The conversion is cached per key object: a cache hit must decline
      // what a first conversion declines, not sign RS384 or ES256 with the
      // RS256 key it converted.
      final (private, public) = rsaKeyPairOf(2048);
      expect(signer.sign('RS256', private, body), isNotNull);
      expect(signer.sign('RS384', private, body), isNull);
      expect(signer.sign('ES256', private, body), isNull);
      expect(signer.verify('RS256', private, body, Uint8List(256)), isNull);
      expect(signer.verify('RS256', public, body, Uint8List(256)), isFalse);
      expect(signer.sign('RS256', public, body), isNull);
    });

    test('an EC key on another curve', () {
      final (k1Private, _) = ecKeyPair(curve: 'secp384r1');
      expect(signer.sign('ES256', k1Private, body), isNull);
    });
  });

  test('a key BoringSSL refuses raises native_crypto.error.boringssl', () {
    // A private scalar of zero is no P-256 key: BoringSSL refuses to set it.
    final zero = jwt.ECPrivateKey.raw(
      pc.ECPrivateKey(BigInt.zero, pc.ECDomainParameters('prime256v1')),
    );
    expect(
      () => signer.sign('ES256', zero, body),
      throwsA(
        isA<TomNativeCryptoException>().having(
          (e) => e.key,
          'key',
          'native_crypto.error.boringssl',
        ),
      ),
    );
  });

  group('behind token minting and TomJws', () {
    setUp(() async => TomNativeCrypto.install());
    tearDown(TomNativeCrypto.uninstall);

    for (final (name, algorithm, pair) in [
      ('RS256', jwt.JWTAlgorithm.RS256, rsaKeyPair()),
      ('ES256', jwt.JWTAlgorithm.ES256, ecKeyPair()),
    ]) {
      test('a $name token minted natively verifies in Dart and natively', () {
        final (jwt.JWTKey private, jwt.JWTKey public) = pair;
        final config = TomJwtConfiguration(
          private,
          algorithm,
          testRsaPrivateKey,
          testRsaPublicKey,
        )..keyId = 'k1';
        final token = TomServerJwtToken({
          'sub': 'alice',
          'role': 'admin',
        }, signingConfiguration: config).getJWT('tom');

        final verified = jwt.JWT.verify(
          token,
          public,
          checkExpiresIn: false,
          issuer: 'tom',
        );
        expect(verified.payload['sub'], 'alice');
        expect(verified.header?['kid'], 'k1');
        expect(TomJws.verifySignature(token, public, algorithm), isTrue);

        // A token minted in Dart verifies natively.
        TomNativeCrypto.uninstall();
        final dartToken = TomServerJwtToken({
          'sub': 'bob',
        }, signingConfiguration: config).getJWT('tom');
        return TomNativeCrypto.install().then((_) {
          expect(TomJws.verifySignature(dartToken, public, algorithm), isTrue);
          final parts = dartToken.split('.');
          final tampered =
              '${parts[0]}.${base64Url.encode(utf8.encode('{"sub":"eve"}')).replaceAll('=', '')}.${parts[2]}';
          expect(TomJws.verifySignature(tampered, public, algorithm), isFalse);
        });
      });
    }
  });
}
