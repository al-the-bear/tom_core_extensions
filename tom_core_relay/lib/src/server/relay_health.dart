// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's readiness (`GET /ready`) on `tom_core_server`'s
/// `healthcheck`: the framework's checks (every data source answering, the
/// migrations of this process) and the relay's own — its storage directory
/// takes a file. `GET /health` stays the framework's liveness (the process
/// runs).
library;

import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:tom_core_server/tom_core_server.dart';

import 'relay_state.dart';

/// The relay's readiness analyzer.
final class TomRelayReadiness extends TomHealthAnalyzer {
  /// The readiness of the relay [state], the framework's checks from
  /// [framework].
  TomRelayReadiness(this.state, {TomFrameworkReadinessAnalyzer? framework})
    : framework = framework ?? TomFrameworkReadinessAnalyzer();

  /// The running relay.
  final TomRelayState state;

  /// The framework's checks, asked first.
  final TomFrameworkReadinessAnalyzer framework;

  @override
  Future<TomHealthStatus> analyzeHealth(TomHealthCheck check) async {
    final checks = await this.checks(check);
    final passed = checks.every((c) => c.passed);
    final body = [passed ? 'ready' : 'not ready', ...checks].join('\n');
    return passed
        ? TomHealthStatus.healthy(body)
        : TomHealthStatus.unhealthy(body);
  }

  /// Every check, the framework's first.
  Future<List<TomReadinessCheck>> checks([TomHealthCheck? check]) async => [
    ...await framework.checks(check),
    _storage(),
  ];

  /// The storage directory takes a file (the mailbox is kept there unless
  /// the relay was given another blob store).
  TomReadinessCheck _storage() {
    final dir = state.config.storageDirectory;
    final subject = 'storage $dir';
    final probe = File(
      p.join(dir, '.ready-${Random().nextInt(1 << 32).toRadixString(16)}'),
    );
    try {
      Directory(dir).createSync(recursive: true);
      probe.writeAsStringSync('ready', flush: true);
      probe.deleteSync();
      return TomReadinessCheck(subject, passed: true, detail: 'ok');
    } on FileSystemException catch (e) {
      return TomReadinessCheck(
        subject,
        passed: false,
        detail: 'not writable: ${e.osError?.message ?? e.message}',
      );
    }
  }
}
