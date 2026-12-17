// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// Starts a relay in the test's process on a loopback port, with its storage
// in a temporary directory, and helpers to reach it.

import 'dart:convert';
import 'dart:io';

import 'package:tom_core_relay/tom_core_relay.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'reflection_root.reflection.dart';

bool _initialised = false;

/// A relay started for one test.
final class RelayHarness {
  RelayHarness._(this.app, this.storage);

  /// Starts a relay with [config] (its storage directory replaced by a fresh
  /// one unless [storage] is given) on [port] (0: a free one), the time read
  /// from [clock]; proofs sealed by [proof], registrations decided by
  /// [registrar].
  static Future<RelayHarness> start(
    TomRelayConfig config, {
    Directory? storage,
    DateTime Function()? clock,
    int port = 0,
    TomRelayTunnelRegistrar registrar = const TomRelayTokenTunnelRegistrar(),
    TomRelayRecipientProof proof = const TomRelayHybridKeyProof(),
    bool Function(String)? isRecipient,
  }) async {
    initialise();
    TomBean.resetBeanContext();
    final dir =
        storage ?? await Directory.systemTemp.createTemp('tom_core_relay_test');
    final configuration = TomRelayServerConfiguration([
      'port=$port',
      'host=127.0.0.1',
    ]);
    configuration
      ..port = port
      ..host = '127.0.0.1'
      ..listenToAnyIp = false
      ..exitOnShutdownSignal = false
      ..relaySettings = config.withStorage(dir.path);
    final app = await TomRelayApp.start(
      configuration,
      clock: clock,
      registrar: registrar,
      proof: proof,
      isRecipient: isRecipient,
    );
    return RelayHarness._(app, dir);
  }

  /// Reflection and the runtime, once per test process.
  static void initialise() {
    if (_initialised) return;
    initializeReflection();
    tomRelayInitialize();
    _initialised = true;
  }

  /// The running relay.
  final TomRelayApp app;

  /// Its storage directory.
  final Directory storage;

  /// The port it listens on.
  int get port => app.port;

  /// Its address.
  Uri get address => Uri.parse('http://127.0.0.1:$port');

  /// A request: [method] on [path], [body], [headers]; answers the status,
  /// the headers and the body.
  Future<({int status, HttpHeaders headers, List<int> body})> send(
    String method,
    String path, {
    List<int>? body,
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient();
    try {
      final request = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:$port$path'),
      );
      headers.forEach(request.headers.set);
      if (body != null) {
        request.headers.contentType = ContentType.binary;
        request.add(body);
      }
      final response = await request.close();
      final bytes = await response.fold<List<int>>([], (a, b) => a..addAll(b));
      return (
        status: response.statusCode,
        headers: response.headers,
        body: bytes,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// The JSON of a body.
  static Object? json(List<int> body) => jsonDecode(utf8.decode(body));

  /// Stops it; its storage is deleted unless [keepStorage].
  Future<void> stop({bool keepStorage = false}) async {
    await app.stop();
    if (!keepStorage && storage.existsSync()) {
      await storage.delete(recursive: true);
    }
  }
}
