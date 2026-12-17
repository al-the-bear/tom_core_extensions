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
| --- | ---- |
| `secrets.kubernetes.config.not_in_cluster` | `inCluster` without `KUBERNETES_SERVICE_HOST`. |
| `secrets.kubernetes.binary_not_text` | A key that is not UTF-8 text. |
| `secrets.fetch.not_found` | No such Secret (or nothing mounted at the path). |
| `secrets.fetch.failed` | Anything else a read fails with, a refusal included. |

Writing adds the `secrets.write.*` keys ([writing_secrets.md](writing_secrets.md#failures)).

## Verification

`test/kubernetes/kubernetes_secrets_provider_test.dart`, against a fake API
server: a Secret read by key and as a single value, created and replaced with
labels (other metadata kept), names and labels refused before sending, listing
by label selector over pages, delete, refusal without permission, the
in-cluster setup reading the namespace and the rotating token from a service
account folder — and a mounted Secret laid out as the kubelet lays it out,
read-only.
