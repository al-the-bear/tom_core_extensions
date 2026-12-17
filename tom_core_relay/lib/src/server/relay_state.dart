// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// What a running relay holds: its settings, the rate limits and blocks,
/// the rendezvous, the mailboxes and the proofs, the tunnels, and the guard
/// that runs before every route (the server's authentication middleware,
/// `tom_core_server`'s own inside it).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'package:tom_core_relay_client/tom_core_relay_client.dart';
import 'mailbox.dart';
import 'recipient_proofs.dart';
import 'relay_config.dart';
import 'relay_limits.dart';
import 'relay_metrics.dart';
import 'rendezvous.dart';
import 'tunnels.dart';

/// A running relay's state.
final class TomRelayState {
  /// The state of a relay with [config]: its address blocks kept in
  /// [blockStore] (in memory when none), its mailboxes in [mailboxStore]
  /// (default the directory `mailbox` under the storage directory), proofs
  /// sealed by [proof], tunnel registrations decided by [registrar], the
  /// time read from [clock].
  TomRelayState(
    this.config, {
    DateTime Function()? clock,
    TomAddressBlockStore? blockStore,
    TomBlobStore? mailboxStore,
    TomRelayRecipientProof proof = const TomRelayHybridKeyProof(),
    bool Function(String)? isRecipient,
    TomRelayTunnelRegistrar registrar = const TomRelayTokenTunnelRegistrar(),
  }) : clock = clock ?? DateTime.now {
    requestLimits = tomRelayLimits(config);
    limits = tomRelayRateLimits(
      config,
      blockStore: blockStore ?? TomMemoryAddressBlockStore(),
      limits: requestLimits,
      clock: this.clock,
    );
    connectionLimits = tomRelayConnectionLimits(config);
    _proxies = tomRelayRanges(config.trustedProxies);
    _connections = TomRateLimits(
      rules: [for (final l in connectionLimits) l.rule],
      limiter: TomMemoryRateLimiter(clock: this.clock),
      trustedProxies: _proxies,
    );
    rendezvous = TomRelayRendezvous(config, clock: this.clock);
    tunnels = TomRelayTunnels(
      streamsPerServer: config.tunnelStreamsPerServer,
      registrar: registrar,
      clock: this.clock,
    );
    mailbox = TomRelayMailbox(
      mailboxStore ??
          TomDirectoryBlobStore(
            Directory(p.join(config.storageDirectory, 'mailbox')),
          ),
      config,
      clock: this.clock,
      isRecipient: isRecipient,
    );
    proofs = TomRelayProofs(
      config,
      proof: proof,
      isRecipient: isRecipient,
      clock: this.clock,
    );
  }

  /// The settings.
  final TomRelayConfig config;

  /// The time.
  final DateTime Function() clock;

  /// The denial-of-service rules, the address filters and the blocks, on
  /// `tom_core_server`'s rate limiting (installed by the app).
  late final TomRateLimits limits;

  /// The limits that refuse without blocking, in [limits].
  late final List<TomRelayLimit> requestLimits;

  /// The connection openings counted refused or not, checked by
  /// [guardMiddleware].
  late final List<TomRelayLimit> connectionLimits;

  late final TomRateLimits _connections;

  /// The escalating blocks.
  TomAddressBlocks get blocks => limits.blocks!;

  late final List<TomCidrRange> _proxies;

  bool _trusted(String? peer) =>
      peer != null && _proxies.any((r) => r.containsText(peer));

  /// The nameplates and links.
  late final TomRelayRendezvous rendezvous;

  /// The tunnels of servers without inbound access.
  late final TomRelayTunnels tunnels;

  /// The mailboxes.
  late final TomRelayMailbox mailbox;

  /// The recipients' proofs.
  late final TomRelayProofs proofs;

  /// The client address of [request] (the trusted proxy's
  /// `X-Forwarded-For` read), or `unknown`.
  String addressOf(Request request) =>
      TomClientAddress.of(request, trustedProxies: _proxies) ?? 'unknown';

  String? _peerOf(Request request) {
    final info = request.context['shelf.io.connection_info'];
    return info is HttpConnectionInfo ? info.remoteAddress.address : null;
  }

  /// The relay's authority as the client reached it (`host`, or
  /// `host:port` for a port that is not 80 or 443): `relay.publicUrl`'s
  /// when set, else the trusted proxy's `X-Forwarded-Host`, else the
  /// request's `Host`. A proof challenge names it ([TomRelayProofs]).
  String authorityOf(Request request) {
    final configured = config.publicAuthority;
    if (configured != null) return tomRelayAuthority(configured);
    final forwarded = request.headers['x-forwarded-host'];
    if (_trusted(_peerOf(request)) &&
        forwarded != null &&
        forwarded.trim().isNotEmpty) {
      return tomRelayAuthority(forwarded.split(',').first);
    }
    return tomRelayAuthority(request.requestedUri.authority);
  }

  /// The relay's address as the client reached it (`scheme://authority`),
  /// which a tunnel registration names: `relay.publicUrl`'s when set, else
  /// the trusted proxy's `X-Forwarded-Proto` and host, else the request's.
  String originOf(Request request) {
    final configured = config.publicUrl;
    if (configured != null) {
      final u = Uri.parse(configured);
      return '${u.scheme}://${tomRelayAuthority(u.authority)}';
    }
    final proto = request.headers['x-forwarded-proto'];
    final scheme = _trusted(_peerOf(request)) && proto != null
        ? proto.split(',').first.trim().toLowerCase()
        : request.requestedUri.scheme;
    return '$scheme://${authorityOf(request)}';
  }

  /// The name of the instance token [request] carries
  /// (`Authorization: Bearer <token>`), or null.
  String? tokenOf(Request request) =>
      config.tokenName(tomRelayBearerOf(request));

