// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's address filters, denial-of-service protection and request
/// limits, on `tom_core_server`'s rate limiting: checked before anything
/// else, for every request and every WebSocket opened.
///
/// - **Filters:** an address in a deny range is refused (403); when allow
///   ranges are set, only addresses inside one are served
///   (`TomAddressFilters`, which the server's outermost middleware applies).
/// - **Blocks:** an address that makes more requests to `/v1` than any of
///   three `address` rules allows (10 in a second, 120 in a minute, 2,000
///   in a day) is blocked (`TomAddressBlocks`): 24 hours the first time, 48
///   the second, a week the third, each further block twice the one before.
///   A blocked address is ignored: its connection closed without an answer,
///   the request that crossed the limit included.
/// - **Limits that refuse without blocking:** nameplates and proof
///   challenges per address, mailbox puts per instance token (per address
///   without one), and the connection openings per address — pairing, link
///   and tunnel connections — counted whether the relay then refuses them
///   or not.
library;

import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'relay_config.dart';

/// The names of the three denial-of-service rules, shortest window first.
const List<String> tomRelayDosRules = ['second', 'minute', 'day'];

/// The path the denial-of-service rules count: the relay's endpoints, not
/// `/health` and `/ready`.
const String tomRelayCountedPath = '/v1/';

/// One of the relay's limits that refuses without blocking: its
/// `tom_core_server` [rule], which requests it counts ([matches]), and how
/// its refusal reads ([message], `at most <n> <what>`).
final class TomRelayLimit {
  /// A limit.
  const TomRelayLimit(this.rule, this.matches, this.message);

  /// The rule.
  final TomRateLimitRule rule;

  /// Whether the rule counts a request.
  final bool Function(Request) matches;

  /// The refusal's text for a request.
  final String Function(Request) message;
}

String? _addressOf(Request r, List<TomCidrRange> proxies) =>
    TomClientAddress.of(r, trustedProxies: proxies);

bool _under(Request r, String prefix) => r.requestedUri.path.startsWith(prefix);

/// The bearer credential of [request] (`Authorization: Bearer <token>`), or
/// null.
String? tomRelayBearerOf(Request request) {
  final h = request.headers['authorization'];
  if (h == null) return null;
  return RegExp(
    r'^\s*Bearer\s+(\S+)\s*$',
    caseSensitive: false,
  ).firstMatch(h)?.group(1);
}

/// The relay's request limits that refuse (`429`) and never block, counted
/// by the server's rate-limit middleware:
///
/// - nameplates per address (`POST /v1/pair`);
/// - mailbox puts per instance token, per address without one;
/// - proof challenges per address.
List<TomRelayLimit> tomRelayLimits(TomRelayConfig config) {
  final proxies = tomRelayRanges(config.trustedProxies);
  String? token(Request r) => config.tokenName(tomRelayBearerOf(r));
  bool nameplate(Request r) =>
      r.method == 'POST' && r.requestedUri.path == '/v1/pair';
  bool put(Request r) => r.method == 'PUT' && _under(r, '/v1/mailbox/');
  bool proof(Request r) =>
      r.method == 'POST' &&
      RegExp(r'^/v1/mailbox/[^/]+/challenge$').hasMatch(r.requestedUri.path);
  TomRateLimitRule keyed(
    String name,
    int limit,
    Duration window,
    bool Function(Request) matches,
    String? Function(Request) keyOf,
  ) => TomRateLimitRule(
    name: name,
    scope: TomRateLimitScope.key,
    limit: limit,
    window: window,
    blocks: false,
    keyOf: (r) => matches(r) ? keyOf(r) : null,
  );
  return [
    TomRelayLimit(
      keyed(
        'nameplates',
        config.nameplatesPerHour,
        const Duration(hours: 1),
        nameplate,
        (r) => _addressOf(r, proxies),
      ),
      nameplate,
      (_) =>
          'at most ${config.nameplatesPerHour} nameplates per address per '
          'hour',
    ),
    TomRelayLimit(
      keyed(
        'puts',
        config.putsPerHour,
        const Duration(hours: 1),
        put,
        (r) => switch (token(r)) {
          final t? => 'token:$t',
          null => 'address:${_addressOf(r, proxies)}',
        },
      ),
      put,
      (r) => token(r) == null
          ? 'at most ${config.putsPerHour} puts per address per hour'
          : 'at most ${config.putsPerHour} puts per instance token per hour',
    ),
    TomRelayLimit(
      keyed(
        'proofChallenges',
        config.challengesPerHour,
        const Duration(hours: 1),
        proof,
        (r) => _addressOf(r, proxies),
      ),
      proof,
      (_) =>
          'at most ${config.challengesPerHour} challenges per address per '
          'hour',
    ),
  ];
}

