# Tom Core Extensions

Non-essential services for Tom applications. `tom_core` holds what makes an
application a Tom application — the services every enterprise application
needs, provided in one consistent way. The packages here are services an
application may use or leave out, and each of them builds on `tom_core`.

## What belongs here

| Repository | Holds | Depends on |
| --- | --- | --- |
| `tom_basics` (`tom_ai/basics`) | Generic libraries usable in any Dart application, and the base libraries for a class of tools | other basics packages only |
| `tom_core` (`tom_ai/core`) | The essential services of a Tom application | basics |
| **`tom_core_extensions`** (`tom_ai/core_extension`) | **Optional services built on the core** | basics, core |
| `tom_modules` (`tom_ai/modules`) | Application-level libraries for Tom-internal reuse: models, model utilities, reusable UI components | basics, core, core extensions, other modules |

A package belongs here when an application can do without it and it needs
`tom_core` to work. A package that needs nothing from the workspace beyond
`tom_basics` belongs in `tom_basics`; a model or a UI component for Tom
applications belongs in `tom_modules`.

## Packages

| Package | What it is | Builds on |
| --- | --- | --- |
| [`tom_core_agentic`](tom_core_agentic/README.md) | Building blocks for agentic systems — placeholder resolution, path-scoped sandboxing, content-hash conventions, config read and write, the editor-facing agent data models — with two further libraries: `agent_sdk.dart`, Anthropic's Claude Agent SDK as a `tom_llm` provider (hosted or standalone transport, a session per isolate, an availability gate, the server install), and `agent_tools.dart`, the tool surface an LLM agent works through (registry, scope, consent, audit trail, in-process MCP server, preview-then-apply runs) | `tom_basics`, `tom_llm` |
| [`tom_core_sync`](tom_core_sync/README.md) | The keyed three-way merge, conflict records, history stores, and the sync engine and scheduler that pull, merge and commit through `tom_core_storage`'s compare-and-swap port | `tom_core_storage` |
| [`tom_kdbx_store`](tom_kdbx_store/README.md) | KDBX storage for Tom applications: a record store over a KDBX (KeePass) file, an encrypted settings container with its key, token, location and identity groups, and the KDBX binding of `tom_core_storage`'s key port; published on pub.dev under that name (it had its own repository until 2026-11-29) | `tom_core_storage`, `tom_core_sync`, `tom_kpasslib` |
| [`tom_core_secrets_providers`](tom_core_secrets_providers/README.md) | Secret stores as secrets providers for Tom servers, one library per store family: AWS Secrets Manager and Parameter Store (`aws.dart`), Azure Key Vault (`azure.dart`), Google Cloud Secret Manager (`gcp.dart`), Kubernetes Secrets (`kubernetes.dart`), HashiCorp Vault (`vault.dart`); each implements the secrets port, all but Vault its writing interface too, and the cloud libraries offer their service's key as a key-encryption key for field encryption; `key_import.dart` imports a key into AWS KMS, Vault Transit, Google Cloud KMS or Azure Managed HSM, wrapped, and generates and recovers a tenant key held as recovery shares | `tom_core_secrets`, `tom_core_cloud_credentials`, `tom_crypto` |
| [`tom_core_pkcs11`](tom_core_pkcs11/README.md) | PKCS #11 HSMs as key-encryption keys for Tom servers: an AES key on an HSM's token, kind `pkcs11`, reached with the token's user PIN — the credential tom_core_server keeps in a tenant's own data source — over a minimal `dart:ffi` binding to the vendor's module; imports generated, uploaded and recovered keys onto a token, wrapped; tested against SoftHSM2 in a Linux container | `tom_core_secrets`, `tom_core_secrets_providers`, `tom_crypto` |
| [`tom_core_native_crypto`](tom_core_native_crypto/README.md) | Native Argon2id (libsodium) and native RS256/ES256 signing and verification (BoringSSL) for Tom servers, installed behind tom_crypto's `TomPasswordHasher` and `TomJws` with one call; a program using it is built with `dart build cli` | `tom_crypto` |
| [`tom_core_message_bus_nats`](tom_core_message_bus_nats/README.md) | The NATS JetStream adapter of the Tom message bus: `TomNatsMessageBus`, the `TomMessageBus` contract over a NATS server with JetStream — a stream per topic, a durable pull consumer per consumer group, dead letters to `<topic>.dlq`, the message id as `Nats-Msg-Id` for the server's duplicate detection — passing the bus's conformance suite | `tom_core_message_bus` |
| [`tom_core_message_bus_rabbitmq`](tom_core_message_bus_rabbitmq/README.md) | The RabbitMQ adapter of the Tom message bus: `TomRabbitMqMessageBus`, the `TomMessageBus` contract over a RabbitMQ broker — a durable fanout exchange per topic, a durable queue per consumer group, every publish confirmed by the broker, redeliveries and dead letters as confirmed publishes — on a fork of `dart_amqp` carrying the publisher-confirm fix; passing the bus's conformance suite | `tom_core_message_bus` |
| [`tom_core_message_bus_kafka`](tom_core_message_bus_kafka/README.md) | The Kafka adapter of the Tom message bus: `TomKafkaMessageBus`, the `TomMessageBus` contract over a Kafka cluster through Confluent REST Proxy — a Kafka topic per topic, a consumer group per group, acknowledgement as an offset commit, redelivery in place and ordering per key; passing the bus's conformance suite, the ordering test included | `tom_core_message_bus` |
| [`tom_core_message_bus_aws`](tom_core_message_bus_aws/README.md) | The AWS adapter of the Tom message bus: `TomAwsMessageBus`, the `TomMessageBus` contract over Amazon SNS and SQS through their HTTP APIs, signed with Signature Version 4 and no AWS SDK — an SNS topic per topic, a standard SQS queue per consumer group subscribed with raw message delivery, acknowledgement as `DeleteMessage`, redelivery through the queue's visibility, dead letters to `<topic>.dlq`; no ordering per key, as standard queues do not order; passing the bus's conformance suite | `tom_core_message_bus`, `tom_core_server` |
| [`tom_core_message_bus_gcp`](tom_core_message_bus_gcp/README.md) | The Google Cloud adapter of the Tom message bus: `TomPubSubMessageBus`, the `TomMessageBus` contract over Pub/Sub through its REST API and no Google SDK, authenticated with a service account or the metadata server — a topic per topic, a subscription per consumer group with message ordering enabled, redelivery in place, dead letters to `<topic>.dlq` and ordering per key; passing the bus's conformance suite, the ordering test included | `tom_core_message_bus`, `tom_core_server` |
| [`tom_core_message_bus_azure`](tom_core_message_bus_azure/README.md) | The Azure adapter of the Tom message bus: `TomServiceBusMessageBus`, the `TomMessageBus` contract over Azure Service Bus through AMQP 1.0 — with a minimal AMQP 1.0 client of its own, as Dart has no maintained one — and the management API: a topic per topic, a subscription per consumer group, acknowledgement as complete, redelivery as abandon, dead letters to `<topic>.dlq`; no ordering per key; passing the bus's conformance suite against the Service Bus emulator | `tom_core_message_bus` |
| [`tom_core_openapi`](tom_core_openapi/README.md) | OpenAPI 3.1 for Tom servers: a server's document generated at build time from its endpoint annotations and reflected DTOs, validated against the OpenAPI meta-schema, and a typed Dart client that depends on `package:http` only; the `openapi` command-line tool | `tom_core_server` |
| [`tom_core_relay`](tom_core_relay/README.md) | A relay for Tom servers and their clients: WebSocket rendezvous (pairing under a nameplate and ticket, links), a store-and-forward mailbox read with the recipient's single-use proof, a reverse tunnel through which devices reach a server behind NAT end to end encrypted (Noise NK, X25519 + ML-KEM-768), its clients re-exported where the server shares them | `tom_core_server`, `tom_core_relay_client`, `tom_secure_link` |
| [`tom_core_relay_client`](tom_core_relay_client/README.md) | The relay's clients without the server: pairing, links and the mailbox paced under the relay's per-address limits, the reverse tunnel's device and server ends with the end-to-end stream, the recipient proof and the tunnel wire; no `tom_core_server` in its closure, for phone and desktop apps | `tom_secure_link`, `http`, `crypto` |

Each package keeps its user documentation in its own `doc/` folder. The rules
of `buildkit :check` hold this repository as they hold `tom_core`
(`buildkit :check --scope "$PWD"` here); the settings are the agent container's
`buildkit_master.yaml`, its `scopes:` entry for `tom_ai/core_extension`.

## License

BSD 3-Clause. See [LICENSE](LICENSE). A package that has to be released under
another licence — one that links GPL code, for example — lives in a repository
of its own.

## Disclaimer

This software is provided "as is", without warranty of any kind, express or
implied, including but not limited to the warranties of merchantability and
fitness for a particular purpose. In no event shall the authors, copyright
holders or contributors be liable for any claim, damages or other liability
arising from, out of or in connection with the software or its use. This
section summarises the warranty and liability disclaimer of the licence;
the licence text in [LICENSE](LICENSE) governs.
