# Changelog

## 1.9.1

### Changed

- The providers' default clients are `TomResilientClient`s over the kernel's
  `TomOutboundHttp` (tom_core_kernel 1.28.0), so a server's forward proxy and
  address guard reach Vault, AWS, Azure and Google Cloud. The Kubernetes
  provider keeps its own client: it reaches the cluster's API server on
  purpose.

## 1.9.0

### Added

- **Values that are bytes through `putSecret`** — a `List<int>` or a
  `Map<String, List<int>>` (tom_core_secrets 1.4.0): the Kubernetes provider
  writes them as the Secret's bytes (a PKCS #12 file or a keystore needs no
  encoding of its own), AWS Secrets Manager a `List<int>` as `SecretBinary`,
  Google Cloud Secret Manager as the version's payload, Azure Key Vault as
  base64 with the content type
  `TomAzureKeyVaultSecretsProvider.binaryContentType`. What a store cannot hold
  — byte fields in the cloud stores, any bytes in Parameter Store — is refused
  with `secrets.write.invalid` before any request. Reads are unchanged.

### Changed

- The emulator suites run with `testkit :test --profile aws`, `--profile azure`
  and `--profile vault`, declared in the `test-profiles:` section of
  `buildkit.yaml`; `tool/run_aws_emulator_tests.sh`,
  `tool/run_azure_emulator_tests.sh` and `tool/run_vault_emulator_tests.sh` are
  gone.

## 1.8.1

- Takes tom_crypto 1.18.0. The test doubles of the key services hand out
  their wrapping keys as SubjectPublicKeyInfo, as AWS KMS, Vault Transit and
  Google Cloud KMS do, so the importer's SPKI reading is what the tests
  exercise.

## 1.8.0

### Added

- `TomKubernetesSecretsProvider.putSecret` takes `annotations` beside the
  labels: values a label cannot hold (a reference with slashes, a version
  longer than 63). They replace the annotations an earlier put of the provider
  wrote (recorded in `tom-writer/annotations`, `annotationsRecord`) and keep
  everyone else's; keys are label keys, and the object's annotations together
  hold at most 256 KiB (`annotationsLimit`). `listSecrets` answers each
  Secret's annotations (`TomSecretListing.annotations`, tom_core_secrets
  1.3.0).

## 1.7.0

- **An AES key from an uploaded file:** `TomTenantKeyGeneration.importFile`
  opens the file with tom_crypto 1.15.0's `TomKeyFiles.openKey`. Besides the
  private key of an encrypted PKCS #8 or PKCS #12 file, it imports the AES key
  of a PKCS #12 secret bag (as Java's keystore writes it), a JSON Web Key
  `oct`, or 32 raw bytes, so an uploaded tenant key reaches a holder of
  AES-256 keys only (the Tom Secrets Manager). The passphrase is optional
  (`[TomProtectedValue? passphrase]`), needed for PKCS #8 and PKCS #12 only.
  A PKCS #12 file holding a secret key beside its private key is now refused
  as several keys.
- Depends on `tom_crypto` ^1.15.0.

## 1.6.0

- **AKS workload identity:** `managedIdentity: true` in `secrets.azure` (and
  `TomAzureKeyVaultKeyEncryptionKey.register()`, which reads it) takes
  `TomAzureCredential.fromEnvironment` of `tom_core_cloud_credentials` 1.5.0:
  the pod's own identity under AKS workload identity when its variables are
  set, else the host's managed identity, the user-assigned one `clientId` /
  `AZURE_CLIENT_ID` names. `azure.dart` re-exports
  `TomAzureWorkloadIdentityCredential` and `tomAzureScopeOf`.

## 1.5.0

- **Recovering a generated tenant key:** `TomTenantKeyGeneration.recover`
  restores it from its saved recovery shares, checked against the fingerprint
  kept at generation, and `recoverInto` imports it into a key service again.

## 1.4.0

- **Key import** (`key_import.dart`, re-exported by `aws.dart`, `azure.dart`,
  `gcp.dart`, `vault.dart`): `TomKeyImporter` with `TomImportKeyType`
  (AES-256, RSA 2048/3072/4096, EC P-256/P-384) and `TomImportedKey`, and the
  importers `TomAwsKmsKeyImporter` (`RSA_AES_KEY_WRAP_SHA_256`, or
  `RSAES_OAEP_SHA_256` for AES and EC keys), `TomVaultTransitKeyImporter`,
  `TomGcpKmsKeyImporter` (an import job, `RSA_OAEP_3072_SHA256_AES_256`) and
  `TomAzureManagedHsmKeyImporter` (BYOK). The key is wrapped in memory for the
  service's import key and never sent in clear; failures
  `secrets.key_import.*`.
