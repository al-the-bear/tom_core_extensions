/// Keys imported onto a PKCS #11 token — SoftHSM2 in a Linux container,
/// started by `tool/run_pkcs11_tests.sh` — through `TomPkcs11KeyImporter`, and
/// each checked against its material: a generated tenant key by a value the
/// HSM encrypts under it that opens in software with the key restored from
/// its recovery shares; the RSA key of an encrypted PKCS #8 file and of a
/// PKCS #12 file by a signature the HSM makes that verifies in software; the
/// EC key of a PKCS #12 file likewise.
///
/// Skips itself where `TOM_PKCS11_MODULE` names no module; the token
/// `TOM_PKCS11_TOKEN` (default `acme`) takes the user PIN `TOM_PKCS11_PIN`
/// (default `1234`).
@Tags(['pkcs11'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/asn1.dart' as asn1;
import 'package:pointycastle/export.dart' as pc;
import 'package:test/test.dart';
import 'package:tom_core_pkcs11/tom_core_pkcs11.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';
import 'package:tom_core_secrets_providers/key_import.dart';
import 'package:tom_crypto/tom_crypto.dart';

final String? _module = Platform.environment['TOM_PKCS11_MODULE'];
final String _token = Platform.environment['TOM_PKCS11_TOKEN'] ?? 'acme';
final String _pin = Platform.environment['TOM_PKCS11_PIN'] ?? '1234';

const _passphrase = 'tenant key passphrase';

Uint8List _fixture(String name) =>
    File('test/fixtures/key_files/$name').readAsBytesSync();

TomProtectedValue _protected(String text) =>
    TomProtectedValue.fromBytes(Uint8List.fromList(utf8.encode(text)));

T _onToken<T>(T Function(TomPkcs11Session session) body) =>
    TomPkcs11Module.open(
      _module!,
    ).withSession(_token, Uint8List.fromList(utf8.encode(_pin)), body);

/// The RSA public key of the PKCS #8 key [der].
RSAPublicKey _rsaPublicOf(Uint8List der) {
  final private = RsaKeyHelper.parsePrivateKeyFromPem(
    '-----BEGIN PRIVATE KEY-----\n${base64.encode(der)}\n'
    '-----END PRIVATE KEY-----\n',
  );
  return RSAPublicKey(private.modulus!, private.publicExponent!);
}

/// The P-256 public point of the PKCS #8 EC key [der]: the private scalar
/// times the generator.
pc.ECPublicKey _ecPublicOf(Uint8List der) {
  final info = asn1.ASN1Parser(der).nextObject() as asn1.ASN1Sequence;
  final inner = (info.elements![2] as asn1.ASN1OctetString).valueBytes!;
  final ecKey = asn1.ASN1Parser(inner).nextObject() as asn1.ASN1Sequence;
  final d = (ecKey.elements![1] as asn1.ASN1OctetString).valueBytes!;
  var scalar = BigInt.zero;
  for (final b in d) {
    scalar = (scalar << 8) | BigInt.from(b);
  }
  final curve = pc.ECCurve_secp256r1();
  return pc.ECPublicKey(curve.G * scalar, curve);
}

Matcher _failedWith(String key) =>
    throwsA(isA<TomSecretsException>().having((e) => e.key, 'key', key));

void main() {
  final skip = _module == null || !File(_module!).existsSync()
      ? 'No PKCS #11 module (TOM_PKCS11_MODULE) — run '
            'tool/run_pkcs11_tests.sh'
      : null;
  final run = DateTime.now().microsecondsSinceEpoch;
  late TomPkcs11KeyImporter importer;

  setUp(() {
    importer = TomPkcs11KeyImporter(
      module: _module ?? '',
      tokenLabel: _token,
      pin: _protected(_pin),
    );
  });

  test('PI-1: a generated tenant key is imported; a value the HSM encrypts '
      'under it opens in software with the key its shares restore', () async {
    final name = 'tenant-$run-1';
    final generated = await TomTenantKeyGeneration.generate(importer, name);
    expect(generated.imported.service, 'pkcs11');
    expect(generated.imported.keyId, '$_token/$name');
    final hsmKey = TomPkcs11KeyEncryptionKey(
      id: name,
      module: _module!,
      tokenLabel: _token,
      keyLabel: name,
      pin: _protected(_pin),
    );
    final sealed = await hsmKey.wrap(utf8.encode('tenant data'), keyId: 'd1');
    final restored = TomTenantKeyGeneration.recover(
      generated.shares.take(3),
      fingerprint: generated.fingerprint,
    );
    final opened = restored.withRevealed(
      (key) => TomAead.aes256Gcm.openCombined(
        key,
        sealed,
        aad: utf8.encode('tom-data-key:d1'),
      ),
    );
    expect(utf8.decode(opened), 'tenant data');
  }, skip: skip);

  test('PI-2: the key stays on the token: its value cannot be read', () async {
    final name = 'tenant-$run-2';
    await TomTenantKeyGeneration.generate(importer, name);
    _onToken((session) {
      final handle = session.findSecretKey(name)!;
      expect(
        session.attributeValue(handle, TomPkcs11Attributes.valueLen),
        isNotEmpty,
      );
      // CKA_VALUE of a sensitive key is refused.
      expect(
        () => session.attributeValue(handle, 0x11),
        throwsA(isA<TomPkcs11Exception>()),
      );
    });
  }, skip: skip);

  for (final file in ['rsa_pbes2_aes256.pem', 'rsa_aes256.p12']) {
    test('PI-3: the RSA key of $file is imported; a signature the HSM makes '
        'verifies with the file\'s public key', () async {
      final name = 'rsa-$run-${file.hashCode}';
      final imported = await TomTenantKeyGeneration.importFile(
        importer,
        name,
        _fixture(file),
        TomProtectedValue.of(_passphrase),
      );
      expect(imported.type, TomImportKeyType.rsa2048);
      final data = Uint8List.fromList(utf8.encode('signed on the token'));
      final signature = _onToken(
        (session) => session.sign(
          session.findObject(TomPkcs11Classes.privateKey, name)!,
          TomPkcs11Mechanisms.sha256RsaPkcs,
          data,
        ),
      );
      expect(
        rsaVerify(_rsaPublicOf(_fixture('rsa_plain.der')), data, signature),
        isTrue,
      );
    }, skip: skip);
  }

  test('PI-4: the EC key of a PKCS #12 file is imported; an ECDSA signature '
      'the HSM makes verifies with its public point', () async {
    final name = 'ec-$run';
    final imported = await TomTenantKeyGeneration.importFile(
      importer,
      name,
      _fixture('ec_nocerts.p12'),
      TomProtectedValue.of(_passphrase),
    );
    expect(imported.type, TomImportKeyType.ecP256);
    final digest = pc.SHA256Digest().process(
      Uint8List.fromList(utf8.encode('signed on the token')),
    );
    final raw = _onToken(
      (session) => session.sign(
        session.findObject(TomPkcs11Classes.privateKey, name)!,
        TomPkcs11Mechanisms.ecdsa,
        digest,
      ),
    );
    BigInt big(List<int> bytes) =>
        bytes.fold(BigInt.zero, (v, b) => (v << 8) | BigInt.from(b));
    final verifier = pc.ECDSASigner()
      ..init(
        false,
        pc.PublicKeyParameter<pc.ECPublicKey>(
          _ecPublicOf(_fixture('ec_plain.der')),
        ),
      );
    expect(
      verifier.verifySignature(
        digest,
        pc.ECSignature(big(raw.sublist(0, 32)), big(raw.sublist(32))),
      ),
      isTrue,
    );
  }, skip: skip);

  test('PI-5: a generated key recovered from its shares into the HSM is the '
      'same key: what one wraps, the other unwraps', () async {
    final generated = await TomTenantKeyGeneration.generate(
      importer,
      'lost-$run',
    );
    await TomTenantKeyGeneration.recoverInto(
      importer,
      'recovered-$run',
      generated.shares.skip(2),
      fingerprint: generated.fingerprint,
    );
    TomPkcs11KeyEncryptionKey hsmKey(String label) => TomPkcs11KeyEncryptionKey(
      id: label,
      module: _module!,
      tokenLabel: _token,
      keyLabel: label,
      pin: _protected(_pin),
    );
    final wrapped = await hsmKey(
      'lost-$run',
    ).wrap(List<int>.generate(32, (i) => i), keyId: 'd');
    expect(
      await hsmKey('recovered-$run').unwrap(wrapped, keyId: 'd'),
      List<int>.generate(32, (i) => i),
    );
  }, skip: skip);

  test(
    'PI-6: a name the token holds is refused; a wrong PIN fails (401)',
    () async {
      final name = 'tenant-$run-6';
      await TomTenantKeyGeneration.generate(importer, name);
      await expectLater(
        TomTenantKeyGeneration.generate(importer, name),
        _failedWith('secrets.key_import.exists'),
      );
      await expectLater(
        TomTenantKeyGeneration.generate(
          TomPkcs11KeyImporter(
            module: _module!,
            tokenLabel: _token,
            pin: _protected('0000'),
          ),
          'tenant-$run-6b',
        ),
        throwsA(
          isA<TomSecretsException>()
              .having((e) => e.key, 'key', 'secrets.key_import.failed')
              .having((e) => e.parameters?['status'], 'status', 401),
        ),
      );
    },
    skip: skip,
  );
}
