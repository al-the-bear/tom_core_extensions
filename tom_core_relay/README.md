# tom_core_relay

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed.

A relay for Tom servers and their clients, on
[`tom_core_server`](../../core/tom_core_server/README.md): two devices meet
through it, leave each other messages, and reach a server that has no inbound
access. It carries bytes; what they mean stays between the ends.

| Library | Holds |
| --- | --- |
| `package:tom_core_relay/tom_core_relay.dart` | The relay server: `TomRelayApp`, `TomRelayConfig`, the rendezvous, the mailbox and the proofs, the tunnels, the limits, the annotated `TomRelayService` |
| `package:tom_core_relay/client.dart` | Deprecated: re-exports [`tom_core_relay_client`](../tom_core_relay_client/README.md), the clients as a package of their own (`TomRelayClient`, `TomRelayPacer`, `TomRelayTunnelHost`, `TomRelayTunnelDevice`, `TomRelayTunnelSession`) without `tom_core_server` in its closure; it goes in the next major version |

> **Status:** version 0.2.0. The API is unstable; version numbers are
> publishing counters, and any release may break you.

## Features

- **Rendezvous:** two WebSockets joined under a nameplate and its join ticket
  (pairing) or a link id; binary frames forwarded, kept while one side is
  missing; one `404` for every wrong case; keepalive pings so a reverse proxy
  does not close an idle link.
- **Mailbox:** store-and-forward of opaque items on a `TomBlobStore`, with an
  expiry, limits per recipient and per sender, read and deleted only with the
  recipient's proof — a single-use token sealed to the recipient's key. The
  proof is pluggable; the built-in one seals to an X-Wing (ML-KEM-768 + X25519)
  key.
- **Reverse tunnel:** a server behind NAT keeps an outbound WebSocket; devices
  reach it through the relay, multiplexed, end to end encrypted with a
  post-quantum Noise NK handshake (tom_secure_link) to the server's link key.
- **Paced clients:** every client request waits its turn under the relay's
  per-address limits, so a device is never blocked by its own use.
- **The framework's protection:** address filters, escalating blocks and rate
  limits through `tom_core_server`'s rate limiting; configuration, `/health`,
  `/ready` and metrics through the framework.

## Getting started

```yaml
dependencies:
  tom_core_relay: ^0.2.0
```

