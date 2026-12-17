# tom_core_relay — documentation

The catalogue of this package's documentation. The package
[README](../README.md) says what the relay is for, how a program starts one,
and how it is deployed behind a reverse proxy; the pages below carry the
detail.

| Document | Covers |
| --- | --- |
| [relay.md](relay.md) | The wire, the configuration, the limits and blocks, the rendezvous, the mailbox and the recipient's proof, the reverse tunnel, the clients, health and metrics, compatibility with the Tom Secrets Manager's relay, verification |
| [api/api_summary_index.md](api/api_summary_index.md) | The API reference index |
| [api/api_summary_relay.md](api/api_summary_relay.md) | The server library: every public member, with signatures |
| [`tom_core_relay_client`'s API summary](../../tom_core_relay_client/doc/api/api_summary_client.md) | The clients, a package of their own, and the shared proof and tunnel wire: every public member, with signatures |

**Elsewhere in the workspace:**

| Document | Covers |
| --- | --- |
| [`tom_core_server/doc/ratelimit.md`](../../../core/tom_core_server/doc/ratelimit.md) | The rate limits, address filters and blocks the relay is protected by |
| [`tom_secure_link/README.md`](../../../basics/tom_secure_link/README.md) | The Noise NK handshake and the key-slot envelope the tunnel and the built-in proof use |
