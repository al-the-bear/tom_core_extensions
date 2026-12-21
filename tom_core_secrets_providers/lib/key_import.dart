/// @docImport 'src/key_import/key_import.dart';
/// Importing keys into key services, wrapped so they never travel in clear,
/// and generating a tenant key held by a key service and by its keepers'
/// recovery shares.
///
/// A [TomKeyImporter] takes a key held as a `TomProtectedValue` — an AES-256
/// key, or an RSA or EC private key in PKCS #8 — wraps it in memory for the
/// service's import key (`TomRsaAesKeyWrap`) and sends only the wrapped form:
/// `TomAwsKmsKeyImporter` (`aws.dart`), `TomVaultTransitKeyImporter`
/// (`vault.dart`), `TomGcpKmsKeyImporter` (`gcp.dart`) and
/// `TomAzureManagedHsmKeyImporter` (`azure.dart`).
/// [TomTenantKeyGeneration.generate] makes a key, imports it, splits it into
/// recovery shares and forgets it; [TomTenantKeyGeneration.importFile]
/// imports the key of a passphrase-protected file.
library;

export 'src/key_import/key_import.dart'
    show
        TomGeneratedTenantKey,
        TomImportKeyType,
        TomImportedKey,
        TomKeyImporter,
        TomTenantKeyGeneration;
