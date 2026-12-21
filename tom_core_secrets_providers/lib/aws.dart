/// @docImport 'src/aws/aws_parameter_store_provider.dart';
/// @docImport 'src/aws/aws_secrets_provider.dart';
/// AWS Secrets Manager as a secrets provider for Tom servers.
///
/// Register a [TomAwsSecretsProvider] with `TomSecrets.register`, and every
/// configuration value written as `secret:aws:<secret-id>[#<field>]` is read
/// from Secrets Manager when the boot calls `TomSecrets.load`; a
/// [TomAwsParameterStoreProvider] does the same for Systems Manager
/// Parameter Store (`secret:ssm:<name>[#<field>]`). Both can be written
/// (`TomWritableSecretsProvider`).
library;

export 'src/aws/aws_parameter_store_provider.dart';
export 'src/aws/aws_secrets_provider.dart';
export 'src/aws/aws_kms_key.dart';
export 'src/aws/aws_kms_key_importer.dart';
export 'key_import.dart';
