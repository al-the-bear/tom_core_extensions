// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The two ends of a relay's reverse tunnel (`tunnel_wire.dart`):
///
/// - [TomRelayTunnelHost], the server behind NAT: it keeps a WebSocket open
///   to the relay (`/v1/tunnel/<server>/serve`, its instance token in
///   `Authorization`), registers, and reconnects after 1, 2, 4 ... seconds,
///   at most [TomRelayTunnelHost.maxBackoff]. Each stream the relay opens
///   runs the end-to-end handshake to the server's link key; its plaintext
///   goes to [TomRelayTunnelHost.onStream], by default carried to a local
///   port ([TomRelayTunnelHost.forwardTo]).
/// - [TomRelayTunnelDevice], a client reaching that server through the
///   relay: `/v1/tunnel/<server>`, the server's announcement read first, then
///   the end-to-end stream to the key the announcement names (checked by the
///   caller's `keyOf`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:developer' as developer;

import 'package:tom_secure_link/tom_secure_link.dart';

import 'tunnel_wire.dart';
import 'relay_client.dart';
import 'relay_pacer.dart';
import 'tunnel_session.dart';

/// The address a relay is named by in a registration: `scheme://authority`
/// in lower case, without the default port.
String tomRelayTunnelRelayAddress(Uri relay) {
  final port =
      relay.hasPort &&
          !(relay.scheme == 'https' && relay.port == 443) &&
          !(relay.scheme == 'http' && relay.port == 80)
      ? ':${relay.port}'
      : '';
  return '${relay.scheme}://${relay.host.toLowerCase()}$port';
}

/// The server is not connected to the relay, or the relay refused the
/// device's connection.
final class TomRelayTunnelUnavailable implements Exception {
  /// Unavailable, said by [message] (the relay's close [code] when it gave
  /// one).
  const TomRelayTunnelUnavailable(this.message, {this.code});

  /// For people.
  final String message;

  /// The relay's close code.
  final int? code;

  @override
  String toString() => 'TomRelayTunnelUnavailable: $message';
}

Uri _ws(Uri relay, String path) {
  final base = relay.path.endsWith('/')
      ? relay.path.substring(0, relay.path.length - 1)
      : relay.path;
  return relay.replace(
    scheme: relay.scheme == 'https' ? 'wss' : 'ws',
    path: '$base$path',
  );
}

/// A device's end-to-end stream to a server through a relay's tunnel.
final class TomRelayTunnelDevice {
  TomRelayTunnelDevice._(this.session, this.announcement, this._socket);

  /// Connects to [server] through the relay at [relay]: the announcement
  /// read first (an unconnected server answers
  /// [TomRelayTunnelUnavailable]), the server's link key taken from it by
  /// [keyOf] (which verifies it, throwing when it does not hold), then the
  /// handshake under [protocolName]. The WebSocket is opened in its turn on
  /// [pacer] (default the relay's in this process).
  static Future<TomRelayTunnelDevice> connect({
    required Uri relay,
    required String server,
    required FutureOr<TomLinkPublicKey> Function(
      Map<String, Object?> announcement,
    )
    keyOf,
    String protocolName = tomRelayTunnelProtocolName,
    Duration timeout = const Duration(seconds: 30),
    TomRelayPacer? pacer,
    Future<WebSocket> Function(Uri url, Map<String, String> headers)? connect,
  }) async {
    await (pacer ?? TomRelayPacer.of(relay.toString())).turn();
    final WebSocket socket;
    try {
      socket = await (connect ?? tomRelayWebSocket)(
        _ws(relay, '/v1/tunnel/$server'),
        const {},
      ).timeout(timeout);
    } on TomRelayUpgradeRefused catch (e) {
      throw TomRelayTunnelUnavailable(
        e.message ?? 'the relay refused the connection (HTTP ${e.status})',
      );
    }
    final incoming = StreamController<List<int>>();
    final first = Completer<Map<String, Object?>>();
    socket.listen(
      (m) {
        if (m is String) {
          if (first.isCompleted) return;
          try {
            first.complete((jsonDecode(m) as Map).cast<String, Object?>());
          } on Object {
            first.completeError(
              const TomRelayTunnelUnavailable('the relay announced no server'),
            );
          }
        } else if (m is List<int>) {
          incoming.add(m);
        }
      },
      onDone: () {
        if (!first.isCompleted) {
          first.completeError(
            TomRelayTunnelUnavailable(
              socket.closeCode == tomRelayTunnelNotRegistered
                  ? 'the server is not connected to the relay'
                  : socket.closeReason?.isNotEmpty == true
                  ? socket.closeReason!
                  : 'the relay closed the connection (${socket.closeCode})',
              code: socket.closeCode,
            ),
          );
        }
        unawaited(incoming.close());
      },
      onError: (Object _) => unawaited(incoming.close()),
      cancelOnError: true,
    );
    try {
      final announcement = await first.future.timeout(timeout);
      if (announcement['op'] != tomRelayTunnelServerOp ||
          announcement['server'] != server) {
        throw const TomRelayTunnelUnavailable(
          'the relay announced another server',
        );
      }
      final key = await keyOf(announcement);
      final session = await TomRelayTunnelSession.connect(
        incoming: incoming.stream,
        send: socket.add,
        close: () => unawaited(socket.close(1000)),
        serverKey: key,
        server: server,
        protocolName: protocolName,
        timeout: timeout,
      );
      return TomRelayTunnelDevice._(session, announcement, socket);
    } on Object {
      await socket.close(1000);
      rethrow;
    }
  }

