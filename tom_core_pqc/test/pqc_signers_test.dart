/// The post-quantum signers: ML-DSA-65 and the composite ML-DSA-65 + Ed25519
/// sign what tom_crypto's registry verifies, sign tom_core_server's audit
/// anchors and the signed tree heads of its Merkle log, and a signature over
/// anything else, or under another key, is refused.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_pqc/tom_core_pqc.dart';
import 'package:tom_core_server/tom_core_server.dart';

void main() {
  setUpAll(TomPqcSignatures.install);

  final signers = <String, Future<TomSigner> Function()>{
    'ML-DSA-65': () async => TomMlDsa65Signer.generate(),
    'ML-DSA-65 + Ed25519': TomMlDsa65Ed25519Signer.generate,
  };

  for (final MapEntry(key: name, value: generate) in signers.entries) {
    group(name, () {
      test('signs what the registry verifies', () async {
        final signer = await generate();
        final message = Uint8List.fromList(utf8.encode('anchor'));
        final signature = await signer.sign(message);
        expect(
          await TomSignatures.verify(
            signer.algorithm,
            signer.publicKey,
            message,
            signature,
          ),
          isTrue,
        );
        expect(
          await TomSignatures.verify(
            signer.algorithm,
            signer.publicKey,
            Uint8List.fromList(utf8.encode('other')),
            signature,
          ),
          isFalse,
        );
      });

      test('signs audit anchors and signed tree heads', () async {
        final key = await generate();
        final signer = TomKeyAuditAnchorSigner(key, keyId: 'pq-1');
        final verifier = TomKeyAuditAnchorVerifier({'pq-1': signer.publicKey});
        final sink = TomMemoryAuditSink();
        await sink.write(
          TomAuditRecord(
            id: 'r1',
            timestamp: DateTime.utc(2030),
            actor: TomAuditActor(username: 'ada'),
            action: TomAuditAction.update,
            target: 'Order',
            outcome: TomAuditOutcome.succeeded,
          ),
        );
        final anchor = await TomAuditAnchor.of(
          sink,
          writer: 'node-a',
        ).signedWith(signer);
        expect(await verifier.verify(anchor), isTrue);
        expect(
          (await verifyAgainstAnchor(
            sink.entries,
            anchor,
            verifier: verifier,
          )).status,
          TomAuditAnchorStatus.matched,
        );
        final other = TomKeyAuditAnchorVerifier({
          'pq-1': TomKeyAuditAnchorSigner(
            await generate(),
            keyId: 'pq-1',
          ).publicKey,
        });
        expect(await other.verify(anchor), isFalse);

        final log = TomMerkleLog(logId: 'audit');
        await log.append([1, 2, 3]);
        final sth = await log.signedHead(signer);
        expect(await TomMerkleLog.verifyTreeHead(sth, verifier), isTrue);
        expect(await sth.verifyWith(key.algorithm, key.publicKey), isTrue);
        expect(await TomMerkleLog.verifyTreeHead(sth, other), isFalse);
      });
    });
  }
}
