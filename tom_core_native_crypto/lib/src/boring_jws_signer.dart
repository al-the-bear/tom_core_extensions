/// RS256 and ES256 through BoringSSL.
library;

import 'dart:ffi' as ffi;
import 'dart:typed_data';

import 'package:boring/boring.dart' as ssl;
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_basics/tom_basics.dart' show TomBaseException;
import 'package:tom_crypto/tom_crypto.dart';

/// A [TomJwsSigner] over BoringSSL.
///
/// Signs and verifies RS256 (RSA PKCS#1 v1.5 with SHA-256, any key size) and
/// ES256 (ECDSA over P-256 with SHA-256, the signature as the raw `r ‖ s` JWS
/// uses). Every other algorithm — HS256, RS384, ES384, … — and a key of the
/// wrong kind answer `null`, and `dart_jsonwebtoken` computes them in Dart.
///
/// A `dart_jsonwebtoken` key is converted to a BoringSSL key once, on first
/// use, and kept with the key object, so signing with the server's one
/// signing key converts it once per process.
class TomBoringJwsSigner implements TomJwsSigner {
  /// Creates the signer.
  TomBoringJwsSigner();

  final Expando<_NativeKey> _converted = Expando('BoringSSL key');

  @override
  Uint8List? sign(String algorithm, jwt.JWTKey key, Uint8List body) {
    final native = _nativeKey(algorithm, key, private: true);
    if (native == null) return null;
    return native.isEc ? _signEc(native, body) : _signRsa(native, body);
  }

  @override
  bool? verify(
    String algorithm,
    jwt.JWTKey key,
    Uint8List body,
    Uint8List signature,
  ) {
    final native = _nativeKey(algorithm, key, private: false);
    if (native == null) return null;
    return native.isEc
        ? _verifyEc(native, body, signature)
        : _verifyRsa(native, body, signature);
  }

  _NativeKey? _nativeKey(
    String algorithm,
    jwt.JWTKey key, {
    required bool private,
  }) {
    final cached = _converted[key];
    if (cached != null) {
      // A key converted once is reused only for what it was converted for:
      // its algorithm, and its role (a private key signs, a public key
      // verifies). Anything else is declined, as a first conversion would
      // decline it — never answered with a signature of another algorithm.
      final fits =
          algorithm == (cached.isEc ? 'ES256' : 'RS256') &&
          private == (key is jwt.RSAPrivateKey || key is jwt.ECPrivateKey);
      return fits ? cached : null;
    }
    final native = switch ((algorithm, key)) {
      ('RS256', final jwt.RSAPrivateKey k) when private => _rsaPrivate(k.key),
      ('RS256', final jwt.RSAPublicKey k) when !private => _rsaPublic(k.key),
      ('ES256', final jwt.ECPrivateKey k) when private && _isP256(k.key) =>
        _ecPrivate(k.key),
      ('ES256', final jwt.ECPublicKey k) when !private && _isP256(k.key) =>
        _ecPublic(k.key),
      _ => null,
    };
    if (native != null) _converted[key] = native;
    return native;
  }

  static bool _isP256(pc.ECAsymmetricKey key) {
    final name = key.parameters?.domainName;
    return name == 'prime256v1' || name == 'secp256r1';
  }

  // ---------------------------------------------------------------------------
  // RSA
  // ---------------------------------------------------------------------------

  static _NativeKey _rsaPrivate(pc.RSAPrivateKey key) {
    // Not key.publicExponent: pointycastle inverts d modulo (p-1)(q-1), which
    // is wrong for many OpenSSL 3 keys (d reduced modulo lambda(n)), and
    // BoringSSL refuses to sign with a pair whose e does not fit d.
    final n = key.modulus!, d = key.privateExponent!;
    final e = RsaKeyHelper.publicExponentOf(key);
    final p = key.p!, q = key.q!;
    final rsa = ssl.RSA_new();
    _check(
      ssl.RSA_set0_key(rsa, _bn(n), _bn(e), _bn(d)) == 1 &&
          ssl.RSA_set0_factors(rsa, _bn(p), _bn(q)) == 1 &&
          ssl.RSA_set0_crt_params(
                rsa,
                _bn(d % (p - BigInt.one)),
                _bn(d % (q - BigInt.one)),
                _bn(q.modInverse(p)),
              ) ==
              1,
      'RSA private key',
    );
    return _NativeKey.rsa(rsa);
  }

  static _NativeKey _rsaPublic(pc.RSAPublicKey key) {
    final rsa = ssl.RSA_new();
    _check(
      ssl.RSA_set0_key(
            rsa,
            _bn(key.modulus!),
            _bn(key.exponent!),
            ffi.nullptr,
          ) ==
          1,
      'RSA public key',
    );
    return _NativeKey.rsa(rsa);
  }

