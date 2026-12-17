# tom_core_relay_client

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed.

The clients of a [`tom_core_relay`](../tom_core_relay/README.md) relay, without
the server: no `tom_core_server` in this package's dependency closure, so a
phone or desktop app takes it. It depends on `tom_secure_link`, `http` and
`crypto` only (`test/supply_chain_test.dart` checks the closure with
`dart pub deps`).

> **Status:** version 0.1.0. The API is unstable; version numbers are
> publishing counters, and any release may break you.

## Features

- **`TomRelayClient`:** pairing under a nameplate (`host()` / `join`), links
  (`link(id)`), and the mailbox — `put`, and `list` / `fetch` / `delete` with
  a fresh proof each (`TomRelayRecipientKey`; the built-in
  `TomRelayHybridRecipientKey` is an X-Wing key).
- **`TomRelayPacer`:** every request waits its turn under the relay's
  per-address limits, so a device is never blocked by its own use.
- **The reverse tunnel:** `TomRelayTunnelHost`, a server's side behind NAT,
  and `TomRelayTunnelDevice`, the device's, with the end-to-end stream
  `TomRelayTunnelSession` (Noise NK, X25519 + ML-KEM-768).
- **What the relay shares with its clients:** the recipient proof
  (`TomRelayRecipientProof`, `TomRelayHybridKeyProof`, `tomRelayProofText`,
  `tomRelayProofToken`) and the tunnel wire format (`tomRelayTunnelMux`,
  `tomRelayTunnelDemux`, the frame types and close codes), which
  `tom_core_relay` re-exports.

## Getting started

```yaml
dependencies:
  tom_core_relay_client: ^0.1.0
```

```dart
import 'package:tom_core_relay_client/tom_core_relay_client.dart';

Future<void> pair(Uri relay) async {
  final client = TomRelayClient(relay);
  final host = await client.host(); // allocates the nameplate
  print('join with ${host.nameplate}');
  await for (final frame in host.incoming) {
    print('got ${frame.length} bytes');
  }
}
```

`example/relay_client_example.dart` makes a recipient key, seals and opens
its proof, multiplexes a tunnel frame and paces three requests, checking each
step; `tom_core_relay`'s example runs the clients against a relay.

## Additional information

- `tom_core_relay`'s [relay.md](../tom_core_relay/doc/relay.md) — the wire, the
  proof, the tunnel and the clients.
- [doc/api/api_summary_index.md](doc/api/api_summary_index.md) — the API
  reference.
- The tunnel's ends report what they get past through `tomRelayClientLog`
  (`dart:developer`'s log unless replaced).

## License

BSD-3-Clause, see [LICENSE](LICENSE).
