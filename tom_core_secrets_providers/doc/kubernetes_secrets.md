# Kubernetes Secrets

`kubernetes.dart`'s `TomKubernetesSecretsProvider` reads Secrets of a cluster —
through the API server, or from a Secret mounted into the pod as files — and,
through the API server, writes them ([writing_secrets.md](writing_secrets.md)).

## The reference

```text
secret:kubernetes:[<namespace>/]<name>[#<key>]
```

A Secret is a map of keys: `#<key>` picks one. A Secret whose only key is
`value` answers it as the secret itself (`secret:kubernetes:token`). A path
without a namespace is in the provider's `namespace`. The version is the
Secret's `resourceVersion`. A key that is not UTF-8 text is refused
(`secrets.kubernetes.binary_not_text`).

## Through the API server

```dart
import 'package:http/http.dart' as http;
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/kubernetes.dart';

void registerInPod() {
  // The API server from KUBERNETES_SERVICE_HOST / _PORT, the token, namespace
  // and certificate authority of the mounted service account.
  TomSecrets.register(TomKubernetesSecretsProvider.inCluster());
}

void registerElsewhere(String token, http.Client clientTrustingTheClusterCa) {
  // Any API server and token source.
  TomSecrets.register(TomKubernetesSecretsProvider(
    apiServer: Uri.parse('https://cluster.example:6443/'),
    token: () async => token,
    namespace: 'tsm',
    httpClient: clientTrustingTheClusterCa,
  ));
}
```

The token is read again for every request — a projected service-account token
rotates. The service account needs `get` on Secrets to read; to write, also
`create`, `update`, `delete` and `list` (a Role in the namespace, bound to it).

### Annotations

`putSecret` takes `annotations` beside the labels — values a label cannot hold,
such as a reference with slashes or a version longer than 63:

```dart
await provider.putSecret(
  'db-main',
  {'password': password},
  labels: {'app': 'billing'},
  annotations: {
    'tom-secrets-manager/reference': 'local:[env:prod]fleet/Db/Main#password',
    'tom-secrets-manager/version': '2026-12-25T08:00:00Z r2',
  },
);
```

A key is a label key (an optional DNS prefix and `/`, a name of at most 63);
the value is any text, the object's annotations together at most 256 KiB
(`annotationsLimit`). The provider records the keys it wrote in the annotation
`tom-writer/annotations` (`annotationsRecord`): the next put replaces exactly
those — a key it no longer gives is removed — and keeps every annotation
anyone else wrote. A put without annotations, when none were written before,
leaves the Secret's annotations as they are. `listSecrets` answers each
Secret's annotations (`TomSecretListing.annotations`, the record left out), so
a reader sees the version without reading the Secret.

`putSecret`'s `annotations` belongs to this provider; the
`TomWritableSecretsProvider` interface has none.

### Values that are bytes

A Secret's data is bytes. `putSecret` writes a `String` or a map of text
fields as their UTF-8, and a `List<int>` or a `Map<String, List<int>>` as the
bytes they hold — a keystore that is no text needs no encoding of its own:

```dart
await provider.putSecret(
  'tls',
  {'keystore.p12': await File('server.p12').readAsBytes(),
   'password': utf8.encode(keystorePassword)},
  labels: {'app': 'billing'},
);
```

A single `List<int>` goes under the key `value`. Reading a key that is not
UTF-8 as a configuration value is refused (`secrets.kubernetes.binary_not_text`);
a pod reads such a key from the mounted file.

## From mounted files

```dart
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/kubernetes.dart';

void registerMounted() {
  TomSecrets.register(TomKubernetesSecretsProvider.mounted('/etc/secrets'));
}
```

A Secret mounted as a volume at `/etc/secrets/<name>` (one file per key) reads
as `secret:kubernetes:<name>`; the kubelet's `..data` and timestamped folders
beside the keys are left out. No API access is needed. This provider is
read-only: a write or a listing is `secrets.write.unsupported`.

## Error keys

| Key | When |
| --- | --- |
| `secrets.kubernetes.config.not_in_cluster` | `inCluster` without `KUBERNETES_SERVICE_HOST`. |
| `secrets.kubernetes.binary_not_text` | A key that is not UTF-8 text. |
| `secrets.fetch.not_found` | No such Secret (or nothing mounted at the path). |
| `secrets.fetch.failed` | Anything else a read fails with, a refusal included. |

Writing adds the `secrets.write.*` keys ([writing_secrets.md](writing_secrets.md#failures)).

## Verification

`test/kubernetes/kubernetes_secrets_provider_test.dart`, against a fake API
server: a Secret read by key and as a single value, created and replaced with
labels (other metadata kept), annotations written, replaced (the provider's
own) and kept (everyone else's) and listed, names, labels and annotation keys
refused before sending, annotations over 256 KiB refused, listing
by label selector over pages, delete, refusal without permission, the
in-cluster setup reading the namespace and the rotating token from a service
account folder — and a mounted Secret laid out as the kubelet lays it out,
read-only.
