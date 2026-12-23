/// @docImport 'src/azure/azure_secrets_provider.dart';
/// Azure Key Vault as a secrets provider for Tom servers.
///
/// Register a [TomAzureKeyVaultSecretsProvider] with `TomSecrets.register`,
/// and every configuration value written as `secret:azure:<name>[#<field>]`
/// is read from Key Vault when the boot calls `TomSecrets.load`.
library;

export 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart'
    show
        TomAzureClientSecretCredential,
        TomAzureCredential,
        TomAzureManagedIdentityCredential,
        TomAzureStaticTokenCredential,
        TomAzureWorkloadIdentityCredential,
        tomAzureKeyVaultResource,
        tomAzureKeyVaultScope,
        tomAzureScopeOf;

export 'src/azure/azure_secrets_provider.dart';
export 'src/azure/azure_key_vault_key.dart';
export 'src/azure/azure_managed_hsm_key_importer.dart';
export 'key_import.dart';
