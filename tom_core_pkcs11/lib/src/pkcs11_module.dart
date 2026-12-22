/// A PKCS #11 module (an HSM's or a software token's shared library) through
/// `dart:ffi`: the few functions a key-encryption key needs — find a token by
/// its label, log in with the user PIN, find a secret key by its label,
/// AES-GCM encrypt and decrypt with it — and generating and destroying such a
/// key, to provision a token.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// A PKCS #11 call that did not answer `CKR_OK`; [code] is its `CK_RV`.
class TomPkcs11Exception implements Exception {
  /// The failure of [function] with [code].
  const TomPkcs11Exception(this.function, this.code, [this.detail]);

  /// The PKCS #11 function, e.g. `C_Login`.
  final String function;

  /// The `CK_RV` it answered; `-1` for a failure before any call (the module
  /// would not load, the token or the key is not there).
  final int code;

  /// What else is known.
  final String? detail;

  /// The code's `CKR_` name, where it is one this binding names.
  String get codeName => _ckrNames[code] ?? '0x${code.toRadixString(16)}';

  @override
  String toString() =>
      'TomPkcs11Exception: $function answered $codeName'
      '${detail == null ? '' : ' — $detail'}';
}

/// `CK_RV` values the binding names.
abstract final class TomPkcs11Codes {
  /// The call succeeded.
  static const int ok = 0x0;

  /// The token did something it should not.
  static const int generalError = 0x5;

  /// The token failed.
  static const int deviceError = 0x30;

  /// The token is gone.
  static const int deviceRemoved = 0x32;

  /// The key is not (or no longer) a key.
  static const int keyHandleInvalid = 0x60;

  /// The key may not do that.
  static const int keyFunctionNotPermitted = 0x68;

  /// The object is gone.
  static const int objectHandleInvalid = 0x82;

  /// The PIN is wrong.
  static const int pinIncorrect = 0xA0;

  /// The PIN is locked.
  static const int pinLocked = 0xA4;

  /// No token is in the slot.
  static const int tokenNotPresent = 0xE0;

  /// The user is logged in already.
  static const int userAlreadyLoggedIn = 0x100;

  /// The library was initialized already.
  static const int alreadyInitialized = 0x191;

  /// An encrypted value does not decrypt (a GCM tag that does not verify).
  static const int encryptedDataInvalid = 0x40;

  /// An encrypted value of a length that cannot decrypt.
  static const int encryptedDataLenRange = 0x41;
}

const Map<int, String> _ckrNames = {
  0x0: 'CKR_OK',
  0x5: 'CKR_GENERAL_ERROR',
  0x30: 'CKR_DEVICE_ERROR',
  0x32: 'CKR_DEVICE_REMOVED',
  0x40: 'CKR_ENCRYPTED_DATA_INVALID',
  0x41: 'CKR_ENCRYPTED_DATA_LEN_RANGE',
  0x60: 'CKR_KEY_HANDLE_INVALID',
  0x68: 'CKR_KEY_FUNCTION_NOT_PERMITTED',
  0x82: 'CKR_OBJECT_HANDLE_INVALID',
  0xA0: 'CKR_PIN_INCORRECT',
  0xA4: 'CKR_PIN_LOCKED',
  0xB3: 'CKR_SESSION_HANDLE_INVALID',
  0xE0: 'CKR_TOKEN_NOT_PRESENT',
  0x100: 'CKR_USER_ALREADY_LOGGED_IN',
  0x101: 'CKR_USER_NOT_LOGGED_IN',
  0x191: 'CKR_CRYPTOKI_ALREADY_INITIALIZED',
};

// --- The C types ----------------------------------------------------------

final class _CkAttribute extends Struct {
  @UnsignedLong()
  external int type;
  external Pointer<Void> pValue;
  @UnsignedLong()
  external int ulValueLen;
}