  /// The end-to-end stream.
  final TomRelayTunnelSession session;

  /// What the relay announced of the server.
  final Map<String, Object?> announcement;

  final WebSocket _socket;

  /// Ends the stream and the connection.
  Future<void> close() async {
    await session.close();
    await _socket.close(1000);
  }
}

/// One stream of the host's tunnel: its session and its incoming bytes.
final class _Stream {
  _Stream(this.id);

  final int id;
  final StreamController<List<int>> incoming = StreamController();
  TomRelayTunnelSession? session;
  bool closed = false;
}

/// A server's tunnel to its relay.
final class TomRelayTunnelHost {
  /// The tunnel of [server] (its id; the path names it) to the relay at
  /// [relay], with the instance [token] (token mode). Each (re)connection
  /// registers with [registration] for the relay's address (its `op` and
  /// `server` added when missing); streams run the handshake with [key]
  /// under [protocolName] and are handed to [onStream].
  TomRelayTunnelHost({
    required this.relay,
    required this.server,
    required this.key,
    required this.onStream,
    this.token,
    FutureOr<Map<String, Object?>> Function(String relayAddress)? registration,
    this.protocolName = tomRelayTunnelProtocolName,
    this.maxBackoff = const Duration(seconds: 60),
    this.pingInterval = const Duration(seconds: 30),
    Future<WebSocket> Function(Uri url, Map<String, String> headers)? connect,
  }) : _registration = registration ?? ((_) => const {}),
       _connect = connect ?? tomRelayWebSocket;

  /// The relay's address.
  final Uri relay;

  /// The server's id.
  final String server;

  /// The server's static link key.
  final TomLinkKey key;

  /// The instance token, or null.
  final String? token;

  /// The Noise protocol name of the streams.
  final String protocolName;

  /// The longest wait between two connection attempts.
  final Duration maxBackoff;

  /// How often the WebSocket pings the relay (keeps a reverse proxy's idle
  /// timeout from closing a quiet tunnel).
  final Duration pingInterval;

  /// What a stream's plaintext goes to; it ends when the stream ends.
  final Future<void> Function(TomRelayTunnelSession session) onStream;

  final FutureOr<Map<String, Object?>> Function(String relayAddress)
  _registration;
  final Future<WebSocket> Function(Uri url, Map<String, String> headers)
  _connect;

  WebSocket? _socket;
  final Map<int, _Stream> _streams = {};
  bool _stopped = false;
  Completer<void>? _wake;
  Duration _backoff = const Duration(seconds: 1);
  final StreamController<void> _connected = StreamController.broadcast();

