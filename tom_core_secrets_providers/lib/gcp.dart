/// Google Cloud KMS as a key-encryption key for Tom servers:
/// `TomGcpKmsKeyEncryptionKey` wraps data keys with a Cloud KMS crypto key,
/// authorized by the workload's service account (the metadata server) or a
/// service-account key.
library;

export 'src/gcp/gcp_kms_key.dart';