A relay program initialises reflection (its own root, linked against this
package's segment), installs the configuration and starts:

```dart
import 'package:tom_core_relay/tom_core_relay.dart';

import 'relay.reflection.dart';

Future<void> main(List<String> args) async {
  initializeReflection();
  tomRelayInitialize(configFile: tomRelayConfigFile(args));
  final app = await TomRelayApp.start(TomRelayServerConfiguration(args));
  print('relay on port ${app.port}');
}
```

The configuration file's `relay:` section sets the mode, the instance tokens
and every limit ([doc/relay.md](doc/relay.md#configuration)):

```yaml
port: 47910
relay:
  mode: token
  tokens:
    office: <a long random token>
  publicUrl: https://relay.example
```

## Usage

The clients are package `tom_core_relay_client` (`tom_core_relay_client: ^0.1.0`),
which a phone or desktop app takes without the server:

```dart
import 'package:tom_core_relay_client/tom_core_relay_client.dart';

Future<void> pair(Uri relay) async {
  final client = TomRelayClient(relay);
  final host = await client.host();          // allocates the nameplate
  print('join with ${host.nameplate}');      // e.g. 417kqfm
  await for (final frame in host.incoming) {
    print('got ${frame.length} bytes');
  }
}

Future<void> leaveAMessage(Uri relay, String token, String recipient) =>
    TomRelayClient(relay, token: token).put(
      recipient,
      'item-1',
      [1, 2, 3], // encrypt it to the recipient first
      DateTime.now().add(const Duration(days: 7)),
    );
```

A recipient reads with its key (`TomRelayHybridRecipientKey` for the built-in
proof): `client.list(me)`, `client.fetch(me, id)`, `client.delete(me, id)`.

A server behind NAT and a device reaching it:

```dart
import 'dart:convert';

import 'package:tom_core_relay_client/tom_core_relay_client.dart';
import 'package:tom_secure_link/tom_secure_link.dart';

Future<void> serve(Uri relay, TomLinkKey key, String token, int port) async {
  TomRelayTunnelHost(
    relay: relay,
    server: 'my-server',
    key: key,
    token: token,
    registration: (_) => {'serverKey': base64.encode(key.publicKey.toXWing())},
    onStream: TomRelayTunnelHost.forwardTo(port), // the server's own listener
  ).start();
}

Future<TomRelayTunnelDevice> reach(Uri relay) => TomRelayTunnelDevice.connect(
  relay: relay,
  server: 'my-server',
  keyOf: (announcement) => TomLinkPublicKey.fromXWing(
    base64.decode(announcement['serverKey']! as String),
  ), // verify it as your application requires
);
```

`example/relay_example.dart` runs all three against a relay of its own and
checks each step.

## Deployment behind a reverse proxy

The relay speaks plain HTTP; a reverse proxy in front terminates TLS, as with
every Tom server. Three things matter:

1. **WebSockets pass through.** The pairing, link and tunnel endpoints upgrade
   to WebSockets; the proxy forwards `Upgrade` and `Connection`.
2. **The client's address arrives.** The relay counts and blocks per client
   address, so it must see it: the proxy sets `X-Forwarded-For` (and
   `X-Forwarded-Host`, `X-Forwarded-Proto`), and the proxy's address is in
   `relay.trustedProxies` (by default the loopback addresses). Without it every
   client is the proxy, and one busy client blocks everyone.
3. **Idle links survive.** A link or tunnel may carry nothing for minutes. The
   relay pings every link every `link.pingSeconds` (30) and the tunnel host
   pings every 30 seconds, so a proxy timeout above that is enough; set it to a
   few minutes.

nginx:

```nginx
server {
    listen 443 ssl;
    server_name relay.example;
    # ssl_certificate ... ;

    location / {
        proxy_pass http://127.0.0.1:47910;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Forwarded-Host $host;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 300s;
        proxy_send_timeout 300s;
        client_max_body_size 2m;   # a mailbox item is at most 1 MB
    }
}

map $http_upgrade $connection_upgrade {
    default upgrade;
    ''      close;
}
```

Apache (with `mod_proxy`, `mod_proxy_http`, `mod_proxy_wstunnel`,
`mod_rewrite`):

```apache
<VirtualHost *:443>
    ServerName relay.example
    # SSLEngine on ...

    ProxyPreserveHost On
    RequestHeader set X-Forwarded-Proto "https"
    RewriteEngine On
    RewriteCond %{HTTP:Upgrade} =websocket [NC]
    RewriteRule /(.*) ws://127.0.0.1:47910/$1 [P,L]
    ProxyPass / http://127.0.0.1:47910/ timeout=300
    ProxyPassReverse / http://127.0.0.1:47910/
</VirtualHost>
```

Apache adds `X-Forwarded-For` and `X-Forwarded-Host` itself. Set
`relay.publicUrl` to the address clients use (`https://relay.example`): a proof
names it, so a client sends its token only to the relay it asked. Keep the
configuration file readable by the relay alone — it holds the instance tokens.
`/health` and `/ready` serve a container's probes; they are not counted against
the address limits.

## Additional information

- [doc/relay.md](doc/relay.md) — the wire, the configuration, the limits, the
  proof, the tunnel, the clients, health and metrics, compatibility with the
  Tom Secrets Manager's relay.
- [doc/api/api_summary_index.md](doc/api/api_summary_index.md) — the API
  reference.

## Limits

- Pairings, links and tunnels are held in memory: a restart drops them and the
  clients connect again. The mailbox is in its blob store and survives.
- The blocks are in memory unless `TomRelayApp.start` is given a block store.
- One process per relay: the rendezvous is not shared between instances.
- The built-in tunnel registrar trusts the instance token; a server that
  proves an identity needs a registrar of its application's.

## Dependencies

`tom_core_server`, `tom_core_kernel` (with `tom_core_kernel_base` and
`tom_reflection` for the reflection segment), `tom_core_relay_client` (the
recipient proof and the tunnel wire it shares with its clients, re-exported),
`tom_secure_link`, `shelf`, `http`, `crypto`, `path`.
