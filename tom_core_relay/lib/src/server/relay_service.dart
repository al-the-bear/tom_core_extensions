// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's endpoints under `/v1`:
///
/// | Endpoint | Purpose |
/// | --- | --- |
/// | `POST /v1/pair` | a nameplate for 10 minutes: `{nameplate, ticket, expires}` |
/// | `GET /v1/pair/<nameplate><ticket>` | WebSocket: the pairing channel |
/// | `GET /v1/link/<link-id>` | WebSocket: a link (an instance token in token mode) |
/// | `PUT /v1/mailbox/<recipient>/<item-id>` | stores an item; `Tsm-Expires` |
/// | `POST /v1/mailbox/<recipient>/challenge` | the recipient's proof (one request) |
/// | `GET /v1/mailbox/<recipient>` | the items waiting (with the proof) |
/// | `GET` / `DELETE /v1/mailbox/<recipient>/<item-id>` | one item (with the proof) |
/// | `GET /v1/tunnel/<server>` | WebSocket: a device's stream through a server's tunnel |
/// | `GET /v1/tunnel/<server>/serve` | WebSocket: a server's tunnel (an instance token in token mode) |
///
/// The credentials are resolved by the relay's request authenticators before
/// the handler, and each endpoint declares the role it needs
/// ([TomRelayRoles]): an instance token on a mailbox put, a recipient's
/// proof on a mailbox read (both `Authorization: Bearer`). The pairing, link
/// and tunnel WebSockets, a nameplate and a proof's challenge are public by
/// design; the guard counts and refuses them per address.
library;

import 'package:shelf/shelf.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'relay_authenticators.dart';

/// The relay's API; `TomRelayServer` implements it.
@tomReflector
@TomService(version: 1)
abstract class TomRelayService {
  /// Allocates a nameplate.
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/pair',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> allocate(Request request);

  /// A pairing channel under [nameplate] (`<number><ticket>`).
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/pair/{nameplate}')
  Future<void> pair(TomWebSocketConnection socket, String nameplate);

  /// A link under [linkId].
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/link/{linkId}')
  Future<void> link(
    TomWebSocketConnection socket,
    Request request,
    String linkId,
  );

  /// Stores an item for [recipient] as [itemId].
  @TomRoleAccess([TomRelayRoles.instance])
  @TomEndpoint(
    methods: [TomHttpMethod.put],
    uri: '/mailbox/{recipient}/{itemId}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> put(Request request, String recipient, String itemId);

  /// The proof's challenge for [recipient].
  @TomPublicAccess()
  @TomEndpoint(
    methods: [TomHttpMethod.post],
    uri: '/mailbox/{recipient}/challenge',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.octetStream,
  )
  Future<Response> challenge(Request request, String recipient);

  /// The items waiting for [recipient].
  @TomRoleAccess([TomRelayRoles.recipient])
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: '/mailbox/{recipient}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> list(Request request, String recipient);

  /// One item.
  @TomRoleAccess([TomRelayRoles.recipient])
  @TomEndpoint(
    methods: [TomHttpMethod.get],
    uri: '/mailbox/{recipient}/{itemId}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.octetStream,
  )
  Future<Response> fetch(Request request, String recipient, String itemId);

  /// Deletes one item.
  @TomRoleAccess([TomRelayRoles.recipient])
  @TomEndpoint(
    methods: [TomHttpMethod.delete],
    uri: '/mailbox/{recipient}/{itemId}',
    consumes: TomMimeType.octetStream,
    produces: TomMimeType.json,
  )
  Future<Response> delete(Request request, String recipient, String itemId);

  /// A device's stream to the server [server] through its tunnel.
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/tunnel/{server}')
  Future<void> tunnel(TomWebSocketConnection socket, String server);

  /// A server's tunnel, registered under [server].
  @TomPublicAccess()
  @TomWebSocketEndpoint(uri: '/tunnel/{server}/serve')
  Future<void> tunnelServe(
    TomWebSocketConnection socket,
    Request request,
    String server,
  );
}

/// The port a relay listens on when nothing else is configured.
const int tomRelayDefaultPort = 47910;

/// A relay's server configuration: `tom_core_server`'s keys (`port`,
/// `host`, `logLevel`, ...) from the configuration file, the environment and
/// the arguments, and the `relay:` section as read (parsed by
/// `TomRelayConfig.fromMap`). Plain HTTP: the reverse proxy in front
/// terminates TLS.
@tomReflector
class TomRelayServerConfiguration extends TomBaseServerConfiguration {
  /// The configuration from [args] (and the configuration file the resource
  /// provider holds).
  TomRelayServerConfiguration(super.args) {
    if (appId.isEmpty) appId = 'tom_relay';
    if (port == 0) port = tomRelayDefaultPort;
    noSsl = true;
    isolateLogging = false;
    isolateCount = 1;
  }

  /// The `relay:` section of the configuration file, as read.
  Map<String, dynamic> relay = {};

  @override
  void setValues(Map<String, dynamic> values) {
    // A `relay:` section whose entries are all commented out reads as null:
    // it means its defaults.
    tomReflectionInfo.setValues<TomRelayServerConfiguration>(this, {
      for (final e in values.entries)
        if (!(e.value == null && e.key == 'relay')) e.key: e.value,
    });
  }
}
