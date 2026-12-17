// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// A client's normal use against a relay with its DEFAULT per-address limits:
// 24 mailbox puts, one recipient reading, fetching and deleting four items,
// a pairing and a link — all from one address, paced by the client
// (TomRelayClient on the relay's TomRelayPacer), and the address is never
// blocked. The same use unpaced is blocked, so the test measures the
// pacing.
@TestOn('vm')
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_relay_client/tom_core_relay_client.dart';
import 'package:tom_core_relay/tom_core_relay.dart';
import 'package:tom_secure_link/tom_secure_link.dart';

import 'relay_harness.dart';

const _token = 'team-token-0123456789';

void main() {
  late RelayHarness relay;
  late List<TomHybridSlotKeyPair> keys;
  late List<TomRelayHybridRecipientKey> members;

  setUpAll(() async {
    keys = [for (var i = 0; i < 6; i++) await TomHybridSlotKeyPair.generate()];
    members = [for (final k in keys) TomRelayHybridRecipientKey(k)];
  });
  tearDownAll(() {
    for (final k in keys) {
      k.dispose();
    }
  });

  setUp(() async {
    // The defaults, only the token added: 10 a second, 120 a minute, 2,000
    // a day per address.
    relay = await RelayHarness.start(
      const TomRelayConfig(tokens: {'team': _token}),
    );
    addTearDown(relay.stop);
  });

  Future<DateTime?> blocked() =>
      relay.app.state.blocks.blockedUntil('127.0.0.1');

  test('the defaults are 10 a second, 120 a minute, 2,000 a day', () {
    const c = TomRelayConfig();
    expect(
      [c.requestsPerSecond, c.requestsPerMinute, c.requestsPerDay],
      [10, 120, 2000],
    );
  });

  test('24 puts, a mailbox read of four items, a pairing and a link, paced, '
      'never block the address', () async {
    // A pacer of its own, so earlier tests' turns do not count here.
    final pacer = TomRelayPacer();
    final sender = TomRelayClient(relay.address, token: _token, pacer: pacer);
    addTearDown(sender.close);
    final expires = DateTime.now().add(const Duration(days: 1));
    // Four items, each to all six members: 24 puts (the relay takes 30 per
    // token an hour).
    for (var i = 0; i < 4; i++) {
      for (final m in members) {
        await sender.put(m.recipient, 'share-$i', [i], expires);
      }
    }
    expect(await blocked(), isNull, reason: 'the puts');

    final reader = TomRelayClient(relay.address, pacer: pacer);
    addTearDown(reader.close);
    final me = members.first;
    final waiting = await reader.list(me);
    expect(waiting.map((e) => e.itemId).toSet(), {
      'share-0',
      'share-1',
      'share-2',
      'share-3',
    });
    for (final e in waiting) {
      expect(await reader.fetch(me, e.itemId), hasLength(1));
      await reader.delete(me, e.itemId);
    }
    expect(await reader.list(me), isEmpty);
    expect(await blocked(), isNull, reason: 'the mailbox read');

    final host = await reader.host();
    final joiner = await reader.join(host.nameplate);
    final atHost = StreamIterator(host.incoming);
    joiner.send([1]);
    expect(await atHost.moveNext(), isTrue);
    await host.close();
    await joiner.close();
    final a = await sender.link('pacing-link-01');
    final b = await sender.link('pacing-link-01');
    final atB = StreamIterator(b.incoming);
    a.send([2]);
    expect(await atB.moveNext(), isTrue);
    await a.close();
    await b.close();
    expect(await blocked(), isNull, reason: 'the pairing and the link');
  });

  test('the same mailbox read unpaced is blocked', () async {
    final put = TomRelayClient(relay.address, token: _token);
    addTearDown(put.close);
    for (var i = 0; i < 6; i++) {
      await put.put(
        members.first.recipient,
        'item-$i',
        Uint8List.fromList([i]),
        DateTime.now().add(const Duration(days: 1)),
      );
    }
    final unpaced = TomRelayClient(
      relay.address,
      pacer: TomRelayPacer(
        budgets: const [(limit: 1000000, window: Duration(seconds: 1))],
      ),
    );
    addTearDown(unpaced.close);
    await expectLater(() async {
      final waiting = await unpaced.list(members.first);
      // All at once: one after another, a slow machine stays below the
      // relay's limit of 10 a second by itself.
      await Future.wait([
        for (final e in waiting) unpaced.fetch(members.first, e.itemId),
        for (var i = 0; i < 24; i++) unpaced.list(members.first),
      ]);
    }(), throwsA(anything));
    expect(await blocked(), isNotNull);
  });
}
