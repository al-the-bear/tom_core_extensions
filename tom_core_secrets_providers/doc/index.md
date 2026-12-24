# tom_core_secrets_providers — documentation

The catalogue of this package's documentation. The package
[README](../README.md) says what the package is for and how a server registers
a provider; the pages below carry the detail, one guide and one API summary per
provider library.

| Document | Covers |
| --- | --- |
| [configuration.md](configuration.md) | The environment variables every provider and key kind reads, each with the setting it stands in for |
| [api/api_summary_index.md](api/api_summary_index.md) | The index of the six API summaries: every public type and constant by library, and alphabetically |
| [key_import.md](key_import.md) | `key_import.dart` and the importers of `aws.dart`, `vault.dart`, `gcp.dart`, `azure.dart`: importing a key into AWS KMS, Vault Transit, Google Cloud KMS and Azure Managed HSM wrapped for the service's import key, a tenant key generated, imported, split into recovery shares and forgotten, a key from a passphrase-protected file, the permissions, the error keys and the tests |
| [api/api_summary_key_import.md](api/api_summary_key_import.md) | `key_import.dart`: `TomKeyImporter`, `TomImportKeyType`, `TomImportedKey`, `TomTenantKeyGeneration`, `TomGeneratedTenantKey` |
| [writing_secrets.md](writing_secrets.md) | Writing for synchronisation: what each writable provider does for a put, a delete and a listing, labels and the writer's label, what is checked before sending, the `secrets.write.*` keys, and how it is tested (fakes, LocalStack) |
| [aws_secrets.md](aws_secrets.md) | `aws.dart`: The reference syntax for secret names and ARNs, the configuration keys and their environment fallbacks, the resilient HTTP client and its destination policy, credentials and roles, request signing, refresh and rotation, the KMS key-encryption key for field encryption (`TomAwsKmsKeyEncryptionKey`), the error keys, and running the emulator suite |
| [api/api_summary_aws.md](api/api_summary_aws.md) | `aws.dart`: Every public type and member, with signatures — Secrets Manager, Parameter Store (`TomAwsParameterStoreProvider`), KMS |
| [azure_secrets.md](azure_secrets.md) | `azure.dart`: The reference syntax for secret names and versions, the configuration keys and their environment fallbacks, the resilient HTTP client and its destination policies, the three credentials and token caching, refresh and rotation, the Key Vault key-encryption key for field encryption (`TomAzureKeyVaultKeyEncryptionKey`), the error keys, and running the emulator suite |
| [api/api_summary_azure.md](api/api_summary_azure.md) | `azure.dart`: Every public type, member and constant, with signatures |
| [gcp_secret_manager.md](gcp_secret_manager.md) | `gcp.dart`: Google Cloud Secret Manager (`TomGcpSecretManagerProvider`): the reference syntax, registering, the configuration and the token sources, the permissions, the error keys, the fake-API test |
| [gcp_kms.md](gcp_kms.md) | `gcp.dart`: Google Cloud KMS as a key-encryption key (`TomGcpKmsKeyEncryptionKey`): how it wraps with the data key id as associated data, the token sources (the metadata server, a key file), the settings, the error keys, the fake-KMS test |
| [api/api_summary_gcp.md](api/api_summary_gcp.md) | `gcp.dart`: Every public type and member, with signatures |
| [kubernetes_secrets.md](kubernetes_secrets.md) | `kubernetes.dart`: Kubernetes Secrets (`TomKubernetesSecretsProvider`): the reference syntax, through the API server (in-cluster) or from mounted files, the RBAC it needs, the error keys, the fake-API and mounted-volume tests |
| [api/api_summary_kubernetes.md](api/api_summary_kubernetes.md) | `kubernetes.dart`: Every public type and member, with signatures |
| [vault_secrets.md](vault_secrets.md) | `vault.dart`: The reference syntax for Vault paths, the configuration keys and their environment fallbacks, the resilient HTTP client and its destination policy, token and AppRole authentication, namespaces, refresh and rotation, the Transit key-encryption key for field encryption (`TomVaultTransitKeyEncryptionKey`), the error keys, and running the emulator suite |
| [api/api_summary_vault.md](api/api_summary_vault.md) | `vault.dart`: Every public type and member, with signatures |

**Elsewhere in the workspace:**

| Document | Covers |
| --- | --- |
| [`tom_core_secrets/doc/secrets.md`](../../../core/tom_core_secrets/doc/secrets.md) | The secrets port: secret references, rotation, the provider interface and the settings a provider reads, the key-encryption key and its kinds, the error keys |
| [`tom_core_server/doc/configuration.md`](../../../core/tom_core_server/doc/configuration.md#secret-references) | Secret references in a server's configuration sources, their precedence and the boot order |
| [`tom_core_server/doc/configuration.md`](../../../core/tom_core_server/doc/configuration.md#outgoing-http-calls) § Outgoing HTTP Calls | The `httpClient` key: the timeout, retry, circuit-breaker and bulkhead policies of the provider's calls, overall and per destination |
| [`tom_core_secrets/doc/api/api_summary_secrets.md`](../../../core/tom_core_secrets/doc/api/api_summary_secrets.md) | `TomSecrets`, `TomSecretsProvider`, `TomSecretPayload`, `TomSecretsConfiguration`, `TomKeyEncryptionKeyKinds` and the rest of the port |
| [`tom_core_server/doc/object_persistence.md`](../../../core/tom_core_server/doc/object_persistence.md#keys-held-by-a-key-management-service) § Keys held by a key-management service | Field-level encryption's key kinds, which this package's key-encryption keys register, and moving data keys under a service key |
| [`tom_core_cloud_credentials/doc/cloud_credentials.md`](../../../core/tom_core_cloud_credentials/doc/cloud_credentials.md) | `TomAwsV4Signer`, `TomAwsCredentials` and `TomAwsCredentialsSource`, which `aws.dart` signs with |
