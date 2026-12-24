# Configuration

The environment variables `tom_core_secrets_providers` reads, by provider. Each
is the fallback for a configuration setting: a provider built with
`fromConfiguration` reads its configuration key first (`secrets.aws`,
`secrets.ssm`, `secrets.azure`, `secrets.gcp`, `secrets.vault`) and the variable
only where the setting is missing. The variables come from the `environment`
map passed to `fromConfiguration` or to a key kind's `register` (pass
`Platform.environment`); only `TomKubernetesSecretsProvider.inCluster` reads the
process environment by default.

Each provider's guide explains its settings in full; this page is the list of
names. The catalogue of the package's documents is [index.md](index.md).

## Table of Contents

- [AWS Secrets Manager and Parameter Store](#aws-secrets-manager-and-parameter-store)
- [AWS KMS](#aws-kms)
- [Azure Key Vault](#azure-key-vault)
- [Google Cloud Secret Manager](#google-cloud-secret-manager)
- [HashiCorp Vault](#hashicorp-vault)
- [Kubernetes](#kubernetes)

## AWS Secrets Manager and Parameter Store

`TomAwsSecretsProvider.fromConfiguration` (`secrets.aws`) and
`TomAwsParameterStoreProvider.fromConfiguration` (`secrets.ssm`), described in
[aws_secrets.md](aws_secrets.md#configuration).

| Variable | Setting | Meaning |
| --- | --- | --- |
| `AWS_REGION` | `region` | The region of the service; required one way or the other. |
| `AWS_DEFAULT_REGION` | `region` | The region when `AWS_REGION` is not set. |
| `AWS_ACCESS_KEY_ID` | `accessKeyId` | The access key of static credentials. |
| `AWS_SECRET_ACCESS_KEY` | `secretAccessKey` | Its secret key. |
| `AWS_SESSION_TOKEN` | `sessionToken` | The session token of temporary credentials (optional). |
| `AWS_ENDPOINT_URL_SECRETS_MANAGER` | `endpoint` (`secrets.aws`) | Another Secrets Manager endpoint (an emulator such as LocalStack). |
| `AWS_ENDPOINT_URL_SSM` | `endpoint` (`secrets.ssm`) | Another Parameter Store endpoint. |

## AWS KMS

`TomAwsKmsKeyEncryptionKey`, the key kind `aws-kms` of field encryption, takes
the region and credentials of the AWS secrets provider (above) and reads one
variable of its own, from the environment its `register` was given:

| Variable | Setting | Meaning |
| --- | --- | --- |
| `AWS_ENDPOINT_URL_KMS` | `endpoint` of the `fieldEncryption.keys` entry | Another KMS endpoint (an emulator). |

## Azure Key Vault

`TomAzureKeyVaultSecretsProvider.fromConfiguration` (`secrets.azure`),
described in [azure_secrets.md](azure_secrets.md). The credential is a service
principal (the three variables below), or with the setting
`managedIdentity: true` the host's managed identity or a pod's workload
identity, whose variables are `tom_core_cloud_credentials`' (its
`doc/configuration.md`); without either the provider refuses.

| Variable | Setting | Meaning |
| --- | --- | --- |
| `AZURE_KEYVAULT_URL` | `vaultUri` | The vault, `https://<name>.vault.azure.net`. |
| `AZURE_TENANT_ID` | `tenantId` | The Entra ID tenant of a service principal. |
| `AZURE_CLIENT_ID` | `clientId` | The service principal's application; with `managedIdentity: true`, the user-assigned identity. |
| `AZURE_CLIENT_SECRET` | `clientSecret` | The service principal's secret. |

## Google Cloud Secret Manager

`TomGcpSecretManagerProvider.fromConfiguration` (`secrets.gcp`), described in
[gcp_secret_manager.md](gcp_secret_manager.md).

| Variable | Setting | Meaning |
| --- | --- | --- |
| `GOOGLE_CLOUD_PROJECT` | `project` | The project holding the secrets; required one way or the other. |
| `GOOGLE_APPLICATION_CREDENTIALS` | `serviceAccountKeyFile` | A service-account key file; without one, the metadata server's token. |

## HashiCorp Vault

`TomVaultSecretsProvider.fromConfiguration` (`secrets.vault`), described in
[vault_secrets.md](vault_secrets.md).

| Variable | Setting | Meaning |
| --- | --- | --- |
| `VAULT_ADDR` | `address` | The Vault server. |
| `VAULT_TOKEN` | `token` | A token to authenticate with. |
| `VAULT_ROLE_ID` | `roleId` | The AppRole role id (with `VAULT_SECRET_ID`, instead of a token). |
| `VAULT_SECRET_ID` | `secretId` | The AppRole secret id. |
| `VAULT_APPROLE_MOUNT` | `appRoleMount` | Where AppRole is mounted; default `approle`. |
| `VAULT_NAMESPACE` | `namespace` | The Vault Enterprise namespace. |

## Kubernetes

`TomKubernetesSecretsProvider.inCluster`, described in
[kubernetes_secrets.md](kubernetes_secrets.md), reads the variables every pod
is given:

| Variable | Meaning |
| --- | --- |
| `KUBERNETES_SERVICE_HOST` | The API server's host; without it the provider refuses (not running in a cluster). |
| `KUBERNETES_SERVICE_PORT` | The API server's port; default `443`. |