final class _CkMechanism extends Struct {
  @UnsignedLong()
  external int mechanism;
  external Pointer<Void> pParameter;
  @UnsignedLong()
  external int ulParameterLen;
}

final class _CkGcmParams extends Struct {
  external Pointer<Uint8> pIv;
  @UnsignedLong()
  external int ulIvLen;
  @UnsignedLong()
  external int ulIvBits;
  external Pointer<Uint8> pAAD;
  @UnsignedLong()
  external int ulAADLen;
  @UnsignedLong()
  external int ulTagBits;
}

final class _CkInitializeArgs extends Struct {
  external Pointer<Void> createMutex;
  external Pointer<Void> destroyMutex;
  external Pointer<Void> lockMutex;
  external Pointer<Void> unlockMutex;
  @UnsignedLong()
  external int flags;
  external Pointer<Void> pReserved;
}

typedef _RvPtrNative = UnsignedLong Function(Pointer<Void>);
typedef _RvPtr = int Function(Pointer<Void>);
typedef _GetFunctionListNative = UnsignedLong Function(Pointer<Pointer<Void>>);
typedef _GetFunctionList = int Function(Pointer<Pointer<Void>>);
typedef _GetSlotListNative =
    UnsignedLong Function(Uint8, Pointer<UnsignedLong>, Pointer<UnsignedLong>);
typedef _GetSlotList =
    int Function(int, Pointer<UnsignedLong>, Pointer<UnsignedLong>);
typedef _GetTokenInfoNative =
    UnsignedLong Function(UnsignedLong, Pointer<Uint8>);
typedef _GetTokenInfo = int Function(int, Pointer<Uint8>);
typedef _OpenSessionNative =
    UnsignedLong Function(
      UnsignedLong,
      UnsignedLong,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<UnsignedLong>,
    );
typedef _OpenSession =
    int Function(int, int, Pointer<Void>, Pointer<Void>, Pointer<UnsignedLong>);
typedef _HandleNative = UnsignedLong Function(UnsignedLong);
typedef _Handle = int Function(int);
typedef _LoginNative =
    UnsignedLong Function(
      UnsignedLong,
      UnsignedLong,
      Pointer<Uint8>,
      UnsignedLong,
    );
typedef _Login = int Function(int, int, Pointer<Uint8>, int);
typedef _FindInitNative =
    UnsignedLong Function(UnsignedLong, Pointer<_CkAttribute>, UnsignedLong);
typedef _FindInit = int Function(int, Pointer<_CkAttribute>, int);
typedef _FindNative =
    UnsignedLong Function(
      UnsignedLong,
      Pointer<UnsignedLong>,
      UnsignedLong,
      Pointer<UnsignedLong>,
    );
typedef _Find =
    int Function(int, Pointer<UnsignedLong>, int, Pointer<UnsignedLong>);
typedef _CryptInitNative =
    UnsignedLong Function(UnsignedLong, Pointer<_CkMechanism>, UnsignedLong);
typedef _CryptInit = int Function(int, Pointer<_CkMechanism>, int);
typedef _CryptNative =
    UnsignedLong Function(
      UnsignedLong,
      Pointer<Uint8>,
      UnsignedLong,
      Pointer<Uint8>,
      Pointer<UnsignedLong>,
    );
typedef _Crypt =
    int Function(
      int,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      Pointer<UnsignedLong>,
    );
typedef _GenerateKeyNative =
    UnsignedLong Function(
      UnsignedLong,
      Pointer<_CkMechanism>,
      Pointer<_CkAttribute>,
      UnsignedLong,
      Pointer<UnsignedLong>,
    );
typedef _GenerateKey =
    int Function(
      int,
      Pointer<_CkMechanism>,
      Pointer<_CkAttribute>,
      int,
      Pointer<UnsignedLong>,
    );
typedef _DestroyNative = UnsignedLong Function(UnsignedLong, UnsignedLong);
typedef _Destroy = int Function(int, int);

