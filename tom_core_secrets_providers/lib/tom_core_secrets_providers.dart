/// Secret stores as secrets providers for Tom servers: AWS Secrets Manager,
/// Azure Key Vault and HashiCorp Vault; key-encryption keys held by AWS KMS,
/// Azure Key Vault, HashiCorp Vault's transit engine and Google Cloud KMS.
///
/// Each provider is also a library of its own — `aws.dart`, `azure.dart`,
/// `vault.dart`, `gcp.dart` — for a server that registers one. This library
/// exports all four. Each implements the provider interface of `tom_core_secrets`, the
/// secrets port, and none depends on the server. The Tom Secrets Manager's
/// provider is the package `tom_secrets_provider`.
library;

export 'aws.dart';
export 'azure.dart';
export 'gcp.dart';
export 'vault.dart';
