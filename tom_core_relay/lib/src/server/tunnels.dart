// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's side of the reverse tunnel (`tunnel_wire.dart`): servers
/// register their WebSocket under their server id, and each device
/// connection becomes one stream on it. The relay carries bytes only: it
/// learns which server, when and how much, never a client or content.
///
/// Who may register is the [TomRelayTunnelRegistrar]'s to decide. The
/// relay's guard asks for an instance token first in token mode; the
/// built-in [TomRelayTokenTunnelRegistrar] then accepts the registration
/// as it stands. An application whose servers prove an identity (a signed
/// registration) implements its own registrar.
library;

import 'dart:async';
import 'dart:convert';

import 'package:tom_core_server/tom_core_server.dart';

import 'package:tom_core_relay_client/tom_core_relay_client.dart';

/// A registration accepted: the `server` it is for, and the `announcement`
/// every device of the server receives first (its `op` is
/// [tomRelayTunnelServerOp]; the rest is what a device needs to verify the
/// server end to end, its key).
typedef TomRelayTunnelRegistration = ({
  String server,
  Map<String, Object?> announcement,
});

/// Decides whether a server's registration holds.
abstract interface class TomRelayTunnelRegistrar {
  /// The registration [register] (the first message, decoded) of the
  /// server [server] (the path's), made to the relay whose address is
  /// [relayAddress] (`scheme://authority`) at [now]; null when it does not
  /// hold.
  Future<TomRelayTunnelRegistration?> accept(
    Map<String, Object?> register,
    String server,
    String relayAddress,
    DateTime now,
  );
}

/// The registrar of a relay whose servers are authorised by their instance
/// token alone (the guard checks it in token mode): a registration with the
/// `op` [tomRelayTunnelRegisterOp] naming the path's server is accepted,
/// and the devices are told every other member of it (its key, say), the
/// `op`, `time` and `signature` left out.
final class TomRelayTokenTunnelRegistrar implements TomRelayTunnelRegistrar {
  /// The registrar.
  const TomRelayTokenTunnelRegistrar();

  @override
  Future<TomRelayTunnelRegistration?> accept(
    Map<String, Object?> register,
    String server,
    String relayAddress,
    DateTime now,
  ) async {
    if (register['op'] != tomRelayTunnelRegisterOp ||
        register['server'] != server) {
      return null;
    }
    return (
      server: server,
      announcement: {
        for (final e in register.entries)
          if (!const {'op', 'time', 'signature'}.contains(e.key))
            e.key: e.value,
        'op': tomRelayTunnelServerOp,
        'server': server,
      },
    );
  }
}

/// A server's registration.
final class _Registration {
  _Registration(this.socket, this.server, this.announce);

  final TomWebSocketConnection socket;
  final String server;

  /// The announcement, sent to every device.
  final String announce;
  final Map<int, TomWebSocketConnection> streams = {};
  int next = 1;
  bool closed = false;

  void sendToServer(List<int> bytes) {
    if (closed) return;
    try {
      socket.sendBytes(bytes);
    } on Object {
      closed = true;
    }
  }
}