// Positions in CK_FUNCTION_LIST (PKCS #11 v2.40), after its CK_VERSION.
const int _cInitialize = 0;
const int _cGetSlotList = 4;
const int _cGetTokenInfo = 6;
const int _cOpenSession = 12;
const int _cCloseSession = 13;
const int _cLogin = 18;
const int _cDestroyObject = 22;
const int _cFindObjectsInit = 26;
const int _cFindObjects = 27;
const int _cFindObjectsFinal = 28;
const int _cEncryptInit = 29;
const int _cEncrypt = 30;
const int _cDecryptInit = 33;
const int _cDecrypt = 34;
const int _cGenerateKey = 58;

const int _ckaClass = 0x0;
const int _ckaToken = 0x1;
const int _ckaPrivate = 0x2;
const int _ckaLabel = 0x3;
const int _ckaKeyType = 0x100;
const int _ckaSensitive = 0x103;
const int _ckaEncrypt = 0x104;
const int _ckaDecrypt = 0x105;
const int _ckaValueLen = 0x161;
const int _ckaExtractable = 0x162;
const int _ckoSecretKey = 0x4;
const int _ckkAes = 0x1F;
const int _ckmAesKeyGen = 0x1080;
const int _ckmAesGcm = 0x1087;
const int _ckuUser = 1;
const int _ckfRwSession = 0x2;
const int _ckfSerialSession = 0x4;
const int _ckfOsLockingOk = 0x2;

/// A loaded PKCS #11 module, initialized once per process and path.
class TomPkcs11Module {
  TomPkcs11Module._(this.path, this._functions);

  static final Map<String, TomPkcs11Module> _loaded = {};

  /// The module at [path] (e.g. `/usr/lib/softhsm/libsofthsm2.so`), loaded
  /// and initialized on first use. Throws [TomPkcs11Exception] when it does
  /// not load or initialize.
  static TomPkcs11Module open(String path) => _loaded[path] ??= _load(path);

  static TomPkcs11Module _load(String path) {
    final DynamicLibrary library;
    try {
      library = DynamicLibrary.open(path);
    } on ArgumentError catch (error) {
      throw TomPkcs11Exception('dlopen', -1, '$path: $error');
    }
    final getList = library
        .lookupFunction<_GetFunctionListNative, _GetFunctionList>(
          'C_GetFunctionList',
        );
    final list = calloc<Pointer<Void>>();
    try {
      _check('C_GetFunctionList', getList(list));
      final module = TomPkcs11Module._(path, list.value);
      final args = calloc<_CkInitializeArgs>()..ref.flags = _ckfOsLockingOk;
      try {
        final rv = module._initialize(args.cast());
        if (rv != TomPkcs11Codes.alreadyInitialized) {
          _check('C_Initialize', rv);
        }
      } finally {
        calloc.free(args);
      }
      return module;
    } finally {
      calloc.free(list);
    }
  }

  /// Where the module was loaded from.
  final String path;

  final Pointer<Void> _functions;

  Pointer<NativeFunction<N>> _ptr<N extends Function>(int index) =>
      // CK_FUNCTION_LIST starts with CK_VERSION (two bytes), padded to a
      // pointer's alignment, then one function pointer per function.
      Pointer<Pointer<NativeFunction<N>>>.fromAddress(
        _functions.address + sizeOf<Pointer>() * (index + 1),
      ).value;

