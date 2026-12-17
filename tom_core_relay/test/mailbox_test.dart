// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_relay_client/tom_core_relay_client.dart'
    show TomRelayHybridRecipientKey;
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secure_link/tom_secure_link.dart';
import 'package:tom_core_relay/tom_core_relay.dart';

Matcher _refused(int status) =>
    throwsA(isA<TomRelayRefused>().having((e) => e.status, 'status', status));

/// A request's peer, as `shelf_io` hands it over.
final class _Peer implements HttpConnectionInfo {
  _Peer(String address) : remoteAddress = InternetAddress(address);

  @override
  final InternetAddress remoteAddress;

  @override
  int get localPort => 47910;

  @override
  int get remotePort => 40000;
}

void main() {
  late DateTime now;
  late Directory dir;
  late TomRelayMailbox mailbox;
  final r = 'a' * 52;

  setUp(() async {
    now = DateTime.utc(2026, 11, 23, 12);
    dir = await Directory.systemTemp.createTemp('relay_mailbox');
    mailbox = TomRelayMailbox(
      TomDirectoryBlobStore(dir),
      const TomRelayConfig(itemsPerRecipient: 3, bytesPerRecipient: 10),
      clock: () => now,
    );
  });
  tearDown(() => dir.delete(recursive: true));

  Uint8List bytes(int n) => Uint8List.fromList(List.filled(n, 7));

  group('the mailbox', () {
    test('put, list, fetch, delete', () async {
      final expires = now.add(const Duration(days: 30));
      await mailbox.put(r, 'one', bytes(3), expires, sender: 'token:team');
      final items = await mailbox.list(r);
      expect(items.single.id, 'one');
      expect(items.single.size, 3);
      expect(items.single.received, now);
      expect(items.single.expires, expires);
      expect(await mailbox.fetch(r, 'one'), bytes(3));
      expect(await mailbox.delete(r, 'one'), isTrue);
      expect(await mailbox.delete(r, 'one'), isFalse);
      expect(await mailbox.list(r), isEmpty);
      expect(await mailbox.fetch(r, 'one'), isNull);
    });

    test('an existing item id is refused', () async {
      await mailbox.put(
        r,
        'one',
        bytes(1),
        now.add(const Duration(days: 1)),
        sender: 'token:team',
      );
      await expectLater(
        mailbox.put(
          r,
          'one',
          bytes(1),
          now.add(const Duration(days: 1)),
          sender: 'token:team',
        ),
        _refused(409),
      );
    });

    test('at most 30 days, never in the past', () async {
      expect(
        () => mailbox.put(
          r,
          'x',
          bytes(1),
          now.add(const Duration(days: 31)),
          sender: 'token:team',
        ),
        _refused(400),
      );
      expect(
        () => mailbox.put(
          r,
          'x',
          bytes(1),
          now.subtract(const Duration(seconds: 1)),
          sender: 'token:team',
        ),
        _refused(400),
      );
    });

    test('1 MB per item', () {
      final m = TomRelayMailbox(
        TomDirectoryBlobStore(dir),
        const TomRelayConfig(),
        clock: () => now,
      );
      expect(
        () => m.put(
          r,
          'x',
          bytes(1024 * 1024 + 1),
          now.add(const Duration(days: 1)),
          sender: 'token:team',
        ),
        _refused(413),
      );
    });

    test('the items and bytes per recipient', () async {
      final e = now.add(const Duration(days: 1));
      await mailbox.put(r, 'a', bytes(4), e, sender: 'token:team');
      await mailbox.put(r, 'b', bytes(4), e, sender: 'token:team');
      // 4 + 4 + 4 > 10 bytes.
      await expectLater(
        mailbox.put(r, 'c', bytes(4), e, sender: 'token:team'),
        _refused(429),
      );
      await mailbox.put(r, 'c', bytes(1), e, sender: 'token:team');
      // Three items.
      await expectLater(
        mailbox.put(r, 'd', bytes(1), e, sender: 'token:team'),
        _refused(429),
      );
      // Another recipient has its own.
      await mailbox.put('b' * 52, 'd', bytes(1), e, sender: 'token:team');
    });

    test('one sender fills no mailbox: items and bytes per sender', () async {
      final m = TomRelayMailbox(
        TomDirectoryBlobStore(dir),
        const TomRelayConfig(
          itemsPerRecipient: 10,
          bytesPerRecipient: 100,
          itemsPerSender: 2,
          bytesPerSender: 6,
        ),
        clock: () => now,
      );
      final e = now.add(const Duration(days: 1));
      final flooder = tomRelaySender(address: '203.0.113.9');
      await m.put(r, 'f1', bytes(1), e, sender: flooder);
      await m.put(r, 'f2', bytes(1), e, sender: flooder);
      // Two items from that sender: its third is refused ...
      await expectLater(
        m.put(r, 'f3', bytes(1), e, sender: flooder),
        _refused(429),
      );
      // ... while another sender's share still gets in.
      await m.put(r, 's1', bytes(5), e, sender: 'token:team');
      // 5 + 2 > 6 bytes from one sender.
      await expectLater(
        m.put(r, 's2', bytes(2), e, sender: 'token:team'),
        _refused(429),
      );
      // Its item deleted, the sender has room again.
      expect(await m.delete(r, 'f1'), isTrue);
      await m.put(r, 'f3', bytes(1), e, sender: flooder);
      // The listing does not tell the recipient who sent what.
      expect(
        (await m.list(r)).map((i) => i.toJson().containsKey('sender')),
        everyElement(isFalse),
      );
    });

    test('a sender is its token\'s name, else a hash of its address', () {
      expect(
        tomRelaySender(token: 'team', address: '203.0.113.9'),
        'token:team',
      );
      final a = tomRelaySender(address: '203.0.113.9');
      expect(a, startsWith('address:'));
      expect(a, isNot(contains('203.0.113.9')));
      expect(tomRelaySender(address: '203.0.113.10'), isNot(a));
    });

    test('the expiry job deletes expired items', () async {
      await mailbox.put(
        r,
        'short',
        bytes(1),
        now.add(const Duration(hours: 1)),
        sender: 'token:team',
      );
      await mailbox.put(
        r,
        'long',
        bytes(1),
        now.add(const Duration(days: 2)),
        sender: 'token:team',
      );
      now = now.add(const Duration(hours: 2));
      expect((await mailbox.list(r)).map((i) => i.id), ['long']);
      expect(await mailbox.expire(), 1);
      now = now.add(const Duration(days: 3));
      expect(await mailbox.expire(), 1);
      expect(await mailbox.list(r), isEmpty);
    });

    test('ids are checked', () {
      expect(() => mailbox.list('X' * 52), _refused(400));
      expect(
        () => mailbox.put(
          r,
          '../x',
          bytes(1),
          now.add(const Duration(days: 1)),
          sender: 'token:team',
        ),
        _refused(400),
      );
      expect(() => mailbox.fetch(r, '.hidden'), _refused(400));
    });
  });

  group('the recipient\'s proof', () {
    late TomHybridSlotKeyPair key;
    late TomRelayHybridRecipientKey me;
    late TomRelayProofs proofs;
    setUpAll(() async {
      key = await TomHybridSlotKeyPair.generate();
      me = TomRelayHybridRecipientKey(key);
    });
    tearDownAll(() => key.dispose());
    setUp(
      () => proofs = TomRelayProofs(const TomRelayConfig(), clock: () => now),
    );

    Future<String> challenge({String relay = 'relay.example'}) async {
      final sealed = await proofs.challenge(
        me.recipient,
        me.claim,
        relay: relay,
      );
      return me.openProof(sealed);
    }

    String tokenOf(String text) => text.split(' ').last;

    test('the mailbox is the base32 SHA-256 of the key: a recipient id', () {
      expect(tomRelayIsRecipient(me.recipient), isTrue);
      expect(me.recipient, hasLength(52));
    });

    test('the text names the relay and the mailbox', () async {
      final text = await challenge(relay: 'relay.example:8443');
      final words = text.split(' ');
      expect(words, hasLength(4));
      expect(words[0], TomRelayHybridKeyProof.proofVersion);
      expect(words[1], 'relay.example:8443');
      expect(words[2], me.recipient);
      expect(
        text,
        tomRelayProofText(
          TomRelayHybridKeyProof.proofVersion,
          'relay.example:8443',
          me.recipient,
          words[3],
        ),
      );
      expect(
        tomRelayProofToken(
          text,
          version: TomRelayHybridKeyProof.proofVersion,
          relay: 'RELAY.example:8443',
          recipient: me.recipient,
        ),
        words[3],
      );
      expect(
        tomRelayProofToken(
          text,
          version: TomRelayHybridKeyProof.proofVersion,
          relay: 'other.example',
          recipient: me.recipient,
        ),
        isNull,
        reason: 'a proof of another relay is not sent back',
      );
    });

    test('only the key holder reads the token, valid 5 minutes', () async {
      final other = await TomHybridSlotKeyPair.generate();
      addTearDown(other.dispose);
      final sealed = await proofs.challenge(
        me.recipient,
        me.claim,
        relay: 'relay.example',
      );
      await expectLater(
        TomRelayHybridKeyProof.open(sealed, other),
        throwsA(anything),
      );
      expect(proofs.verify(me.recipient, tokenOf(await challenge())), isTrue);
      expect(proofs.verify('b' * 52, tokenOf(await challenge())), isFalse);
      expect(proofs.verify(me.recipient, 'guessed'), isFalse);
      final late = tokenOf(await challenge());
      now = now.add(const Duration(minutes: 5, seconds: 1));
      expect(proofs.verify(me.recipient, late), isFalse);
    });

    test('a token is good for one request', () async {
      final token = tokenOf(await challenge());
      expect(proofs.verify(me.recipient, token), isTrue);
      expect(proofs.verify(me.recipient, token), isFalse);
      // Sent with the wrong mailbox, it is used up all the same.
      final other = tokenOf(await challenge());
      expect(proofs.verify('b' * 52, other), isFalse);
      expect(proofs.verify(me.recipient, other), isFalse);
    });

    test('a key that does not hash to the id is refused', () async {
      await expectLater(
        proofs.challenge('a' * 52, me.claim, relay: 'relay.example'),
        _refused(400),
      );
      await expectLater(
        proofs.challenge(me.recipient, 'no key', relay: 'relay.example'),
        _refused(400),
      );
      await expectLater(
        proofs.challenge('X' * 52, me.claim, relay: 'relay.example'),
        _refused(400),
      );
    });

    test('a proof of its own: the relay seals with whatever proof it is '
        'given', () async {
      final custom = TomRelayProofs(
        const TomRelayConfig(),
        proof: const _PlainProof(),
        isRecipient: (r) => r.startsWith('box-'),
        clock: () => now,
      );
      final text = utf8.decode(
        await custom.challenge('box-1', 'box-1', relay: 'r.example'),
      );
      expect(text, startsWith('plain-v1 r.example box-1 '));
      expect(custom.verify('box-1', tokenOf(text)), isTrue);
      await expectLater(
        custom.challenge('box-2', 'box-1', relay: 'r.example'),
        _refused(400),
      );
    });

    test('the challenges are counted per caller, not per recipient: a '
        'stranger does not lock a member out', () async {
      // The server's rate-limit rule proofChallenges (tomRelayLimits), which
      // the rate-limit middleware applies before the challenge.
      final limit = tomRelayLimits(
        const TomRelayConfig(challengesPerHour: 5),
      ).singleWhere((l) => l.rule.name == 'proofChallenges');
      final limits = TomRateLimits(
        rules: [limit.rule],
        limiter: TomMemoryRateLimiter(clock: () => now),
      );
      final path = '/v1/mailbox/${me.recipient}/challenge';
      Future<bool> allowed(String caller) async {
        final (decision, _) = await limits.check(
          Request(
            'POST',
            Uri.parse('http://relay.example$path'),
            context: {'shelf.io.connection_info': _Peer(caller)},
          ),
        );
        return decision?.allowed ?? true;
      }

      for (var i = 0; i < 5; i++) {
        expect(await allowed('203.0.113.66'), isTrue);
      }
      expect(await allowed('203.0.113.66'), isFalse);
      expect(limit.rule.blocks, isFalse);
      expect(
        limit.message(Request('POST', Uri.parse('http://relay.example$path'))),
        'at most 5 challenges per address per hour',
      );
      // The member, from its own address, still gets its challenge.
      expect(await allowed('198.51.100.7'), isTrue);
      expect(proofs.verify(me.recipient, tokenOf(await challenge())), isTrue);
      // A sliding window: free again once both hours have passed.
      now = now.add(const Duration(hours: 2));
      expect(await allowed('203.0.113.66'), isTrue);
    });
  });
}

/// A proof that seals nothing (a test's): the claim is the mailbox, the text
/// travels in the clear.
final class _PlainProof implements TomRelayRecipientProof {
  const _PlainProof();

  @override
  String get version => 'plain-v1';

  @override
  Future<Uint8List> seal({
    required String recipient,
    required String claim,
    required String text,
  }) async {
    if (claim != recipient) throw const TomRelayClaimRefused('not yours');
    return Uint8List.fromList(utf8.encode(text));
  }
}
