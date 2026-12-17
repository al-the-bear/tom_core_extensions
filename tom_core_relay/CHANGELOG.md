# Changelog

## 0.1.0

### Added

- **The relay server** (`package:tom_core_relay/tom_core_relay.dart`) on
  `tom_core_server`: `TomRelayApp.start` with `TomRelayServerConfiguration` and
  the `relay:` section (`TomRelayConfig`), the annotated `TomRelayService` with
  its implementation `TomRelayServer` and the package's reflection segment.
- **Rendezvous** (`TomRelayRendezvous`): pairings under a nameplate and join
  ticket, links under a link id, frames kept while a side is missing, one `404`
  for every wrong case, the keepalive text frame `ping`.
- **Mailbox** (`TomRelayMailbox`) on a `TomBlobStore` with expiry and limits
  per recipient and per sender; the recipient's proof (`TomRelayProofs`) with a
  pluggable `TomRelayRecipientProof` and the built-in `TomRelayHybridKeyProof`
  (an X-Wing key, a key-slot envelope).
- **Reverse tunnel** (`TomRelayTunnels`): a server's registration decided by a
  `TomRelayTunnelRegistrar` (built in: `TomRelayTokenTunnelRegistrar`), device
  streams multiplexed on the server's WebSocket.
- **Limits and blocks** through `tom_core_server`'s rate limiting
  (`tomRelayRateLimits`, `tomRelayLimits`, `tomRelayConnectionLimits`); the
  instance-token and recipient-proof authenticators; `/ready`
  (`TomRelayReadiness`) and metrics (`TomRelayMetrics`).
- **The clients** (`package:tom_core_relay/client.dart`): `TomRelayClient`
  (pairing, links, the mailbox with the proof), `TomRelayPacer`,
  `TomRelayTunnelHost` and `TomRelayTunnelDevice` with the end-to-end
  `TomRelayTunnelSession` (Noise NK, X25519 + ML-KEM-768, tom_secure_link).
- The wire is the Tom Secrets Manager relay's: its clients work against this
  relay with its proof and registrar given.
