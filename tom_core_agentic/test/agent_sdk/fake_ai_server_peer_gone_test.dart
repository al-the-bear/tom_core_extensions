/// A client that goes away mid-stream does not fail whatever runs next.
///
/// `session_isolates_test.dart`'s "a session that dies" kills a session
/// isolate while `FakeAiServer` drips replies to it. The server runs in the
/// test's own isolate, its drip keeps writing to the dead peer, and a write to
/// a reset socket fails through the socket's `done` future — which nobody
/// listened to, so `SocketException: Connection reset by peer` surfaced as an
/// uncaught error in whichever test was running then (webwork
/// coreagentictest1). The read side was already guarded (`onError` on the
/// socket's stream); the write side was not.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_agentic/agent_sdk_testing.dart';

List<int> _frame(Map<String, Object?> message) {
  final payload = utf8.encode(jsonEncode(message));
  return [
    (payload.length >> 24) & 0xff,
    (payload.length >> 16) & 0xff,
    (payload.length >> 8) & 0xff,
    payload.length & 0xff,
    ...payload,
  ];
}

void main() {
  test('FAKESRV-PEER-1: the server writing on to a client that went away '
      'raises nothing into the zone it runs in', () async {
    final escaped = <Object>[];
    final firstChunk = Completer<void>();
    late FakeAiServer server;
    late Socket client;
    // The server is started in a zone that records every uncaught error, so
    // an error of its write side cannot hide behind the test's own zone.
    await runZonedGuarded(() async {
      server = await FakeAiServer.start(
        behaviour: FakeAiServerBehaviour.slowDrip,
        replies: List.generate(40, (i) => 'r$i'),
        dripInterval: const Duration(milliseconds: 20),
      );
    }, (error, _) => escaped.add(error));
    addTearDown(server.stop);

    client = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    var seen = 0;
    client.listen((chunk) {
      seen += chunk.length;
      if (seen > 0 && !firstChunk.isCompleted) firstChunk.complete();
    }, onError: (_) {});
    client.add(
      _frame({
        'id': 1,
        'method': 'agentSdk.queryVce',
        'params': {'streamId': 's1', 'prompt': 'p'},
      }),
    );
    await firstChunk.future.timeout(const Duration(seconds: 10));
    // The peer goes away abruptly, as a killed isolate's socket does.
    client.destroy();

    // The drip writes on for the rest of its replies (40 × 20 ms).
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(
      escaped,
      isEmpty,
      reason: 'a write to a reset peer must not surface as an uncaught error',
    );
  });
}