  /// Counts a connection opening of [request] against [connectionLimits];
  /// the relay's 429 when one refuses, else null.
  Future<Response?> _countConnection(Request request) async {
    final (decision, rule) = await _connections.check(request);
    if (decision == null || decision.allowed || rule == null) return null;
    final limit = connectionLimits.firstWhere((l) => l.rule == rule);
    return tomRelayError(
      429,
      limit.message(request),
      retryAfter: decision.retryAfter,
    );
  }

  /// The relay's answer for a `429` `tom_core_server`'s rate-limit
  /// middleware gave [request]: `{"error": "at most ..."}`, `Retry-After`
  /// kept.
  Response _limitAnswer(Request request, Response refused) {
    final limit = requestLimits.where((l) => l.matches(request)).firstOrNull;
    final retry = int.tryParse(refused.headers['retry-after'] ?? '') ?? 1;
    return tomRelayError(
      429,
      limit?.message(request) ?? 'too many requests',
      retryAfter: Duration(seconds: retry),
    );
  }

  /// Whether [segments] (a request's path) is one of the relay's routes:
  /// `/health`, `/ready` and the `/v1` endpoints. Everything else the
  /// framework would mount (its own services) is answered 404.
  static bool isRelayPath(List<String> segments) {
    if (segments.length == 1) {
      return segments[0] == 'health' || segments[0] == 'ready';
    }
    if (segments.isEmpty || segments[0] != 'v1') return false;
    return switch (segments.length) {
      2 => segments[1] == 'pair',
      3 => const {'pair', 'link', 'mailbox', 'tunnel'}.contains(segments[1]),
      4 =>
        segments[1] == 'mailbox' ||
            (segments[1] == 'tunnel' && segments[3] == 'serve'),
      _ => false,
    };
  }

  /// The guard around the routes (with `tom_core_server`'s authentication
  /// and rate-limit middlewares inside it): a path that is neither the
  /// relay's nor one [extraPath] admits answered 404, the connection
  /// openings counted, the refusals a WebSocket would get answered before
  /// the upgrade, and the request that got its address blocked ignored (its
  /// connection closed without an answer, as every request of a blocked
  /// address is by the server's address guard).
  Middleware guardMiddleware({bool Function(List<String>)? extraPath}) {
    final authentication = tomDefaultAuthenticationMiddleware('tom_relay');
    return (inner) {
      final authenticated = authentication(inner);
      return (request) async {
        final segments = request.url.pathSegments;
        final relayPath = isRelayPath(segments);
        if (!relayPath && !(extraPath?.call(segments) ?? false)) {
          return tomRelayError(404, 'not found');
        }
        if (segments.length == 1) return authenticated(request);
        if (relayPath &&
            segments.length == 3 &&
            (segments[1] == 'pair' || segments[1] == 'link')) {
          // Every pairing or link connection counts, refused or not: a
          // nameplate is one of 999, so one address may not sweep them.
          final refused = await _countConnection(request);
          if (refused != null) return refused;
        }
        if (relayPath && segments.length >= 3 && segments[1] == 'tunnel') {
          // Every tunnel connection counts, refused or not.
          final refused = await _countConnection(request);
          if (refused != null) return refused;
          // A server registers with an instance token (token mode); a
          // device needs none: it is authenticated end to end.
          if (segments.length == 4 &&
              config.mode == TomRelayMode.token &&
              tokenOf(request) == null) {
            return tomRelayError(
              401,
              'a server registers its tunnel with an instance token of this '
              'relay',
            );
          }
        }
        final upgrade =
            request.headers['upgrade']?.toLowerCase() == 'websocket';
        if (relayPath && upgrade && segments.length == 3) {
          try {
            if (segments[1] == 'pair') rendezvous.checkPair(segments[2]);
            if (segments[1] == 'link') {
              rendezvous.checkLink(segments[2], tokenOf(request));
            }
          } on TomRelayRefusal catch (e) {
            return tomRelayError(e.status, e.message);
          }
        }
        final response = await authenticated(request);
        // A request past a denial-of-service rule got its address blocked
        // (the rate limits answer it 429): ignored like the requests after
        // it.
        if (response.statusCode == 429 &&
            await blocks.blockedUntil(addressOf(request)) != null) {
          request.hijack((channel) => channel.sink.close());
        }
        // The rate-limit middleware answered: in the relay's words (the
        // relay's own 429s carry no x-tom-error).
        if (response.statusCode == 429 &&
            response.headers['x-tom-error'] == 'true') {
          return _limitAnswer(request, response);
        }
        return response;
      };
    };
  }

  /// Closes every channel and tunnel (the server stops).
  Future<void> close() async {
    rendezvous.closeAll();
    await tunnels.closeAll();
  }

  /// The expiry job: expired mailbox items, nameplates, proofs and old block
  /// records; the gauges brought up to date.
  Future<void> expire() async {
    final items = await mailbox.expire();
    final nameplates = rendezvous.expire();
    proofs.expire();
    await blocks.expire();
    TomRelayMetrics.observe(this);
    if (items > 0 || nameplates > 0) {
      tomLog.info(
        'relay: expired $items mailbox items and $nameplates nameplates',
      );
    }
  }
}

/// A JSON error answer `{"error": message}` with [status] (and
/// `Retry-After` for a 429).
Response tomRelayError(int status, String message, {Duration? retryAfter}) =>
    Response(
      status,
      body: jsonEncode({'error': message}),
      headers: {
        'content-type': 'application/json',
        if (retryAfter != null)
          'retry-after':
              '${retryAfter.inSeconds < 1 ? 1 : retryAfter.inSeconds}',
      },
    );
