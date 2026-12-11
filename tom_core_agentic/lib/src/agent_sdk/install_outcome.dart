/// The installer's result as the transport reports it. The installer itself
/// (`AgentSdkServerInstaller`) is tom_tool_installer's: the one install
/// package for external tools.
library;

import 'package:tom_tool_installer/agent_sdk.dart';

import 'transport/transport.dart';

/// The `AgentSdkInstallOutcome` a transport reports for [result].
AgentSdkInstallOutcome agentSdkInstallOutcomeOf(
  AgentSdkServerInstallResult result,
) => result.ok
    ? const AgentSdkInstallOutcome.succeeded()
    : AgentSdkInstallOutcome.failed(result.failure!);
