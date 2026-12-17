// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Starting and stopping a relay: the server's configuration (its `relay:`
/// section beside `tom_core_server`'s keys), the endpoints and `/health` /
/// `/ready` registered, the guard before every route, the rate limits and
/// authenticators installed, and the expiry job on the kernel's scheduler.
library;

import 'dart:async';
import 'dart:io';

import 'package:tom_core_server/tom_core_server.dart';

import 'package:tom_core_relay_client/tom_core_relay_client.dart';
import 'relay_authenticators.dart';
import 'relay_config.dart';
import 'relay_health.dart';
import 'relay_server.dart';
import 'relay_service.dart';
import 'relay_state.dart';
import 'tunnels.dart';

/// The relay's parsed settings of a [TomRelayServerConfiguration]: read
/// from its `relay:` section at first use, or set by a test or a program.
extension TomRelaySettings on TomRelayServerConfiguration {
  static final Expando<TomRelayConfig> _relay = Expando();

  /// The relay's settings (`relay:`).
  TomRelayConfig get relaySettings =>
      _relay[this] ??= TomRelayConfig.fromMap(relay);

  set relaySettings(TomRelayConfig settings) => _relay[this] = settings;
}

/// The expiry job's body.
final class _ExpireCommand extends TomCommand {
  _ExpireCommand(this.state);

  final TomRelayState state;

  @override
  Future<Object?> execute() async {
    await state.expire();
    return null;
  }
}

/// A running relay.
final class TomRelayApp {
  TomRelayApp._(this.state, this.server, this.http, this._scheduler);

  /// Starts a relay with [configuration] (reflection initialised by the
  /// caller, [tomRelayInitialize] called), the time read from [clock].
  ///
  /// The address blocks are kept in [blockStore] (in memory when none: a
  /// restart lifts them; give a `TomSqlAddressBlockStore` to keep them),
  /// the mailboxes in [mailboxStore] (the directory `mailbox` under the
  /// storage directory when none). Proofs are sealed by [proof], mailbox ids
  /// checked by [isRecipient], tunnel registrations decided by [registrar].
  static Future<TomRelayApp> start(
    TomRelayServerConfiguration configuration, {
    DateTime Function()? clock,
    TomAddressBlockStore? blockStore,
    TomBlobStore? mailboxStore,
    TomRelayRecipientProof proof = const TomRelayHybridKeyProof(),
    bool Function(String)? isRecipient,
    TomRelayTunnelRegistrar registrar = const TomRelayTokenTunnelRegistrar(),
  }) async {
    final settings = configuration.relaySettings;
    final state = TomRelayState(
      settings,
      clock: clock,
      blockStore: blockStore,
      mailboxStore: mailboxStore,
      proof: proof,
      isRecipient: isRecipient,
      registrar: registrar,
    );
    // The denial-of-service rules, address filters and blocks: tom_core's
    // rate limiting, which the server applies (the address guard outermost).
    TomRateLimits.install(state.limits);
    TomBean.withType<TomRelayServer>(TomRelayServer(state));
    TomBean.withType<TomHealthServer>(TomHealthServer());
    TomHealthServer.installReadinessAnalyzer(TomRelayReadiness(state));
    configuration.authenticationMiddleware = state.guardMiddleware();
    // Every relay endpoint declares its access (a role, or public by
    // design); anything the framework would mount without a declaration
    // stays closed (the guard answers 404 for it besides).
    TomResourceKeyProtection.globalSettingProtectionDefault = true;
    TomRequestAuthenticators.install(tomRelayAuthenticators(state));
    if (settings.mode == TomRelayMode.token && settings.tokens.isEmpty) {
      tomLog.warn(
        'relay: token mode without instance tokens: every mailbox put, link '
        'and tunnel registration is refused. Set relay.tokens (one token per '
        'team or user), or relay.mode: open.',
      );
    }
    final scheduler = TomScheduler(
      store: TomMemoryJobStore(),
      dispatcher: const TomInlineJobDispatcher(),
      ownerId: 'tom_relay',
    );
    scheduler.register(
      TomJobDefinition(
        name: 'relay.expire',
        schedule: TomIntervalSchedule(settings.expiryInterval),
        body: (_) => _ExpireCommand(state),
      ),
    );
    await scheduler.start();
    final server = TomServer(configuration);
    final HttpServer http;
    try {
      http = await server.start();
    } on Object {
      await scheduler.close();
      TomRateLimits.reset();
      TomRequestAuthenticators.reset();
      TomHealthServer.resetHealthChecks();
      rethrow;
    }
    tomLog.info(
      'relay: listening on port ${http.port} (${settings.mode.name} mode, '
      '${settings.tokens.length} instance tokens)',
    );
    return TomRelayApp._(state, server, http, scheduler);
  }

  /// What it holds.
  final TomRelayState state;

  /// The `tom_core_server` server.
  final TomServer server;

  /// The bound socket.
  final HttpServer http;

  final TomScheduler _scheduler;

  /// The port it listens on.
  int get port => http.port;

  /// Stops it: the channels and tunnels closed, the socket closed, the
  /// framework's registries reset.
  Future<void> stop() async {
    await _scheduler.close();
    TomRequestAuthenticators.reset();
    await state.close();
    await http.close(force: true);
    TomRateLimits.reset();
    TomHealthServer.resetHealthChecks();
  }
}

/// The relay's environment, the root of its one-level hierarchy.
const TomEnvironment tomRelayEnvironment = TomEnvironment('prod');

/// Sets the platform and the runtime environment up (once per process,
/// after `initializeReflection()`), and installs the configuration file
/// [configFile] (null: none) as the server's configuration resources.
void tomRelayInitialize({String? configFile}) {
  TomPlatformUtils.setCurrentPlatform(standalonePlatformUtils);
  TomRuntime.addEnvironment(tomRelayEnvironment);
  TomRuntime.setRootEnvironment(tomRelayEnvironment);
  TomRuntime.setCurrentEnvironment('prod', 'prod');
  TomRuntime.getCurrentEnvironment().initialize();
  TomRuntime.initializePlatform();
  final resources = <String, dynamic>{};
  if (configFile != null) {
    final file = File(configFile);
    if (!file.existsSync()) {
      throw StateError(
        'relay: the configuration file ${file.absolute.path} does not exist',
      );
    }
    mergeMapsOneSided(resources, TomYaml.loadYamlFile(configFile));
  }
  TomServerConfigResourceProvider.setServerConfigProvider(
    TomServerConfigResourceProvider.from(resources),
  );
}

/// The configuration file [args] name (`config=<path>`), else the
/// environment's `TOM_RELAY_CONFIG`, else `relay.yaml` when it exists.
String? tomRelayConfigFile(List<String> args) {
  for (final a in args) {
    if (a.startsWith('config=')) return a.substring('config='.length);
  }
  final env = Platform.environment['TOM_RELAY_CONFIG'];
  if (env != null && env.isNotEmpty) return env;
  return File('relay.yaml').existsSync() ? 'relay.yaml' : null;
}
