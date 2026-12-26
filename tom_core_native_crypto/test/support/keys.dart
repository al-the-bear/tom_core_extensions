import 'dart:math';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_crypto/tom_crypto.dart';

/// A fresh P-256 key pair, as dart_jsonwebtoken keys.
(jwt.ECPrivateKey, jwt.ECPublicKey) ecKeyPair({String curve = 'prime256v1'}) {
  final params = pc.ECDomainParameters(curve);
  final random = Random.secure();
  final generator = pc.ECKeyGenerator()
    ..init(
      pc.ParametersWithRandom(
        pc.ECKeyGeneratorParameters(params),
        pc.FortunaRandom()..seed(
          pc.KeyParameter(
            Uint8List.fromList(List.generate(32, (_) => random.nextInt(256))),
          ),
        ),
      ),
    );
  final pair = generator.generateKeyPair();
  return (
    jwt.ECPrivateKey.raw(pair.privateKey),
    jwt.ECPublicKey.raw(pair.publicKey),
  );
}

/// The RSA pair of the test process (2048 bits), generated once, as
/// dart_jsonwebtoken keys: tom_crypto commits no key.
(jwt.RSAPrivateKey, jwt.RSAPublicKey) rsaKeyPair() => _rsaPair;

final _rsaPair = rsaKeyPairOf(2048);

/// The private key of [rsaKeyPair], as a pointycastle key.
pc.RSAPrivateKey get testRsaPrivateKey => _rsaPair.$1.key;

/// The public key of [rsaKeyPair], as a pointycastle key.
pc.RSAPublicKey get testRsaPublicKey => _rsaPair.$2.key;

/// A fresh RSA pair of [bits], as dart_jsonwebtoken keys.
(jwt.RSAPrivateKey, jwt.RSAPublicKey) rsaKeyPairOf(int bits) {
  final generator = pc.RSAKeyGenerator()
    ..init(
      pc.ParametersWithRandom(
        pc.RSAKeyGeneratorParameters(BigInt.from(65537), bits, 5),
        RsaKeyHelper.getSecureRandom(),
      ),
    );
  final pair = generator.generateKeyPair();
  return (
    jwt.RSAPrivateKey.raw(pair.privateKey),
    jwt.RSAPublicKey.raw(pair.publicKey),
  );
}
