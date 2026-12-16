// Installs native cryptography and uses it through tom_crypto's ordinary API:
// a password hashed and verified with libsodium's Argon2id, a token signed
// and verified with BoringSSL's ES256. Asserts its own results.
//
//   dart run example/native_crypto_example.dart
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_native_crypto/tom_core_native_crypto.dart';
import 'package:tom_crypto/tom_crypto.dart';

Future<void> main() async {
  // The token below encrypts its private claims with tom_crypto's published
  // sample RSA pair, which only development mode permits.
  TomDevMode.enabled = true;
  await TomNativeCrypto.install();
  assert(TomNativeCrypto.isInstalled);

  // Argon2id through libsodium, behind TomPasswordHasher.
  final (hash, spec) = TomPasswordHasher.hashPassword('correct horse');
  print('spec: $spec');
  final verified = TomPasswordHasher.verifyPassword(
    'correct horse',
    hash,
    spec,
  );
  final refused = TomPasswordHasher.verifyPassword('wrong horse', hash, spec);
  print('verify correct: $verified, wrong: $refused');
  if (!verified || refused) throw StateError('password check failed');

  // An ES256 token signed through BoringSSL, verified in Dart and natively.
  final pair =
      (pc.ECKeyGenerator()..init(
            pc.ParametersWithRandom(
              pc.ECKeyGeneratorParameters(pc.ECDomainParameters('prime256v1')),
              RsaKeyHelper.getSecureRandom(),
            ),
          ))
          .generateKeyPair();
  final private = jwt.ECPrivateKey.raw(pair.privateKey);
  final public = jwt.ECPublicKey.raw(pair.publicKey);
  final token = TomServerJwtToken(
    {'sub': 'alice'},
    signingConfiguration: TomJwtConfiguration(
      private,
      jwt.JWTAlgorithm.ES256,
      TomJwtConfiguration.sampleRsaPrivateKey,
      TomJwtConfiguration.sampleRsaPublicKey,
    ),
  ).getJWT('tom');
  final dart = jwt.JWT.verify(token, public, issuer: 'tom');
  final native = TomJws.verifySignature(token, public, jwt.JWTAlgorithm.ES256);
  print('ES256 token for ${dart.payload['sub']}, native verification: $native');
  if (native != true) throw StateError('token check failed');
}
