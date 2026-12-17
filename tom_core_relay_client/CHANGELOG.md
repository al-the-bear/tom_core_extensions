# Changelog

## 0.1.0

- **The relay's clients as a package of their own**, out of
  `tom_core_relay` 0.1.0's `client.dart`, so a client — a phone or desktop
  app — takes them without `tom_core_server` in its dependency closure:
  `TomRelayClient` (pairing, links, the mailbox), `TomRelayPacer`,
  `TomRelayTunnelHost`, `TomRelayTunnelDevice` and `TomRelayTunnelSession`,
  the recipient proof (`TomRelayRecipientProof`, `TomRelayHybridKeyProof`,
  the proof text functions) and the tunnel wire format, unchanged. Depends on
  `tom_secure_link`, `http` and `crypto` only.
- `tomRelayClientLog`: where the tunnel's ends report what they get past
  (`dart:developer`'s log unless replaced), in place of the kernel's logger.
