/// The Agent SDK is installed by the user, not shipped.
///
/// A build carries the AI server's three source files and no `node_modules`;
/// the app installs Anthropic's Claude Agent SDK into its own data folder when
/// the user presses Install in the availability notice. Under test:
///
///  - **the build** carries exactly the source and nothing of the SDK, and the
///  release gate refuses a build that carries either too little or too much;
///  - **the gate** reports `notInstalled` as its own kind, distinct from a
///  missing Node and from an unanswered server, with the explanation link;
///  - **the installer** runs `npm ci --omit=dev` into the target with the
///  probed Node first on `PATH`, checks the tree before calling it
///  installed, and leaves the previous state untouched when anything fails;
///  - **the platform choice** never ends in "no CLI": a Node the locked SDK
///  ships nothing for is refused before anything is downloaded.
///
/// The installer is driven through an injected command runner, because `npm
/// ci` needs a registry and a network. The real install is
/// `_packaging_test.dart`'s last group, against
/// `AGENT_SDK_APP_DATA`.
///
/// **Deadline.** The gate tests probe a stand-in executable (a child process,
/// a few seconds at most), so the file states its own bound (seam
/// TEST-DEADLINE).
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_llm/tom_llm.dart';

import 'support/stand_in.dart';
import 'support/sessions.dart';

final String _sep = Platform.pathSeparator;

const _absentNode = '/nonexistent/agent_sdk/node-that-is-not-installed';

Directory _tempDir(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

/// Every platform suffix the Agent SDK 0.3.286 ships a CLI package for.
const _sdk0_3_286 = {
  'darwin-arm64',
  'darwin-x64',
  'linux-arm64',
  'linux-arm64-musl',
  'linux-x64',
  'linux-x64-musl',
  'win32-arm64',
  'win32-x64',
};

/// A lockfile that locks the SDK with [platforms] as its CLI packages.
String _lockfile({
  Set<String> platforms = _sdk0_3_286,
  String version = '0.3.286',
}) => jsonEncode({
  'name': 'agent-sdk-server',
  'lockfileVersion': 3,
  'packages': {
    '': {
      'dependencies': {'@anthropic-ai/claude-agent-sdk': '^$version'},
    },
    'node_modules/@anthropic-ai/claude-agent-sdk': {
      'version': version,
      'optionalDependencies': {
        for (final p in platforms) '@anthropic-ai/claude-agent-sdk-$p': version,
      },
    },
  },
});

/// A server source folder: the three files a build carries.
String _source({String? lockfile}) {
  final dir = _tempDir('agent_sdk_source').path;
  File('$dir$_sep$agentSdkServerScriptName').writeAsStringSync('// server');
  File('$dir${_sep}package.json').writeAsStringSync('{"name":"server"}');
  File(
    '$dir$_sep$agentSdkServerLockfileName',
  ).writeAsStringSync(lockfile ?? _lockfile());
  return dir;
}

/// Writes what `npm ci` would leave for a Node on [platform] into [dir].
void _writeInstalledTree(String dir, String platform, {bool withCli = true}) {
  final modules = '$dir${_sep}node_modules';
  final scope = '$modules$_sep@anthropic-ai';
  final sdk = '$scope${_sep}claude-agent-sdk';
  Directory(sdk).createSync(recursive: true);
  File('$sdk${_sep}package.json').writeAsStringSync(
    jsonEncode({
      'name': '@anthropic-ai/claude-agent-sdk',
      'main': 'sdk.mjs',
      'peerDependencies': {'@anthropic-ai/sdk': '>=0.93.0', 'zod': '^4.0.0'},
    }),
  );
  File('$sdk${_sep}sdk.mjs').writeAsStringSync('// entry');
  for (final peer in ['$scope${_sep}sdk', '$modules${_sep}zod']) {
    Directory(peer).createSync(recursive: true);
    File('$peer${_sep}package.json').writeAsStringSync('{}');
  }
  if (!withCli) return;
  final cliDir = '$scope${_sep}claude-agent-sdk-$platform';
  Directory(cliDir).createSync(recursive: true);
  final cli = File(
    '$cliDir$_sep${platform.startsWith('win32-') ? 'claude.exe' : 'claude'}',
  )..writeAsStringSync('#!/bin/sh');
  if (!Platform.isWindows) {
    Process.runSync('chmod', ['+x', cli.path], runInShell: false);
  }
}

/// One command the installer ran.
typedef _Call = ({
  String executable,
  List<String> arguments,
  String workingDirectory,
  Map<String, String> environment,
});

/// Stands in for both `node -p …` and `npm ci`: answers the probe with a
/// stated runtime, and "installs" by writing the tree npm would.
class _FakeCommands {
  final String nodeVersion = '22.22.3';
  final String platform = 'darwin';
  final String arch = 'arm64';
  final String execPath = '/opt/agent-sdk-test-node/bin/node';
  final int npmExit = 0;
  final bool writeCli = true;
  final bool nodeStartFails = false;
  final calls = <_Call>[];

  bool get ranNpm => calls.any((c) => c.arguments.contains('ci'));

  Future<int> call(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required Map<String, String> environment,
    required void Function(String line) onOutput,
  }) async {
    calls.add((
      executable: executable,
      arguments: arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    ));
    if (arguments.contains('-p')) {
      if (nodeStartFails) {
        throw ProcessException(executable, arguments, 'not found', 2);
      }
      for (final line in [nodeVersion, platform, arch, execPath]) {
        onOutput(line);
      }
      return 0;
    }
    if (npmExit != 0) {
      onOutput('npm ERR! code ECONNREFUSED');
      return npmExit;
    }
    _writeInstalledTree(workingDirectory, '$platform-$arch', withCli: writeCli);
    onOutput('added 103 packages in 6s');
    return 0;
  }
}

