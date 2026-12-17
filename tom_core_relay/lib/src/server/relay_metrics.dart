// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's metrics in the kernel's registry (`TomMetrics.registry`),
/// served by the server's Prometheus scrape and OTLP push like every other
/// module's: what the relay carried, never whom or what.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'relay_state.dart';

/// The relay's instruments.
abstract final class TomRelayMetrics {
  /// Nameplates allocated.
  static TomCounter get nameplates => TomMetrics.registry.counter(
    'tom_relay_nameplates',
    help: 'Nameplates the relay allocated.',
  );

  /// Pairing and link connections joined, by `kind` (`pair`, `link`).
  static TomCounter get channels => TomMetrics.registry.counter(
    'tom_relay_channels',
    help: 'Pairing and link connections the relay joined, by kind.',
  );

  /// Mailbox items stored.
  static TomCounter get mailboxPuts => TomMetrics.registry.counter(
    'tom_relay_mailbox_puts',
    help: 'Mailbox items the relay stored.',
  );

  /// Mailbox bytes stored.
  static TomCounter get mailboxBytes => TomMetrics.registry.counter(
    'tom_relay_mailbox_bytes',
    help: 'Bytes of the mailbox items the relay stored.',
    unit: 'By',
  );

  /// Device connections to a server's tunnel (joined or refused).
  static TomCounter get tunnelStreams => TomMetrics.registry.counter(
    'tom_relay_tunnel_connections',
    help: 'Device connections to a server tunnel, joined or refused.',
  );

  /// The open nameplates, links and registered servers, by `kind`
  /// (`nameplates`, `links`, `tunnels`), as the last expiry run found them.
  static TomGauge get open => TomMetrics.registry.gauge(
    'tom_relay_open',
    help: 'Open nameplates, links and registered tunnel servers, by kind.',
  );

  /// Brings [open] up to date from [state].
  static void observe(TomRelayState state) {
    open
      ..set(state.rendezvous.openNameplates, {'kind': 'nameplates'})
      ..set(state.rendezvous.openLinks, {'kind': 'links'})
      ..set(state.tunnels.load.length, {'kind': 'tunnels'});
  }
}
