/// Secret stores as secrets providers for Tom servers: AWS Secrets Manager
/// and Systems Manager Parameter Store, Azure Key Vault, Google Cloud Secret
/// Manager, Kubernetes Secrets and HashiCorp Vault — all but Vault writable,
/// for synchronisation; key-encryption keys held by AWS KMS, Azure Key Vault,
/// HashiCorp Vault's transit engine and Google Cloud KMS.
///
/// Each provider is also a library of its own — `aws.dart`, `azure.dart`,
/// `gcp.dart`, `kubernetes.dart`, `vault.dart` — for a server that registers
/// one. This library exports all five. Each implements the provider interface of `tom_core_secrets`, the
/// secrets port, and none depends on the server. The Tom Secrets Manager's
/// provider is the package `tom_secrets_provider`.
library;

export 'aws.dart';
export 'azure.dart';
export 'gcp.dart';
export 'key_import.dart';
export 'kubernetes.dart';
export 'vault.dart';
