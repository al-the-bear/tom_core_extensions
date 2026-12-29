// Measures the native figures against their targets: twice the
// reference implementations Tom UAM measured on mbp (crypto_bench/results.md).
//
//   buildkit :bench                         # the figures, as [PERF] lines
//   testkit :test --profile benchmark       # fails when a figure misses
//
// Run it on an idle machine: every figure is a mean over a loop and moves with
// the load.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_native_crypto/tom_core_native_crypto.dart';
import 'package:tom_crypto/tom_crypto.dart';

import '../test/support/keys.dart';

/// One measured figure and its target.
class Benchmark {
  /// Measures [run] as the mean over [iterations] calls (after one warm-up
  /// call).
  Benchmark.timed(
    this.name,
    this.op,
    this.iterations,
    void Function() run,
    this.targetMilliseconds,
    this.note,
  ) : milliseconds = _mean(iterations, run);

  /// What was measured.
  final String name;

  /// The figure's operation name in its `[PERF]` line.
  final String op;

  /// How many operations the mean is taken over.
  final int iterations;

  /// The mean time per operation.
  final double milliseconds;

  /// Twice the reference implementation's figure.
  final double targetMilliseconds;

  /// Where the target comes from.
  final String note;

  /// Whether [milliseconds] is within [targetMilliseconds].
  bool get met => milliseconds <= targetMilliseconds;

  /// The line `buildkit :bench` reads: `ms` the whole loop (whole
  /// milliseconds), `mean_ms` one operation, `target_ms` and `met` the target.
  String get perfLine =>
      '[PERF] op=$op ms=${(milliseconds * iterations).round()} '
      'iterations=$iterations mean_ms=${milliseconds.toStringAsFixed(4)} '
      'target_ms=${targetMilliseconds.toStringAsFixed(4)} met=$met';

  @override
  String toString() =>
      '${met ? 'ok  ' : 'MISS'} $name: ${milliseconds.toStringAsFixed(4)} ms '
      '(target ${targetMilliseconds.toStringAsFixed(4)} ms; $note)';
}

double _mean(int n, void Function() op) {
  op();
  final watch = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    op();
  }
  return watch.elapsedMicroseconds / n / 1000;
}

/// Measures every figure with the native engine and signer installed.
Future<List<Benchmark>> measure() async {
  await TomNativeCrypto.install();
  final engine = TomPasswordHasher.globalSettingArgon2Engine!;
  final signer = TomJws.globalSettingSigner!;
  final password = Uint8List.fromList(
    utf8.encode('correct horse battery staple'),
  );
  final salt = Uint8List.fromList(List.generate(16, (i) => i));
  TomArgon2Request argon2(int memoryKiB, int iterations) => TomArgon2Request(
    variant: TomArgon2Variant.argon2id,
    version: 0x13,
    iterations: iterations,
    memoryKiB: memoryKiB,
    lanes: 1,
    keyLength: 32,
    salt: salt,
    password: password,
  );
  // An access token of about 450 bytes of claims, as Tom UAM measured.
  final body = Uint8List.fromList(
    utf8.encode('${'e' * 36}.${base64Url.encode(utf8.encode('x' * 450))}'),
  );
  final (rsa2048, rsa2048Public) = rsaKeyPairOf(2048);
  final (rsa3072, _) = rsaKeyPairOf(3072);
  final (ec, ecPublic) = ecKeyPair();
  final ecSignature = signer.sign('ES256', ec, body)!;
  final rs2048Signature = signer.sign('RS256', rsa2048, body)!;

  return [
    Benchmark.timed(
      'Argon2id OWASP minimum (19 MiB, t=2, p=1)',
      'argon2id-owasp-min',
      20,
      () => engine.derive(argon2(19 * 1024, 2)),
      60,
      'reference argon2 30 ms',
    ),
    Benchmark.timed(
      'Argon2id tom_crypto default (64 MiB, t=2, p=1)',
      'argon2id-default',
      10,
      () => engine.derive(argon2(65536, 2)),
      100,
      'the 50-100 ms band',
    ),
    Benchmark.timed(
      'RS256 sign, RSA 3072',
      'rs256-sign-3072',
      200,
      () => signer.sign('RS256', rsa3072, body),
      3.4,
      'OpenSSL 1.7 ms',
    ),
    Benchmark.timed(
      'RS256 sign, RSA 2048',
      'rs256-sign-2048',
      500,
      () => signer.sign('RS256', rsa2048, body),
      1.2,
      'OpenSSL 0.6 ms',
    ),
    Benchmark.timed(
      'RS256 verify, RSA 2048',
      'rs256-verify-2048',
      2000,
      () => signer.verify('RS256', rsa2048Public, body, rs2048Signature),
      0.03,
      'OpenSSL 0.015 ms',
    ),
    Benchmark.timed(
      'ES256 sign',
      'es256-sign',
      5000,
      () => signer.sign('ES256', ec, body),
      0.086,
      'BoringSSL itself 0.043 ms from C on mbp; OpenSSL 0.019 ms '
          '(decision: BoringSSL accepted)',
    ),
    Benchmark.timed(
      'ES256 verify',
      'es256-verify',
      5000,
      () => signer.verify('ES256', ecPublic, body, ecSignature),
      0.112,
      'OpenSSL 0.056 ms',
    ),
  ];
}

/// Pure-Dart figures for comparison: what tom_crypto computes without the
/// native engine and signer.
List<String> measureDart() {
  final (ec, _) = ecKeyPair();
  final (rsa3072, _) = rsaKeyPairOf(3072);
  final body = Uint8List.fromList(utf8.encode('x' * 600));
  final generator = pc.Argon2BytesGenerator()
    ..init(
      pc.Argon2Parameters(
        pc.Argon2Parameters.ARGON2_id,
        Uint8List(16),
        version: 0x13,
        iterations: 2,
        memory: 19 * 1024,
        lanes: 1,
        desiredKeyLength: 32,
      ),
    );
  final out = Uint8List(32);
  return [
    'Dart Argon2id OWASP minimum: '
        '${_mean(3, () => generator.deriveKey(body, 0, out, 0)).toStringAsFixed(1)} ms',
    'Dart RS256 sign, RSA 3072: '
        '${_mean(20, () => jwt.JWTAlgorithm.RS256.sign(rsa3072, body)).toStringAsFixed(2)} ms',
    'Dart ES256 sign: '
        '${_mean(20, () => jwt.JWTAlgorithm.ES256.sign(ec, body)).toStringAsFixed(2)} ms',
  ];
}

Future<void> main() async {
  for (final benchmark in await measure()) {
    print(benchmark);
    print(benchmark.perfLine);
  }
  measureDart().forEach(print);
}
