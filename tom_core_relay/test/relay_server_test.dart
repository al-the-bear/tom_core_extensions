// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The relay over HTTP and WebSockets, its wire as clients see it: a
// nameplate's JSON, a pairing and a link through the relay, a mailbox put,
// read, fetch and delete with the recipient's proof, the refusals in the
// relay's `{"error": ...}`, a path that is not the relay's, a blocked
// address, and the configuration's `relay:` section.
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

const _token = 'team-token-0123456789';

const _generous = TomRelayConfig(
  tokens: {'team': _token},
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

void main() {
  late RelayHarness relay;
  setUp(() async => relay = await RelayHarness.start(_generous));
  tearDown(() => relay.stop());

  TomRelayClient client({String? token}) {
    final c = TomRelayClient(
      relay.address,
      token: token,
      pacer: TomRelayPacer(
        budgets: const [(limit: 1000, window: Duration(seconds: 1))],
      ),
    );
    addTearDown(c.close);
    return c;
  }

  test('POST /v1/pair answers {nameplate, ticket, expires}', () async {
    final r = await relay.send('POST', '/v1/pair');
    expect(r.status, 200);
    final json = RelayHarness.json(r.body)! as Map;
    expect(json.keys, unorderedEquals(['nameplate', 'ticket', 'expires']));
    expect(json['nameplate'], matches(RegExp(r'^[1-9][0-9]{0,2}$')));
    expect(json['ticket'], matches('^[$tomRelayTicketLetters]{4}\$'));
    expect(DateTime.parse(json['expires'] as String).isUtc, isTrue);
  });

  test('a pairing through the relay carries binary frames both ways, and '
      'the nameplate is gone after', () async {
    final host = await client().host();
    final joiner = await client().join(host.nameplate);
    final atHost = StreamIterator(host.incoming);
    final atJoiner = StreamIterator(joiner.incoming);
    joiner.send([1, 2, 3]);
    expect(await atHost.moveNext(), isTrue);
    expect(atHost.current, [1, 2, 3]);
    host.send([4]);
    expect(await atJoiner.moveNext(), isTrue);
    expect(atJoiner.current, [4]);
    await host.close();
    // The other side is closed too (4000) and ends without an error.
    expect(await atJoiner.moveNext(), isFalse);
    await expectLater(
      client().join(host.nameplate),
      throwsA(
        isA<TomRelayClientException>().having(
          (e) => e.failure,
          'failure',
          TomRelayFailure.noPairingWaits,
        ),
      ),
    );
  });

  test('a link needs the instance token in token mode', () async {
    await expectLater(
      client().link('demo-link-0001'),
      throwsA(
        isA<TomRelayClientException>().having(
          (e) => e.failure,
          'failure',
          TomRelayFailure.tokenNeeded,
        ),
      ),
    );
    final a = await client(token: _token).link('demo-link-0001');
    final b = await client(token: _token).link('demo-link-0001');
    final atB = StreamIterator(b.incoming);
    a.send([9]);
    expect(await atB.moveNext(), isTrue);
    expect(atB.current, [9]);
    await a.close();
    await b.close();
  });

  test('a text frame on a channel is refused (4400)', () async {
    final host = await client().host();
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:${relay.port}/v1/pair/${host.nameplate}',
    );
    socket.add('text');
    await socket.drain<void>();
    expect(socket.closeCode, TomRelayClose.notBinary);
    await host.close();
  });

  group('the mailbox', () {
    late TomHybridSlotKeyPair key;
    late TomRelayHybridRecipientKey me;
    setUpAll(() async {
      key = await TomHybridSlotKeyPair.generate();
      me = TomRelayHybridRecipientKey(key);
    });
    tearDownAll(() => key.dispose());

    test('put (201 {id}), list, fetch, delete through the client', () async {
      final sender = client(token: _token);
      final expires = DateTime.now().add(const Duration(days: 1));
      await sender.put(me.recipient, 'item-1', [1, 2, 3], expires);
      await sender.put(me.recipient, 'item-2', [4], expires);
      final reader = client();
      final items = await reader.list(me);
      expect(items.map((i) => i.itemId), unorderedEquals(['item-1', 'item-2']));
      expect(items.firstWhere((i) => i.itemId == 'item-1').size, 3);
      expect(await reader.fetch(me, 'item-1'), [1, 2, 3]);
      await reader.delete(me, 'item-1');
      expect((await reader.list(me)).map((i) => i.itemId), ['item-2']);
    });

    test('the wire: a put answers 201 {"id"}, a read without a proof 401, '
        'a token is good once', () async {
      final put = await relay.send(
        'PUT',
        '/v1/mailbox/${me.recipient}/wire-1',
        body: [7],
        headers: {
          'authorization': 'Bearer $_token',
          'tsm-expires': DateTime.now()
              .add(const Duration(hours: 1))
              .toUtc()
              .toIso8601String(),
        },
      );
      expect(put.status, 201, reason: utf8.decode(put.body));
      expect(RelayHarness.json(put.body), {'id': 'wire-1'});
      final bare = await relay.send('GET', '/v1/mailbox/${me.recipient}');
      expect(bare.status, 401);
      expect((RelayHarness.json(bare.body)! as Map)['error'], isA<String>());
      final sealed = await relay.send(
        'POST',
        '/v1/mailbox/${me.recipient}/challenge',
        body: utf8.encode(me.claim),
      );
      expect(sealed.status, 200);
      final text = await me.openProof(Uint8List.fromList(sealed.body));
      final token = text.split(' ').last;
      expect(text.split(' ')[1], '127.0.0.1:${relay.port}');
      final listed = await relay.send(
        'GET',
        '/v1/mailbox/${me.recipient}',
        headers: {'authorization': 'Bearer $token'},
      );
      expect(listed.status, 200);
      final item =
          ((RelayHarness.json(listed.body)! as Map)['items'] as List).single
              as Map;
      expect(item.keys, unorderedEquals(['id', 'size', 'received', 'expires']));
      final again = await relay.send(
        'GET',
        '/v1/mailbox/${me.recipient}',
        headers: {'authorization': 'Bearer $token'},
      );
      expect(again.status, 401);
    });

    test('a put without the token is refused in token mode, without '
        'Tsm-Expires with 400', () async {
      final noToken = await relay.send(
        'PUT',
        '/v1/mailbox/${me.recipient}/x',
        body: [1],
        headers: {
          'tsm-expires': DateTime.now()
              .add(const Duration(hours: 1))
              .toUtc()
              .toIso8601String(),
        },
      );
      expect(noToken.status, 401);
      final noExpiry = await relay.send(
        'PUT',
        '/v1/mailbox/${me.recipient}/x',
        body: [1],
        headers: {'authorization': 'Bearer $_token'},
      );
      expect(noExpiry.status, 400);
      expect(
        (RelayHarness.json(noExpiry.body)! as Map)['error'],
        contains('Tsm-Expires'),
      );
    });
  });

  test('a path that is not the relay\'s is answered 404', () async {
    for (final path in ['/', '/v1', '/v2/pair', '/health/x', '/v1/other/x']) {
      final r = await relay.send('GET', path);
      expect(r.status, 404, reason: path);
    }
    expect((await relay.send('GET', '/health')).status, 200);
  });
}
