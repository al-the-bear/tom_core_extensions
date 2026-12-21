# Tom Core Secrets Providers API Reference: Index

API summaries for `tom_core_secrets_providers` — secrets providers for Tom servers, one
library per secrets service, each also offering the service's key as a
key-encryption key for field encryption. A server imports the library of the
service it uses: `package:tom_core_secrets_providers/aws.dart` (Secrets Manager,
Parameter Store), `azure.dart`, `gcp.dart` (Secret Manager, KMS),
`kubernetes.dart` or `vault.dart`, and `key_import.dart` for importing keys into
key services (re-exported by the four cloud and Vault libraries); every provider but Vault's can be written
(`TomWritableSecretsProvider`, [writing_secrets.md](../writing_secrets.md)). The Tom Secrets Manager's provider is the package
`tom_secrets_provider`. The port they implement (`TomSecrets`,
`TomSecretsProvider`, `TomSecretsConfiguration`, `TomKeyEncryptionKeyKinds`) is
`tom_core_secrets`; secret references in a server's configuration are
`tom_core_server`'s.

Each summary follows the standard format (Overview with source paths, class
hierarchy, per-class constructors and members, top-level functions and
constants). Only public members are listed; `_`-prefixed declarations are
omitted.

## Quick Navigation

| Module Reference | Module Guide | Description |
| --- | --- | --- |
| [AWS](api_summary_aws.md) | [Guide](../aws_secrets.md) | AWS Secrets Manager and Parameter Store as secrets providers, writable, and AWS KMS as a key-encryption key. |
| [Azure](api_summary_azure.md) | [Guide](../azure_secrets.md) | Azure Key Vault as a secrets provider (its credentials re-exported from `tom_core_cloud_credentials`), and a Key Vault key as a key-encryption key. |
| [GCP](api_summary_gcp.md) | [Guide](../gcp_secret_manager.md), [KMS](../gcp_kms.md) | Google Cloud Secret Manager as a secrets provider, writable, and Google Cloud KMS as a key-encryption key. |
| [Key import](api_summary_key_import.md) | [Guide](../key_import.md) | Importing keys into key services, wrapped, and generating a tenant key split into recovery shares. |
| [Kubernetes](api_summary_kubernetes.md) | [Guide](../kubernetes_secrets.md) | Kubernetes Secrets as a secrets provider: the API server (writable) or mounted files. |
| [Vault](api_summary_vault.md) | [Guide](../vault_secrets.md) | HashiCorp Vault as a secrets provider, its auth methods, and a Transit key as a key-encryption key. |

## AWS Module

### Classes

