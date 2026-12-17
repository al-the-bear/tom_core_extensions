# Google Cloud Secret Manager

`gcp.dart`'s `TomGcpSecretManagerProvider` reads the secrets of one project
through Secret Manager's REST API, and writes them
([writing_secrets.md](writing_secrets.md)).

## The reference

```text
secret:gcp:<secret>[/<version>][#<field>]
```

`secret:gcp:db-password` reads `versions/latest`; `secret:gcp:db-password/3`
a fixed version. The version a value came with is the version's number. A
secret whose payload is a JSON object is read a field at a time:
`secret:gcp:db#password`. A payload that is not UTF-8 text is refused
(`secrets.gcp.binary_not_text`).

## Registering the provider

```dart
import 'dart:io';

import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/gcp.dart';

void register() {
  TomSecrets.register(
    TomGcpSecretManagerProvider(
      project: 'my-project',
      token: TomGoogleMetadataCredential().source, // the workload's account
    ),
  );
}

void registerFromConfiguration() {
  TomSecrets.register(TomGcpSecretManagerProvider.fromConfiguration(
    environment: Platform.environment,
  ));
}
```

## Configuration

```yaml
secrets:
  gcp:
    project: my-project              # or GOOGLE_CLOUD_PROJECT
    serviceAccountKeyFile: key.json  # or GOOGLE_APPLICATION_CREDENTIALS
    endpoint: https://...            # a private endpoint, a test
```

Without a key file the token comes from the metadata server — the service
account a Compute Engine instance, a GKE workload or a Cloud Run service runs
as (`TomGoogleMetadataCredential` of `tom_core_cloud_credentials`); with one,
the JWT-bearer grant of the key (`TomGoogleServiceAccountCredential`). The
account needs `roles/secretmanager.secretAccessor` to read, and
`roles/secretmanager.admin` (or a role with `secrets.create`, `.update`,
`.delete`, `.list`, `versions.add`) to write.

## Error keys

| Key | When |
| --- | ---- |
| `secrets.gcp.config.missing_project` | No project in the configuration or `GOOGLE_CLOUD_PROJECT`. |
| `secrets.gcp.config.unreadable_key` | The service-account key file cannot be read. |
| `secrets.gcp.binary_not_text` | The payload is not UTF-8 text. |
| `secrets.fetch.not_found` | No such secret or version. |
| `secrets.fetch.failed` | Anything else a read fails with. |

Writing adds the `secrets.write.*` keys ([writing_secrets.md](writing_secrets.md#failures)).

## Verification

`test/gcp/gcp_secret_manager_test.dart`, against a fake of the REST API:
versions read (latest and named), a put that creates and adds versions with
labels, labels and ids refused before sending, listing over pages, delete, and
refusal without permission.