AgentSdkServerInstaller _installer({
  required String source,
  required String installDir,
  required _FakeCommands commands,
}) => AgentSdkServerInstaller(
  sourceDir: source,
  installDir: installDir,
  runCommand: commands.call,
);

/// The installer's Node, as the transport would hand it over: a path the
/// caller vouches for, probed through the fake runner like any other.
const _node = LlmNodeResolution.explicit('node');

/// A transport whose install the test controls, for the selector's half.
class _InstallableTransport implements AgentSdkInstallableTransport {
  /// Lives only where it was made: its state is the test's.
  @override
  AgentSdkServerTransport Function()? get sessionCopy => null;

  bool installed = false;
  int installs = 0;
  Completer<void>? hold;

  @override
  String get id => 'installable';

  @override
  LlmCapabilities get capabilities => const LlmCapabilities(
    canComplete: true,
    canEmbed: false,
    canUseTools: false,
    maxContextTokens: 1000,
  );

  bool _connected = false;

  @override
  bool get isConnected => _connected;

  @override
  AgentSdkUnavailableKind? get unavailableKind =>
      installed ? null : AgentSdkUnavailableKind.notInstalled;

  @override
  String? get unavailableReason => installed ? null : '$unavailableCause';

  @override
  AgentSdkMessage? get unavailableCause => installed
      ? null
      : const AgentSdkMessage(AgentSdkMessageCode.serverNotInstalled, {
          'url': agentSdkInstallExplanationUrl,
        });

  @override
  String? get selectionNotice => null;

  @override
  AgentSdkMessage? get selectionCause => null;

  @override
  Future<bool> probe() async => installed;

  @override
  Future<void> connect() async => _connected = true;

  @override
  Stream<AgentSdkCompletionEvent> complete(AgentSdkCompletionRequest request) =>
      Stream.value(const AgentSdkTrailed(LlmTextDelta('ok')));

  @override
  Future<void> close() async => _connected = false;

  @override
  Future<AgentSdkInstallOutcome> install({
    void Function(AgentSdkMessage step)? onProgress,
  }) async {
    installs++;
    onProgress?.call(
      const AgentSdkMessage(AgentSdkMessageCode.checkingInstall),
    );
    await hold?.future;
    installed = true;
    return const AgentSdkInstallOutcome.succeeded();
  }
}