/// The connection openings the relay counts whether it then refuses them or
/// not (a nameplate is one of 999, so one address may not sweep them):
/// pairing, link and tunnel connections per address an hour. The relay's
/// guard counts them before it answers a refusal of its own, through
/// `tom_core_server`'s rate limiting ([TomRateLimits.check] of these
/// rules), so they never block an address.
List<TomRelayLimit> tomRelayConnectionLimits(TomRelayConfig config) {
  TomRelayLimit opens(String name, String path, int n, String what) =>
      TomRelayLimit(
        TomRateLimitRule(
          name: name,
          scope: TomRateLimitScope.address,
          limit: n,
          window: const Duration(hours: 1),
          pathPrefixes: [path],
          anonymousOnly: false,
          blocks: false,
        ),
        (r) => _under(r, path),
        (_) => 'at most $n $what per address per hour',
      );
  return [
    opens(
      'pairJoins',
      '/v1/pair/',
      config.pairJoinsPerHour,
      'pairing connections',
    ),
    opens(
      'linkOpens',
      '/v1/link/',
      config.linkOpensPerHour,
      'link connections',
    ),
    opens(
      'tunnelOpens',
      '/v1/tunnel/',
      config.tunnelOpensPerHour,
      'tunnel connections',
    ),
  ];
}

/// The rate limits of [config]: the three `address` rules (`/v1` only,
/// signed in or not) that block, the deny and allow ranges, the escalating
/// blocks kept in [blockStore], and the [limits] that refuse without
/// blocking ([tomRelayLimits]), the time read from [clock].
TomRateLimits tomRelayRateLimits(
  TomRelayConfig config, {
  required TomAddressBlockStore blockStore,
  List<TomRelayLimit> limits = const [],
  DateTime Function()? clock,
}) {
  TomRateLimitRule rule(String name, int limit, Duration window) =>
      TomRateLimitRule(
        name: name,
        scope: TomRateLimitScope.address,
        limit: limit,
        window: window,
        pathPrefixes: const [tomRelayCountedPath],
        anonymousOnly: false,
      );
  return TomRateLimits(
    rules: [
      rule('second', config.requestsPerSecond, const Duration(seconds: 1)),
      rule('minute', config.requestsPerMinute, const Duration(minutes: 1)),
      rule('day', config.requestsPerDay, const Duration(days: 1)),
      for (final l in limits) l.rule,
    ],
    limiter: TomMemoryRateLimiter(clock: clock),
    trustedProxies: tomRelayRanges(config.trustedProxies),
    addressFilters: config.deny.isEmpty && config.allow.isEmpty
        ? null
        : TomAddressFilters(
            deny: tomRelayRanges(config.deny),
            allow: tomRelayRanges(config.allow),
          ),
    blocks: TomAddressBlocks(
      policy: TomAddressBlockPolicy(
        durations: config.blockDurations,
        memory: config.blockMemory,
      ),
      store: blockStore,
      clock: clock,
    ),
  );
}

/// The ranges of [texts] (CIDR, or a bare address for itself).
List<TomCidrRange> tomRelayRanges(List<String> texts) => [
  for (final t in texts) TomCidrRange.parse(t),
];
