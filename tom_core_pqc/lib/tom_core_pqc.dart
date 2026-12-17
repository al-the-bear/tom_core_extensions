/// Post-quantum device signatures for Tom servers: ML-DSA-65 and the
/// composite ML-DSA-65 + Ed25519, registered with tom_crypto's
/// `TomSignatures` by `TomPqcSignatures.install()`.
///
/// See `doc/pqc_signatures.md`.
library;

export 'src/pqc_signatures.dart';
export 'src/server_identity.dart';