- **Tenant keys:** `TomTenantKeyGeneration.generate` generates a key, imports
  it, answers it as recovery shares (5, any 3) and keeps only its fingerprint;
  `importFile` imports the key of an encrypted PKCS #8 or PKCS #12 file.
- Depends on `tom_crypto` ^1.14.0 and `pointycastle` ^4.0.0.

## 1.3.0

- **Google Cloud Secret Manager** (`gcp.dart`): `TomGcpSecretManagerProvider`,
  references `secret:gcp:<secret>[/<version>][#<field>]`, with the metadata
  server's or a service-account key's token (`fromConfiguration`:
  `secrets.gcp`).
- **Kubernetes Secrets** (`kubernetes.dart`, a new library):
  `TomKubernetesSecretsProvider`, `secret:kubernetes:[<ns>/]<name>[#<key>]`,
  through the API server (`inCluster`: the service account's token, read at
  every request, namespace and certificate authority) or from mounted files
  (`mounted`, read-only).
- **Systems Manager Parameter Store** (`aws.dart`):
  `TomAwsParameterStoreProvider`, `secret:ssm:<name>[#<field>]`, read with
  decryption (`fromConfiguration`: `secrets.ssm`).
- **Writing** (`tom_core_secrets` 1.1.0's `TomWritableSecretsProvider`):
  AWS Secrets Manager, Parameter Store, Azure Key Vault, Secret Manager and
  Kubernetes put versions, delete and list by labels, every write labelled
  `tom-writer` with the provider's `writer`; failures `secrets.write.*`. The
  `call` of the AWS, Azure, GCP and Kubernetes providers takes `write`.
- The AWS emulator runner starts Parameter Store too.

## 1.2.0

- **The Azure credentials moved to `tom_core_cloud_credentials`** (1.4.0):
  `TomAzureCredential`, `TomAzureClientSecretCredential`,
  `TomAzureManagedIdentityCredential`, `TomAzureStaticTokenCredential`,
  `tomAzureKeyVaultScope` and `tomAzureKeyVaultResource` are that package's,
  re-exported by `azure.dart` unchanged in name. A token that cannot be
  obtained is still `secrets.azure.token_failed` to the provider's caller
  (the credential itself raises `cloud_credentials.azure.token_failed`).

## 1.1.0

- **Google Cloud KMS as a key-encryption key** (`gcp.dart`):
  `TomGcpKmsKeyEncryptionKey`, the kind `gcp-kms`, wraps a data key with a
  crypto key's REST `encrypt` and unwraps it with `decrypt`, the data key id
  bound as the additional authenticated data; the bearer token from a
  `TomGcpTokenSource`, by default the workload's service account from the
  metadata server (`tom_core_cloud_credentials` 1.2.0's
  `TomGoogleMetadataCredential`).

## 1.0.0

- **The package is `tom_core_secrets_providers`**, published under its own
  name. Up to 0.4.1 it was `tom_core_secrets`; that name is now the secrets
  port the providers implement (`tom_core_secrets` 1.0.0, in `tom_core`).
  Imports change from `package:tom_core_secrets/<store>.dart` to
  `package:tom_core_secrets_providers/<store>.dart`; the barrel is
  `tom_core_secrets_providers.dart`.
- **No `tom_core_server`.** The providers take `TomSecretsProvider`,
  `TomSecretPayload`, `TomSecretsException`, `TomKeyEncryptionKey` and the
  kind registry from `tom_core_secrets`, and the server is a dev dependency of
  the key-encryption-key contract test only. A provider resolves 31 packages
  where it resolved 73, none of them a database driver, the PDF renderer,
  OpenTelemetry or shelf.
- **Breaking:** `fromConfiguration`, `register` and `fromSettings` take a
  `TomSecretsConfiguration` (`config`) instead of a
  `TomServerConfigResourceProvider`; a server's provider is one, and
  `TomSecretsConfiguration.from(map)` answers from a map. Without one they read
  `TomSecretsConfiguration.current`, which a server sets to its active
  configuration provider.
- The key kinds `aws-kms`, `azure-keyvault` and `vault-transit` are registered
  with `TomKeyEncryptionKeyKinds.register`.

## 0.4.1

- The AWS libraries take `TomAwsV4Signer`, `TomAwsCredentials` and
  `TomAwsCredentialsSource` from `tom_core_cloud_credentials`, a new
  dependency, and name only the server types they use from
  `tom_core_server`.

## 0.4.0

- **Breaking:** the Tom Secrets Manager's provider (`local.dart`,
  `TomLocalSecretsProvider`) moved to its own package,
  [`tom_secrets_provider`](https://pub.dev/packages/tom_secrets_provider), in
  the Tom Secrets Manager's repository. tom_core depends on no Tom Secrets
  Manager package, so `tom_core_secrets` no longer depends on
  `tom_secrets_client`. A server that registers the provider adds
  `tom_secrets_provider` and imports
  `package:tom_secrets_provider/tom_secrets_provider.dart` in place of
  `package:tom_core_secrets/local.dart`; nothing else changes.

## 0.3.1

- The README's `local.dart` section completed: the reference form, configuration, the service and approvals, errors, links to the Tom Secrets Manager packages and the protocol.

## 0.3.0

### Added

- **`local.dart`: the Tom Secrets Manager as a secrets provider.**
  `TomLocalSecretsProvider`, registered as `local`, reads
  `secret:local:<tsm reference>[#<field>]` from the secrets service on the
  same machine through `tom_secrets_client`: the path and field joined into
  one tsm reference, the configured `dimensions`, `wait` and `timeout` sent
  with it, the value answered as a `TomSecretPayload.field` with the entry's
  version (`"<modified> <revision>"`). `fromConfiguration` reads
  `secrets.local` (`clientName`, `dimensions`, `timeoutSeconds`,
  `waitForUnlock`). Errors: `secrets.fetch.not_found`, `secrets.fetch.failed`
  (with the kind and reason), `secrets.local.binary_not_text`,
  `secrets.local.config.malformed`. `example/local_secrets_example.dart` runs
  against an in-process stand-in for the service.

### Changed

- **`fetch` takes the whole reference** (`tom_core_server` 1.5.0's
  `TomSecretsProvider.fetch(TomSecretReference reference)`): the AWS, Azure
  and Vault providers read `reference.path` as before.

## 0.2.0

### Added

- **Key-encryption keys for field encryption**, one per library, each a
  `tom_core_server` `TomKeyEncryptionKey` whose key never leaves its service,
  registered as a `fieldEncryption.keys` kind by its `register()`
  (`TomFieldEncryption.registerKeyKind`) and reaching the service with the
  settings of the library's secrets provider:
  - `TomAwsKmsKeyEncryptionKey` (`aws.dart`, kind `aws-kms`): KMS `Encrypt` /
    `Decrypt` (`TrentService`, JSON 1.1) signed with `TomAwsV4Signer`, the data
    key id bound as the encryption context `{"tom-data-key": <id>}`. Settings
    `kmsKeyId` (required), `region`, `endpoint` (or `AWS_ENDPOINT_URL_KMS`);
    credentials and the default region from `secrets.aws` / `AWS_*`.
    `fromSettings`, `call` (the signed KMS client), `close`.
  - `TomVaultTransitKeyEncryptionKey` (`vault.dart`, kind `vault-transit`):
    Transit `encrypt` / `decrypt` through `TomVaultSecretsProvider.call`, the
    data key id bound as the associated data `tom-data-key:<id>` (an AEAD
    Transit key; `aes256-gcm96` is the default); the wrapped key is Vault's
    `vault:v1:...` ciphertext text. Settings `keyName` (required), `mount`
    (default `transit`). `fromSettings`.
  - `TomAzureKeyVaultKeyEncryptionKey` (`azure.dart`, kind `azure-keyvault`):
    `wrapkey` / `unwrapkey` through `TomAzureKeyVaultSecretsProvider.call` with
    `RSA-OAEP-256` (default), `RSA-OAEP` or `A256KW` (Managed HSM). The data key
    id is framed into the wrapped bytes (`framed`, `unframed`) and `unwrap`
    refuses another id; the stored wrapped key records the key version that
    wrapped it, so a key rotated in Key Vault still unwraps older data keys.
    Settings `keyName` (required), `keyVersion` (default the current version,
    read once), `algorithm`. `fromSettings`, `algorithms`, `dataKeyLength`.

  Error keys `secrets.kek.config.invalid` (an entry without its key name or KMS
  key, or an unknown algorithm) and `secrets.kek.failed` (the service refused
  or could not be reached, or a wrapped key does not unwrap under the asked
  id). `tool/run_aws_emulator_tests.sh` enables KMS beside Secrets Manager.
  Documented in each provider's guide (§ Key-encryption keys for field
  encryption) and the README. Tests: `test/key_encryption_key_settings_test.dart`
  (KS-1 to KS-6, no emulator) and the shared contract
  `test/support/key_encryption_key_contract.dart`, run as KMS-1 to KMS-4
  (`test/aws/aws_kek_emulator_test.dart`, LocalStack), VT-1 to VT-3
  (`test/vault/vault_kek_emulator_test.dart`, Vault dev server) and AKV-1 to
  AKV-4 (`test/azure/azure_kek_emulator_test.dart`, Lowkey Vault).

