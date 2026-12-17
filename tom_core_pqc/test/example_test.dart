/// Runs the examples, which assert their own results.
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('the example runs and checks itself', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'example/pqc_signatures_example.dart',
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect('${result.stdout}', contains('ml-dsa-65-ed25519: valid: true'));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('the server identity example runs and checks itself', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'example/server_identity_example.dart',
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(
      '${result.stdout}',
      contains('ok: the rotated key followed and pinned'),
    );
  }, timeout: const Timeout(Duration(minutes: 3)));
}