  late final _RvPtr _initialize = _ptr<_RvPtrNative>(
    _cInitialize,
  ).asFunction<_RvPtr>();
  late final _GetSlotList _getSlotList = _ptr<_GetSlotListNative>(
    _cGetSlotList,
  ).asFunction<_GetSlotList>();
  late final _GetTokenInfo _getTokenInfo = _ptr<_GetTokenInfoNative>(
    _cGetTokenInfo,
  ).asFunction<_GetTokenInfo>();
  late final _OpenSession _openSession = _ptr<_OpenSessionNative>(
    _cOpenSession,
  ).asFunction<_OpenSession>();
  late final _Handle _closeSession = _ptr<_HandleNative>(
    _cCloseSession,
  ).asFunction<_Handle>();
  late final _Login _login = _ptr<_LoginNative>(_cLogin).asFunction<_Login>();
  late final _Destroy _destroyObject = _ptr<_DestroyNative>(
    _cDestroyObject,
  ).asFunction<_Destroy>();
  late final _FindInit _findObjectsInit = _ptr<_FindInitNative>(
    _cFindObjectsInit,
  ).asFunction<_FindInit>();
  late final _Find _findObjects = _ptr<_FindNative>(
    _cFindObjects,
  ).asFunction<_Find>();
  late final _Handle _findObjectsFinal = _ptr<_HandleNative>(
    _cFindObjectsFinal,
  ).asFunction<_Handle>();
  late final _CryptInit _encryptInit = _ptr<_CryptInitNative>(
    _cEncryptInit,
  ).asFunction<_CryptInit>();
  late final _Crypt _encrypt = _ptr<_CryptNative>(
    _cEncrypt,
  ).asFunction<_Crypt>();
  late final _CryptInit _decryptInit = _ptr<_CryptInitNative>(
    _cDecryptInit,
  ).asFunction<_CryptInit>();
  late final _Crypt _decrypt = _ptr<_CryptNative>(
    _cDecrypt,
  ).asFunction<_Crypt>();
  late final _GenerateKey _generateKey = _ptr<_GenerateKeyNative>(
    _cGenerateKey,
  ).asFunction<_GenerateKey>();

  static void _check(String function, int rv) {
    if (rv != TomPkcs11Codes.ok) throw TomPkcs11Exception(function, rv);
  }

  /// The slot holding the token labelled [tokenLabel]. Throws
  /// [TomPkcs11Exception] (`CKR_TOKEN_NOT_PRESENT`) when no token has it.
  int slotOf(String tokenLabel) {
    final count = calloc<UnsignedLong>();
    try {
      final getSlots = _getSlotList;
      _check('C_GetSlotList', getSlots(1, nullptr, count));
      final slots = calloc<UnsignedLong>(count.value == 0 ? 1 : count.value);
      final info = calloc<Uint8>(1024);
      try {
        _check('C_GetSlotList', getSlots(1, slots, count));
        final getInfo = _getTokenInfo;
        for (var i = 0; i < count.value; i++) {
          _check('C_GetTokenInfo', getInfo(slots[i], info));
          // CK_TOKEN_INFO starts with its label: 32 bytes, padded with spaces.
          final label = String.fromCharCodes(info.asTypedList(32)).trimRight();
          if (label == tokenLabel) return slots[i];
        }
      } finally {
        calloc
          ..free(slots)
          ..free(info);
      }
    } finally {
      calloc.free(count);
    }
    throw TomPkcs11Exception(
      'C_GetTokenInfo',
      TomPkcs11Codes.tokenNotPresent,
      'no token labelled "$tokenLabel"',
    );
  }

  /// Runs [body] in a read-write session on [tokenLabel]'s slot, logged in
  /// as the user with [pin]; the session is closed afterwards, and with it
  /// the login when it was the last.
  T withSession<T>(
    String tokenLabel,
    Uint8List pin,
    T Function(TomPkcs11Session session) body,
  ) {
    final slot = slotOf(tokenLabel);
    final handle = calloc<UnsignedLong>();
    final open = _openSession;
    try {
      _check(
        'C_OpenSession',
        open(slot, _ckfSerialSession | _ckfRwSession, nullptr, nullptr, handle),
      );
    } catch (_) {
      calloc.free(handle);
      rethrow;
    }
    final session = TomPkcs11Session._(this, handle.value);
    calloc.free(handle);
    try {
      session._login(pin);
      return body(session);
    } finally {
      _closeSession(session._handle);
    }
  }
}