### Changed

- **`TomAwsCredentialsSource` comes from `tom_core_server`.** The typedef is
  defined in `tom_core_server` beside `TomAwsV4Signer` and `TomAwsCredentials`,
  where the AWS message bus (`tom_core_message_bus_aws`) takes it too, and is no
  longer declared by `aws.dart`. Its shape is unchanged,
  `Future<TomAwsCredentials> Function()`; code naming the type imports
  `package:tom_core_server/tom_core_server.dart`.

## 0.1.0

One package, `tom_core_secrets`, in `tom_core_extensions`: the three
providers that were the packages `tom_core_secrets_aws`, `tom_core_secrets_azure`
and `tom_core_secrets_vault` (deleted, with no re-export) are its libraries
`aws.dart`, `azure.dart` and `vault.dart`, and `tom_core_secrets.dart` exports all
three. Each provider's emulator suite has its own runner,
`tool/run_<provider>_emulator_tests.sh`.

- **`aws.dart` — AWS Secrets Manager**, formerly `tom_core_secrets_aws`:

  - **The default client is resilient.** Without an `httpClient`,
    `TomAwsSecretsProvider` sends through the kernel's `TomResilientClient` instead of a
    bare `http.Client`, so every call runs under its destination's policy — a
    timeout per attempt (30 seconds by default), retries for calls that may be
    repeated, a circuit breaker and a bulkhead — configured by
    `tom_core_server`'s `httpClient` key. `doc/aws_secrets.md` § The HTTP client.

  - **`TomAwsSecretsProvider`**: a `TomSecretsProvider` over AWS Secrets
    Manager, registered as `aws` by default. A reference names the secret by name
    or ARN (`secret:aws:prod/billing#password`); `fetch` calls `GetSecretValue`
    and answers the `SecretString`, or the `SecretBinary` decoded as UTF-8, with
    the `VersionId`. Requests are signed with `tom_core_server`'s `TomAwsV4Signer`
    for the service `secretsmanager`. `call` is the public signed client for any
    Secrets Manager action.
  - **`TomAwsCredentialsSource`**: the credentials of each request, from a
    function — static keys, or a role's temporary credentials.
  - **`TomAwsSecretsProvider.fromConfiguration`**: the provider from the
    `secrets.aws` configuration key (`region`, `accessKeyId`, `secretAccessKey`,
    `sessionToken`, `endpoint`), each falling back to `AWS_REGION` /
    `AWS_DEFAULT_REGION`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`,
    `AWS_SESSION_TOKEN` and `AWS_ENDPOINT_URL_SECRETS_MANAGER` in the
    `environment` map passed. Refusals `secrets.aws.config.missing_region` and
    `secrets.aws.config.missing_credentials`.
  - Failures are `TomSecretsException`s keyed `secrets.fetch.not_found` (a
    `ResourceNotFoundException`), `secrets.aws.binary_not_text` and
    `secrets.fetch.failed`, carrying AWS's own explanation and never a secret's
    value.
  - `example/aws_secrets_example.dart`, the `MockClient` unit suite, the
    `emulator`-tagged suite against LocalStack and `tool/run_aws_emulator_tests.sh`,
    which runs it in Docker.
  - `README.md`, `doc/index.md`, `doc/aws_secrets.md` and
    `doc/api/api_summary_aws.md`.

- **`azure.dart` — Azure Key Vault**, formerly `tom_core_secrets_azure`:

  - **The default client is resilient.** Without an `httpClient`,
    `TomAzureKeyVaultSecretsProvider` sends through the kernel's `TomResilientClient` instead of a
    bare `http.Client`, so every call runs under its destination's policy — a
    timeout per attempt (30 seconds by default), retries for calls that may be
    repeated, a circuit breaker and a bulkhead — configured by
    `tom_core_server`'s `httpClient` key. `doc/azure_secrets.md` § The HTTP client.

  - **`TomAzureKeyVaultSecretsProvider`**: a `TomSecretsProvider` over the Azure
    Key Vault REST API (`apiVersion` `7.4` by default), registered as `azure`. A
    reference names the secret, optionally with a version
    (`secret:azure:db-password`, `secret:azure:db-password/<version>`, a JSON
    field with `#<field>`); `fetch` answers the value with the version read from
    the secret's id. `call` is the public REST client; it sends the bearer token
    and, after a `401`, drops it and retries once with a fresh one.
  - **`TomAzureKeyVaultSecretsProvider.fromConfiguration`**: the provider from
    the `secrets.azure` configuration key (`vaultUri`, `tenantId`, `clientId`,
    `clientSecret`, `managedIdentity`), falling back to `AZURE_KEYVAULT_URL`,
    `AZURE_TENANT_ID`, `AZURE_CLIENT_ID` and `AZURE_CLIENT_SECRET` in the
    `environment` map passed. Refusals `secrets.azure.config.missing_vault` and
    `secrets.azure.config.missing_credentials`.
  - **`TomAzureCredential`** and three implementations:
    `TomAzureClientSecretCredential` (the client-credentials grant at
    `<authorityHost>/<tenant>/oauth2/v2.0/token`, scope
    `https://vault.azure.net/.default`), `TomAzureManagedIdentityCredential`
    (the App Service / Container Apps identity endpoint with
    `X-IDENTITY-HEADER`, or the instance metadata endpoint with `Metadata: true`;
    system- or user-assigned) and `TomAzureStaticTokenCredential`. Fetched tokens
    are kept until five minutes before they expire (half their lifetime when that
    is ten minutes or less). A token endpoint that refuses or answers without a
    token is `secrets.azure.token_failed`.
  - **`tomAzureKeyVaultScope`** and **`tomAzureKeyVaultResource`**.
  - Failures are `TomSecretsException`s keyed `secrets.fetch.not_found` (a `404`)
    and `secrets.fetch.failed`, never carrying a secret's value.
  - `example/azure_secrets_example.dart`, the `MockClient` unit suite, the
    `emulator`-tagged suite against Lowkey Vault and
    `tool/run_azure_emulator_tests.sh`, which runs it in Docker.
  - `README.md`, `doc/index.md`, `doc/azure_secrets.md` and
    `doc/api/api_summary_azure.md`.

