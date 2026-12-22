/// @docImport 'src/pkcs11_key_encryption_key.dart';
/// @docImport 'src/pkcs11_key_importer.dart';
/// @docImport 'src/pkcs11_module.dart';
/// PKCS #11 HSMs as key-encryption keys for Tom servers.
///
/// [TomPkcs11KeyEncryptionKey] is an AES key on an HSM's token, reached with
/// the token's user PIN; [TomPkcs11KeyEncryptionKey.register] registers its
/// kind `pkcs11` as one that takes a credential, so a tenant whose HSM cannot
/// trust a workload identity has its PIN kept in its own data source by
/// `tom_core_server`'s `TomTenantKeyEncryption`. [TomPkcs11Module] is the
/// minimal `dart:ffi` binding it is built on, which also provisions a key on
/// a token. [TomPkcs11KeyImporter] imports a key onto a token, wrapped, so a
/// tenant key generated, uploaded or recovered (`TomTenantKeyGeneration`)
/// reaches the HSM without leaving memory in clear.
library;

export 'src/pkcs11_key_encryption_key.dart';
export 'src/pkcs11_key_importer.dart';
export 'src/pkcs11_module.dart';
