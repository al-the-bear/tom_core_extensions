/// The gate's rule, enforced as a rule: when the availability gate
/// shuts, the shell is given a value that says what to fix.
///
/// `unreachable` is the one error kind that closes the gate, and what reaches
/// the user is its reason. The transports give it as a value — an
/// `AgentSdkMessage`, the exception's `cause` — which tom_tool_installer_ui
/// words with the remedy (its tests hold the words); the message is that
/// value's developer form, for logs.
///
/// So the construction sites are FOUND, not listed: every
/// `LlmTransportException(LlmErrorKind.unreachable, …)` in `lib/` is
/// discovered by a source walk and must either pass a `cause:` or appear in
/// [_exempt] with its reason. The standalone transport raises through one
/// helper (`_failure`), which is held to the same rule; the count is asserted
/// as well, so a site the walk cannot see does not pass by being invisible.
///
///  spawns a stand-in server whose startup bound is 10 s.
@Timeout(Duration(seconds: 30))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_agentic/agent_sdk.dart';
import 'package:tom_llm/tom_llm.dart';

/// The sites that raise `unreachable` with no value, keyed by file and the
/// start of the message expression (whitespace collapsed), with the reason.
const _exempt = <String, String>{
  'session_manager.dart|message,':
      're-raises, for the availability gate in the main isolate, the failure '
      'a session isolate\'s transport already reported — the value did not '
      'cross the isolate boundary, only its developer form; the selector '
      'words such a loss as "not reachable"',
};

/// How many sites pass a value: the hosted transport's two (no server, not
/// connected), the channel's connect, the standalone transport's helper.
const _valueSites = 4;

class _Found {
  final String file;
  final String key;
  final String call;
  _Found(this.file, this.key, this.call);
}

