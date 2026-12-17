// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Runs the example, which asserts its own results.
@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('the example runs and checks itself', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'example/relay_client_example.dart',
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect('${result.stdout}', contains('ok: the third request waited'));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
