/// The package example runs to the end: its checks throw on a violated
/// expectation, so exit code 0 is the verification.
@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('example/relay_example.dart runs green', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'example/relay_example.dart',
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(
      result.stdout,
      contains('ok: the server behind the relay answered end to end'),
    );
  }, timeout: const Timeout(Duration(minutes: 3)));
}