String _flat(String s) => s
    .split('\n')
    .map((l) => l.replaceFirst(RegExp(r'^\s*//.*$'), ''))
    .join(' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

List<_Found> _discover() {
  final found = <_Found>[];
  for (final f in Directory(
    'lib',
  ).listSync(recursive: true).whereType<File>()) {
    if (!f.path.endsWith('.dart')) continue;
    final src = f.readAsStringSync();
    const marker = 'LlmErrorKind.unreachable,';
    var at = src.indexOf(marker);
    while (at >= 0) {
      // The kind is the constructor's first argument (or the helper's
      // default), but comments may sit between them — so: the nearest
      // constructor or helper before it, with no statement ending in between
      // (comments stripped before looking).
      final ctor = [
        src.lastIndexOf('LlmTransportException(', at),
        src.lastIndexOf('LlmTransportException _failure(', at),
      ].reduce((a, b) => a > b ? a : b);
      final between = ctor < 0
          ? ';'
          : src.substring(ctor, at).replaceAll(RegExp(r'//[^\n]*'), '');
      if (!between.contains(';')) {
        // The call, to the end of its statement.
        final end = src.indexOf(';', at);
        final call = _flat(src.substring(at + marker.length, end));
        final name = f.uri.pathSegments.last;
        final head = call.length > 40 ? call.substring(0, 40) : call;
        found.add(_Found(name, '$name|$head', call));
      }
      at = src.indexOf(marker, at + marker.length);
    }
  }
  return found;
}

void main() {
  group('every shut gate gives the shell a value', () {
    late final List<_Found> found = _discover();

    test('every unreachable construction site passes a cause, or is exempt '
        'with its reason', () {
      final bare = [
        for (final f in found)
          if (!f.call.contains('cause:') &&
              !_exempt.keys.any((k) => f.key.startsWith(k)))
            '${f.key}…',
      ];
      expect(
        bare,
        isEmpty,
        reason:
            'these raise `unreachable` — which closes the AI gate — with no '
            'value the shell can word. Pass an AgentSdkMessage as the cause, '
            'or exempt the site with its reason:\n${bare.join('\n')}',
      );
    });

    test('the count of sites is the count of classifications', () {
      expect(
        found,
        hasLength(_valueSites + _exempt.length),
        reason: 'found: ${found.map((f) => f.key).join('\n')}',
      );
      for (final key in _exempt.keys) {
        expect(
          found.where((f) => f.key.startsWith(key)),
          hasLength(1),
          reason: 'exemption "$key" matches no single site',
        );
      }
    });

    test('the standalone transport raises only through its helper, and every '
        'raise names a value', () {
      final src = File(
        'lib/src/agent_sdk/transport/standalone_transport.dart',
      ).readAsStringSync();
      expect(
        'LlmTransportException('.allMatches(src),
        hasLength(1),
        reason: 'one construction: the helper',
      );
      final calls = RegExp(r'_failure\(\s*([^\s,)]+)').allMatches(src);
      expect(calls, isNotEmpty);
      for (final call in calls) {
        expect(
          call.group(1),
          anyOf(
            startsWith('AgentSdkMessage('),
            startsWith('const'),
            startsWith('agentSdkNode'),
            isIn([
              'AgentSdkMessage',
              'installProblem',
              'nodeProblem',
              '_scriptNotFound',
            ]),
            startsWith('_closing'),
          ),
          reason: 'a raise whose cause is not a message: ${call.group(0)}',
        );
      }
    });

    test('every exemption says why', () {
      for (final reason in _exempt.values) {
        expect(reason.length, greaterThan(30));
      }
    });
  });

  group('the exempt crash still says what happened', () {
    test(
      'a server that dies before it is ready is reported with its '
      'last stderr lines, not just its exit code',
      () async {
        // The one exemption with a user-visible cause: only the child knows why
        // it died, so its own words go into the message. The interpreter is a
        // shell script — the version probe passes an answer it cannot parse —
        // that writes two lines and exits.
        final dir = Directory.systemTemp.createTempSync(
          'agent_sdk_unreachable',
        );
        addTearDown(() => dir.deleteSync(recursive: true));
        final script = File('${dir.path}/server.mjs')..writeAsStringSync('');
        final node = File('${dir.path}/fake-node')
          ..writeAsStringSync(
            '#!/bin/sh\n'
            'if [ "\$1" = "--version" ]; then echo "fake"; exit 0; fi\n'
            'echo "Error: Cannot find module \'@anthropic-ai/claude-agent-sdk\'" >&2\n'
            'echo "code: ERR_MODULE_NOT_FOUND" >&2\n'
            'exit 7\n',
          );
        Process.runSync('chmod', ['755', node.path]);
        final transport = StandaloneNodeAiTransport(
          node: llmNodeAt(node.path),
          serverScript: script.path,
          startupTimeout: const Duration(seconds: 10),
        );
        addTearDown(transport.close);

        final error = await transport.connect().then<Object?>(
          (_) => null,
          onError: (Object e) => e,
        );
        expect(error, isA<LlmTransportException>());
        final e = error! as LlmTransportException;
        expect(e.kind, LlmErrorKind.unreachable);
        expect((e.cause! as AgentSdkMessage).params['exitCode'], 7);
        expect(
          e.message,
          contains('Cannot find module'),
          reason: 'the cause, in the child\'s own words',
        );
        expect(e.message, contains('ERR_MODULE_NOT_FOUND'));
      },
      skip: Platform.isWindows
          ? 'a POSIX shell script stands in for node'
          : null,
    );

    // . The exit code and the child's stderr travel on different
    // pipes, and the exit can arrive first: under load, one full-suite run in
    // twenty reported "wrote nothing to stderr" for a child that had written
    // its cause, and a stress of this scenario lost the cause 4 times in 200.
    // Both tests below make the ordering deterministic with a grandchild that
    // inherits the stderr pipe, so the pipe outlives the child.

    Future<LlmTransportException> earlyExit(String body) async {
      final dir = Directory.systemTemp.createTempSync('agent_sdk_config');
      addTearDown(() => dir.deleteSync(recursive: true));
      final script = File('${dir.path}/server.mjs')..writeAsStringSync('');
      final node = File('${dir.path}/fake-node')
        ..writeAsStringSync(
          '#!/bin/sh\n'
          'if [ "\$1" = "--version" ]; then echo "fake"; exit 0; fi\n'
          '$body'
          'exit 7\n',
        );
      Process.runSync('chmod', ['755', node.path]);
      final transport = StandaloneNodeAiTransport(
        node: llmNodeAt(node.path),
        serverScript: script.path,
        startupTimeout: const Duration(seconds: 10),
      );
      addTearDown(transport.close);
      final error = await transport.connect().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      return error! as LlmTransportException;
    }

    test(
      'stderr that arrives after the exit code is still in the '
      'report',
      () async {
        final e = await earlyExit(
          '(sleep 0.3; echo "Error: late cause" >&2) &\n',
        );
        expect((e.cause! as AgentSdkMessage).params['exitCode'], 7);
        expect(
          e.message,
          contains('late cause'),
          reason: 'the report was composed before stderr had drained',
        );
      },
      skip: Platform.isWindows
          ? 'a POSIX shell script stands in for node'
          : null,
    );

    test(
      'a pipe held open by a grandchild delays the report by the '
      'bound, not indefinitely',
      () async {
        final watch = Stopwatch()..start();
        final e = await earlyExit(
          'echo "Error: early cause" >&2\n'
          '(sleep 15) &\n',
        );
        watch.stop();
        expect(e.message, contains('early cause'));
        expect(
          watch.elapsed,
          lessThan(
            StandaloneNodeAiTransport.stderrDrainBound +
                const Duration(seconds: 3),
          ),
          reason:
              'the report must not wait for a pipe the child no longer '
              'holds',
        );
      },
      skip: Platform.isWindows
          ? 'a POSIX shell script stands in for node'
          : null,
    );
  });
}