/// An open session of a [TomPkcs11Module], logged in as the user.
class TomPkcs11Session {
  TomPkcs11Session._(this._module, this._handle);

  final TomPkcs11Module _module;
  final int _handle;

  void _login(Uint8List pin) {
    final native = _bytes(pin);
    try {
      final rv = _module._login(_handle, _ckuUser, native, pin.length);
      if (rv != TomPkcs11Codes.userAlreadyLoggedIn) {
        TomPkcs11Module._check('C_Login', rv);
      }
    } finally {
      _wipe(native, pin.length);
    }
  }

  /// The handle of the AES secret key labelled [label], or `null`.
  int? findSecretKey(String label) {
    final labelBytes = Uint8List.fromList(label.codeUnits);
    final nativeLabel = _bytes(labelBytes);
    final klass = calloc<UnsignedLong>()..value = _ckoSecretKey;
    final template = calloc<_CkAttribute>(2);
    final found = calloc<UnsignedLong>();
    final count = calloc<UnsignedLong>();
    try {
      template[0]
        ..type = _ckaClass
        ..pValue = klass.cast()
        ..ulValueLen = sizeOf<UnsignedLong>();
      template[1]
        ..type = _ckaLabel
        ..pValue = nativeLabel.cast()
        ..ulValueLen = labelBytes.length;
      TomPkcs11Module._check(
        'C_FindObjectsInit',
        _module._findObjectsInit(_handle, template, 2),
      );
      try {
        TomPkcs11Module._check(
          'C_FindObjects',
          _module._findObjects(_handle, found, 1, count),
        );
      } finally {
        _module._findObjectsFinal(_handle);
      }
      return count.value == 0 ? null : found.value;
    } finally {
      calloc
        ..free(nativeLabel)
        ..free(klass)
        ..free(template)
        ..free(found)
        ..free(count);
    }
  }

  /// Generates an AES-256 key labelled [label] on the token: sensitive and
  /// not extractable, for encrypting and decrypting only. Answers its handle.
  int generateAesKey(String label) {
    final labelBytes = Uint8List.fromList(label.codeUnits);
    final nativeLabel = _bytes(labelBytes);
    final mechanism = calloc<_CkMechanism>()..ref.mechanism = _ckmAesKeyGen;
    final yes = calloc<Uint8>()..value = 1;
    final no = calloc<Uint8>()..value = 0;
    final length = calloc<UnsignedLong>()..value = 32;
    final klass = calloc<UnsignedLong>()..value = _ckoSecretKey;
    final keyType = calloc<UnsignedLong>()..value = _ckkAes;
    final handle = calloc<UnsignedLong>();
    final attributes = <(int, Pointer<Void>, int)>[
      (_ckaClass, klass.cast(), sizeOf<UnsignedLong>()),
      (_ckaKeyType, keyType.cast(), sizeOf<UnsignedLong>()),
      (_ckaToken, yes.cast(), 1),
      (_ckaPrivate, yes.cast(), 1),
      (_ckaSensitive, yes.cast(), 1),
      (_ckaExtractable, no.cast(), 1),
      (_ckaEncrypt, yes.cast(), 1),
      (_ckaDecrypt, yes.cast(), 1),
      (_ckaValueLen, length.cast(), sizeOf<UnsignedLong>()),
      (_ckaLabel, nativeLabel.cast(), labelBytes.length),
    ];
    final template = calloc<_CkAttribute>(attributes.length);
    try {
      for (var i = 0; i < attributes.length; i++) {
        template[i]
          ..type = attributes[i].$1
          ..pValue = attributes[i].$2
          ..ulValueLen = attributes[i].$3;
      }
      TomPkcs11Module._check(
        'C_GenerateKey',
        _module._generateKey(
          _handle,
          mechanism,
          template,
          attributes.length,
          handle,
        ),
      );
      return handle.value;
    } finally {
      calloc
        ..free(nativeLabel)
        ..free(mechanism)
        ..free(yes)
        ..free(no)
        ..free(length)
        ..free(klass)
        ..free(keyType)
        ..free(handle)
        ..free(template);
    }
  }

