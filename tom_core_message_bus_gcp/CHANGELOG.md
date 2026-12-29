# Changelog

## Unreleased

- The `gcp` suite runs with `testkit :test --profile gcp`, declared in the
  `test-profiles:` section of `buildkit.yaml`; `tool/run_gcp_tests.sh` is gone.

## 0.3.0

- **Breaking:** `TomPubSubMessageBus.metadataServer` is
  `tom_core_cloud_credentials`' `TomGoogleMetadataCredential` (^1.2.0) as a
  token source; the bus has no metadata-server code of its own. A failure is a
  `TomCloudCredentialException` — `cloud_credentials.gcp_metadata.unreachable`,
  `.refused` or `.malformed` — instead of `message_bus.pubsub.no_token`, which
  is gone. `environment` names another metadata server in `GCE_METADATA_HOST`.

## 0.2.0

- **Breaking:** `TomPubSubMessageBus.serviceAccountCredential` returns a
  `TomGoogleServiceAccountCredential` from `tom_core_cloud_credentials` (the
  Google OAuth JWT-bearer grant for any scope) instead of `tom_core_server`'s
  FCM push credential; `token()`, `invalidate()`, `scope` and `projectId` are
  unchanged, and a bad key file is refused with a `TomCloudCredentialException`
  (`cloud_credentials.service_account.bad_json` / `bad_key`).
- `tom_core_server` is now only a dev dependency (the relay test): a consumer
  of this package resolves 35 packages instead of 72, and none of the server's
  database drivers, PDF renderer, OpenTelemetry or shelf.

## 0.1.0

The first release: the Google Cloud adapter of the Tom message bus, in
`tom_core_extensions`.

- **`TomPubSubMessageBus`**: a `TomMessageBus` over Google Cloud Pub/Sub,
  through its REST API, with no Google SDK. A constructor over a `projectId`
  (`token`, `endpoint` defaulting to `https://pubsub.googleapis.com/`,
  `namePrefix` `tombus`, `ackDeadline` 60 seconds, `fetchWait` 500 ms,
  `redeliveryDelay` 100 ms, `httpClient`, `clock`). The requests go through
  `tom_core_kernel`'s `TomResilientClient` unless a client is passed.
- **Authentication**: `TomGcpTokenSource`, the access token of every request;
  `serviceAccount(keyJson, projectId, endpoint, namePrefix)`, a bus
  authenticated with a service-account key file through `tom_core_server`'s
  `TomFcmServiceAccountCredential` asking for `pubsubScope`
  (`serviceAccountCredential`); `metadataServer()`, a token source asking the
  host's metadata server, cached until a minute before the token expires; no
  token for the emulator.
- **The mapping onto Pub/Sub**: a topic per topic,
  `<namePrefix>-<topic>-<hash>`; a subscription per group,
  `<namePrefix>-<topic>-<group>-<hash>`, with message ordering enabled and the
  ack deadline `ackDeadline`; an ephemeral group as a subscription of the bus's
  own, deleted when its last consumer cancels. A topic or subscription that
  exists is taken.
- **Consuming**: a loop per subscription pulling one message at a time with
  `returnImmediately`, pausing `fetchWait` when the pull is empty.
- **Settling**: acknowledge is `acknowledge`; a redelivery handles the message
  again in place, `redeliveryDelay` apart, its ack deadline extended between
  attempts, the attempt counted by the consumer; a dead letter is published to
  `<topic>.dlq`, then the message acknowledged. Each delivery goes through
  `tomDispatch`, each dead letter is `tomDeadLetter`.
- **The message**: one JSON envelope in the base64 message data,
  `{id, key, publishedAt, headers, payload}` (`envelopeOf`, `messageOf`), the
  message's key as its `orderingKey`.
- **Capabilities**: ordering per key.
- **Names and helpers**: `topicIdOf`, `subscriptionIdOf`, `topicName`; `call`,
  the REST call, and `PubSubError`, an error answer.
- **Error keys**: `message_bus.pubsub.topic_failed`,
  `message_bus.pubsub.publish_failed`, `message_bus.pubsub.consumer_failed`,
  `message_bus.pubsub.no_project`, `message_bus.pubsub.no_token`.
- **Tests**: the offline unit suite GB-U1 to GB-U10 against a mock client; the
  bus's conformance suite MB-C1 to MB-C20, the relay test GB-I1 and the example
  against the Pub/Sub emulator, tagged `gcp` and run by `tool/run_gcp_tests.sh`
  (22 passed, none skipped).
- **Example**: `example/gcp_message_bus_example.dart`.
