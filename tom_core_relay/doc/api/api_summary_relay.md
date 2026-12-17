# Tom Core Relay API Reference: the server

The server library, `package:tom_core_relay/tom_core_relay.dart`: the relay's settings, the rendezvous, the mailbox and the recipient's proof, the tunnels, the limits, the authenticators, the annotated service with its implementation and configuration class, health, metrics and the app. It also re-exports what it shares with its clients — the recipient proof (`TomRelayRecipientProof`, `TomRelayClaimRefused`, `TomRelayHybridKeyProof`, the proof text functions) and the tunnel wire format — from package `tom_core_relay_client`, summarised in its [api_summary_client.md](../../../tom_core_relay_client/doc/api/api_summary_client.md).

## Table of Contents

- [Overview](#overview)
- [Classes](#classes)
  - [TomRelayMode](#tomrelaymode)
  - [TomRelayConfigException](#tomrelayconfigexception)
  - [TomRelayConfig](#tomrelayconfig)
  - [TomRelayClose](#tomrelayclose)
  - [TomRelayPeer](#tomrelaypeer)
  - [TomRelayRefusal](#tomrelayrefusal)
  - [TomRelayChannel](#tomrelaychannel)
  - [TomRelayRendezvous](#tomrelayrendezvous)
  - [TomRelayRefused](#tomrelayrefused)
  - [TomRelayItem](#tomrelayitem)
  - [TomRelayMailbox](#tomrelaymailbox)
  - [TomRelayProofs](#tomrelayproofs)
  - [TomRelayTunnelRegistrar](#tomrelaytunnelregistrar)
  - [TomRelayTokenTunnelRegistrar](#tomrelaytokentunnelregistrar)
  - [TomRelayTunnels](#tomrelaytunnels)
  - [TomRelayLimit](#tomrelaylimit)
  - [TomRelayState](#tomrelaystate)
  - [TomRelayRoles](#tomrelayroles)
  - [TomRelayInstanceTokenAuthenticator](#tomrelayinstancetokenauthenticator)
  - [TomRelayRecipientProofAuthenticator](#tomrelayrecipientproofauthenticator)
  - [TomRelayService](#tomrelayservice)
  - [TomRelayServerConfiguration](#tomrelayserverconfiguration)
  - [TomRelayServer](#tomrelayserver)
  - [TomRelayReadiness](#tomrelayreadiness)
  - [TomRelayMetrics](#tomrelaymetrics)
  - [TomRelaySettings](#tomrelaysettings)
  - [TomRelayApp](#tomrelayapp)
- [Functions, Constants and Types](#functions-constants-and-types)

## Overview

| File | Declares |
| --- | --- |
| `lib/src/server/relay_config.dart` | `TomRelayMode`, `TomRelayConfigException`, `TomRelayConfig`, `tomRelaySameText` |
| `lib/src/server/rendezvous.dart` | `TomRelayClose`, `TomRelayPeer`, `TomRelayRefusal`, `tomRelayNoPairing`, `TomRelayNameplate`, `tomRelayTicketLetters`, `TomRelayChannel`, `TomRelayRendezvous` |
| `lib/src/server/mailbox.dart` | `tomRelayExpiresHeader`, `TomRelayRefused`, `TomRelayItem`, `tomRelayIsRecipient`, `tomRelayIsItemId`, `tomRelaySender`, `tomRelayShortRecipient`, `TomRelayMailbox` |
| `lib/src/server/recipient_proofs.dart` | `TomRelayProofs` |
| `lib/src/server/tunnels.dart` | `TomRelayTunnelRegistration`, `TomRelayTunnelRegistrar`, `TomRelayTokenTunnelRegistrar`, `TomRelayTunnels` |
| `lib/src/server/relay_limits.dart` | `tomRelayDosRules`, `tomRelayCountedPath`, `TomRelayLimit`, `tomRelayBearerOf`, `tomRelayLimits`, `tomRelayConnectionLimits`, `tomRelayRateLimits`, `tomRelayRanges` |
| `lib/src/server/relay_state.dart` | `TomRelayState`, `tomRelayError` |
| `lib/src/server/relay_authenticators.dart` | `TomRelayRoles`, `tomRelayPrincipal`, `TomRelayInstanceTokenAuthenticator`, `TomRelayRecipientProofAuthenticator`, `tomRelayAuthenticators` |
| `lib/src/server/relay_service.dart` | `TomRelayService`, `tomRelayDefaultPort`, `TomRelayServerConfiguration` |
| `lib/src/server/relay_server.dart` | `tomRelayKeepalive`, `TomRelayServer` |
| `lib/src/server/relay_health.dart` | `TomRelayReadiness` |
| `lib/src/server/relay_metrics.dart` | `TomRelayMetrics` |
| `lib/src/server/relay_app.dart` | `TomRelaySettings`, `TomRelayApp`, `tomRelayEnvironment`, `tomRelayInitialize`, `tomRelayConfigFile` |

## Classes

### TomRelayMode

Who may put mailbox items, open links and register tunnels.

Values: `open`, `token`.

### TomRelayConfigException

A setting that cannot be read.

#### Constructors

```dart
const TomRelayConfigException(this.key, this.message)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `key` | property | The setting, as a dotted path under `relay`. |
| `message` | property | For the operator. |
| `toString` | method (override) | Names the object for logs. |

### TomRelayConfig

The relay's settings.

#### Constructors

```dart
const TomRelayConfig({
  this.mode = TomRelayMode.token,
  this.tokens = const {},
  this.deny = const [],
  this.allow = const [],
  this.trustedProxies = const ['127.0.0.1', '::1'],
  this.storageDirectory = 'relay-data',
  this.publicUrl,
  this.requestsPerSecond = 10,
  this.requestsPerMinute = 120,
  this.requestsPerDay = 2000,
  this.blockDurations = const [
    Duration(hours: 24),
    Duration(hours: 48),
    Duration(days: 7),
  ],
  this.blockMemory = const Duration(days: 90),
  this.nameplatesPerHour = 10,
  this.pairJoinsPerHour = 20,
  this.nameplateLifetime = const Duration(minutes: 10),
  this.pairingFrameBytes = 64 * 1024,
  this.pairingChannelBytes = 1024 * 1024,
  this.linksPerToken = 10,
  this.linkOpensPerHour = 120,
  this.tunnelOpensPerHour = 600,
  this.tunnelStreamsPerServer = 64,
  this.linkFrameBytes = 64 * 1024,
  this.linkAloneTimeout = const Duration(hours: 24),
  this.keepaliveInterval = const Duration(seconds: 30),
  this.putsPerHour = 30,
  this.itemBytes = 1024 * 1024,
  this.itemsPerRecipient = 200,
  this.bytesPerRecipient = 50 * 1024 * 1024,
  this.itemsPerSender = 50,
  this.bytesPerSender = 10 * 1024 * 1024,
  this.maxExpiry = const Duration(days: 30),
  this.challengesPerHour = 120,
  this.proofLifetime = const Duration(minutes: 5),
  this.expiryInterval = const Duration(minutes: 10),
})

factory TomRelayConfig.fromMap(Map<Object?, Object?>? map)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `mode` | property | Who may put mailbox items, open links and register tunnels. |
| `tokens` | property | The instance tokens by name (a team or a user): the name is what the logs and the per-token limits use, never the token. |
| `deny` | property | Address ranges (CIDR, IPv4 and IPv6) that are refused. |
| `allow` | property | Address ranges that are served; empty: every address not denied. |
| `trustedProxies` | property | The reverse proxies whose `X-Forwarded-For` names the client. |
| `storageDirectory` | property | Where the mailbox is kept, and the block list of a relay without a datasource of its own. |
| `publicUrl` | property | The address clients reach the relay at (`https://relay.example`), or null: then the host the request names (the trusted proxy's `X-Forwarded-Host`, else `Host`). |
| `requestsPerSecond` | property | Denial-of-service protection: the requests one address may make in a second, a minute, a day before it is blocked. |
| `requestsPerMinute` | property | See `requestsPerSecond`. |
| `requestsPerDay` | property | See `requestsPerSecond`. |
| `blockDurations` | property | How long the first, second, third ... |
| `blockMemory` | property | How long a past block counts towards the next one's length. |
| `nameplatesPerHour` | property | Nameplates one address may allocate per hour. |
| `pairJoinsPerHour` | property | Pairing channels one address may open (or try to) per hour: a nameplate is a number of 1–999, so this is what keeps one address from sweeping them. |
| `nameplateLifetime` | property | How long a nameplate stays open. |
| `pairingFrameBytes` | property | The largest frame on a pairing channel. |
| `pairingChannelBytes` | property | The most bytes a pairing channel carries. |
| `linksPerToken` | property | Links open at once per instance token. |
| `linkOpensPerHour` | property | Links one address may open (or try to) per hour. |
| `tunnelOpensPerHour` | property | Tunnel connections (`/v1/tunnel/...`) one address may open in an hour, devices' and servers' alike. |
| `tunnelStreamsPerServer` | property | Device streams one registered server may have open at once. |
| `linkFrameBytes` | property | The largest frame on a link. |
| `linkAloneTimeout` | property | How long one side of a link waits alone for the other. |
| `keepaliveInterval` | property | How often the relay sends a keepalive frame on every pairing channel and link (`link.pingSeconds`; zero: never), so a reverse proxy's idle timeout does not close a link that carries nothing for a while. |
| `putsPerHour` | property | Mailbox puts per instance token (open mode: per address) per hour. |
| `itemBytes` | property | The largest mailbox item. |
| `itemsPerRecipient` | property | The most items waiting for one recipient. |
| `bytesPerRecipient` | property | The most bytes waiting for one recipient. |
| `itemsPerSender` | property | The most items one sender (an instance token; open mode: an address) has waiting for one recipient, so no sender fills a mailbox. |
| `bytesPerSender` | property | The most bytes one sender has waiting for one recipient. |
| `maxExpiry` | property | The latest expiry a put may ask for. |
| `challengesPerHour` | property | Proof challenges per caller address per hour (every mailbox read takes one: a proof is good for one request). |
| `proofLifetime` | property | How long an answered proof is accepted (once). |
| `expiryInterval` | property | How often the expiry job runs. |
| `withStorage` | method | These settings with the storage directory `directory`. |
| `tokenName` | method | The name of the instance token `token`, or null when it is none. |
| `publicAuthority` | getter | The authority (`host` or `host:port`) of `publicUrl`, or null. |

### TomRelayClose

The close codes the relay ends a WebSocket with (4000–4999, the range RFC 6455 leaves to applications).

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `peerLeft` | static property | The other side left. |
| `notBinary` | static property | A frame that is not binary. |
| `unauthorized` | static property | No instance token, or an unknown one (a link in token mode). |
| `unknown` | static property | No pairing waits under that nameplate (never allocated, expired, or two devices on it already: one answer for all three). |
| `expired` | static property | The nameplate's or link's time ran out. |
| `taken` | static property | Two sides are connected to a link already (a pairing answers `unknown`). |
| `tooLarge` | static property | A frame or the channel is larger than the limits allow. |
| `tooMany` | static property | Too many open links for the token. |
| `stopping` | static property | The relay stops. |

### TomRelayPeer

One side of a joined channel: a WebSocket connection.

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `send` | method | Sends a binary frame. |
| `close` | method | Closes the connection with `code` and `reason`. |

### TomRelayRefusal

Why a connection was refused, with the close code.

#### Constructors

```dart
const TomRelayRefusal(this.code, this.status, this.message)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `code` | property | The WebSocket close code. |
| `status` | property | The HTTP status. |
| `message` | property | For people. |
| `toString` | method (override) | Names the object for logs. |

### TomRelayChannel

A channel: up to two peers and what they sent.

#### Constructors

```dart
TomRelayChannel._(this.key, this.frameLimit, this.channelLimit)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `key` | property | The nameplate or link id. |
| `frameLimit` | property | The largest frame. |
| `channelLimit` | property | The most bytes the channel carries (null: no limit). |
| `sides` | getter | How many sides are connected. |
| `ended` | getter | Whether the channel was ended. |
| `forward` | method | Forwards `bytes` from `from` to the other side (kept until it comes while it is alone, at most `_pendingLimit` bytes); a frame or a channel over its limit ends the channel. |

### TomRelayRendezvous

The nameplates and links of a relay.

#### Constructors

```dart
TomRelayRendezvous(this.config, {DateTime Function()? clock, Random? random})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `config` | property | The settings. |
| `openNameplates` | getter | How many nameplates are open. |
| `openLinks` | getter | How many links have a side connected. |
| `allocate` | method | Allocates a nameplate for 10 minutes; throws `StateError` when all 999 are taken. |
| `checkPair` | method | Throws the `TomRelayRefusal` a connection to `nameplate` (`<number><ticket>`) would get now (before the upgrade; `joinPair` checks again); answers the number. |
| `joinPair` | method | Joins `peer` to the pairing under `nameplate` (`<number><ticket>`); throws `TomRelayRefusal`. |
| `leavePair` | method | `peer` left the pairing `channel`: the other side is closed and the nameplate released. |
| `checkLink` | method | Throws the `TomRelayRefusal` a link connection under `linkId` with the token named `token` (null: open mode) would get now. |
| `joinLink` | method | Joins `peer` to the link `linkId`, opened with the token named `token` (null: open mode); throws `TomRelayRefusal`. |
| `leaveLink` | method | `peer`, which joined with the token named `token`, left the link `channel`: the other side is closed too and the link released. |
| `expire` | method | Closes the pairings whose nameplate expired (the expiry job); answers how many. |
| `closeAll` | method | Closes every channel (the server stops). |

### TomRelayRefused

A refused mailbox or proof request: the HTTP `status` and the `message` answered, with `retryAfter` for a 429.

#### Constructors

```dart
const TomRelayRefused(this.status, this.message, {this.retryAfter})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `status` | property | The HTTP status. |
| `message` | property | For people. |
| `retryAfter` | property | When to try again (a 429). |
| `toString` | method (override) | Names the object for logs. |

### TomRelayItem

One waiting item, as the index keeps it and a listing answers it.

#### Constructors

```dart
const TomRelayItem({
  required this.id,
  required this.size,
  required this.received,
  required this.expires,
  this.sender,
})

factory TomRelayItem.fromJson(Map<String, Object?> json)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `id` | property | Its id. |
| `size` | property | Its size in bytes. |
| `received` | property | When it arrived. |
| `expires` | property | When it is deleted. |
| `sender` | property | Who put it (`tomRelaySender`), for the per-sender quota; null for an item put before the relay kept it. |
| `toJson` | method | The listing's JSON (the sender is not told to the recipient). |
| `toIndexJson` | method | The index's JSON: `toJson` and the sender. |

### TomRelayMailbox

The mailboxes over a blob store.

#### Constructors

```dart
TomRelayMailbox(
  this.store,
  this.config, {
  DateTime Function()? clock,
  bool Function(String)? isRecipient,
})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `isRecipient` | property | Whether a text is a recipient id this mailbox takes. |
| `store` | property | Where the items and the indexes are. |
| `config` | property | The settings. |
| `put` | method | Stores `bytes` as `itemId` for `recipient` until `expires`, put by `sender` (`tomRelaySender`). |
| `list` | method | The items waiting for `recipient` (expired ones left out). |
| `fetch` | method | The bytes of `itemId` for `recipient`, or null. |
| `delete` | method | Deletes `itemId` for `recipient`; whether it was there. |
| `expire` | method | Deletes every expired item (the expiry job); answers how many. |

### TomRelayProofs

The recipients' proofs: challenges answered with a sealed proof text, and the tokens they carry (each good for one request).

#### Constructors

```dart
TomRelayProofs(
  this.config, {
  this.proof = const TomRelayHybridKeyProof(),
  bool Function(String)? isRecipient,
  DateTime Function()? clock,
  Random? random,
})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `isRecipient` | property | Whether a text is a recipient id. |
| `config` | property | The settings. |
| `proof` | property | How a proof text is sealed to the recipient. |
| `challenge` | method | The challenge for `recipient`, whose key `claim` names, asked of the relay reached as `relay` (its authority): `tomRelayProofText` with a fresh token, sealed by `proof`. |
| `verify` | method | Whether `token` proves `recipient` now; a token is used up by the request it is sent with (proven or not), so it is never good twice. |
| `expire` | method | Forgets the tokens that ran out (the expiry job). |

### TomRelayTunnelRegistrar

Decides whether a server's registration holds.

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `accept` | method | The registration `register` (the first message, decoded) of the server `server` (the path's), made to the relay whose address is `relayAddress` (`scheme://authority`) at `now`; null when it does not hold. |

### TomRelayTokenTunnelRegistrar

The registrar of a relay whose servers are authorised by their instance token alone (the guard checks it in token mode): a registration with the `op` `tomRelayTunnelRegisterOp` naming the path's server is accepted, and the devices are told every other member of it (its key, say), the `op`, `time` and `signature` left out.

#### Constructors

```dart
const TomRelayTokenTunnelRegistrar()
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `accept` | method (override) | Accepts a registration naming the path's server. |

### TomRelayTunnels

The tunnels a relay carries.

#### Constructors

```dart
TomRelayTunnels({
  required this.streamsPerServer,
  this.registrar = const TomRelayTokenTunnelRegistrar(),
  this.registrationTimeout = const Duration(seconds: 30),
  DateTime Function()? clock,
})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `streamsPerServer` | property | Device streams one server may have open at once. |
| `registrar` | property | Who decides a registration. |
| `registrationTimeout` | property | How long a server has to send its registration. |
| `registered` | method | Whether `server` is registered now. |
| `load` | getter | The servers registered and their open streams (health, logs). |
| `serve` | method | A server's tunnel: its first message the registration, decided by `registrar` for `server` (the path's) and `relayAddress`; then its multiplexed messages until it ends. |
| `join` | method | A device's connection to `server`: told the server's announcement first, then joined as one stream until either side ends. |
| `closeAll` | method | Closes every tunnel (the relay stops). |

### TomRelayLimit

One of the relay's limits that refuses without blocking: its `tom_core_server` `rule`, which requests it counts (`matches`), and how its refusal reads (`message`, `at most <n> <what>`).

#### Constructors

```dart
const TomRelayLimit(this.rule, this.matches, this.message)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `rule` | property | The rule. |
| `matches` | property | Whether the rule counts a request. |
| `message` | property | The refusal's text for a request. |

### TomRelayState

A running relay's state.

#### Constructors

```dart
TomRelayState(
  this.config, {
  DateTime Function()? clock,
  TomAddressBlockStore? blockStore,
  TomBlobStore? mailboxStore,
  TomRelayRecipientProof proof = const TomRelayHybridKeyProof(),
  bool Function(String)? isRecipient,
  TomRelayTunnelRegistrar registrar = const TomRelayTokenTunnelRegistrar(),
})
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `config` | property | The settings. |
| `clock` | property | The time. |
| `limits` | property | The denial-of-service rules, the address filters and the blocks, on `tom_core_server`'s rate limiting (installed by the app). |
| `requestLimits` | property | The limits that refuse without blocking, in `limits`. |
| `connectionLimits` | property | The connection openings counted refused or not, checked by `guardMiddleware`. |
| `blocks` | getter | The escalating blocks. |
| `rendezvous` | property | The nameplates and links. |
| `tunnels` | property | The tunnels of servers without inbound access. |
| `mailbox` | property | The mailboxes. |
| `proofs` | property | The recipients' proofs. |
| `addressOf` | method | The client address of `request` (the trusted proxy's `X-Forwarded-For` read), or `unknown`. |
| `authorityOf` | method | The relay's authority as the client reached it (`host`, or `host:port` for a port that is not 80 or 443): `relay.publicUrl`'s when set, else the trusted proxy's `X-Forwarded-Host`, else the request's `Host`. |
| `originOf` | method | The relay's address as the client reached it (`scheme://authority`), which a tunnel registration names: `relay.publicUrl`'s when set, else the trusted proxy's `X-Forwarded-Proto` and host, else the request's. |
| `tokenOf` | method | The name of the instance token `request` carries (`Authorization: Bearer <token>`), or null. |
| `isRelayPath` | static method | Whether `segments` (a request's path) is one of the relay's routes: `/health`, `/ready` and the `/v1` endpoints. |
| `guardMiddleware` | method | The guard around the routes (with `tom_core_server`'s authentication and rate-limit middlewares inside it): a path that is neither the relay's nor one `extraPath` admits answered 404, the connection openings counted, the refusals a WebSocket would get answered before the upgrade, and the request that got its address blocked ignored (its connection closed without an answer, as every request of a blocked address is by the server's address guard). |
| `close` | method | Closes every channel and tunnel (the server stops). |
| `expire` | method | The expiry job: expired mailbox items, nameplates, proofs and old block records; the gauges brought up to date. |

### TomRelayRoles

The roles the relay's authenticators give and its endpoints need.

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `instance` | static property | A sender with an instance token (or anyone, in open mode). |
| `recipient` | static property | A mailbox's recipient (its proof). |

### TomRelayInstanceTokenAuthenticator

The relay's instance tokens on mailbox puts.

#### Constructors

```dart
const TomRelayInstanceTokenAuthenticator(this.state)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `state` | property | The running relay. |
| `readsAuthorizationScheme` | method (override) | `bearer`. |
| `authenticate` | method (override) | Resolves the principal, or refuses with the relay's `{"error": ...}`. |
| `tokenOf` | static method | The instance token's name of `principal`, or null (open mode). |

### TomRelayRecipientProofAuthenticator

A recipient's proof on mailbox reads (a token good for one request).

#### Constructors

```dart
const TomRelayRecipientProofAuthenticator(this.state)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `state` | property | The running relay. |
| `readsAuthorizationScheme` | method (override) | `bearer`. |
| `authenticate` | method (override) | Resolves the principal, or refuses with the relay's `{"error": ...}`. |
| `recipientOf` | static method | The recipient `principal` proved, or null. |

### TomRelayService

The relay's API; `TomRelayServer` implements it.

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `allocate` | method | `POST /v1/pair`: a nameplate and its join ticket. |
| `pair` | method | A pairing channel under `nameplate` (`<number><ticket>`). |
| `link` | method | A link under `linkId`. |
| `put` | method | `PUT /v1/mailbox/<recipient>/<item-id>`: stores an item. |
| `challenge` | method | `POST /v1/mailbox/<recipient>/challenge`: the sealed proof. |
| `list` | method | `GET /v1/mailbox/<recipient>`: the items waiting. |
| `fetch` | method | `GET /v1/mailbox/<recipient>/<item-id>`: one item. |
| `delete` | method | `DELETE /v1/mailbox/<recipient>/<item-id>`: deletes one item. |
| `tunnel` | method | A device's stream to the server `server` through its tunnel. |
| `tunnelServe` | method | A server's tunnel, registered under `server`. |

### TomRelayServerConfiguration

A relay's server configuration: `tom_core_server`'s keys (`port`, `host`, `logLevel`, ...) from the configuration file, the environment and the arguments, and the `relay:` section as read (parsed by `TomRelayConfig.fromMap`).

#### Constructors

```dart
TomRelayServerConfiguration(super.args)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `relay` | property | The `relay:` section of the configuration file, as read. |
| `setValues` | method (override) | Sets the values read, a null `relay:` section left at its defaults. |

### TomRelayServer

The relay's API of a `TomRelayState`.

#### Constructors

```dart
TomRelayServer(this.state)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `state` | property | The relay's state. |
| `allocate` | method (override) | `POST /v1/pair`: a nameplate and its join ticket. |
| `pair` | method (override) | `/v1/pair/<nameplate><ticket>` (WebSocket): the pairing channel. |
| `link` | method (override) | `/v1/link/<link-id>` (WebSocket): a link. |
| `put` | method (override) | `PUT /v1/mailbox/<recipient>/<item-id>`: stores an item. |
| `challenge` | method (override) | `POST /v1/mailbox/<recipient>/challenge`: the sealed proof. |
| `list` | method (override) | `GET /v1/mailbox/<recipient>`: the items waiting. |
| `fetch` | method (override) | `GET /v1/mailbox/<recipient>/<item-id>`: one item. |
| `delete` | method (override) | `DELETE /v1/mailbox/<recipient>/<item-id>`: deletes one item. |
| `tunnel` | method (override) | `/v1/tunnel/<server>` (WebSocket): a device's stream. |
| `tunnelServe` | method (override) | `/v1/tunnel/<server>/serve` (WebSocket): a server's tunnel. |

### TomRelayReadiness

The relay's readiness analyzer.

#### Constructors

```dart
TomRelayReadiness(this.state, {TomFrameworkReadinessAnalyzer? framework})
  : framework = framework ?? TomFrameworkReadinessAnalyzer()
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `state` | property | The running relay. |
| `framework` | property | The framework's checks, asked first. |
| `analyzeHealth` | method (override) | The readiness: the framework's checks and the storage. |
| `checks` | method | Every check, the framework's first. |

### TomRelayMetrics

The relay's instruments.

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `nameplates` | static getter | Nameplates allocated. |
| `channels` | static getter | Pairing and link connections joined, by `kind` (`pair`, `link`). |
| `mailboxPuts` | static getter | Mailbox items stored. |
| `mailboxBytes` | static getter | Mailbox bytes stored. |
| `tunnelStreams` | static getter | Device connections to a server's tunnel (joined or refused). |
| `open` | static getter | The open nameplates, links and registered servers, by `kind` (`nameplates`, `links`, `tunnels`), as the last expiry run found them. |
| `observe` | static method | Brings `open` up to date from `state`. |

### TomRelaySettings

The relay's parsed settings of a `TomRelayServerConfiguration`: read from its `relay:` section at first use, or set by a test or a program.

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `relaySettings` | getter | The relay's settings, parsed from the `relay:` section at first use. |
| `relaySettings` | getter | The relay's settings, parsed from the `relay:` section at first use. |
| `relaySettings` | setter | Sets them (a test or a program). |

### TomRelayApp

A running relay.

#### Constructors

```dart
TomRelayApp._(this.state, this.server, this.http, this._scheduler)
```

#### Members

| Member | Kind | Description |
| --- | --- | --- |
| `start` | static method | Starts a relay with `configuration` (reflection initialised by the caller, `tomRelayInitialize` called), the time read from `clock`. |
| `state` | property | What it holds. |
| `server` | property | The `tom_core_server` server. |
| `http` | property | The bound socket. |
| `port` | getter | The port it listens on. |
| `stop` | method | Stops it: the channels and tunnels closed, the socket closed, the framework's registries reset. |

## Functions, Constants and Types

| Name | Kind | Description |
| --- | --- | --- |
| `tomRelaySameText` | function | Compares two texts in time that does not depend on where they differ. |
| `tomRelayNoPairing` | constant | The one refusal of a pairing connection (`404`, close code `TomRelayClose.unknown`), whether the nameplate was never allocated, expired or is taken. |
| `TomRelayNameplate` | typedef | An open nameplate and its join ticket, as `POST /v1/pair` answers them. |
| `tomRelayTicketLetters` | constant | The letters of a join ticket: the alphabet without i, l and o, so a ticket read aloud or typed is not misread. |
| `tomRelayExpiresHeader` | constant | The header a mailbox put names the item's expiry in (an ISO 8601 date-time). |
| `tomRelayIsRecipient` | function | Whether `text` is a recipient id of the default form: 52 lower-case base32 characters (the base32 SHA-256 of a public key). |
| `tomRelayIsItemId` | function | Whether `text` is an item id: 1–128 of `A-Z a-z 0-9 . |
| `tomRelaySender` | function | The sender of a put for the per-sender quota: the instance token's name, else (open mode) a hash of the caller's `address`, so the index keeps no address. |
| `tomRelayShortRecipient` | function | The recipient as the logs name it: its first 8 characters. |
| `TomRelayTunnelRegistration` | typedef | A registration accepted: the `server` it is for, and the `announcement` every device of the server receives first (its `op` is `tomRelayTunnelServerOp`; the rest is what a device needs to verify the server end to end, its key). |
| `tomRelayDosRules` | constant | The names of the three denial-of-service rules, shortest window first. |
| `tomRelayCountedPath` | constant | The path the denial-of-service rules count: the relay's endpoints, not `/health` and `/ready`. |
| `tomRelayBearerOf` | function | The bearer credential of `request` (`Authorization: Bearer <token>`), or null. |
| `tomRelayLimits` | function | The relay's request limits that refuse (`429`) and never block, counted by the server's rate-limit middleware:  - nameplates per address (`POST /v1/pair`); - mailbox puts per instance token, per address without one; - proof challenges per address. |
| `tomRelayConnectionLimits` | function | The connection openings the relay counts whether it then refuses them or not (a nameplate is one of 999, so one address may not sweep them): pairing, link and tunnel connections per address an hour. |
| `tomRelayRateLimits` | function | The rate limits of `config`: the three `address` rules (`/v1` only, signed in or not) that block, the deny and allow ranges, the escalating blocks kept in `blockStore`, and the `limits` that refuse without blocking (`tomRelayLimits`), the time read from `clock`. |
| `tomRelayRanges` | function | The ranges of `texts` (CIDR, or a bare address for itself). |
| `tomRelayError` | function | A JSON error answer `{"error": message}` with `status` (and `Retry-After` for a 429). |
| `tomRelayPrincipal` | function | The principal of the current request (resolved by the authenticators). |
| `tomRelayAuthenticators` | function | The relay's authenticators, in the order the server asks them. |
| `tomRelayDefaultPort` | constant | The port a relay listens on when nothing else is configured. |
| `tomRelayKeepalive` | constant | The keepalive frame the relay sends on every pairing channel and link at `link.pingSeconds`: a text frame, which clients ignore. |
| `tomRelayEnvironment` | constant | The relay's environment, the root of its one-level hierarchy. |
| `tomRelayInitialize` | function | Sets the platform and the runtime environment up (once per process, after `initializeReflection()`), and installs the configuration file `configFile` (null: none) as the server's configuration resources. |
| `tomRelayConfigFile` | function | The configuration file `args` name (`config=<path>`), else the environment's `TOM_RELAY_CONFIG`, else `relay.yaml` when it exists. |