  /// Destroys the object [handle] (a key revoked on the token).
  void destroy(int handle) => TomPkcs11Module._check(
    'C_DestroyObject',
    _module._destroyObject(_handle, handle),
  );

  /// [plaintext] encrypted with AES-GCM under [key], [iv] (12 bytes) and
  /// [aad]: the ciphertext with its 16-byte tag.
  Uint8List encryptGcm(
    int key,
    Uint8List iv,
    Uint8List aad,
    List<int> plaintext,
  ) => _gcm(
    encrypt: true,
    key: key,
    iv: iv,
    aad: aad,
    input: plaintext,
    outputLength: plaintext.length + 16,
  );

  /// [ciphertext] (with its tag) decrypted with AES-GCM under [key], [iv] and
  /// [aad]. Throws [TomPkcs11Exception] (`CKR_ENCRYPTED_DATA_INVALID`) when
  /// the tag does not verify.
  Uint8List decryptGcm(
    int key,
    Uint8List iv,
    Uint8List aad,
    List<int> ciphertext,
  ) => _gcm(
    encrypt: false,
    key: key,
    iv: iv,
    aad: aad,
    input: ciphertext,
    outputLength: ciphertext.length,
  );

  Uint8List _gcm({
    required bool encrypt,
    required int key,
    required Uint8List iv,
    required Uint8List aad,
    required List<int> input,
    required int outputLength,
  }) {
    final nativeIv = _bytes(iv);
    final nativeAad = _bytes(aad);
    final params = calloc<_CkGcmParams>();
    final mechanism = calloc<_CkMechanism>();
    final nativeInput = _bytes(Uint8List.fromList(input));
    final output = calloc<Uint8>(outputLength == 0 ? 1 : outputLength);
    final outLen = calloc<UnsignedLong>()..value = outputLength;
    try {
      params.ref
        ..pIv = nativeIv
        ..ulIvLen = iv.length
        ..ulIvBits = iv.length * 8
        ..pAAD = nativeAad
        ..ulAADLen = aad.length
        ..ulTagBits = 128;
      mechanism.ref
        ..mechanism = _ckmAesGcm
        ..pParameter = params.cast()
        ..ulParameterLen = sizeOf<_CkGcmParams>();
      final name = encrypt ? 'C_EncryptInit' : 'C_DecryptInit';
      TomPkcs11Module._check(
        name,
        (encrypt ? _module._encryptInit : _module._decryptInit)(
          _handle,
          mechanism,
          key,
        ),
      );
      TomPkcs11Module._check(
        encrypt ? 'C_Encrypt' : 'C_Decrypt',
        (encrypt ? _module._encrypt : _module._decrypt)(
          _handle,
          nativeInput,
          input.length,
          output,
          outLen,
        ),
      );
      return Uint8List.fromList(output.asTypedList(outLen.value));
    } finally {
      _wipe(nativeInput, input.length);
      _wipe(output, outputLength);
      calloc
        ..free(nativeIv)
        ..free(nativeAad)
        ..free(params)
        ..free(mechanism)
        ..free(outLen);
    }
  }
}

Pointer<Uint8> _bytes(Uint8List bytes) {
  final native = calloc<Uint8>(bytes.isEmpty ? 1 : bytes.length);
  native
      .asTypedList(bytes.isEmpty ? 1 : bytes.length)
      .setRange(0, bytes.length, bytes);
  return native;
}

void _wipe(Pointer<Uint8> native, int length) {
  native
      .asTypedList(length == 0 ? 1 : length)
      .fillRange(0, length == 0 ? 1 : length, 0);
  calloc.free(native);
}
