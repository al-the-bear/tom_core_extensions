// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's clients, now package `tom_core_relay_client`, which a
/// client-only program takes without `tom_core_server` in its closure. This
/// library re-exports it for programs that imported it from here.
@Deprecated(
  'Import package:tom_core_relay_client/tom_core_relay_client.dart; this '
  'library goes in the next major version.',
)
library;

export 'package:tom_core_relay_client/tom_core_relay_client.dart';
