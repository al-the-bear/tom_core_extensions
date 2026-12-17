// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// What the client shares with the relay, without a relay running: the
/// tunnel's multiplexed frames and the recipient's proof (the mailbox id of a
/// hybrid key, the claim, the proof text sealed to the key and opened only
/// with it). The relay's own suites (tom_core_relay) run the same against a
/// live relay.
library;

import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_relay_client/tom_core_relay_client.dart';
import 'package:tom_secure_link/tom_secure_link.dart';

void main() {
  group('the tunnel wire', () {
    test('a frame is its type, the stream (4 bytes, big-endian) and the '
        'bytes; demultiplexed back', () {
      final frame = tomRelayTunnelMux(tomRelayTunnelData, 0x01020304, [9, 8]);
      expect(frame, [tomRelayTunnelData, 1, 2, 3, 4, 9, 8]);
      final parts = tomRelayTunnelDemux(frame)!;
      expect(parts.type, tomRelayTunnelData);
      expect(parts.stream, 0x01020304);
      expect(parts.bytes, [9, 8]);
      expect(tomRelayTunnelMux(tomRelayTunnelClose, 7), hasLength(5));
      expect(tomRelayTunnelDemux([1, 2, 3, 4]), isNull);
    });
  });

  group('the recipient proof', () {
    test('the text names the relay by its authority; a token is read only '
        'for the same version, relay and mailbox', () {
      expect(tomRelayAuthority(' Relay.Example:443 '), 'relay.example');
      expect(tomRelayAuthority('relay.example:8443'), 'relay.example:8443');
      final text = tomRelayProofText('v1', 'relay.example', 'box', 'tok');
      expect(text, 'v1 relay.example box tok');
      String? token({
        String version = 'v1',
        String relay = 'relay.example:80',
        String recipient = 'box',
      }) => tomRelayProofToken(
        text,
        version: version,
        relay: relay,
        recipient: recipient,
      );
      expect(token(), 'tok');
      expect(token(version: 'v2'), isNull);
      expect(token(relay: 'other.example'), isNull);
      expect(token(recipient: 'other'), isNull);
    });

    test('sealed to the hybrid key of the mailbox and opened with it; '
        'another key\'s claim refused; another key does not open it', () async {
      final key = await TomHybridSlotKeyPair.generate();
      final recipient = TomRelayHybridRecipientKey(key);
      expect(recipient.recipient, hasLength(52));
      const proof = TomRelayHybridKeyProof();
      final text = tomRelayProofText(
        proof.version,
        'relay.example',
        recipient.recipient,
        'demo-token',
      );
      final sealed = await proof.seal(
        recipient: recipient.recipient,
        claim: recipient.claim,
        text: text,
      );
      expect(await recipient.openProof(sealed), text);

      final other = await TomHybridSlotKeyPair.generate();
      await expectLater(
        proof.seal(
          recipient: recipient.recipient,
          claim: TomRelayHybridKeyProof.claimOf(other.publicKey),
          text: text,
        ),
        throwsA(isA<TomRelayClaimRefused>()),
      );
      await expectLater(
        proof.seal(recipient: recipient.recipient, claim: 'no key', text: text),
        throwsA(isA<TomRelayClaimRefused>()),
      );
      await expectLater(
        TomRelayHybridKeyProof.open(Uint8List.fromList(sealed), other),
        throwsA(anything),
      );
    });
  });
}