  static Uint8List _signRsa(_NativeKey key, Uint8List body) =>
      _withBytes(body, (data) {
        final ctx = ssl.EVP_MD_CTX_new();
        final length = _alloc<ffi.Size>();
        try {
          _check(
            ssl.EVP_DigestSignInit(
                  ctx,
                  ffi.nullptr,
                  ssl.EVP_sha256(),
                  ffi.nullptr,
                  key.pkey,
                ) ==
                1,
            'RS256 sign init',
          );
          length.value = ssl.RSA_size(key.rsa);
          final out = _alloc<ffi.Uint8>(length.value);
          try {
            _check(
              ssl.EVP_DigestSign(ctx, out, length, data, body.length) == 1,
              'RS256 sign',
            );
            return Uint8List.fromList(out.asTypedList(length.value));
          } finally {
            _alloc.free(out);
          }
        } finally {
          ssl.EVP_MD_CTX_free(ctx);
          _alloc.free(length);
        }
      });

  static bool _verifyRsa(_NativeKey key, Uint8List body, Uint8List signature) =>
      _withBytes(body, (data) {
        return _withBytes(signature, (sig) {
          final ctx = ssl.EVP_MD_CTX_new();
          try {
            if (ssl.EVP_DigestVerifyInit(
                  ctx,
                  ffi.nullptr,
                  ssl.EVP_sha256(),
                  ffi.nullptr,
                  key.pkey,
                ) !=
                1) {
              return false;
            }
            return ssl.EVP_DigestVerify(
                  ctx,
                  sig,
                  signature.length,
                  data,
                  body.length,
                ) ==
                1;
          } finally {
            ssl.EVP_MD_CTX_free(ctx);
            // A failed verification leaves an error on the thread's queue; it
            // is an answer, not an error.
            ssl.ERR_clear_error();
          }
        });
      });

  // ---------------------------------------------------------------------------
  // EC P-256
  // ---------------------------------------------------------------------------

  static _NativeKey _ecPrivate(pc.ECPrivateKey key) {
    final ec = ssl.EC_KEY_new_by_curve_name(ssl.NID_X9_62_prime256v1);
    final d = _bn(key.d!);
    try {
      _check(ssl.EC_KEY_set_private_key(ec, d) == 1, 'EC private key');
      final group = ssl.EC_KEY_get0_group(ec);
      final public = ssl.EC_POINT_new(group);
      try {
        _check(
          ssl.EC_POINT_mul(
                    group,
                    public,
                    d,
                    ffi.nullptr,
                    ffi.nullptr,
                    ffi.nullptr,
                  ) ==
                  1 &&
              ssl.EC_KEY_set_public_key(ec, public) == 1,
          'EC public point',
        );
      } finally {
        ssl.EC_POINT_free(public);
      }
    } finally {
      ssl.BN_free(d);
    }
    return _NativeKey.ec(ec);
  }

  static _NativeKey _ecPublic(pc.ECPublicKey key) {
    final ec = ssl.EC_KEY_new_by_curve_name(ssl.NID_X9_62_prime256v1);
    final x = _bn(key.Q!.x!.toBigInteger()!);
    final y = _bn(key.Q!.y!.toBigInteger()!);
    try {
      _check(
        ssl.EC_KEY_set_public_key_affine_coordinates(ec, x, y) == 1,
        'EC public key',
      );
    } finally {
      ssl.BN_free(x);
      ssl.BN_free(y);
    }
    return _NativeKey.ec(ec);
  }

  static Uint8List _signEc(_NativeKey key, Uint8List body) =>
      _withDigest(body, (digest) {
        final sig = ssl.ECDSA_do_sign(digest, _digestLength, key.ec);
        _check(sig != ffi.nullptr, 'ES256 sign');
        final r = _alloc<ffi.Pointer<ssl.BIGNUM>>();
        final s = _alloc<ffi.Pointer<ssl.BIGNUM>>();
        final out = _alloc<ffi.Uint8>(2 * _coordinateLength);
        try {
          ssl.ECDSA_SIG_get0(sig, r, s);
          _check(
            ssl.BN_bn2bin_padded(out, _coordinateLength, r.value) == 1 &&
                ssl.BN_bn2bin_padded(
                      out + _coordinateLength,
                      _coordinateLength,
                      s.value,
                    ) ==
                    1,
            'ES256 signature',
          );
          return Uint8List.fromList(out.asTypedList(2 * _coordinateLength));
        } finally {
          ssl.ECDSA_SIG_free(sig);
          _alloc
            ..free(r)
            ..free(s)
            ..free(out);
        }
      });

