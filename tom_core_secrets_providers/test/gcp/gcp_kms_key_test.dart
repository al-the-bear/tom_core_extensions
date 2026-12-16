/// The Google Cloud KMS key-encryption key against a fake Cloud KMS speaking
/// its REST shape (`POST v1/<crypto key>:encrypt` / `:decrypt`, a bearer
/// token, the additional authenticated data binding the data key's id),
/// through the key-encryption-key contract; a refused token, a wrong key
/// name and a missing `keyName` named.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/gcp.dart';

import '../support/key_encryption_key_contract.dart';

const _key =
    'projects/acme-demo/locations/europe-west3/keyRings/tsm/'
    'cryptoKeys/field-keys';

/// A fake Cloud KMS: a "ciphertext" names the key, the associated data and
/// the plaintext (reversed), and decrypts only under the same two.
Future<HttpServer> _fakeKms() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final r = request.response..headers.contentType = ContentType.json;
    final body = jsonDecode(await utf8.decodeStream(request)) as Map;
    final path = request.uri.path;
    void fail(int status, String code, String message) {
      r.statusCode = status;
      r.write(
        jsonEncode({
          'error': {'code': status, 'status': code, 'message': message},
        }),
      );
    }

    if (request.headers.value('authorization') != 'Bearer demo-gcp-token') {
      fail(401, 'UNAUTHENTICATED', 'Request had invalid credentials.');
    } else if (path == '/v1/$_key:encrypt') {
      final plain = base64.decode(body['plaintext'] as String);
      r.write(
        jsonEncode({
          'name': '$_key/cryptoKeyVersions/1',
          'ciphertext': base64.encode(
            utf8.encode(
              jsonEncode({
                'k': _key,
                'a': body['additionalAuthenticatedData'],
                'p': base64.encode(plain.reversed.toList()),
              }),
            ),
          ),
        }),
      );
    } else if (path == '/v1/$_key:decrypt') {
      final c =
          jsonDecode(utf8.decode(base64.decode(body['ciphertext'] as String)))
              as Map;
      if (c['a'] != body['additionalAuthenticatedData']) {
        fail(400, 'INVALID_ARGUMENT', 'Decryption failed.');
      } else {
        r.write(
          jsonEncode({
            'plaintext': base64.encode(
              base64.decode(c['p'] as String).reversed.toList(),
            ),
          }),
        );
      }
    } else {
      fail(404, 'NOT_FOUND', 'CryptoKey $path not found.');
    }
    await r.close();
  });
  return server;
}

void main() async {
  final server = await _fakeKms();
  final endpoint = Uri.parse('http://127.0.0.1:${server.port}/');
  tearDownAll(() => server.close(force: true));

  runKeyEncryptionKeyContract(
    'Google Cloud KMS (fake)',
    'gcpkek',
    (id) async => TomGcpKmsKeyEncryptionKey(
      id: id,
      keyName: _key,
      token: () async => 'demo-gcp-token',
      endpoint: endpoint,
    ),
  );

  group('Google Cloud KMS', () {
    test('gcpkek-4: a refused token and an unknown key fail as '
        'secrets.kek.failed', () async {
      final wrong = TomGcpKmsKeyEncryptionKey(
        id: 'k',
        keyName: _key,
        token: () async => 'another-token',
        endpoint: endpoint,
      );
      await expectLater(
        wrong.wrap(List.filled(32, 1), keyId: 'd'),
        throwsA(
          isA<TomSecretsException>()
              .having((e) => e.key, 'key', 'secrets.kek.failed')
              .having(
                (e) => e.defaultUserMessage,
                'message',
                contains('UNAUTHENTICATED'),
              ),
        ),
      );
      final other = TomGcpKmsKeyEncryptionKey(
        id: 'k',
        keyName: '${_key}x',
        token: () async => 'demo-gcp-token',
        endpoint: endpoint,
      );
      await expectLater(
        other.wrap(List.filled(32, 1), keyId: 'd'),
        throwsA(isA<TomSecretsException>()),
      );
    });

    test('gcpkek-5: settings name the key; a missing or malformed one is '
        'secrets.kek.config.invalid', () {
      final kek = TomGcpKmsKeyEncryptionKey.fromSettings('kms', {
        'keyName': _key,
        'endpoint': endpoint.toString(),
      }, token: () async => 'demo-gcp-token');
      expect(kek.keyName, _key);
      expect(kek.endpoint, endpoint);
      for (final settings in [
        <String, Object?>{},
        <String, Object?>{'keyName': 'projects/acme/keys/x'},
      ]) {
        expect(
          () => TomGcpKmsKeyEncryptionKey.fromSettings(
            'kms',
            settings,
            token: () async => 'demo-gcp-token',
          ),
          throwsA(
            isA<TomSecretsException>().having(
              (e) => e.key,
              'key',
              'secrets.kek.config.invalid',
            ),
          ),
        );
      }
    });
  });
}
