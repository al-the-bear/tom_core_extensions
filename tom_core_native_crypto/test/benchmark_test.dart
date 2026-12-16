@Tags(['benchmark'])
library;

import 'package:test/test.dart';

import '../tool/bench.dart';

void main() {
  test('the native figures meet their targets', () async {
    final benchmarks = await measure();
    for (final benchmark in benchmarks) {
      printOnFailure('$benchmark');
    }
    final missed = [
      for (final b in benchmarks)
        if (!b.met) '$b',
    ];
    expect(missed, isEmpty, reason: missed.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
