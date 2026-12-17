// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A relay for Tom servers and their clients, on `tom_core_server`: the
/// WebSocket rendezvous (pairing under a nameplate and ticket, links under a
/// link id), the store-and-forward mailbox with the recipient's proof, and
/// the reverse tunnel of servers behind NAT. Start one with
/// `TomRelayApp.start`; the clients are `package:tom_core_relay/client.dart`.
library;

export 'src/recipient_proof.dart';
export 'src/server/mailbox.dart';
export 'src/server/recipient_proofs.dart';
export 'src/server/relay_app.dart';
export 'src/server/relay_authenticators.dart';
export 'src/server/relay_config.dart';
export 'src/server/relay_health.dart';
export 'src/server/relay_limits.dart';
export 'src/server/relay_metrics.dart';
export 'src/server/relay_server.dart';
export 'src/server/relay_service.dart';
export 'src/server/relay_state.dart';
export 'src/server/rendezvous.dart';
export 'src/server/tunnels.dart';
export 'src/tunnel_wire.dart';