  static bool _verifyEc(_NativeKey key, Uint8List body, Uint8List signature) {
    // JWS writes r ‖ s, 32 bytes each; anything else is not an ES256
    // signature.
    if (signature.length != 2 * _coordinateLength) return false;
    return _withDigest(body, (digest) {
      final sig = ssl.ECDSA_SIG_new();
      final r = _bnFromBytes(signature.sublist(0, _coordinateLength));
      final s = _bnFromBytes(signature.sublist(_coordinateLength));
      try {
        // ECDSA_SIG_set0 takes ownership of r and s.
        _check(ssl.ECDSA_SIG_set0(sig, r, s) == 1, 'ES256 signature');
        return ssl.ECDSA_do_verify(digest, _digestLength, sig, key.ec) == 1;
      } finally {
        ssl.ECDSA_SIG_free(sig);
        ssl.ERR_clear_error();
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  static const int _digestLength = 32;
  static const int _coordinateLength = 32;
  static const ssl.OpenSslAllocator _alloc = ssl.opensslAllocator;

  static T _withBytes<T>(
    List<int> bytes,
    T Function(ffi.Pointer<ffi.Uint8>) f,
  ) {
    final pointer = _alloc<ffi.Uint8>(bytes.isEmpty ? 1 : bytes.length);
    try {
      pointer.asTypedList(bytes.length).setAll(0, bytes);
      return f(pointer);
    } finally {
      _alloc.free(pointer);
    }
  }

  static T _withDigest<T>(
    Uint8List body,
    T Function(ffi.Pointer<ffi.Uint8>) f,
  ) => _withBytes(body, (data) {
    final digest = _alloc<ffi.Uint8>(_digestLength);
    final length = _alloc<ffi.UnsignedInt>();
    try {
      _check(
        ssl.EVP_Digest(
              data.cast(),
              body.length,
              digest,
              length,
              ssl.EVP_sha256(),
              ffi.nullptr,
            ) ==
            1,
        'SHA-256',
      );
      return f(digest);
    } finally {
      _alloc
        ..free(digest)
        ..free(length);
    }
  });

  /// A new BIGNUM holding [value] (non-negative).
  static ffi.Pointer<ssl.BIGNUM> _bn(BigInt value) =>
      _bnFromBytes(_unsignedBytes(value));

  static ffi.Pointer<ssl.BIGNUM> _bnFromBytes(List<int> bytes) =>
      _withBytes(bytes, (pointer) {
        final bn = ssl.BN_bin2bn(pointer, bytes.length, ffi.nullptr);
        _check(bn != ffi.nullptr, 'BIGNUM');
        return bn;
      });

  static Uint8List _unsignedBytes(BigInt value) {
    var hex = value.toRadixString(16);
    if (hex.length.isOdd) hex = '0$hex';
    return Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
  }

  static void _check(bool ok, String what) {
    if (ok) return;
    final reasons = _errorQueue();
    throw TomNativeCryptoException(
      'native_crypto.error.boringssl',
      'BoringSSL could not compute $what'
          '${reasons.isEmpty ? '' : ': ${reasons.join('; ')}'}.',
      parameters: {'operation': what, 'boringssl': reasons},
    );
  }

  /// BoringSSL's error queue of this thread as its own texts, oldest first;
  /// the queue is emptied.
  static List<String> _errorQueue() {
    final reasons = <String>[];
    final buffer = _alloc<ffi.Char>(_errorTextLength);
    try {
      for (
        var code = ssl.ERR_get_error();
        code != 0;
        code = ssl.ERR_get_error()
      ) {
        ssl.ERR_error_string_n(code, buffer, _errorTextLength);
        reasons.add(_cString(buffer.cast<ffi.Uint8>()));
      }
    } finally {
      _alloc.free(buffer);
      ssl.ERR_clear_error();
    }
    return reasons;
  }

  static const int _errorTextLength = 256;

  static String _cString(ffi.Pointer<ffi.Uint8> text) {
    final bytes = text.asTypedList(_errorTextLength);
    final end = bytes.indexOf(0);
    return String.fromCharCodes(bytes.sublist(0, end < 0 ? bytes.length : end));
  }
}

/// A BoringSSL key, freed with the `dart_jsonwebtoken` key it was made from.
final class _NativeKey implements ffi.Finalizable {
  _NativeKey.rsa(this.rsa) : ec = ffi.nullptr, isEc = false {
    pkey = ssl.EVP_PKEY_new();
    ssl.EVP_PKEY_set1_RSA(pkey, rsa);
    _attach();
  }

  _NativeKey.ec(this.ec) : rsa = ffi.nullptr, isEc = true {
    pkey = ssl.EVP_PKEY_new();
    ssl.EVP_PKEY_set1_EC_KEY(pkey, ec);
    _attach();
  }

  final ffi.Pointer<ssl.RSA> rsa;
  final ffi.Pointer<ssl.EC_KEY> ec;
  final bool isEc;
  late final ffi.Pointer<ssl.EVP_PKEY> pkey;

  static final _freePkey = ffi.NativeFinalizer(
    ssl.addresses.EVP_PKEY_free.cast(),
  );
  static final _freeRsa = ffi.NativeFinalizer(ssl.addresses.RSA_free.cast());
  static final _freeEc = ffi.NativeFinalizer(ssl.addresses.EC_KEY_free.cast());

  void _attach() {
    _freePkey.attach(this, pkey.cast());
    // The EVP_PKEY holds a reference of its own; this one is ours.
    if (isEc) {
      _freeEc.attach(this, ec.cast());
    } else {
      _freeRsa.attach(this, rsa.cast());
    }
  }
}

/// A native computation failed — a key BoringSSL refuses, or an operation it
/// could not complete.
class TomNativeCryptoException extends TomBaseException {
  /// Creates the exception with a message [key] and [defaultUserMessage].
  TomNativeCryptoException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.rootException,
  });
}
