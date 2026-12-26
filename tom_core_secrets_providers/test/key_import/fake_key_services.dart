/// Fake key services for the key importers: each answers the import calls of
/// its service, holds an RSA import key of its own, and on the import unwraps
/// what it received with that key — as the service does — so a test sees the
/// material the service got. Every request body is kept, to check that the
/// material never crossed the wire in clear.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pointycastle/export.dart'
    show OAEPEncoding, PrivateKeyParameter, RSAEngine;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_secrets_providers/tom_core_secrets_providers.dart';
import 'package:tom_crypto/tom_crypto.dart';

final _importPair = getRsaKeyPair(RsaKeyHelper.getSecureRandom());
final _importKey = (
  publicKey: _importPair.publicKey as RSAPublicKey,
  privateKey: _importPair.privateKey as RSAPrivateKey,
);

/// One fake service with the importer that talks to it.
abstract class FakeKeyService {
  /// The importer under test, wired to this fake.
  TomKeyImporter get importer;

  /// Every request body the importer sent.
  final List<Uint8List> bodies = [];

  /// The material the service unwrapped on import.
  Uint8List? imported;

  /// What the import call said the key is (the service's type name).
  String? importedType;

  /// The service's import key, as the service would publish it.
  RSAPublicKey get publicKey => _importKey.publicKey;

  /// Unwraps [wrapped] as the service does.
  Uint8List unwrap(List<int> wrapped, TomOaepHash hash) =>
      TomRsaAesKeyWrap.unwrap(_importKey.privateKey, wrapped, hash: hash);

  /// Decrypts RSA-OAEP SHA-256 [encrypted] as the service does.
  Uint8List oaepDecrypt(List<int> encrypted) =>
      (OAEPEncoding.withSHA256(RSAEngine())..init(
            false,
            PrivateKeyParameter<RSAPrivateKey>(_importKey.privateKey),
          ))
          .process(Uint8List.fromList(encrypted));

  /// The fake's HTTP client.
  http.Client get client => MockClient((request) async {
    bodies.add(request.bodyBytes);
    return answer(request);
  });

  /// The service's answer to [request].
  Future<http.Response> answer(http.Request request);

  static http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );
}

/// The wrapping key as the services hand it out: an X.509
/// SubjectPublicKeyInfo (PEM `PUBLIC KEY`; AWS sends its DER).
String _spkiPem(RSAPublicKey key) => RsaKeyHelper.encodePublicKeyToPemSpki(key);

/// AWS KMS: `CreateKey`, GetParametersForImport, ImportKeyMaterial,
/// CreateAlias.
class FakeAwsKms extends FakeKeyService {
  /// A fake whose importer uses [wrappingAlgorithm].
  FakeAwsKms({
    this.wrappingAlgorithm = TomAwsKmsKeyImporter.rsaAesKeyWrapSha256,
  });

  /// The importer's import form.
  final String wrappingAlgorithm;

  @override
  late final TomKeyImporter importer = TomAwsKmsKeyImporter(
    region: 'eu-central-1',
    credentials: () async =>
        const TomAwsCredentials(accessKeyId: 'test', secretAccessKey: 'test'),
    endpoint: Uri.parse('https://kms.example/'),
    httpClient: client,
    wrappingAlgorithm: wrappingAlgorithm,
  );

  /// The wrapping algorithm the import was asked for.
  String? askedAlgorithm;

  String? alias;

  @override
  Future<http.Response> answer(http.Request request) async {
    final action = request.headers['x-amz-target']!.split('.').last;
    final body = jsonDecode(request.body) as Map<String, Object?>;
    switch (action) {
      case 'CreateKey':
        importedType = body['KeySpec']! as String;
        return FakeKeyService.json({
          'KeyMetadata': {
            'KeyId': 'k-1',
            'Arn': 'arn:aws:kms:eu-central-1:1:key/k-1',
          },
        });
      case 'GetParametersForImport':
        askedAlgorithm = body['WrappingAlgorithm']! as String;
        final der = RsaKeyHelper.decodePEM(_spkiPem(publicKey));
        return FakeKeyService.json({
          'KeyId': body['KeyId'],
          'ImportToken': base64.encode([1, 2, 3]),
          'PublicKey': base64.encode(der),
        });
      case 'ImportKeyMaterial':
        final encrypted = base64.decode(
          body['EncryptedKeyMaterial']! as String,
        );
        imported = askedAlgorithm == TomAwsKmsKeyImporter.rsaesOaepSha256
            ? oaepDecrypt(encrypted)
            : unwrap(encrypted, TomOaepHash.sha256);
        return FakeKeyService.json({});
      case 'CreateAlias':
        alias = body['AliasName']! as String;
        return FakeKeyService.json({});
    }
    return FakeKeyService.json({'__type': 'UnknownOperation'}, 400);
  }
}

