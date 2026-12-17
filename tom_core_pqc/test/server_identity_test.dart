/// A server identity with the post-quantum algorithms: the composite
/// ML-DSA-65 + Ed25519 key made at the first start and kept, the signed
/// exchange checked by a client, a value sealed to the ML-KEM-768 + X25519
/// one-time key and opened only by its holder, a rotation followed from a
/// pinned key — the Tom Secrets Manager's `service_identity_test` and its
/// relay's key tests, ported — and the Tom Secrets Manager's own vectors
/// (`test/vectors/tsm_identity_vectors.json`, made by its code): its key
/// file, proof, key-change statement, pin file and sealed claim read and
/// verify byte for byte. Demo keys only.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_pqc/tom_core_pqc.dart';
import 'package:tom_core_server/tom_core_server.dart';

const _crypto = TomPqcServerIdentityCrypto();

const _tsm = TomServerIdentityFormat(
  identityContext: 'tsm-identity-v1',
  changeContext: 'tsm-identity-change-v1',
  sealInfo: 'tsm-claim-v1',
);

Map<String, Object?> _vectors() =>
    (jsonDecode(
              File('test/vectors/tsm_identity_vectors.json').readAsStringSync(),
            )
            as Map)
        .cast();

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('tompqcid');
    TomPqcServerIdentity.install();
  });
  tearDown(() {
    TomServerIdentityAlgorithms.installed = null;
    dir.deleteSync(recursive: true);
  });

  test('install makes the composite the server identity\'s algorithm', () {
    expect(TomServerIdentityAlgorithms.installed, isA<TomPqcServerIdentity>());
    expect(
      TomServerIdentityAlgorithms.installed!.name,
      TomPqcServerIdentity.algorithmName,
    );
  });

  test('made at the first start, its owner\'s alone, and the same at every '
      'later one; a file that cannot be read is never replaced', () async {
    final file = File('${dir.path}/${TomServerIdentity.defaultFileName}');
    final first = await TomServerIdentity.loadOrCreate(file);
    addTearDown(first.dispose);
    expect(first.publicKey, hasLength(tomPqcIdentityKeyLength));
    if (!Platform.isWindows) {
      expect(file.statSync().mode & 0x1FF, 0x180, reason: '0600');
    }
    final again = await TomServerIdentity.loadOrCreate(file);
    addTearDown(again.dispose);
    expect(again.publicKey, first.publicKey);
    expect(again.created, first.created);
    expect(again.words.split('-'), hasLength(8));

    file.writeAsStringSync('{"version":1,"secretKey":"AAAA"}');
    await expectLater(
      TomServerIdentity.loadOrCreate(file),
      throwsA(isA<TomServerIdentityKeyException>()),
    );
    expect(file.readAsStringSync(), contains('AAAA'), reason: 'left as it is');
  });

  test('the exchange: the signature over both nonces, the start and the '
      'one-time key verifies under the key; not for another nonce, start, '
      'one-time key, key or context', () async {
    final identity = await TomServerIdentity.generate();
    addTearDown(identity.dispose);
    final nonce = tomServerIdentityNonce();
    final answer = await identity.present(clientNonce: nonce, oneTimeKey: true);
    final proof = await TomServerIdentityProof.verify(
      answer,
      clientNonce: nonce,
      crypto: _crypto,
    );
    expect(proof.oneTimeKey, hasLength(tomPqcOneTimeKeyLength));
    final signature = base64.decode(answer['signature']! as String);
    Future<bool> valid({
      List<int>? client,
      int? start,
      Uint8List? otk,
      Uint8List? under,
      Uint8List? context,
    }) => _crypto.verify(
      publicKey: under ?? identity.publicKey,
      message: tomServerIdentityMessage(
        clientNonce: client ?? nonce,
        serverNonce: proof.serverNonce,
        serverStart: start ?? identity.serverStart,
        oneTimeKey: otk ?? proof.oneTimeKey!,
      ),
      signature: signature,
      context: context ?? TomServerIdentityFormat.tom.identityContextBytes,
    );
    expect(await valid(), isTrue);
    expect(await valid(client: [...nonce]..[0] ^= 1), isFalse);
    expect(await valid(start: identity.serverStart + 1), isFalse);
    final other = await TomPqcOneTimeKey.generate();
    addTearDown(other.dispose);
    expect(await valid(otk: other.publicKey), isFalse);
    final impostor = await TomServerIdentity.generate();
    addTearDown(impostor.dispose);
    expect(await valid(under: impostor.publicKey), isFalse);
    expect(
      await valid(context: TomServerIdentityFormat.tom.changeContextBytes),
      isFalse,
    );
    // Something that is no key at all is no signature of one.
    expect(await valid(under: Uint8List(3)), isFalse);
  });

  test('a value sealed to the one-time key: its holder opens it; whoever '
      'relays the exchange, with every frame in hand, does not', () async {
    final identity = await TomServerIdentity.generate();
    addTearDown(identity.dispose);
    final nonce = tomServerIdentityNonce();
    final answer = await identity.present(clientNonce: nonce, oneTimeKey: true);
    final proof =
        await TomServerIdentityTrust(
          pins: TomMemoryServerIdentityPins(),
          crypto: _crypto,
        ).check(
          answer,
          host: 'https://demo',
          clientNonce: nonce,
          comparedWords: identity.words,
        );
    final sealed = await tomSealToServer(
      proof: proof,
      crypto: _crypto,
      plaintext: utf8.encode('demo-master-password'),
    );
    expect(jsonEncode(sealed), isNot(contains('demo-master-password')));

    final relay = await TomPqcOneTimeKey.generate();
    addTearDown(relay.dispose);
    final kem = base64.decode(sealed['kem']! as String);
    expect(
      () async => tomServerIdentityOpen(
        sharedSecret: await relay.decapsulate(kem),
        transcript: proof.transcript,
        sealed: sealed,
      ),
      throwsFormatException,
    );
    expect(
      utf8.decode(await identity.openSealed(sealed)),
      'demo-master-password',
    );
  });

  test('a rotation: the old key signs the new one, the file holds the new '
      'key and the statements, and a client that pinned any earlier key '
      'follows them; a pin of an unrelated key does not', () async {
    final file = File('${dir.path}/${TomServerIdentity.defaultFileName}');
    var identity = await TomServerIdentity.loadOrCreate(file);
    final first = Uint8List.fromList(identity.publicKey);
    identity = await identity.rotate();
    final second = Uint8List.fromList(identity.publicKey);
    identity = await identity.rotate();
    addTearDown(identity.dispose);
    final read = await TomServerIdentity.loadOrCreate(file);
    addTearDown(read.dispose);
    expect(read.changes, hasLength(2));

    TomServerIdentityPin pin(Uint8List k) => TomServerIdentityPin(
      host: 'demo-host',
      runtime: '/run/demo',
      key: k,
      source: TomServerPinSource.start,
      at: DateTime.utc(2026),
    );
    Future<TomServerPinVerdict> judge(Uint8List pinned) =>
        tomJudgeServerIdentity(
          pinned: [pin(pinned)],
          presented: read.publicKey,
          changes: read.changes,
          crypto: _crypto,
        );
    expect(await judge(read.publicKey), TomServerPinVerdict.pinned);
    expect(await judge(second), TomServerPinVerdict.rotated);
    expect(await judge(first), TomServerPinVerdict.rotated);
    final stranger = await TomServerIdentity.generate();
    addTearDown(stranger.dispose);
    expect(await judge(stranger.publicKey), TomServerPinVerdict.changed);
    // A statement whose signature is another key's leads nowhere.
    final forged = [
      TomServerIdentityChange(
        from: first,
        to: stranger.publicKey,
        signature: await stranger.sign(
          stranger.publicKey,
          TomServerIdentityFormat.tom.changeContextBytes,
        ),
      ),
    ];
    expect(
      await tomJudgeServerIdentity(
        pinned: [pin(first)],
        presented: stranger.publicKey,
        changes: forged,
        crypto: _crypto,
      ),
      TomServerPinVerdict.changed,
    );
  });

  test('wrapped by a key-encryption key (a KMS key\'s stand-in): the file '
      'holds no secret and reads back under it', () async {
    final file = File('${dir.path}/${TomServerIdentity.defaultFileName}');
    final kek = TomAesKeyEncryptionKey('demo-kms', List.filled(32, 5));
    final made = await TomServerIdentity.loadOrCreate(
      file,
      keyEncryptionKey: kek,
    );
    addTearDown(made.dispose);
    final json = jsonDecode(file.readAsStringSync()) as Map;
    expect(json.containsKey('secretKey'), isFalse);
    expect((json['secret'] as Map)['kek'], 'demo-kms');
    final read = await TomServerIdentity.loadOrCreate(
      file,
      keyEncryptionKey: kek,
    );
    addTearDown(read.dispose);
    expect(read.publicKey, made.publicKey);
  });

  group('the Tom Secrets Manager\'s formats, byte for byte', () {
    late Map<String, Object?> v;
    setUp(() => v = _vectors());

    test('its service key file reads as this server\'s identity, with its '
        'statement', () async {
      final file = File('${dir.path}/service-identity.json')
        ..writeAsStringSync(v['keyFile']! as String);
      final identity = await TomServerIdentity.loadOrCreate(file, format: _tsm);
      addTearDown(identity.dispose);
      final answer = (v['answer']! as Map).cast<String, Object?>();
      expect(base64.encode(identity.publicKey), answer['publicKey']);
      expect(identity.words, v['words']);
      expect(identity.changes, hasLength(1));
      expect(base64.encode(identity.changes.single.from), v['firstPublicKey']);
      // Read, not rewritten.
      expect(file.readAsStringSync(), v['keyFile']);
    });

    test('its proof verifies, its transcript is this message, and its '
        'statement leads from the key pinned before', () async {
      final answer = (v['answer']! as Map).cast<String, Object?>();
      final proof = await TomServerIdentityProof.verify(
        answer,
        clientNonce: base64.decode(v['clientNonce']! as String),
        serverNonce: base64.decode(v['serviceNonce']! as String),
        serverStart: v['serviceStart']! as int,
        crypto: _crypto,
        format: _tsm,
      );
      expect(base64.encode(proof.transcript), v['transcript']);
      expect(proof.words, v['words']);
      final pins = TomMemoryServerIdentityPins();
      await pins.pin(
        'demo-host',
        '/run/demo',
        base64.decode(v['firstPublicKey']! as String),
        TomServerPinSource.start,
      );
      expect(
        await tomJudgeServerIdentity(
          pinned: await pins.all(),
          presented: proof.publicKey,
          changes: proof.changes,
          crypto: _crypto,
          format: _tsm,
        ),
        TomServerPinVerdict.rotated,
      );
      // Under the framework's own labels it is no proof.
      await expectLater(
        TomServerIdentityProof.verify(
          answer,
          clientNonce: base64.decode(v['clientNonce']! as String),
          serverNonce: base64.decode(v['serviceNonce']! as String),
          serverStart: v['serviceStart']! as int,
          crypto: _crypto,
        ),
        throwsA(isA<TomServerIdentityException>()),
      );
    });

    test('its pin file reads, and written back is the same text', () async {
      final text = v['pinFile']! as String;
      final file = File('${dir.path}/services')..writeAsStringSync(text);
      final pins = await TomServerIdentityPinFile(file).all();
      expect(pins, hasLength(2));
      expect(pins.first.source, TomServerPinSource.start);
      expect(pins.first.runtime, '/run/demo');
      expect(base64.encode(pins.first.key), v['firstPublicKey']);
      expect(pins.last.source, TomServerPinSource.trust);
      expect(
        '${const JsonEncoder.withIndent('  ').convert({
          'version': 1,
          'services': [for (final p in pins) p.toJson()],
        })}\n',
        text,
      );
    });

    test(
      'its sealed claim opens with the shared secret and the transcript',
      () {
        final opened = tomServerIdentityOpen(
          sharedSecret: base64.decode(v['sharedSecret']! as String),
          transcript: base64.decode(v['transcript']! as String),
          sealed: (v['sealedClaim']! as Map).cast(),
          info: _tsm.sealInfo,
        );
        expect(jsonDecode(utf8.decode(opened)), {
          'password': 'demo-master-password',
          'keyFile': base64.encode([9, 8, 7]),
        });
      },
    );
  });
}