- **`vault.dart` — HashiCorp Vault**, formerly `tom_core_secrets_vault`:

  - **The default client is resilient.** Without an `httpClient`,
    `TomVaultSecretsProvider` sends through the kernel's `TomResilientClient` instead of a
    bare `http.Client`, so every call runs under its destination's policy — a
    timeout per attempt (30 seconds by default), retries for calls that may be
    repeated, a circuit breaker and a bulkhead — configured by
    `tom_core_server`'s `httpClient` key. `doc/vault_secrets.md` § The HTTP client.
  - **`TomVaultSecretsProvider`**: a `TomSecretsProvider` over the HashiCorp
    Vault HTTP API, registered as `vault` by default. A reference names the API
    path after `/v1/` (`secret:vault:secret/data/billing#jwt`); `fetch` reads KV
    version 2 entries with their version number, KV version 1 entries, and any
    engine whose response holds its values under `data`. `call` is the public
    `/v1/<path>` client the auth methods log in through; it sends
    `X-Vault-Token` and, when set, `X-Vault-Namespace`, and retries an
    authenticated call once with a fresh token after a `403`.
  - **`TomVaultSecretsProvider.fromConfiguration`**: the provider from the
    `secrets.vault` configuration key (`address`, `token`, `roleId`, `secretId`,
    `appRoleMount`, `namespace`), each falling back to `VAULT_ADDR`,
    `VAULT_TOKEN`, `VAULT_ROLE_ID`, `VAULT_SECRET_ID`, `VAULT_APPROLE_MOUNT` and
    `VAULT_NAMESPACE` in the `environment` map passed; AppRole is preferred over
    a token. Refusals `secrets.vault.config.missing_address` and
    `secrets.vault.config.missing_credentials`.
  - **`TomVaultAuth`**, **`TomVaultTokenAuth`** and **`TomVaultAppRoleAuth`**: a
    fixed token, or AppRole login at `auth/<mount>/login` with the token kept for
    nine tenths of its lease (a lease of zero never expires) and dropped on
    `invalidate`. A login answered without a client token is
    `secrets.vault.login_failed`.
  - Failures are `TomSecretsException`s keyed `secrets.fetch.not_found` (a `404`)
    and `secrets.fetch.failed` (an unreachable Vault, any other status, a body
    without `data`), never carrying a secret's value.
  - `example/vault_secrets_example.dart`, the `MockClient` unit suite, the
    `emulator`-tagged suite against a Vault dev server and
    `tool/run_vault_emulator_tests.sh`, which runs it in Docker.
  - `README.md`, `doc/index.md`, `doc/vault_secrets.md` and
    `doc/api/api_summary_vault.md`.
