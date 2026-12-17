// A server's identity key with the post-quantum algorithms, both sides in one
// process: the server makes its composite ML-DSA-65 + Ed25519 key, a client
// checks its signed answer and pins it by the words compared, seals a value to
// the ML-KEM-768 + X25519 one-time key, and the server opens it; then the key
// is rotated and the client follows. Asserts its own results.
//
//   dart run example/server_identity_example.dart
import 'dart:convert';
import 'dart:io';

import 'package:tom_core_pqc/tom_core_pqc.dart';
import 'package:tom_core_server/tom_core_server.dart';

void _check(bool ok, String what) {
  if (!ok) throw StateError('example failed: $what');
  print('ok: $what');
}

Future<void> main() async {
  TomPqcServerIdentity.install();
  final dir = Directory.systemTemp.createTempSync('tompqcex');
  try {
    // The server: its key, made at the first start.
    var server = await TomServerIdentity.loadOrCreate(
      File('${dir.path}/${TomServerIdentity.defaultFileName}'),
    );
    print('server words: ${server.words}');

    // The client: a fresh nonce, the server's answer, the words compared.
    final pins = TomMemoryServerIdentityPins();
    final trust = TomServerIdentityTrust(
      pins: pins,
      crypto: const TomPqcServerIdentityCrypto(),
    );
    var nonce = tomServerIdentityNonce();
    final proof = await trust.check(
      await server.present(clientNonce: nonce, oneTimeKey: true),
      host: 'https://vault.example',
      clientNonce: nonce,
      comparedWords: server.words,
    );
    _check(
      (await pins.all()).single.source == TomServerPinSource.trust,
      'pinned by the words compared',
    );

    // A secret only this server process reads.
    final sealed = await tomSealToServer(
      proof: proof,
      crypto: trust.crypto,
      plaintext: utf8.encode('demo-secret'),
    );
    _check(
      utf8.decode(await server.openSealed(sealed)) == 'demo-secret',
      'the sealed value opened by the server, once',
    );

    // A rotation the client follows.
    server = await server.rotate();
    nonce = tomServerIdentityNonce();
    await trust.check(
      await server.present(clientNonce: nonce),
      host: 'https://vault.example',
      clientNonce: nonce,
    );
    _check(
      (await pins.all()).single.source == TomServerPinSource.rotation,
      'the rotated key followed and pinned',
    );
    server.dispose();
  } finally {
    dir.deleteSync(recursive: true);
  }
}
