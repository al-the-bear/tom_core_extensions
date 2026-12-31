# Writing secrets

Every provider of this package but Vault's can also be written — for
synchronisation: a secrets manager that keeps chosen secrets in step with a
cloud's store or a cluster's Secrets puts new versions there, deletes what it no
longer holds, and lists what it wrote by its labels. The interface is the
secrets port's `TomWritableSecretsProvider`
([`tom_core_secrets/doc/secrets.md`](../../../core/tom_core_secrets/doc/secrets.md#writing-to-a-store)).

## The writers

| Provider | Library | `putSecret` | `deleteSecret` | `listSecrets` | Labels are |
| --- | --- | --- | --- | --- | --- |
| `TomAwsSecretsProvider` | `aws.dart` | `PutSecretValue`, or `CreateSecret` when there is none; tags set by `TagResource` / `UntagResource` | `DeleteSecret`, at once (`ForceDeleteWithoutRecovery`) or after `recoveryWindowDays` | `ListSecrets` (every page), tags filtered here | tags |
| `TomAwsParameterStoreProvider` | `aws.dart` | `PutParameter` as `SecureString`, overwriting (`kmsKeyId`, else `aws/ssm`); tags by `AddTagsToResource` / `RemoveTagsFromResource` | `DeleteParameter` | `DescribeParameters` (the prefix as `BeginsWith`), each parameter's tags read and filtered here | tags |
| `TomAzureKeyVaultSecretsProvider` | `azure.dart` | `PUT secrets/<name>` with `tags` — a new version | `DELETE secrets/<name>`; the vault keeps it recoverable (soft delete) | `GET secrets` (every `nextLink`), tags filtered here | tags |
| `TomGcpSecretManagerProvider` | `gcp.dart` | `addVersion`, after creating the secret (automatic replication) or setting its labels (`updateMask=labels`) | `DELETE` of the secret | `GET secrets` (every page), labels filtered here | labels: `[a-z][a-z0-9_-]{0,62}` keys, `[a-z0-9_-]{0,63}` values |
| `TomKubernetesSecretsProvider` | `kubernetes.dart` | `POST`, or `PUT` with the read `resourceVersion` (one retry on a conflict); other metadata kept; `annotations` beside the labels ([kubernetes_secrets.md](kubernetes_secrets.md#annotations)) | `DELETE` | `GET` with `labelSelector` (every `continue`) | labels: Kubernetes' syntax |

**The writer.** Each provider takes `writer` (default `tom`): every secret it
writes carries `tom-writer: <writer>`, whatever the labels given say, so a
synchroniser lists — and deletes — only its own:
`listSecrets(labels: {TomWritableSecretsProvider.writerLabel: writer})`.

**Values.** A `String` is stored as it is; a `Map<String, String>` of fields as
JSON text, which a reference's `#<field>` reads back — except in Kubernetes,
where the fields are the Secret's keys (and a `String` goes under the key
`value`, which a reference reads as the secret itself).

**Values that are bytes** — a PKCS #12 file, a Java keystore, a DER
certificate — are a `List<int>` or a `Map<String, List<int>>` of fields (each
byte 0 to 255; the port's `TomSecretValueForm`). Where a store cannot hold one,
the put is refused with `secrets.write.invalid` before any request, its
parameter `form` naming what was given:

| Provider | `List<int>` | `Map<String, List<int>>` |
| --- | --- | --- |
| `TomKubernetesSecretsProvider` | the bytes under the key `value` | the bytes under each key |
| `TomAwsSecretsProvider` | `SecretBinary` | refused: a secret holds one binary value |
| `TomGcpSecretManagerProvider` | the version's payload, as it is | refused: a version holds one payload |
| `TomAzureKeyVaultSecretsProvider` | its base64 as the value, content type `application/octet-stream;base64` (`binaryContentType`) | refused |
| `TomAwsParameterStoreProvider` | refused: a parameter holds text | refused |

Reads are unchanged: a configuration value is text, so a byte value that is
UTF-8 reads as that text, and one that is not is refused
(`secrets.<store>.binary_not_text`); Key Vault answers the stored base64.

**What is checked before sending.** Google Cloud and Kubernetes have narrow
label alphabets, Key Vault, Secret Manager and Kubernetes narrow names: a label
or name outside them — the writer's included — is refused with
`secrets.write.invalid` before any request.

## Failures

| Key | When |
| --- | --- |
| `secrets.write.denied` | The store refused for want of permission: AWS `AccessDeniedException`, a 401 or 403 from Key Vault, Secret Manager or the API server. |
| `secrets.write.invalid` | A path, label or value the store does not take. |
| `secrets.write.unsupported` | A Kubernetes provider over mounted files: it cannot write or list. |
| `secrets.write.not_found` | The secret vanished between two steps of a write. |
| `secrets.write.conflict` | A Kubernetes Secret changed under the write, still after a retry. |
| `secrets.write.failed` | Anything else: unreachable, an unexpected answer. |

Reading keeps its own keys (`secrets.fetch.*`): a provider that may write but
not read, or the other way round, fails each with its own key.

## Verification

Against fakes of each API, every store: a put creates and adds a version, its
labels and the writer's, it reads back, a listing filters by labels and prefix
over pages, a delete says whether there was a secret, a refusal for want of
permission is `secrets.write.denied` (`test/aws/aws_write_test.dart`,
`test/azure/azure_write_test.dart`, `test/gcp/gcp_secret_manager_test.dart`,
`test/kubernetes/kubernetes_secrets_provider_test.dart`). Against LocalStack
(`testkit :test --profile aws`), Secrets Manager and Parameter Store are
written, read, listed and deleted for real (`test/aws/aws_write_emulator_test.dart`);
LocalStack enforces no IAM, so the refusal is the fakes'. Two of its answers
shaped the code: a `DescribeParameters` `tag:` filter it ignores (tags are
filtered here), and a second forced delete of a secret it still answers.