void main() {
  group('the build carries the source and nothing of the SDK', () {
    test('the repository\'s own server source stages into a '
        'shippable build', () {
      final source = Directory('node');
      expect(
        File('node$_sep$agentSdkServerLockfileName').existsSync(),
        isTrue,
        reason: 'run from tom_core_agentic; the tracked source is the input',
      );
      final dest = '${_tempDir('agent_sdk_build').path}${_sep}ai';
      stageAgentSdkServer(nodeSourceDir: source.path, destination: dest);
      final result = verifyAgentSdkServerSource(sourceDir: dest);
      expect(result.problems, isEmpty, reason: result.toString());
    });
  });

  group('the gate says "not installed", and links the explanation', () {
    test('an empty app-data folder is notInstalled, distinct '
        'from no Node, and the reason carries the link', () async {
      final appData = _tempDir('agent_sdk_app_data').path;
      final transport = StandaloneNodeAiTransport(
        // A runnable stand-in: Node is fine, only the install is missing.
        node: llmNodeAt(standInExecutable),
        installer: AgentSdkServerInstaller(
          sourceDir: _source(),
          installDir: AgentSdkServerInstaller.installDirFor(appData),
        ),
      );
      addTearDown(transport.close);

      expect(await transport.probe(), isFalse);
      expect(transport.unavailableKind, AgentSdkUnavailableKind.notInstalled);
      const notInstalled = AgentSdkMessage(
        AgentSdkMessageCode.serverNotInstalled,
        {'url': agentSdkInstallExplanationUrl},
      );
      expect(transport.unavailableCause, notInstalled);
      // The String reason, for logs, is the value's developer form.
      expect(transport.unavailableReason, notInstalled.toString());
      expect(
        transport.serverScript,
        '$appData$_sep$agentSdkServerPayloadDir$_sep'
        '$agentSdkServerScriptName',
      );

      // And `connect`, forced anyway, says the same thing instead of
      // starting a script whose import of the SDK cannot resolve.
      await expectLater(
        transport.connect(),
        throwsA(
          isA<LlmTransportException>()
              .having((e) => e.kind, 'kind', LlmErrorKind.unreachable)
              .having((e) => e.cause, 'cause', notInstalled),
        ),
      );
    });

    test('the selector reports the kind, offers the install, '
        'and the notice carries the link', () async {
      final appData = _tempDir('agent_sdk_app_data').path;
      final selector = AgentSdkTransportSelector([
        StandaloneNodeAiTransport(
          node: llmNodeAt(standInExecutable),
          installer: AgentSdkServerInstaller(
            sourceDir: _source(),
            installDir: AgentSdkServerInstaller.installDirFor(appData),
          ),
        ),
      ]);
      final notices = <AgentSdkNotice>[];
      selector.notices.listen(notices.add);
      addTearDown(selector.dispose);

      await selector.initialize();
      await pumpEventQueue();

      expect(selector.isAvailable, isFalse);
      expect(selector.unavailableKind, AgentSdkUnavailableKind.notInstalled);
      expect(selector.needsInstall, isTrue);
      expect(notices.single.message, contains(agentSdkInstallExplanationUrl));
      final provider = AgentSdkSessionProvider(
        sessions: testSessions(inProcess: true),
        selector: selector,
        toolServerName: 'tools',
      );
      expect(
        provider.unavailableReason,
        contains(agentSdkInstallExplanationUrl),
      );
      // The shell words the value: the transport and the message it recorded.
      expect(
        provider.unavailability,
        const LlmUnavailability([
          LlmUnavailableTransport(
            transportId: 'standalone-node',
            cause: AgentSdkMessage(AgentSdkMessageCode.serverNotInstalled, {
              'url': agentSdkInstallExplanationUrl,
            }),
          ),
        ]),
      );
    });

    test('with no Node it is noRuntime — and no Install is '
        'offered, because an install needs Node', () async {
      final appData = _tempDir('agent_sdk_app_data').path;
      final selector = AgentSdkTransportSelector([
        StandaloneNodeAiTransport(
          node: llmNodeAt(_absentNode),
          installer: AgentSdkServerInstaller(
            sourceDir: _source(),
            installDir: AgentSdkServerInstaller.installDirFor(appData),
          ),
        ),
      ]);
      addTearDown(selector.dispose);

      await selector.initialize();

      expect(selector.unavailableKind, AgentSdkUnavailableKind.noRuntime);
      expect(selector.needsInstall, isFalse);
      final failure = selector.unavailability!.failures.single;
      expect(
        (failure.cause! as AgentSdkMessage).code,
        AgentSdkMessageCode.nodeNotRunnable,
      );
      expect(selector.unavailableReason, contains(_absentNode));
    });

    test('a build that wired nothing is notConfigured', () async {
      final selector = AgentSdkTransportSelector(const []);
      addTearDown(selector.dispose);
      await selector.initialize();
      expect(selector.unavailableKind, AgentSdkUnavailableKind.notConfigured);
      expect(selector.needsInstall, isFalse);
      expect(selector.unavailability, isNull);
    });

    test('selector.install installs, then retries — one action '
        'opens the gate; a second install while one runs is refused', () async {
      final transport = _InstallableTransport();
      final selector = AgentSdkTransportSelector([transport]);
      addTearDown(selector.dispose);
      await selector.initialize();
      expect(selector.needsInstall, isTrue);

      transport.hold = Completer<void>();
      final lines = <AgentSdkMessage>[];
      final first = selector.install(onProgress: lines.add);
      final second = await selector.install();
      expect(second.ok, isFalse);
      expect(
        second.failure,
        const AgentSdkMessage(AgentSdkMessageCode.installRunning),
      );
      transport.hold!.complete();
      final outcome = await first;

      expect(outcome.ok, isTrue);
      expect(transport.installs, 1);
      expect(lines, [
        const AgentSdkMessage(AgentSdkMessageCode.checkingInstall),
      ]);
      expect(selector.isAvailable, isTrue);
      expect(selector.unavailability, isNull);
      expect(selector.unavailableKind, isNull);
      expect(selector.needsInstall, isFalse);
    });
  });

  group('the installer', () {
    test('runs `npm ci --omit=dev` in a staging folder with the '
        'probed Node first on PATH, then the transport resolves it', () async {
      final appData = _tempDir('agent_sdk_app_data').path;
      final installDir = AgentSdkServerInstaller.installDirFor(appData);
      final commands = _FakeCommands();
      final source = _source();
      final installer = _installer(
        source: source,
        installDir: installDir,
        commands: commands,
      );
      expect(installer.state, AgentSdkServerInstallState.notInstalled);

      final progress = <AgentSdkMessage>[];
      final result = await installer.install(
        node: _node,
        onProgress: progress.add,
      );

      expect(result.ok, isTrue, reason: '$result');
      expect(result.platform, 'darwin-arm64');
      expect(result.sdkVersion, '0.3.286');
      expect(result.verification?.ok, isTrue);

      final npm = commands.calls.singleWhere((c) => c.arguments.contains('ci'));
      expect(npm.arguments, containsAllInOrder(['ci', '--omit=dev']));
      expect(npm.workingDirectory, '$installDir.installing');
      expect(
        npm.environment['PATH'],
        startsWith(File(commands.execPath).parent.path),
        reason: 'npm and the SDK spawn `node` by name; it must be this one',
      );
      expect(
        progress,
        contains(
          const AgentSdkMessage(AgentSdkMessageCode.npmOutput, {
            'line': 'added 103 packages in 6s',
          }),
        ),
      );

      expect(installer.state, AgentSdkServerInstallState.installed);
      expect(Directory('$installDir.installing').existsSync(), isFalse);
      final marker =
          jsonDecode(
                File(
                  '$installDir$_sep$agentSdkInstallMarkerName',
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      expect(marker['platform'], 'darwin-arm64');

      // After the install, the transport sees a server and the post-install
      // check passes on the tree where it now lives.
      final transport = StandaloneNodeAiTransport(
        node: llmNodeAt(standInExecutable),
        installer: installer,
      );
      addTearDown(transport.close);
      expect(
        await transport.probe(),
        isTrue,
        reason: '${transport.unavailableReason}',
      );
      expect(transport.unavailableKind, isNull);
      expect(
        verifyAgentSdkPayloadFor(
          payloadDir: installDir,
          expectedPlatform: 'darwin-arm64',
        ).ok,
        isTrue,
      );
    });

    test('an app update that moved the lockfile makes the install '
        'outdated, and the gate says so', () async {
      final appData = _tempDir('agent_sdk_app_data').path;
      final installDir = AgentSdkServerInstaller.installDirFor(appData);
      final source = _source();
      final installer = _installer(
        source: source,
        installDir: installDir,
        commands: _FakeCommands(),
      );
      expect((await installer.install(node: _node)).ok, isTrue);

      File(
        '$source$_sep$agentSdkServerLockfileName',
      ).writeAsStringSync(_lockfile(version: '0.3.300'));
      expect(installer.state, AgentSdkServerInstallState.outdated);

      final transport = StandaloneNodeAiTransport(
        node: llmNodeAt(standInExecutable),
        installer: installer,
      );
      addTearDown(transport.close);
      expect(await transport.probe(), isFalse);
      expect(transport.unavailableKind, AgentSdkUnavailableKind.notInstalled);
      expect(
        transport.unavailableCause,
        const AgentSdkMessage(AgentSdkMessageCode.serverOutdated, {
          'url': agentSdkInstallExplanationUrl,
        }),
      );
    });
  });

  group('the shipped lockfile and the installer\'s descriptor', () {
    test('the locked SDK ships a CLI for every platform the app '
        'is built for, Windows on ARM included', () {
      final lock = agentSdkInLockfile(
        File('node$_sep$agentSdkServerLockfileName').readAsStringSync(),
      );
      expect(lock, isNotNull);
      for (final (os, arch) in [
        ('darwin', 'arm64'),
        ('darwin', 'x64'),
        ('linux', 'arm64'),
        ('linux', 'x64'),
        ('win32', 'arm64'),
        ('win32', 'x64'),
      ]) {
        final choice = chooseAgentSdkPlatform(
          nodePlatform: os,
          nodeArch: arch,
          shipped: lock!.platforms,
          sdkVersion: lock.version,
        );
        expect(choice.platform, '$os-$arch', reason: '${choice.refusal}');
      }
    });

    test('the descriptor names the version the shipped lockfile locks', () {
      final lock = agentSdkInLockfile(
        File('node$_sep$agentSdkServerLockfileName').readAsStringSync(),
      );
      expect(lock, isNotNull);
      expect(lock!.version, kAgentSdkVersion);
      expect(agentSdkInstallable.version, kAgentSdkVersion);
    });
  });
}
