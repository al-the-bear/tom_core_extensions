# tom_core_pkcs11

Published on pub.dev as [`tom_core_pkcs11` 0.2.0](https://pub.dev/packages/tom_core_pkcs11).

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and published on pub.dev.

PKCS #11 HSMs as key-encryption keys for Tom servers. A tenant whose key is
held by an HSM that cannot trust a workload identity reaches it with the
token's user PIN, which `tom_core_server`'s tenant key-encryption key keeps in
the tenant's own data source:

| What | Type |
| --- | --- |
| An AES key on an HSM's token as a key-encryption key, kind `pkcs11` | `TomPkcs11KeyEncryptionKey` |
| The minimal `dart:ffi` binding to a PKCS #11 module | `TomPkcs11Module`, `TomPkcs11Session` |
| A key imported onto a token, wrapped, for `TomTenantKeyGeneration` | `TomPkcs11KeyImporter` |
| A PKCS #11 call that failed, and the `CK_RV` codes named | `TomPkcs11Exception`, `TomPkcs11Codes` |

## Installation

```yaml
dependencies:
  tom_core_pkcs11: ^0.2.0
```

The HSM vendor's PKCS #11 library (or SoftHSM2's) is loaded at run time from
the path the key's settings name; nothing is bundled.

## Usage

Register the kind once at boot, then give a tenant a key on its HSM with the
PIN as its credential:

```dart
import 'package:tom_core_pkcs11/tom_core_pkcs11.dart';
import 'package:tom_core_server/tom_core_server.dart';

TomPkcs11KeyEncryptionKey.register();

await TomTenancy.current!.runFor('acme', () => keys.useTenantKeyEncryption(
  TomTenantKekReference(
    kind: 'pkcs11',
    id: 'acme-hsm',
    settings: {
      'module': '/opt/hsm/lib/libpkcs11.so',
      'tokenLabel': 'acme',
      'keyLabel': 'acme-kek',
    },
  ),
  credential: pin, // a TomProtectedValue, kept encrypted in the tenant's data source
));
```

From then on the tenant's keys open only while the HSM key decrypts its data
key: a key destroyed on the token, or a PIN it no longer takes, stops the
tenant (`tenant_kek.revoked`), and an HSM that does not answer is reported as
unreachable. `example/pkcs11_example.dart` wraps and unwraps a data key with
the kind's factory.

A key can be put onto the token the way it is put into a cloud key service,
wrapped so it never reaches the module in clear: a tenant key generated and
split into recovery shares, the key of an uploaded PKCS #8 or PKCS #12 file,
or a key recovered from its shares.

```dart
final importer = TomPkcs11KeyImporter(
  module: '/opt/hsm/lib/libpkcs11.so',
  tokenLabel: 'acme',
  pin: pin,
);
final generated = await TomTenantKeyGeneration.generate(importer, 'acme-kek');
```

## Further documentation

- [doc/pkcs11.md](doc/pkcs11.md) — how a data key is wrapped, importing a key, the settings,
  the PIN's handling, the failures and their statuses, provisioning a token,
  and the SoftHSM2 suite;
- [doc/api/api_summary_index.md](doc/api/api_summary_index.md) — the API.

## Status

Version **0.2.0**. `dart test` runs the settings and failure-mapping tests;
`tool/run_pkcs11_tests.sh` builds a Linux image with SoftHSM2 and runs the
`pkcs11`-tagged suite in it against a real module — wrap and unwrap, a wrong
PIN, a destroyed key, an unknown token, and a tenant signing through its HSM,
stopping when the key is destroyed, the emergency key standing in and the
return to the HSM; keys imported onto the token and checked against their
material — and fails when every test skipped.