/// Vault Transit: `wrapping_key`, `keys/<name>/import`.
class FakeVaultTransit extends FakeKeyService {
  @override
  late final TomKeyImporter importer = TomVaultTransitKeyImporter(
    vault: TomVaultSecretsProvider(
      address: Uri.parse('https://vault.example'),
      auth: TomVaultTokenAuth('root'),
      httpClient: client,
    ),
  );

  @override
  Future<http.Response> answer(http.Request request) async {
    if (request.url.path.endsWith('/transit/wrapping_key')) {
      return FakeKeyService.json({
        'data': {'public_key': _spkiPem(publicKey)},
      });
    }
    if (request.url.path.endsWith('/import')) {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      importedType = body['type']! as String;
      imported = unwrap(
        base64.decode(body['ciphertext']! as String),
        TomOaepHash.sha256,
      );
      return http.Response('', 204);
    }
    return FakeKeyService.json({'errors': []}, 404);
  }
}

/// Google Cloud KMS: importJobs (pending once, then active), cryptoKeys,
/// cryptoKeyVersions:import.
class FakeGcpKms extends FakeKeyService {
  @override
  late final TomKeyImporter importer = TomGcpKmsKeyImporter(
    keyRing: 'projects/p/locations/europe-west3/keyRings/tenants',
    token: () async => 'token',
    endpoint: Uri.parse('https://cloudkms.example/'),
    httpClient: client,
    pollInterval: Duration.zero,
  );

  var _polls = 0;

  @override
  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    Map<String, Object?> job(String state) => {
      'name':
          '${path.substring(4).split('?').first}'
          '${request.method == 'POST' ? '/${request.url.queryParameters['importJobId']}' : ''}',
      'state': state,
      if (state == 'ACTIVE') 'publicKey': {'pem': _spkiPem(publicKey)},
    };
    if (request.method == 'POST' && path.endsWith('/importJobs')) {
      return FakeKeyService.json(job('PENDING_GENERATION'));
    }
    if (request.method == 'GET' && path.contains('/importJobs/')) {
      _polls++;
      return FakeKeyService.json(job('ACTIVE'));
    }
    if (request.method == 'POST' && path.endsWith('/cryptoKeys')) {
      return FakeKeyService.json({
        'name':
            '${path.substring(4)}/${request.url.queryParameters['cryptoKeyId']}',
      });
    }
    if (path.endsWith('/cryptoKeyVersions:import')) {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      importedType = body['algorithm']! as String;
      imported = unwrap(
        base64.decode(body['wrappedKey']! as String),
        TomOaepHash.sha256,
      );
      return FakeKeyService.json({
        'name': '${path.substring(4).split(':').first}/1',
      });
    }
    return FakeKeyService.json({
      'error': {'message': 'unknown $path'},
    }, 404);
  }

  /// How often the importer looked at the pending job.
  int get polls => _polls;
}

/// Azure Managed HSM: the key-exchange key, `PUT keys/<name>` with `key_hsm`.
class FakeAzureManagedHsm extends FakeKeyService {
  @override
  late final TomKeyImporter importer = TomAzureManagedHsmKeyImporter(
    hsm: TomAzureKeyVaultSecretsProvider(
      vaultUri: Uri.parse('https://tenants.managedhsm.example/'),
      credential: TomAzureStaticTokenCredential('token'),
      httpClient: client,
    ),
    kekName: 'kek',
  );

  /// The BYOK blob the import carried.
  Map<String, Object?>? blob;

  static String _b64u(BigInt value) {
    final bytes = <int>[];
    var v = value;
    while (v > BigInt.zero) {
      bytes.insert(0, (v & BigInt.from(0xff)).toInt());
      v >>= 8;
    }
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  @override
  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    if (request.method == 'GET' && path.endsWith('/keys/kek')) {
      return FakeKeyService.json({
        'key': {
          'kid': 'https://tenants.managedhsm.example/keys/kek/v1',
          'kty': 'RSA-HSM',
          'key_ops': ['import'],
          'n': _b64u(publicKey.modulus!),
          'e': _b64u(publicKey.exponent!),
        },
      });
    }
    if (request.method == 'PUT') {
      final key = (jsonDecode(request.body) as Map)['key'] as Map;
      importedType = key['kty'] as String;
      blob =
          jsonDecode(
                utf8.decode(
                  base64Url.decode(
                    base64Url.normalize(key['key_hsm'] as String),
                  ),
                ),
              )
              as Map<String, Object?>;
      imported = unwrap(
        base64Url.decode(base64Url.normalize(blob!['ciphertext']! as String)),
        TomOaepHash.sha1,
      );
      return FakeKeyService.json({
        'key': {'kid': 'https://tenants.managedhsm.example$path/v7'},
      });
    }
    return FakeKeyService.json({}, 404);
  }
}
