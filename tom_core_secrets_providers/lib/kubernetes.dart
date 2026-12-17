/// @docImport 'src/kubernetes/kubernetes_secrets_provider.dart';
/// Kubernetes Secrets as a secrets provider for Tom servers.
///
/// Register a [TomKubernetesSecretsProvider] with `TomSecrets.register`, and
/// every configuration value written as
/// `secret:kubernetes:[<namespace>/]<name>[#<key>]` is read from the
/// cluster — through the API server with the pod's service-account token
/// (`TomKubernetesSecretsProvider.inCluster`), or from a Secret mounted as
/// files (`TomKubernetesSecretsProvider.mounted`). Through the API server it
/// can be written (`TomWritableSecretsProvider`).
library;

export 'src/kubernetes/kubernetes_secrets_provider.dart';
