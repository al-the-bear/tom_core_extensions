// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// What a client of a tom_core_relay relay does without a relay running: its
// recipient key and mailbox id, a proof sealed to it and opened with it, the
// tunnel's frames, and the pacer that keeps it under the relay's limits.
// Asserts its own results. A relay of its own: tom_core_relay's example.
//
//   dart run example/relay_client_example.dart
import 'package:tom_core_relay_client/tom_core_relay_client.dart';
import 'package:tom_secure_link/tom_secure_link.dart';

void _check(bool ok, String what) {
  if (!ok) throw StateError('example failed: $what');
  print('ok: $what');
}

Future<void> main() async {
  // A recipient: an X-Wing key; its mailbox is the key's hash.
  final me = TomRelayHybridRecipientKey(await TomHybridSlotKeyPair.generate());
  print('mailbox: ${me.recipient}');

  // What the relay does when the recipient claims the mailbox, and what the
  // recipient does with the sealed proof.
  const proof = TomRelayHybridKeyProof();
  final text = tomRelayProofText(
    proof.version,
    'relay.example',
    me.recipient,
    'single-use-token',
  );
  final sealed = await proof.seal(
    recipient: me.recipient,
    claim: me.claim,
    text: text,
  );
  final opened = await me.openProof(sealed);
  _check(
    tomRelayProofToken(
          opened,
          version: proof.version,
          relay: 'relay.example:443',
          recipient: me.recipient,
        ) ==
        'single-use-token',
    'the proof opened with the recipient key names this relay and mailbox',
  );

  // The tunnel's frames.
  final frame = tomRelayTunnelMux(tomRelayTunnelData, 7, [1, 2, 3]);
  final parts = tomRelayTunnelDemux(frame)!;
  _check(
    parts.stream == 7 && parts.bytes.length == 3,
    'a tunnel frame demultiplexed back',
  );

  // The pacer: every request waits its turn under the relay's limits.
  final pacer = TomRelayPacer(
    budgets: const [(limit: 2, window: Duration(milliseconds: 200))],
  );
  final started = DateTime.now();
  for (var i = 0; i < 3; i++) {
    await pacer.turn();
  }
  _check(
    DateTime.now().difference(started) >= const Duration(milliseconds: 150),
    'the third request waited for the window',
  );
}
