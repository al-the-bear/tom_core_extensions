# The relay

How `tom_core_relay` works: the wire its clients speak, the configuration, the
limits, the recipient's proof, the reverse tunnel, the clients, health and
metrics. Deployment behind a reverse proxy is in the
[README](../README.md#deployment-behind-a-reverse-proxy).

## Contents

- [The wire](#the-wire)
- [Configuration](#configuration)
- [Limits and blocks](#limits-and-blocks)
- [The rendezvous](#the-rendezvous)
- [The mailbox and the recipient's proof](#the-mailbox-and-the-recipients-proof)
- [The reverse tunnel](#the-reverse-tunnel)
- [The clients](#the-clients)
- [Health and metrics](#health-and-metrics)
- [Compatibility with the Tom Secrets Manager's relay](#compatibility-with-the-tom-secrets-managers-relay)
- [Verification](#verification)

## The wire

Every endpoint is under `/v1` (`TomRelayService`, `@TomService(version: 1)`);
`/health` and `/ready` are the framework's. Any other path is answered `404`.

| Endpoint | Purpose |
| --- | --- |
| `POST /v1/pair` | a nameplate for 10 minutes: `{"nameplate": "417", "ticket": "kqfm", "expires": "<ISO 8601>"}` |
| `GET /v1/pair/<nameplate><ticket>` | WebSocket: the pairing channel |
| `GET /v1/link/<link-id>` | WebSocket: a link (`Authorization: Bearer <instance token>` in token mode) |
| `PUT /v1/mailbox/<recipient>/<item-id>` | stores an item: `201 {"id": "<item-id>"}`; `Tsm-Expires: <ISO 8601>`, the instance token |
| `POST /v1/mailbox/<recipient>/challenge` | the body is the recipient's claim; answers the sealed proof (`application/octet-stream`) |
| `GET /v1/mailbox/<recipient>` | `{"items": [{"id", "size", "received", "expires"}]}`, with a proof token |
| `GET /v1/mailbox/<recipient>/<item-id>` | the item's bytes, with a proof token |
| `DELETE /v1/mailbox/<recipient>/<item-id>` | `204`, with a proof token |
| `GET /v1/tunnel/<server>` | WebSocket: a device's stream through the server's tunnel |
| `GET /v1/tunnel/<server>/serve` | WebSocket: the server's tunnel (the instance token in token mode) |

A refusal is `{"error": "<for people>"}` with its status; a `429` carries
`Retry-After` in seconds. A WebSocket the relay would refuse is refused before
the upgrade with the same answer; one it ends later is closed with a code of
`TomRelayClose`:

| Code | Meaning |
| --- | --- |
| `4000` | the other side left |
| `4400` | a frame that is not binary |
| `4401` | no instance token (a link in token mode); a tunnel registration refused |
| `4404` | no pairing waits under the nameplate (never allocated, expired, taken, or the wrong ticket: one answer for all); a tunnel's server not connected |
| `4408` | the nameplate's or link's time ran out |
| `4409` | two sides are connected to the link already |
| `4413` | a frame or the channel larger than allowed |
| `4429` | too many open links for the token; too many streams on a tunnel |
| `4503` | the relay stops |

Channels carry binary frames. Every pairing channel and link gets the text
frame `ping` every `link.pingSeconds` (`tomRelayKeepalive`), which clients
ignore: it keeps a reverse proxy from closing an idle link.

## Configuration

The `relay:` section of the server's configuration file, beside
`tom_core_server`'s keys (`port`, `host`, `logLevel`, ...). Every value has its
default; `TomRelayConfig.fromMap` refuses a value it cannot read with
`TomRelayConfigException` naming the key.

The file is the one the command line names (`config=<path>`), else the one the
environment variable `TOM_RELAY_CONFIG` names, else `relay.yaml` in the working
directory when it exists (`tomRelayConfigFile`).

```yaml
port: 47910
relay:
  mode: token                       # or open
  tokens:                           # name -> token (16 characters at least)
    office: <a long random token>
  publicUrl: https://relay.example  # what a proof names; else the request's host
  trustedProxies: [127.0.0.1, ::1]  # whose X-Forwarded-For / -Host / -Proto count
  deny: []                          # CIDR ranges refused
  allow: []                         # when set, only these are served
  storage: relay-data               # the mailbox directory's parent
  expiryMinutes: 10
  dos: {perSecond: 10, perMinute: 120, perDay: 2000, blockHours: [24, 48, 168], rememberDays: 90}
  pairing: {nameplatesPerHour: 10, joinsPerHour: 20, minutes: 10, frameBytes: 65536, channelBytes: 1048576}
  link: {perToken: 10, opensPerHour: 120, frameBytes: 65536, aloneHours: 24, pingSeconds: 30}
  tunnels: {opensPerHour: 600, streamsPerServer: 64}
  mailbox: {putsPerHour: 30, itemBytes: 1048576, itemsPerRecipient: 200, bytesPerRecipient: 52428800, itemsPerSender: 50, bytesPerSender: 10485760, maxExpiryDays: 30}
  proof: {challengesPerHour: 120, minutes: 5}
```

`link.pingSeconds: 0` switches the keepalive off. In token mode without tokens
every mailbox put, link and tunnel registration is refused, and the relay says
so at start.

## Limits and blocks

On `tom_core_server`'s rate limiting (`TomRateLimits`, installed by
`TomRelayApp.start`):

- **Address filters:** a `deny` range is refused (`403`); with `allow` ranges,
  only addresses inside one are served.
- **Blocks:** an address making more requests to `/v1` than 10 in a second, 120
  in a minute or 2,000 in a day is blocked — 24 hours, then 48, then a week,
  each further block twice the one before (`TomAddressBlocks`). A blocked
  address is ignored: its connection is closed without an answer, the request
  that crossed the limit included. The blocks are kept in memory unless
  `TomRelayApp.start` is given a `blockStore` (`TomSqlAddressBlockStore` over a
  data source keeps them across restarts and instances).
- **Limits that refuse without blocking** (`429`, `tomRelayLimits`): nameplates
  per address, mailbox puts per instance token (per address without one),
  proof challenges per address.
- **Connection openings** (`tomRelayConnectionLimits`): pairing, link and tunnel
  connections per address an hour, counted whether the relay then refuses
  them or not — a nameplate is one of 999, so one address may not sweep them.

## The rendezvous

`TomRelayRendezvous` holds the pairings and links in memory; a restart drops
them, and the clients connect again.

- **Pairing:** `allocate` hands out a nameplate (1–999, unique among the open
  ones) and its join ticket (four letters of `tomRelayTicketLetters`) for 10
  minutes. A connection names both (`<number><ticket>`); the first two are
  joined, what one side sends before the other comes is kept for it. A third
  connection, an expired nameplate and a wrong ticket all get the same `404`.
  The nameplate is released when a side leaves.
- **Link:** two connections to one link id are joined while both stay; a side
  alone waits up to 24 hours. At most 10 open links per instance token. When one
  side leaves, the other is closed too, so both connect again.

## The mailbox and the recipient's proof

`TomRelayMailbox` keeps each item as a file of a `TomBlobStore` (by default the
directory `mailbox` under `relay.storage`), with a small JSON index per
recipient and no database: 1 MB per item, 200 items or 50 MB per recipient, 50
items or 10 MB per sender and recipient, at most 30 days. A sender is its
instance token's name, else a hash of its address. The expiry job removes what
ran out. Items are opaque: a sender encrypts them to the recipient.

Reading and deleting need the **recipient's proof**. A client posts its claim —
the recipient's public key in the proof's text form — to the challenge; the
relay checks that the claim names the mailbox, and seals
`<version> <relay> <recipient> <token>` to the key (`TomRelayProofs`). The
client opens it, checks that the text names the relay it asked and its own
mailbox (`tomRelayProofToken`), and sends the token back as
`Authorization: Bearer`. A token is good for one request within 5 minutes; a
relay passing on another relay's challenge gets nothing it could use there.

The relay knows no key format; a `TomRelayRecipientProof` is configured:

- `TomRelayHybridKeyProof`, the default: a recipient is an X-Wing (ML-KEM-768 +
  X25519) key, its mailbox the lower-case base32 SHA-256 of the key (52
  characters), the claim the key in base64, the text sealed in a
  tom_secure_link key-slot envelope (`TomRelayHybridRecipientKey` opens it).
- Your own: implement `seal` and `version`, and give `TomRelayApp.start` an
  `isRecipient` for your mailbox ids.

## The reverse tunnel

A server with no inbound access (behind NAT, a firewall) keeps one WebSocket
to the relay, `/v1/tunnel/<server>/serve`:

1. Its first message is a text frame, the registration:
   `{"op": "tunnel.register", "server": "<id>", ...}`. The configured
   `TomRelayTunnelRegistrar` decides it; the built-in
   `TomRelayTokenTunnelRegistrar` accepts a registration naming the path's
   server (the guard asked for the instance token first, in token mode). An
   application whose servers prove an identity — a signed registration —
   implements its own. A newer registration of a server replaces the older.
2. A device connects to `/v1/tunnel/<server>`. The relay sends it the
   announcement as a text frame — `{"op": "tunnel.server", "server": ...}` with
   the registration's other members (its key), `time` and `signature` left
   out — then carries its binary frames as one stream.
3. On the server's WebSocket every message after the registration is
   multiplexed: `type` (1 = open, 2 = data, 3 = close) || `stream` (4 bytes
   big-endian) || bytes (`tomRelayTunnelMux`).

The stream is end to end between the device and the server
(`TomRelayTunnelSession`): a Noise NK handshake in which every Diffie-Hellman
is paired with an ML-KEM-768 encapsulation (tom_secure_link's `TomNkInitiator`
and `TomNkResponder`) to the server's static link key, then ChaCha20-Poly1305
transport messages, each one frame (a 4-byte length, then the ciphertext of at
most 64 KiB of plaintext). The device's first message carries
`{"protocol":1}`, the server's answer `{"protocol":1,"server":"<id>"}`, which
the device checks. The relay reads none of it; a changed byte breaks the
stream. The Noise protocol name is a parameter (`tomRelayTunnelProtocolName`
by default): two applications with different names never complete each
other's handshakes.

## The clients

The clients are package `tom_core_relay_client`, whose dependency closure holds
no `tom_core_server` (a phone or desktop app takes it); `package:tom_core_relay/client.dart`
re-exports it, deprecated. It has:

- `TomRelayClient`: `host()` / `join(nameplate)` for a pairing, `link(id)`,
  `put`, and `list` / `fetch` / `delete` with a fresh proof each
  (`TomRelayRecipientKey`); a failure is a `TomRelayClientException` with a
  `TomRelayFailure`.
- `TomRelayPacer`: every request and WebSocket waits for its turn, about half
  of the relay's per-address defaults (5 a second, 60 a minute, 1,000 a day,
  `tomRelayClientBudgets`); one pacer per relay address in the process
  (`TomRelayPacer.of`). A `429` with `Retry-After` up to 70 seconds is waited
  out and asked again once; a longer wait is refused with
  `TomRelayBudgetSpent`.
- `TomRelayTunnelHost`: the server's side — keeps the tunnel open,
  reconnecting after 1, 2, 4 ... seconds up to `maxBackoff`, registers, and
  hands each stream to `onStream` (`TomRelayTunnelHost.forwardTo(port)` carries
  it to the server's own listener on the loopback address).
- `TomRelayTunnelDevice.connect`: the device's side — reads the announcement,
  takes the server's key from it through `keyOf` (which verifies it), and runs
  the handshake. A server that is not connected is `TomRelayTunnelUnavailable`.

## Health and metrics

`/health` is the framework's liveness; `/ready` is `TomRelayReadiness`: the
framework's checks and the storage directory taking a file. The relay records
into the kernel's metrics registry (`TomRelayMetrics`), served by the server's
Prometheus scrape and OTLP push like every module's: `tom_relay_nameplates`,
`tom_relay_channels{kind}`, `tom_relay_mailbox_puts`,
`tom_relay_mailbox_bytes`, `tom_relay_tunnel_connections`, and the gauge
`tom_relay_open{kind}` (nameplates, links, tunnels) brought up to date by each
expiry run.

## Compatibility with the Tom Secrets Manager's relay

The wire is the Tom Secrets Manager's (`tsmrelay`): the paths, the JSON
shapes, the `Tsm-Expires` header, the close codes, the keepalive, the tunnel's
registration, announcement and multiplexing. Its clients work against this
relay when the relay is given its proof and registrar:

- the proof: an adapter of `TomRelayRecipientProof` whose `seal` checks the
  claim is the member's hybrid `age` recipient hashing to the mailbox and
  encrypts the text to it with `age`, `version` `tsm-relay-proof-v1`;
- the registrar: one that checks the signed `tunnel.register`;
- the tunnel's protocol name: the Tom Secrets Manager's own, given to
  `TomRelayTunnelSession` / `TomRelayTunnelHost` / `TomRelayTunnelDevice`.

Checked against the Tom Secrets Manager's own client code (its server relay
client: pairing, link, a mailbox put and a read with the `age` proof; its
tunnel session as device against `TomRelayTunnelHost`, and as server against
`TomRelayTunnelSession`).

## Verification

```bash
dart analyze
dart test
dart run example/relay_example.dart
```

The suites: `rendezvous_test` (nameplates, tickets, links, limits),
`mailbox_test` (the store, the limits per recipient and sender, the proof, the
challenge rule), `relay_server_test` (the wire over HTTP and WebSockets),
`keepalive_test` (a link through an idle-cutting proxy, with and without the
keepalive), `tunnel_test` (a server behind the relay reached end to end, a
changed byte, a relay restart, registration and stream limits),
`relay_pacer_test` and `pacing_test` (a client's normal use under the default
limits never blocked; the same use unpaced blocked), `example_test`.
