// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A relay for Tom servers and their clients, on `tom_core_server`: the
/// WebSocket rendezvous (pairing under a nameplate and ticket, links under a
/// link id), the store-and-forward mailbox with the recipient's proof, and
/// the reverse tunnel of servers behind NAT. Start one with
/// `TomRelayApp.start`; the clients are package `tom_core_relay_client`.
library;

// What the server shares with its clients — the recipient proof interface,
// the built-in proof and the tunnel's wire format — is the client package's;
// re-exported so a server names it through this barrel.
// not-exported: client.dart — the deprecated re-export of
// tom_core_relay_client, a library of its own.
export 'package:tom_core_relay_client/tom_core_relay_client.dart'
    show
        TomRelayClaimRefused,
        TomRelayHybridKeyProof,
        TomRelayRecipientProof,
        tomRelayAuthority,
        tomRelayProofText,
        tomRelayProofToken,
        tomRelayTunnelClose,
        tomRelayTunnelData,
        tomRelayTunnelDemux,
        tomRelayTunnelMux,
        tomRelayTunnelNotRegistered,
        tomRelayTunnelOpen,
        tomRelayTunnelRefused,
        tomRelayTunnelRegisterOp,
        tomRelayTunnelServerOp,
        tomRelayTunnelTooMany;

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
