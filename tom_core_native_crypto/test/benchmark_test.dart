@Tags(['benchmark'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../tool/bench.dart';

void main() {
  test(
    'the native figures meet their targets',
    () async {
      final benchmarks = await measure();
      for (final benchmark in benchmarks) {
        printOnFailure('$benchmark');
      }
      final missed = [
        for (final b in benchmarks)
          if (!b.met) '$b',
      ];
      expect(missed, isEmpty, reason: missed.join('\n'));
    },
    timeout: const Timeout(Duration(minutes: 5)),
    // Timing-sensitive: run on demand on an idle machine, by
    // `testkit :test --profile benchmark` (which sets TOM_BENCHMARK).
    skip: Platform.environment.containsKey('TOM_BENCHMARK')
        ? null
        : 'Benchmarks run on demand: testkit :test --profile benchmark',
  );
}
