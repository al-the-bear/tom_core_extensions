// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// A relay on a loopback port, used by its clients: a pairing, a mailbox item
// left for a recipient and read back with the recipient's proof, and a
// server behind the relay reached through its tunnel, end to end. Each step
// checks its result.
//
//   dart run example/relay_example.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tom_core_relay_client/tom_core_relay_client.dart';
import 'package:tom_core_relay/tom_core_relay.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secure_link/tom_secure_link.dart';

import 'example_reflection.reflection.dart';

const _token = 'example-team-token-01';

void _check(bool ok, String what) {
  if (!ok) throw StateError('example failed: $what');
  stdout.writeln('ok: $what');
}

Future<void> main() async {
  initializeReflection();
  tomRelayInitialize();
  final storage = await Directory.systemTemp.createTemp('tom_relay_example');
  final configuration = TomRelayServerConfiguration(['host=127.0.0.1'])
    ..port = 0
    ..host = '127.0.0.1'
    ..listenToAnyIp = false
    ..exitOnShutdownSignal = false
    ..relaySettings = const TomRelayConfig(
      tokens: {'team': _token},
    ).withStorage(storage.path);
  final app = await TomRelayApp.start(configuration);
  final address = Uri.parse('http://127.0.0.1:${app.port}');
  try {
    await _pairing(address);
    await _mailbox(address);
    await _tunnel(address, app);
  } finally {
    await app.stop();
    await storage.delete(recursive: true);
  }
  // Why exit: the server's background work (log output, its workers) keeps
  // the isolate alive after the relay stopped; a program that is done ends.
  exit(0);
}

/// 1. A pairing: one side allocates a nameplate, the other joins it.
Future<void> _pairing(Uri relay) async {
  final client = TomRelayClient(relay);
  final host = await client.host();
  final joiner = await client.join(host.nameplate);
  final received = StreamIterator(host.incoming);
  joiner.send(utf8.encode('hello'));
  _check(
    await received.moveNext() && utf8.decode(received.current) == 'hello',
    'a frame crossed the pairing ${host.nameplate}',
  );
  await host.close();
  await joiner.close();
  client.close();
}

/// 2. The mailbox: an item left for a recipient, read with its proof.
Future<void> _mailbox(Uri relay) async {
  final key = await TomHybridSlotKeyPair.generate();
  final me = TomRelayHybridRecipientKey(key);
  final sender = TomRelayClient(relay, token: _token);
  await sender.put(
    me.recipient,
    'greeting',
    utf8.encode('see you'),
    DateTime.now().add(const Duration(days: 1)),
  );
  final reader = TomRelayClient(relay);
  final items = await reader.list(me);
  _check(items.single.itemId == 'greeting', 'the item waits in the mailbox');
  _check(
    utf8.decode(await reader.fetch(me, 'greeting')) == 'see you',
    'the recipient read it with its proof',
  );
  await reader.delete(me, 'greeting');
  _check((await reader.list(me)).isEmpty, 'and deleted it');
  sender.close();
  reader.close();
  key.dispose();
}

/// 3. The tunnel: a server behind the relay, reached end to end.
Future<void> _tunnel(Uri relay, TomRelayApp app) async {
  final key = await TomLinkKey.generate();
  final server = 'f' * 64;
  final host = TomRelayTunnelHost(
    relay: relay,
    server: server,
    key: key,
    token: _token,
    registration: (_) => {'serverKey': base64.encode(key.publicKey.toXWing())},
    onStream: (session) async {
      await for (final bytes in session.plaintext) {
        await session.write(utf8.encode('echo: ${utf8.decode(bytes)}'));
      }
    },
  )..start();
  while (!app.state.tunnels.registered(server)) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  final device = await TomRelayTunnelDevice.connect(
    relay: relay,
    server: server,
    keyOf: (announcement) => TomLinkPublicKey.fromXWing(
      base64.decode(announcement['serverKey']! as String),
    ),
  );
  final answers = StreamIterator(device.session.plaintext);
  await device.session.write(utf8.encode('ping'));
  _check(
    await answers.moveNext() && utf8.decode(answers.current) == 'echo: ping',
    'the server behind the relay answered end to end',
  );
  await answers.cancel();
  await device.close();
  await host.stop();
  tomLog.info('example: done');
}