/// The tunnels a relay carries.
final class TomRelayTunnels {
  /// Tunnels with at most [streamsPerServer] device streams per server,
  /// registrations decided by [registrar].
  TomRelayTunnels({
    required this.streamsPerServer,
    this.registrar = const TomRelayTokenTunnelRegistrar(),
    this.registrationTimeout = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Device streams one server may have open at once.
  final int streamsPerServer;

  /// Who decides a registration.
  final TomRelayTunnelRegistrar registrar;

  /// How long a server has to send its registration.
  final Duration registrationTimeout;

  final DateTime Function() _clock;
  final Map<String, _Registration> _servers = {};

  /// Whether [server] is registered now.
  bool registered(String server) => _servers.containsKey(server);

  /// The servers registered and their open streams (health, logs).
  Map<String, int> get load => {
    for (final r in _servers.values) r.server: r.streams.length,
  };

  /// A server's tunnel: its first message the registration, decided by
  /// [registrar] for [server] (the path's) and [relayAddress]; then its
  /// multiplexed messages until it ends. A newer registration of a server
  /// replaces the older.
  Future<void> serve(
    TomWebSocketConnection socket,
    String server,
    String relayAddress,
  ) async {
    final messages = StreamIterator(socket.messages);
    _Registration? reg;
    try {
      if (!await messages.moveNext().timeout(registrationTimeout)) return;
      final first = messages.current;
      Map<String, Object?>? register;
      if (first is String) {
        try {
          register = (jsonDecode(first) as Map).cast<String, Object?>();
        } on Object {
          register = null;
        }
      }
      final accepted = register == null
          ? null
          : await registrar.accept(
              register,
              server,
              relayAddress,
              _clock().toUtc(),
            );
      if (accepted == null || accepted.server != server) {
        await socket.close(tomRelayTunnelRefused, 'registration refused');
        return;
      }
      reg = _Registration(socket, server, jsonEncode(accepted.announcement));
      final older = _servers[server];
      _servers[server] = reg;
      if (older != null) await _end(older);
      tomLog.info('tunnel: server ${_short(server)} registered');
      while (await messages.moveNext()) {
        final m = messages.current;
        if (m is! List<int>) continue;
        final part = tomRelayTunnelDemux(m);
        if (part == null) continue;
        final device = reg.streams[part.stream];
        if (device == null) continue;
        if (part.type == tomRelayTunnelData) {
          try {
            device.sendBytes(part.bytes);
          } on Object {
            reg.streams.remove(part.stream);
            reg.sendToServer(
              tomRelayTunnelMux(tomRelayTunnelClose, part.stream),
            );
          }
        } else if (part.type == tomRelayTunnelClose) {
          reg.streams.remove(part.stream);
          await _closeQuietly(device, 1000, 'closed by the server');
        }
      }
    } on Object {
      // A connection that broke is a server that left.
    } finally {
      await messages.cancel();
      if (reg != null) {
        if (identical(_servers[server], reg)) _servers.remove(server);
        await _end(reg);
        tomLog.info('tunnel: server ${_short(server)} left');
      }
    }
  }

  /// A device's connection to [server]: told the server's announcement
  /// first, then joined as one stream until either side ends.
  Future<void> join(TomWebSocketConnection device, String server) async {
    final reg = _servers[server];
    if (reg == null || reg.closed) {
      await _closeQuietly(
        device,
        tomRelayTunnelNotRegistered,
        'the server is not connected',
      );
      return;
    }
    if (reg.streams.length >= streamsPerServer) {
      await _closeQuietly(device, tomRelayTunnelTooMany, 'too many streams');
      return;
    }
    final id = reg.next++;
    reg.streams[id] = device;
    try {
      device.sendText(reg.announce);
      reg.sendToServer(tomRelayTunnelMux(tomRelayTunnelOpen, id));
      await for (final m in device.messages) {
        if (reg.closed || !reg.streams.containsKey(id)) break;
        if (m is List<int>) {
          reg.sendToServer(tomRelayTunnelMux(tomRelayTunnelData, id, m));
        }
      }
    } on Object {
      // A device that left.
    } finally {
      if (reg.streams.remove(id) != null) {
        reg.sendToServer(tomRelayTunnelMux(tomRelayTunnelClose, id));
      }
      await _closeQuietly(device, 1000, 'done');
    }
  }

  Future<void> _end(_Registration reg) async {
    reg.closed = true;
    final devices = reg.streams.values.toList();
    reg.streams.clear();
    for (final d in devices) {
      await _closeQuietly(d, 1000, 'the server left');
    }
    await _closeQuietly(reg.socket, 1000, 'replaced or ended');
  }

  /// Closes every tunnel (the relay stops).
  Future<void> closeAll() async {
    for (final r in _servers.values.toList()) {
      await _end(r);
    }
    _servers.clear();
  }

  static String _short(String server) =>
      server.length <= 8 ? server : server.substring(0, 8);

  static Future<void> _closeQuietly(
    TomWebSocketConnection socket,
    int code,
    String reason,
  ) async {
    try {
      await socket.close(code, reason);
    } on Object {
      // Gone already.
    }
  }
}
