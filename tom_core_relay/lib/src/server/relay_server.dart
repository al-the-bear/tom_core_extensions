// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's API over a [TomRelayState]: [TomRelayService] implemented.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'mailbox.dart';
import 'relay_authenticators.dart';
import 'relay_config.dart';
import 'relay_metrics.dart';
import 'relay_service.dart';
import 'relay_state.dart';
import 'rendezvous.dart';

/// The keepalive frame the relay sends on every pairing channel and link at
/// `link.pingSeconds`: a text frame, which clients ignore.
const String tomRelayKeepalive = 'ping';

/// The relay's API of a [TomRelayState].
@tomReflector
@tomComponent
class TomRelayServer implements TomRelayService {
  /// The API of [state].
  TomRelayServer(this.state);

  /// The relay's state.
  final TomRelayState state;

  TomRelayConfig get _config => state.config;

  static Response _json(Object body, {int status = 200}) => Response(
    status,
    body: jsonEncode(body),
    headers: {'content-type': 'application/json'},
  );

  Future<Response> _answer(Future<Response> Function() body) async {
    try {
      return await body();
    } on TomRelayRefused catch (e) {
      return tomRelayError(e.status, e.message, retryAfter: e.retryAfter);
    }
  }

  @override
  Future<Response> allocate(Request request) => _answer(() async {
    final TomRelayNameplate n;
    try {
      n = state.rendezvous.allocate();
    } on StateError {
      return tomRelayError(
        503,
        'every nameplate is taken',
        retryAfter: const Duration(minutes: 1),
      );
    }
    TomRelayMetrics.nameplates.add(1);
    return _json({
      'nameplate': n.nameplate,
      'ticket': n.ticket,
      'expires': n.expires.toUtc().toIso8601String(),
    });
  });

  @override
  Future<void> pair(TomWebSocketConnection socket, String nameplate) async {
    final peer = _SocketPeer(socket);
    final TomRelayChannel channel;
    try {
      channel = state.rendezvous.joinPair(nameplate, peer);
    } on TomRelayRefusal catch (e) {
      await socket.close(e.code, e.message);
      return;
    }
    TomRelayMetrics.channels.add(1, {'kind': 'pair'});
    await _carry(socket, peer, channel);
    state.rendezvous.leavePair(channel, peer);
  }

  @override
  Future<void> link(
    TomWebSocketConnection socket,
    Request request,
    String linkId,
  ) async {
    final peer = _SocketPeer(socket);
    final token = state.tokenOf(request);
    final TomRelayChannel channel;
    try {
      channel = state.rendezvous.joinLink(linkId, token, peer);
    } on TomRelayRefusal catch (e) {
      await socket.close(e.code, e.message);
      return;
    }
    TomRelayMetrics.channels.add(1, {'kind': 'link'});
    await _carry(socket, peer, channel);
    state.rendezvous.leaveLink(channel, token, peer);
  }

  /// Forwards [socket]'s binary frames through [channel] until either side
  /// ends, with a keepalive frame at the configured interval: a channel may
  /// carry nothing for a while, and a reverse proxy closes a connection idle
  /// longer than its timeout.
  Future<void> _carry(
    TomWebSocketConnection socket,
    _SocketPeer peer,
    TomRelayChannel channel,
  ) async {
    final every = _config.keepaliveInterval;
    final keepalive = every > Duration.zero
        ? Timer.periodic(every, (_) => peer.keepalive())
        : null;
    try {
      await for (final message in socket.messages) {
        if (peer.closed || channel.ended) break;
        if (message is List<int>) {
          channel.forward(peer, message);
        } else {
          await peer.close(
            TomRelayClose.notBinary,
            'the relay carries binary frames only',
          );
          break;
        }
      }
    } on Object {
      // A connection that broke is a side that left.
    } finally {
      keepalive?.cancel();
    }
  }

