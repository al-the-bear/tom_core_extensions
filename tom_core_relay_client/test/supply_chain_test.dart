// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The package's reason to exist: a client of the relay — a phone or desktop
/// app — takes it without the server. `dart pub deps --no-dev` must list no
/// package of the server's closure.
@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

/// Packages a client-only program must not pull: the server, the kernel and
/// what they bring (HTTP serving, reflection, databases, PDF, telemetry).
const _forbidden = {
  'tom_core_server',
  'tom_core_kernel',
  'tom_core_kernel_base',
  'tom_core_relay',
  'tom_reflection',
  'shelf',
  'shelf_router',
  'postgres',
  'mysql_client',
  'sqlite3',
  'pdf',
  'opentelemetry',
};

void main() {
  test('the dependency closure holds nothing of the server', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'pub',
      'deps',
      '--no-dev',
      '--style=list',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final names = {
      for (final line in '${result.stdout}'.split('\n'))
        if (RegExp(r'^\s*- ([a-z0-9_]+) ').firstMatch(line) case final m?)
          m.group(1)!,
    };
    expect(names, contains('tom_secure_link'), reason: 'the list was read');
    final found = names.intersection(_forbidden).toList()..sort();
    expect(found, isEmpty, reason: 'in the closure: ${found.join(', ')}');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
