// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The clients of a `tom_core_relay` relay, without the server — no
/// `tom_core_server` in this package's closure: pairing,
/// links and the mailbox (`TomRelayClient`), paced under the relay's
/// per-address limits (`TomRelayPacer`); the reverse tunnel's device side
/// (`TomRelayTunnelDevice`) and server side (`TomRelayTunnelHost`) with the
/// end-to-end stream (`TomRelayTunnelSession`); and the recipient's proof
/// (`TomRelayRecipientKey`, `TomRelayHybridRecipientKey`).
library;

export 'src/recipient_proof.dart';
export 'src/relay_client.dart';
export 'src/relay_pacer.dart';
export 'src/tunnel_clients.dart';
export 'src/tunnel_session.dart';
export 'src/tunnel_wire.dart';