  @override
  Future<Response> put(
    Request request,
    String recipient,
    String itemId,
  ) => _answer(() async {
    // The instance token's name (TomRelayInstanceTokenAuthenticator); null
    // in open mode without one.
    final token = TomRelayInstanceTokenAuthenticator.tokenOf(
      tomRelayPrincipal(),
    );
    final expiresText = request.headers[tomRelayExpiresHeader];
    final expires = expiresText == null ? null : DateTime.tryParse(expiresText);
    if (expires == null) {
      return tomRelayError(
        400,
        'Tsm-Expires is missing or no ISO 8601 date-time',
      );
    }
    final length = request.contentLength;
    if (length != null && length > _config.itemBytes) {
      await _discardBody(request, 4 * _config.itemBytes);
      return tomRelayError(
        413,
        'an item has at most ${_config.itemBytes} bytes',
      );
    }
    final bytes = await _readBody(request, _config.itemBytes);
    await state.mailbox.put(
      recipient,
      itemId,
      bytes,
      expires.toUtc(),
      sender: tomRelaySender(token: token, address: state.addressOf(request)),
    );
    TomRelayMetrics.mailboxPuts.add(1);
    TomRelayMetrics.mailboxBytes.add(bytes.length);
    tomLog.info(
      'relay: put ${bytes.length} bytes for '
      '${tomRelayShortRecipient(recipient)}'
      '${token == null ? '' : ' (token $token)'}',
    );
    return _json({'id': itemId}, status: 201);
  });

  @override
  Future<Response> challenge(Request request, String recipient) =>
      _answer(() async {
        final body = await _readBody(request, 8 * 1024);
        final sealed = await state.proofs.challenge(
          recipient,
          utf8.decode(body, allowMalformed: true),
          relay: state.authorityOf(request),
        );
        return Response.ok(
          sealed,
          headers: {'content-type': 'application/octet-stream'},
        );
      });

  Future<Response> _proven(
    String recipient,
    Future<Response> Function() body,
  ) => _answer(() async {
    // The proof was checked for this recipient
    // (TomRelayRecipientProofAuthenticator).
    if (TomRelayRecipientProofAuthenticator.recipientOf(tomRelayPrincipal()) !=
        recipient) {
      return tomRelayError(404, 'not found');
    }
    return body();
  });

  @override
  Future<Response> list(Request request, String recipient) =>
      _proven(recipient, () async {
        final items = await state.mailbox.list(recipient);
        return _json({
          'items': [for (final i in items) i.toJson()],
        });
      });

  @override
  Future<Response> fetch(Request request, String recipient, String itemId) =>
      _proven(recipient, () async {
        final bytes = await state.mailbox.fetch(recipient, itemId);
        if (bytes == null) return tomRelayError(404, 'no item $itemId');
        return Response.ok(
          bytes,
          headers: {'content-type': 'application/octet-stream'},
        );
      });

  @override
  Future<Response> delete(Request request, String recipient, String itemId) =>
      _proven(recipient, () async {
        if (!await state.mailbox.delete(recipient, itemId)) {
          return tomRelayError(404, 'no item $itemId');
        }
        tomLog.info(
          'relay: ${tomRelayShortRecipient(recipient)} deleted an item',
        );
        return Response(204);
      });

  @override
  Future<void> tunnel(TomWebSocketConnection socket, String server) {
    TomRelayMetrics.tunnelStreams.add(1);
    return state.tunnels.join(socket, server);
  }

  @override
  Future<void> tunnelServe(
    TomWebSocketConnection socket,
    Request request,
    String server,
  ) => state.tunnels.serve(socket, server, state.originOf(request));

  static Future<void> _discardBody(Request request, int limit) async {
    final length = request.contentLength;
    if (length == null || length > limit) return;
    await request.read().drain<void>();
  }

  /// The body of [request], at most [limit] bytes (413 past it).
  ///
  /// Past the limit the rest is read and dropped, up to four times the
  /// limit, so a client still sending reads the refusal rather than a
  /// closed connection; past that the connection is closed with it.
  static Future<Uint8List> _readBody(Request request, int limit) async {
    final builder = BytesBuilder(copy: false);
    var seen = 0;
    await for (final chunk in request.read()) {
      seen += chunk.length;
      if (seen <= limit) {
        builder.add(chunk);
      } else if (seen > 4 * limit) {
        break;
      }
    }
    if (seen > limit) {
      throw TomRelayRefused(413, 'at most $limit bytes');
    }
    return builder.takeBytes();
  }
}

/// A WebSocket connection as a side of a channel.
final class _SocketPeer implements TomRelayPeer {
  _SocketPeer(this.socket);

  final TomWebSocketConnection socket;
  bool closed = false;

  @override
  void send(List<int> bytes) {
    if (closed) return;
    try {
      socket.sendBytes(bytes);
    } on Object {
      closed = true;
    }
  }

  /// The keepalive frame: the text [tomRelayKeepalive].
  void keepalive() {
    if (closed) return;
    try {
      socket.sendText(tomRelayKeepalive);
    } on Object {
      closed = true;
    }
  }

  @override
  Future<void> close(int code, String reason) async {
    if (closed) return;
    closed = true;
    try {
      await socket.close(code, reason);
    } on Object {
      // Gone already.
    }
  }
}
