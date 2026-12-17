// Installs the post-quantum algorithms and verifies through tom_crypto's
// registry what a device signed with each: ML-DSA-65 and the composite
// ML-DSA-65 + Ed25519, both halves required. Asserts its own results.
//
//   dart run example/pqc_signatures_example.dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_core_pqc/tom_core_pqc.dart';
import 'package:tom_crypto/tom_crypto.dart';
import 'package:tom_pqc/tom_pqc.dart';

Future<void> main() async {
  TomPqcSignatures.install();
  print('registered: ${TomSignatures.names.join(', ')}');

  final message = Uint8List.fromList(utf8.encode('tom-key-challenge-v1\nk\nc'));

  // ML-DSA-65.
  final mlDsa = MlDsa65.generateKeyPair();
  final mlDsaSignature = MlDsa65.sign(message, mlDsa.secretKey);
  final mlDsaValid = await TomSignatures.verify(
    TomSignatures.mlDsa65,
    mlDsa.publicKey,
    message,
    mlDsaSignature,
  );
  print(
    'ml-dsa-65: ${mlDsaSignature.length}-byte signature, valid: '
    '$mlDsaValid',
  );
  if (!mlDsaValid) throw StateError('ML-DSA-65 did not verify');

  // The composite: both halves must verify.
  final composite = await MlDsa65Ed25519.generateKeyPair();
  final signature = await MlDsa65Ed25519.sign(message, composite.secretKey);
  final valid = await TomSignatures.verify(
    TomSignatures.mlDsa65Ed25519,
    composite.publicKey,
    message,
    signature,
  );
  final halfWrong = Uint8List.fromList(signature)..[signature.length - 1] ^= 1;
  final refused = await TomSignatures.verify(
    TomSignatures.mlDsa65Ed25519,
    composite.publicKey,
    message,
    halfWrong,
  );
  print('ml-dsa-65-ed25519: valid: $valid, Ed25519 half changed: $refused');
  if (!valid || refused) throw StateError('the composite check failed');

  // The signing side: a TomSigner, as an audit anchor signer takes one.
  final signer = await TomMlDsa65Ed25519Signer.generate();
  final signed = await signer.sign(message);
  final bySigner = await TomSignatures.verify(
    signer.algorithm,
    signer.publicKey,
    message,
    signed,
  );
  print('${signer.algorithm} signer: valid: $bySigner');
  if (!bySigner) throw StateError('the signer check failed');
}