  /// A handler of [onStream] that carries each stream's plaintext to the
  /// TCP listener on the loopback [port] (the server's own HTTP port).
  static Future<void> Function(TomRelayTunnelSession) forwardTo(int port) =>
      (session) async {
        final local = await Socket.connect(InternetAddress.loopbackIPv4, port);
        final done = Completer<void>();
        void end() {
          if (!done.isCompleted) done.complete();
          local.destroy();
          unawaited(session.close());
        }

        session.plaintext.listen(
          local.add,
          onError: (Object _) => end(),
          onDone: end,
        );
        local.listen(
          (bytes) => unawaited(session.write(bytes)),
          onError: (Object _) => end(),
          onDone: end,
        );
        await done.future;
      };

  /// Whether the tunnel is registered now.
  bool get connected => _socket != null;

  /// An event each time the tunnel (re)connects.
  Stream<void> get onConnected => _connected.stream;

  /// Starts keeping the tunnel open.
  void start() => unawaited(_run());

  Future<void> _run() async {
    while (!_stopped) {
      try {
        await _connectOnce();
      } on Object catch (e) {
        _log('tunnel: $relay: $e');
      }
      if (_stopped) break;
      final wait = _backoff;
      final doubled = _backoff * 2;
      _backoff = doubled > maxBackoff ? maxBackoff : doubled;
      final w = _wake = Completer<void>();
      await Future.any([Future<void>.delayed(wait), w.future]);
    }
  }

  Future<void> _connectOnce() async {
    final address = tomRelayTunnelRelayAddress(relay);
    final socket = await _connect(_ws(relay, '/v1/tunnel/$server/serve'), {
      if (token != null && token!.isNotEmpty) 'authorization': 'Bearer $token',
    }).timeout(const Duration(seconds: 30));
    socket.pingInterval = pingInterval;
    socket.add(
      jsonEncode({
        'op': tomRelayTunnelRegisterOp,
        'server': server,
        ...await _registration(address),
      }),
    );
    _socket = socket;
    _backoff = const Duration(seconds: 1);
    _connected.add(null);
    try {
      await for (final m in socket) {
        if (m is! List<int>) continue;
        final part = tomRelayTunnelDemux(m);
        if (part == null) continue;
        switch (part.type) {
          case tomRelayTunnelOpen:
            unawaited(_open(part.stream));
          case tomRelayTunnelData:
            _streams[part.stream]?.incoming.add(part.bytes);
          case tomRelayTunnelClose:
            await _close(part.stream, tell: false);
        }
      }
    } finally {
      _socket = null;
      for (final id in _streams.keys.toList()) {
        await _close(id, tell: false);
      }
    }
  }

  void _send(int type, int stream, [List<int>? bytes]) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.add(tomRelayTunnelMux(type, stream, bytes));
    } on Object {
      // The tunnel is gone; the streams end with it.
    }
  }

  Future<void> _open(int id) async {
    final s = _Stream(id);
    _streams[id] = s;
    try {
      final session = await TomRelayTunnelSession.accept(
        incoming: s.incoming.stream,
        send: (bytes) => _send(tomRelayTunnelData, id, bytes),
        close: () => unawaited(_close(id)),
        key: key,
        server: server,
        protocolName: protocolName,
      );
      s.session = session;
      await onStream(session);
    } on Object catch (e) {
      _log('tunnel: stream $id refused: $e');
    } finally {
      await _close(id);
    }
  }

  Future<void> _close(int id, {bool tell = true}) async {
    final s = _streams.remove(id);
    if (s == null || s.closed) return;
    s.closed = true;
    if (tell) _send(tomRelayTunnelClose, id);
    await s.incoming.close();
    await s.session?.close();
  }

  /// Stops the tunnel.
  Future<void> stop() async {
    _stopped = true;
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
    await _socket?.close();
    for (final id in _streams.keys.toList()) {
      await _close(id);
    }
    await _connected.close();
  }

  /// Connects again at once (after the relay came back, without the wait).
  void retryNow() {
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
  }

  static void _log(String message) => tomRelayClientLog(message);
}

/// Where the tunnel's ends report what they get past (a relay that went
/// away, a stream refused): `dart:developer`'s log under the name
/// `tom_core_relay_client` unless replaced. A Tom server sets it to its own
/// logger, e.g. `tomRelayClientLog = tomLog.info`.
void Function(String message) tomRelayClientLog = _developerLog;

void _developerLog(String message) =>
    developer.log(message, name: 'tom_core_relay_client');
