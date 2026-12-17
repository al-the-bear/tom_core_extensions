// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The `relay:` section: every default, the values read, and a value that
// cannot be read refused naming its key.
import 'package:test/test.dart';
import 'package:tom_core_relay/tom_core_relay.dart';

Matcher _refused(String key) =>
    throwsA(isA<TomRelayConfigException>().having((e) => e.key, 'key', key));

void main() {
  test('nothing configured: every default', () {
    final c = TomRelayConfig.fromMap(null);
    expect(c.mode, TomRelayMode.token);
    expect(c.tokens, isEmpty);
    expect(c.trustedProxies, ['127.0.0.1', '::1']);
    expect(c.itemBytes, 1024 * 1024);
    expect(c.blockDurations, const [
      Duration(hours: 24),
      Duration(hours: 48),
      Duration(days: 7),
    ]);
    expect(c.publicAuthority, isNull);
  });

  test('the values read', () {
    final c = TomRelayConfig.fromMap(const {
      'mode': 'open',
      'tokens': {'office': 'a-token-of-16-chars'},
      'deny': '10.0.0.0/8, 192.168.0.0/16',
      'publicUrl': 'https://relay.example:8443',
      'storage': '/var/lib/relay',
      'dos': {
        'perSecond': 20,
        'blockHours': [1, 2],
      },
      'tunnels': {'streamsPerServer': '8'},
      'mailbox': {'maxExpiryDays': 7},
    });
    expect(c.mode, TomRelayMode.open);
    expect(c.tokenName('a-token-of-16-chars'), 'office');
    expect(c.tokenName('another-token-0000'), isNull);
    expect(c.deny, ['10.0.0.0/8', '192.168.0.0/16']);
    expect(c.publicAuthority, 'relay.example:8443');
    expect(c.storageDirectory, '/var/lib/relay');
    expect(c.requestsPerSecond, 20);
    expect(c.blockDurations, const [Duration(hours: 1), Duration(hours: 2)]);
    expect(c.tunnelStreamsPerServer, 8);
    expect(c.maxExpiry, const Duration(days: 7));
    expect(c.withStorage('/tmp/x').storageDirectory, '/tmp/x');
    expect(c.withStorage('/tmp/x').tokens, c.tokens);
  });

  test('a value that cannot be read is refused, naming its key', () {
    expect(
      () => TomRelayConfig.fromMap(const {'mode': 'closed'}),
      _refused('mode'),
    );
    expect(
      () => TomRelayConfig.fromMap(const {
        'tokens': {'office': 'short'},
      }),
      _refused('tokens.office'),
    );
    expect(
      () => TomRelayConfig.fromMap(const {'tokens': 'x'}),
      _refused('tokens'),
    );
    expect(
      () => TomRelayConfig.fromMap(const {
        'dos': {'blockHours': <int>[]},
      }),
      _refused('dos.blockHours'),
    );
    expect(
      () => TomRelayConfig.fromMap(const {
        'pairing': {'minutes': 0},
      }),
      _refused('pairing.minutes'),
    );
    expect(
      () => TomRelayConfig.fromMap(const {'publicUrl': 'relay.example'}),
      _refused('publicUrl'),
    );
    expect(() => TomRelayConfig.fromMap(const {'link': 5}), _refused('link'));
    expect(() => TomRelayConfig.fromMap(const {'deny': 5}), _refused('deny'));
  });
}
