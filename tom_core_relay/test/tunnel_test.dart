// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The reverse tunnel end to end: a server with no inbound path (a local
// HTTP listener) keeps a tunnel to a relay; a device reaches it through the
// relay, end to end to the server's link key; a relay that changes a byte
// breaks the stream; the tunnel comes back after the relay restarts; a
// server not connected is reported; a server registers only with an
// instance token and only under its own id; the streams per server are
// limited.
@TestOn('vm')
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_relay_client/tom_core_relay_client.dart';
import 'package:tom_core_relay/tom_core_relay.dart';
import 'package:tom_secure_link/tom_secure_link.dart';

import 'relay_harness.dart';

const _token = 'office-instance-token';
final _server = 'b' * 64;

TomRelayConfig _config({int streams = 64}) => TomRelayConfig(
  tokens: const {'office': _token},
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
  tunnelStreamsPerServer: streams,
);

/// A request to the server behind the tunnel over [session]: `GET /hello`,
/// answered with the body.
Future<String> _hello(TomRelayTunnelSession session) async {
  final answer = BytesBuilder();
  final done = Completer<void>();
  session.plaintext.listen(
    answer.add,
    onDone: () => done.complete(),
    onError: (Object e) => done.completeError(e),
  );
  await session.write(
    utf8.encode(
      'GET /hello HTTP/1.1\r\nHost: tunnel\r\nConnection: close\r\n\r\n',
    ),
  );
  await done.future.timeout(const Duration(seconds: 10));
  final text = utf8.decode(answer.takeBytes());
  return text.substring(text.indexOf('\r\n\r\n') + 4);
}