| Class | Description | Link |
| --- | --- | --- |
| `TomAwsSecretsProvider` | A writable `TomSecretsProvider` over AWS Secrets Manager. | [→](api_summary_aws.md#tomawssecretsprovider) |
| `TomAwsParameterStoreProvider` | A writable `TomSecretsProvider` over Systems Manager Parameter Store. | [→](api_summary_aws.md#tomawsparameterstoreprovider) |
| `TomAwsKmsKeyEncryptionKey` | A key-encryption key whose key never leaves AWS KMS. | [→](api_summary_aws.md#tomawskmskeyencryptionkey) |
| `TomAwsKmsKeyImporter` | Imports a key into AWS KMS, wrapped for its import key. | [→](api_summary_aws.md#tomawskmskeyimporter) |

## Azure Module

### Classes

| Class | Description | Link |
| --- | --- | --- |
| `TomAzureKeyVaultSecretsProvider` | A writable `TomSecretsProvider` over the Azure Key Vault REST API. | [→](api_summary_azure.md#tomazurekeyvaultsecretsprovider) |
| `TomAzureKeyVaultKeyEncryptionKey` | A key-encryption key whose key never leaves Key Vault. | [→](api_summary_azure.md#tomazurekeyvaultkeyencryptionkey) |
| `TomAzureManagedHsmKeyImporter` | Imports a key into Azure Managed HSM by BYOK. | [→](api_summary_azure.md#tomazuremanagedhsmkeyimporter) |

## GCP Module

### Classes

| Class | Description | Link |
| --- | --- | --- |
| `TomGcpSecretManagerProvider` | A writable `TomSecretsProvider` over Google Cloud Secret Manager. | [→](api_summary_gcp.md#tomgcpsecretmanagerprovider) |
| `TomGcpKmsKeyEncryptionKey` | A key-encryption key whose key never leaves Google Cloud KMS. | [→](api_summary_gcp.md#tomgcpkmskeyencryptionkey) |
| `TomGcpKmsKeyImporter` | Imports a key into Google Cloud KMS through an import job. | [→](api_summary_gcp.md#tomgcpkmskeyimporter) |

### Typedefs

| Typedef | Description | Link |
| --- | --- | --- |
| `TomGcpTokenSource` | An OAuth 2.0 access token for Google Cloud, asked before each request. | [→](api_summary_gcp.md#typedefs) |

## Key Import Module

### Enums

| Enum | Description | Link |
| --- | --- | --- |
| `TomImportKeyType` | The kinds of key an importer takes: AES-256, RSA, EC. | [→](api_summary_key_import.md#tomimportkeytype) |

### Classes

| Class | Description | Link |
| --- | --- | --- |
| `TomImportedKey` | A key a key service now holds, with its fingerprint. | [→](api_summary_key_import.md#tomimportedkey) |
| `TomKeyImporter` | A key service a key is imported into, wrapped. | [→](api_summary_key_import.md#tomkeyimporter) |
| `TomGeneratedTenantKey` | A generated tenant key: where it is held, its fingerprint, its recovery shares. | [→](api_summary_key_import.md#tomgeneratedtenantkey) |
| `TomTenantKeyGeneration` | Generating a tenant key, or importing one from a file. | [→](api_summary_key_import.md#tomtenantkeygeneration) |

## Kubernetes Module

### Classes

| Class | Description | Link |
| --- | --- | --- |
| `TomKubernetesSecretsProvider` | A `TomSecretsProvider` over Kubernetes Secrets: the API server (writable) or mounted files. | [→](api_summary_kubernetes.md#tomkubernetessecretsprovider) |

## Vault Module

### Classes

| Class | Description | Link |
| --- | --- | --- |
| `TomVaultAuth` | How the provider obtains its Vault token. | [→](api_summary_vault.md#tomvaultauth) |
| `TomVaultTokenAuth` | A fixed token. | [→](api_summary_vault.md#tomvaulttokenauth) |
| `TomVaultAppRoleAuth` | AppRole: a role id and a secret id exchanged for a token. | [→](api_summary_vault.md#tomvaultapproleauth) |
| `TomVaultSecretsProvider` | A `TomSecretsProvider` over the HashiCorp Vault HTTP API. | [→](api_summary_vault.md#tomvaultsecretsprovider) |
| `TomVaultTransitKeyEncryptionKey` | A key-encryption key whose key never leaves Vault. | [→](api_summary_vault.md#tomvaulttransitkeyencryptionkey) |
| `TomVaultTransitKeyImporter` | Imports a key into Vault's Transit engine. | [→](api_summary_vault.md#tomvaulttransitkeyimporter) |

## Alphabetical Class Index

| Class | Module |
| --- | --- |
| `TomAwsKmsKeyEncryptionKey` | AWS |
| `TomAwsKmsKeyImporter` | AWS |
| `TomAwsParameterStoreProvider` | AWS |
| `TomAwsSecretsProvider` | AWS |
| `TomAzureKeyVaultKeyEncryptionKey` | Azure |
| `TomAzureKeyVaultSecretsProvider` | Azure |
| `TomAzureManagedHsmKeyImporter` | Azure |
| `TomGcpKmsKeyEncryptionKey` | GCP |
| `TomGcpKmsKeyImporter` | GCP |
| `TomGcpSecretManagerProvider` | GCP |
| `TomGeneratedTenantKey` | Key import |
| `TomImportedKey` | Key import |
| `TomKeyImporter` | Key import |
| `TomKubernetesSecretsProvider` | Kubernetes |
| `TomTenantKeyGeneration` | Key import |
| `TomVaultAppRoleAuth` | Vault |
| `TomVaultAuth` | Vault |
| `TomVaultSecretsProvider` | Vault |
| `TomVaultTokenAuth` | Vault |
| `TomVaultTransitKeyEncryptionKey` | Vault |
| `TomVaultTransitKeyImporter` | Vault |

## Alphabetical Global Variable Index

None: the Azure constants are `tom_core_cloud_credentials`', re-exported.
