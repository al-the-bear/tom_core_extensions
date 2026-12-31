# Tom Core Secrets Providers Kubernetes API Reference: tom_core_secrets_providers/kubernetes.dart

Kubernetes Secrets as a secrets provider for Tom servers — through the API
server (writable) or from mounted files. One library,
`package:tom_core_secrets_providers/kubernetes.dart`. Guide:
[kubernetes_secrets.md](../kubernetes_secrets.md); writing:
[writing_secrets.md](../writing_secrets.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomKubernetesSecretsProvider](#tomkubernetessecretsprovider)

## Overview

Source: `lib/src/kubernetes/`.

| File | Declares |
| --- | --- |
| `kubernetes/kubernetes_secrets_provider.dart` | `TomKubernetesSecretsProvider` |

References are `secret:kubernetes:[<namespace>/]<name>[#<key>]`.

## Class Hierarchy

```text
TomWritableSecretsProvider  (tom_core_secrets)
    └── TomKubernetesSecretsProvider  (implements)
```

## Classes

### TomKubernetesSecretsProvider

- **Implements:** `TomWritableSecretsProvider` (from `tom_core_secrets`)

```dart
TomKubernetesSecretsProvider({
  required Uri apiServer,
  required Future<String> Function() token,
  this.namespace = 'default',
  this.name = 'kubernetes',
  this.writer = 'tom',
  http.Client? httpClient,
})
factory TomKubernetesSecretsProvider.inCluster({
  Map<String, String>? environment,
  String serviceAccountDir = defaultServiceAccountDir,
  String name = 'kubernetes',
  String writer = 'tom',
  http.Client? httpClient,
})
TomKubernetesSecretsProvider.mounted(String root, {this.name = 'kubernetes', this.writer = 'tom'})
```

`inCluster` reads `KUBERNETES_SERVICE_HOST` / `_PORT` and the service
account's `namespace`, `ca.crt` and `token` (the token at every request);
throws `secrets.kubernetes.config.not_in_cluster`. `mounted` reads
`<root>/<name>/<key>` and cannot write or list (`secrets.write.unsupported`).

| Member | Signature | Description |
| --- | --- | --- |
| `defaultServiceAccountDir` · `valueKey` | static | `/var/run/secrets/kubernetes.io/serviceaccount`; `value`. |
| `labelKey` · `labelValue` · `secretName` | `static final RegExp` | What Kubernetes takes (an annotation key is a `labelKey`). |
| `annotationsRecord` · `annotationsLimit` | static const | `tom-writer/annotations`, the annotation recording the keys the provider wrote; 262144, the bytes an object's annotations may hold. |
| `namespace` · `mountRoot` · `name` · `writer` | | The settings (`mountRoot` `null` through the API server). |
| `fetch` | `Future<TomSecretPayload> fetch(TomSecretReference reference)` | The Secret's keys as a map (a single `value` key as the secret itself), version `resourceVersion`; `secrets.kubernetes.binary_not_text` for a key that is not text. |
| `putSecret` | `Future<TomSecretWritten> putSecret(String path, Object value, {Map<String, String> labels = const {}, Map<String, String> annotations = const {}})` | Creates or replaces the Secret (data and labels; other metadata kept; one retry on a conflict). Text is written as UTF-8, a `List<int>` or `Map<String, List<int>>` as its bytes; a single value under `valueKey`. `annotations` replace those the provider wrote before (`annotationsRecord`) and keep the others; keys as label keys, at most `annotationsLimit` bytes together. |
| `deleteSecret` | `Future<bool> deleteSecret(String path)` | Deletes it; whether there was one. |
| `listSecrets` | `Future<List<TomSecretListing>> listSecrets({Map<String, String> labels = const {}, String prefix = ''})` | By `labelSelector` and prefix (`<namespace>/...`), every page; each with its annotations (the record left out). |
| `call` | `Future<Map<String, Object?>> call(String method, String resource, {Map<String, String> query, Map<String, Object?>? body, String? path, bool write = false})` | An API-server request; with `write`, `secrets.write.denied` (401/403), `.conflict` (409), `.not_found`, `.failed`. |
| `close` | `Future<void> close()` | Closes the HTTP client. |