void main() {
  late Directory storage;
  late int relayPort;
  late RelayHarness relay;
  late HttpServer local;
  late TomLinkKey key;
  late TomRelayTunnelHost host;

  Future<RelayHarness> startRelay({int streams = 64}) => RelayHarness.start(
    _config(streams: streams),
    storage: storage,
    port: relayPort,
  );

  Future<void> registered() async {
    for (var i = 0; i < 100; i++) {
      if (relay.app.state.tunnels.registered(_server)) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail('the server did not register its tunnel');
  }

  Uri relayAddress([int? port]) =>
      Uri.parse('http://127.0.0.1:${port ?? relayPort}');

  Future<TomRelayTunnelDevice> device({int? port, TomLinkPublicKey? as}) =>
      TomRelayTunnelDevice.connect(
        relay: relayAddress(port),
        server: _server,
        keyOf: (announcement) =>
            as ??
            TomLinkPublicKey.fromXWing(
              base64.decode(announcement['serverKey']! as String),
            ),
        timeout: const Duration(seconds: 5),
        pacer: TomRelayPacer(
          budgets: const [(limit: 1000, window: Duration(seconds: 1))],
        ),
      );

  setUpAll(() async => key = await TomLinkKey.generate());

  setUp(() async {
    storage = await Directory.systemTemp.createTemp('tom_relay_tunnel');
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    relayPort = probe.port;
    await probe.close();
    relay = await startRelay();
    local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    local.listen((request) async {
      final body = utf8.encode('hello from ${request.uri.path}');
      request.response
        ..headers.contentType = ContentType.text
        ..contentLength = body.length
        ..add(body);
      await request.response.close();
    });
    host = TomRelayTunnelHost(
      relay: relayAddress(),
      server: _server,
      key: key,
      token: _token,
      registration: (address) => {
        'serverKey': base64.encode(key.publicKey.toXWing()),
        'time': DateTime.now().toUtc().toIso8601String(),
        'signature': 'not-checked-by-the-token-registrar',
      },
      onStream: TomRelayTunnelHost.forwardTo(local.port),
      maxBackoff: const Duration(milliseconds: 300),
    )..start();
    await registered();
  });

  tearDown(() async {
    await host.stop();
    await local.close(force: true);
    await relay.stop();
    if (storage.existsSync()) await storage.delete(recursive: true);
  });

  test('a device reaches the server through the relay, end to end to its '
      'link key', () async {
    final d = await device();
    expect(d.announcement['op'], tomRelayTunnelServerOp);
    expect(d.announcement['server'], _server);
    expect(d.announcement.containsKey('time'), isFalse);
    expect(d.announcement.containsKey('signature'), isFalse);
    expect(await _hello(d.session), 'hello from /hello');
    await d.close();
    // A second stream, the first one gone.
    final again = await device();
    expect(await _hello(again.session), 'hello from /hello');
    await again.close();
  });

  test('a device that expects another key does not complete', () async {
    final other = await TomLinkKey.generate();
    addTearDown(other.dispose);
    await expectLater(device(as: other.publicKey), throwsA(anything));
  });

  test('a relay that changes a byte breaks the stream', () async {
    // A relay in the middle flipping one bit of the device's first message.
    final middle = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => middle.close(force: true));
    middle.listen((request) async {
      final from = await WebSocketTransformer.upgrade(request);
      final upstream = await WebSocket.connect(
        'ws://127.0.0.1:$relayPort${request.uri.path}',
      );
      var first = true;
      upstream.listen(from.add, onDone: () => from.close());
      from.listen((m) {
        if (m is List<int> && first) {
          first = false;
          final c = Uint8List.fromList(m);
          c[c.length - 1] ^= 1;
          upstream.add(c);
        } else {
          upstream.add(m);
        }
      }, onDone: () => upstream.close());
    });
    await expectLater(device(port: middle.port), throwsA(anything));
    // Without the change the same path answers.
    final direct = await device();
    expect(await _hello(direct.session), 'hello from /hello');
    await direct.close();
  });

  test('the tunnel comes back after the relay restarts; a server not '
      'connected is reported', () async {
    await relay.stop(keepStorage: true);
    relay = await startRelay();
    host.retryNow();
    await registered();
    final d = await device();
    expect(await _hello(d.session), 'hello from /hello');
    await d.close();
    await expectLater(
      TomRelayTunnelDevice.connect(
        relay: relayAddress(),
        server: 'c' * 64,
        keyOf: (_) => key.publicKey,
        timeout: const Duration(seconds: 5),
      ),
      throwsA(
        isA<TomRelayTunnelUnavailable>()
            .having((e) => e.message, 'message', contains('not connected'))
            .having((e) => e.code, 'code', tomRelayTunnelNotRegistered),
      ),
    );
  });

  test('a server registers only with an instance token, and only under its '
      'own id', () async {
    final noToken = await WebSocket.connect(
      'ws://127.0.0.1:$relayPort/v1/tunnel/$_server/serve',
    ).then<Object?>((s) => s, onError: (Object e) => e);
    expect(noToken, isA<WebSocketException>());
    final other = await WebSocket.connect(
      'ws://127.0.0.1:$relayPort/v1/tunnel/${'d' * 64}/serve',
      headers: {'authorization': 'Bearer $_token'},
    );
    other.add(jsonEncode({'op': tomRelayTunnelRegisterOp, 'server': _server}));
    await other.drain<void>();
    expect(other.closeCode, tomRelayTunnelRefused);
  });

  test('the streams per server are limited', () async {
    await relay.stop(keepStorage: true);
    relay = await startRelay(streams: 1);
    host.retryNow();
    await registered();
    final first = await device();
    await expectLater(
      device(),
      throwsA(
        isA<TomRelayTunnelUnavailable>().having(
          (e) => e.code,
          'code',
          tomRelayTunnelTooMany,
        ),
      ),
    );
    await first.close();
  });

  test('the wire: a multiplexed message is type, stream, bytes', () {
    final m = tomRelayTunnelMux(tomRelayTunnelData, 0x01020304, [9, 8]);
    expect(m, [2, 1, 2, 3, 4, 9, 8]);
    final part = tomRelayTunnelDemux(m)!;
    expect(part.type, tomRelayTunnelData);
    expect(part.stream, 0x01020304);
    expect(part.bytes, [9, 8]);
    expect(tomRelayTunnelDemux([1, 2]), isNull);
    expect(
      tomRelayTunnelRelayAddress(Uri.parse('HTTPS://Relay.Example:443/x')),
      'https://relay.example',
    );
    expect(
      tomRelayTunnelRelayAddress(Uri.parse('http://relay.example:8080')),
      'http://relay.example:8080',
    );
  });
}
