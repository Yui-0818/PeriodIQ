// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

/// Platform-isolated PBKDF2-HMAC-SHA256 key derivation contract.
abstract interface class Pbkdf2Engine {
  static const int minIterations = 1;
  static const int maxIterations = 2000000;
  static const int requiredKeyLength = 32;

  Future<Uint8List> deriveKey({
    required String passphrase,
    required Uint8List salt,
    required int iterations,
    int keyLength = requiredKeyLength,
  });

  /// Selects the native-accelerated engine for the host OS.
  static Pbkdf2Engine createPlatformDefault() {
    if (Platform.isWindows) {
      return const WindowsBcryptPbkdf2Engine();
    }
    if (Platform.isAndroid) {
      return AndroidChannelPbkdf2Engine();
    }
    return const PureDartPbkdf2Engine();
  }
}

void _validatePbkdf2Parameters({
  required int iterations,
  required int keyLength,
}) {
  if (iterations < Pbkdf2Engine.minIterations ||
      iterations > Pbkdf2Engine.maxIterations) {
    throw RangeError.range(
      iterations,
      Pbkdf2Engine.minIterations,
      Pbkdf2Engine.maxIterations,
      'iterations',
      'PBKDF2 iteration count must be between '
          '${Pbkdf2Engine.minIterations} and ${Pbkdf2Engine.maxIterations}.',
    );
  }
  if (keyLength != Pbkdf2Engine.requiredKeyLength) {
    throw ArgumentError.value(
      keyLength,
      'keyLength',
      'PBKDF2 keyLength must be ${Pbkdf2Engine.requiredKeyLength} bytes.',
    );
  }
}

/// Pure-Dart RFC 8018 PBKDF2-HMAC-SHA256 engine using explicit UTF-8 passphrase
/// bytes, offloaded to a background isolate via [Isolate.run].
final class PureDartPbkdf2Engine implements Pbkdf2Engine {
  const PureDartPbkdf2Engine();

  @override
  Future<Uint8List> deriveKey({
    required String passphrase,
    required Uint8List salt,
    required int iterations,
    int keyLength = Pbkdf2Engine.requiredKeyLength,
  }) async {
    _validatePbkdf2Parameters(iterations: iterations, keyLength: keyLength);
    final Uint8List saltCopy = Uint8List.fromList(salt);
    return Isolate.run<Uint8List>(
      () => deriveKeySync(
        passphrase: passphrase,
        salt: saltCopy,
        iterations: iterations,
        keyLength: keyLength,
      ),
    );
  }

  /// Synchronous RFC 8018 PBKDF2-HMAC-SHA256 derivation for isolate workers.
  static Uint8List deriveKeySync({
    required String passphrase,
    required Uint8List salt,
    required int iterations,
    int keyLength = Pbkdf2Engine.requiredKeyLength,
  }) {
    _validatePbkdf2Parameters(iterations: iterations, keyLength: keyLength);

    final Uint8List rawPassphrase = Uint8List.fromList(utf8.encode(passphrase));
    final Uint8List paddedKey = Uint8List(64);
    final Uint8List ipad = Uint8List(64);
    final Uint8List opad = Uint8List(64);
    final Uint32List ipadMidstate = Uint32List(8);
    final Uint32List opadMidstate = Uint32List(8);
    final Uint32List workSchedule = Uint32List(64);
    final Uint32List state = Uint32List(8);
    final Uint8List block = Uint8List(64);
    final Uint8List previous = Uint8List(32);
    final Uint8List accumulator = Uint8List(32);

    try {
      if (rawPassphrase.length > 64) {
        _sha256OneShot(rawPassphrase, paddedKey, state, workSchedule, block);
      } else {
        paddedKey.setRange(0, rawPassphrase.length, rawPassphrase);
      }

      for (int i = 0; i < 64; i++) {
        final int kb = paddedKey[i];
        ipad[i] = kb ^ 0x36;
        opad[i] = kb ^ 0x5c;
      }

      _initSha256State(ipadMidstate);
      _compressBlock(ipadMidstate, ipad, 0, workSchedule);

      _initSha256State(opadMidstate);
      _compressBlock(opadMidstate, opad, 0, workSchedule);

      // U_1 = HMAC(K, salt || INT_32_BE(1))
      _hmacFromMidstatesMultiBlock(
        ipadMidstate: ipadMidstate,
        opadMidstate: opadMidstate,
        prefix: salt,
        suffixBe1: true,
        outDigest: previous,
        state: state,
        block: block,
        schedule: workSchedule,
      );
      accumulator.setAll(0, previous);

      // U_2 .. U_c = HMAC(K, U_{i-1}) with zero loop allocations.
      for (int iter = 1; iter < iterations; iter++) {
        _hmac32ByteInput(
          ipadMidstate: ipadMidstate,
          opadMidstate: opadMidstate,
          input32: previous,
          out32: previous,
          state: state,
          block: block,
          schedule: workSchedule,
        );
        for (int j = 0; j < 32; j++) {
          accumulator[j] ^= previous[j];
        }
      }

      return Uint8List.fromList(accumulator);
    } finally {
      _zeroBytes(rawPassphrase);
      _zeroBytes(paddedKey);
      _zeroBytes(ipad);
      _zeroBytes(opad);
      _zeroBytes(block);
      _zeroBytes(previous);
      _zeroBytes(accumulator);
      ipadMidstate.fillRange(0, ipadMidstate.length, 0);
      opadMidstate.fillRange(0, opadMidstate.length, 0);
      state.fillRange(0, state.length, 0);
      workSchedule.fillRange(0, workSchedule.length, 0);
    }
  }
}

typedef _BCryptOpenAlgNative = Int32 Function(
  Pointer<Pointer<Void>> phAlgorithm,
  Pointer<Utf16> pszAlgId,
  Pointer<Utf16> pszImplementation,
  Uint32 dwFlags,
);
typedef _BCryptOpenAlgDart = int Function(
  Pointer<Pointer<Void>> phAlgorithm,
  Pointer<Utf16> pszAlgId,
  Pointer<Utf16> pszImplementation,
  int dwFlags,
);

typedef _BCryptDeriveKeyPbkdf2Native = Int32 Function(
  Pointer<Void> hPrf,
  Pointer<Uint8> pbPassword,
  Uint32 cbPassword,
  Pointer<Uint8> pbSalt,
  Uint32 cbSalt,
  Uint64 cIterations,
  Pointer<Uint8> pbDerivedKey,
  Uint32 cbDerivedKey,
  Uint32 dwFlags,
);
typedef _BCryptDeriveKeyPbkdf2Dart = int Function(
  Pointer<Void> hPrf,
  Pointer<Uint8> pbPassword,
  int cbPassword,
  Pointer<Uint8> pbSalt,
  int cbSalt,
  int cIterations,
  Pointer<Uint8> pbDerivedKey,
  int cbDerivedKey,
  int dwFlags,
);

typedef _BCryptCloseAlgNative = Int32 Function(
  Pointer<Void> hAlgorithm,
  Uint32 dwFlags,
);
typedef _BCryptCloseAlgDart = int Function(
  Pointer<Void> hAlgorithm,
  int dwFlags,
);

typedef _GetSystemDirectoryWNative = Uint32 Function(
  Pointer<Utf16> lpBuffer,
  Uint32 uSize,
);
typedef _GetSystemDirectoryWDart = int Function(
  Pointer<Utf16> lpBuffer,
  int uSize,
);

/// Windows CNG `bcrypt.dll` `BCryptDeriveKeyPBKDF2` engine executed inside
/// [Isolate.run] to keep UI threads completely unblocked.
final class WindowsBcryptPbkdf2Engine implements Pbkdf2Engine {
  const WindowsBcryptPbkdf2Engine();

  static const int _bcryptAlgHandleHmacFlag = 0x00000008;

  /// Resolves `%SystemRoot%\System32\bcrypt.dll` via Win32 `GetSystemDirectoryW`
  /// so loading never falls back to the current working directory (`CRV-009`).
  static String _resolveSystemBcryptPath() {
    final DynamicLibrary k32 = DynamicLibrary.open('kernel32.dll');
    final _GetSystemDirectoryWDart getSystemDir = k32
        .lookupFunction<_GetSystemDirectoryWNative, _GetSystemDirectoryWDart>(
      'GetSystemDirectoryW',
    );
    final int required = getSystemDir(nullptr, 0);
    if (required == 0) {
      throw StateError('GetSystemDirectoryW failed to determine System32 path.');
    }
    final Pointer<Uint16> buf = calloc<Uint16>(required);
    try {
      final int written = getSystemDir(buf.cast<Utf16>(), required);
      if (written == 0 || written >= required) {
        throw StateError('GetSystemDirectoryW returned invalid length $written.');
      }
      final String systemDir = buf.cast<Utf16>().toDartString(length: written);
      final String trimmed = systemDir.replaceAll(RegExp(r'[/\\]+$'), '');
      return '$trimmed\\bcrypt.dll';
    } finally {
      calloc.free(buf);
    }
  }

  @override
  Future<Uint8List> deriveKey({
    required String passphrase,
    required Uint8List salt,
    required int iterations,
    int keyLength = Pbkdf2Engine.requiredKeyLength,
  }) async {
    _validatePbkdf2Parameters(iterations: iterations, keyLength: keyLength);
    if (!Platform.isWindows) {
      throw UnsupportedError(
        'WindowsBcryptPbkdf2Engine is only supported on Windows.',
      );
    }
    final Uint8List saltCopy = Uint8List.fromList(salt);
    try {
      return await Isolate.run<Uint8List>(
        () => _deriveInIsolate(
          passphrase: passphrase,
          salt: saltCopy,
          iterations: iterations,
          keyLength: keyLength,
        ),
      );
    } finally {
      _zeroBytes(saltCopy);
    }
  }

  static Uint8List _deriveInIsolate({
    required String passphrase,
    required Uint8List salt,
    required int iterations,
    required int keyLength,
  }) {
    final DynamicLibrary bcrypt = DynamicLibrary.open(_resolveSystemBcryptPath());
    final _BCryptOpenAlgDart openAlg = bcrypt
        .lookupFunction<_BCryptOpenAlgNative, _BCryptOpenAlgDart>(
      'BCryptOpenAlgorithmProvider',
    );
    final _BCryptDeriveKeyPbkdf2Dart derivePbkdf2 = bcrypt.lookupFunction<
        _BCryptDeriveKeyPbkdf2Native, _BCryptDeriveKeyPbkdf2Dart>(
      'BCryptDeriveKeyPBKDF2',
    );
    final _BCryptCloseAlgDart closeAlg = bcrypt
        .lookupFunction<_BCryptCloseAlgNative, _BCryptCloseAlgDart>(
      'BCryptCloseAlgorithmProvider',
    );

    final Uint8List passphraseBytes = Uint8List.fromList(utf8.encode(passphrase));
    final int nativePassLen =
        passphraseBytes.isEmpty ? 1 : passphraseBytes.length;
    final int nativeSaltLen = salt.isEmpty ? 1 : salt.length;
    Pointer<Pointer<Void>>? phAlg;
    Pointer<Utf16>? algId;
    Pointer<Uint8>? pbPassword;
    Pointer<Uint8>? pbSalt;
    Pointer<Uint8>? pbDerivedKey;

    try {
      phAlg = calloc<Pointer<Void>>();
      algId = 'SHA256'.toNativeUtf16();
      pbPassword = calloc<Uint8>(nativePassLen);
      pbSalt = calloc<Uint8>(nativeSaltLen);
      pbDerivedKey = calloc<Uint8>(keyLength);

      if (passphraseBytes.isNotEmpty) {
        pbPassword.asTypedList(passphraseBytes.length).setAll(
              0,
              passphraseBytes,
            );
      }
      if (salt.isNotEmpty) {
        pbSalt.asTypedList(salt.length).setAll(0, salt);
      }

      final int openStatus = openAlg(
        phAlg,
        algId,
        nullptr,
        _bcryptAlgHandleHmacFlag,
      );
      if (openStatus != 0) {
        final int unsignedStatus = openStatus & 0xffffffff;
        throw StateError(
          'BCryptOpenAlgorithmProvider failed with NTSTATUS 0x'
          '${unsignedStatus.toRadixString(16).padLeft(8, '0')}.',
        );
      }

      final Pointer<Void> hAlg = phAlg.value;
      final int deriveStatus = derivePbkdf2(
        hAlg,
        pbPassword,
        passphraseBytes.length,
        pbSalt,
        salt.length,
        iterations,
        pbDerivedKey,
        keyLength,
        0,
      );
      if (deriveStatus != 0) {
        final int unsignedStatus = deriveStatus & 0xffffffff;
        throw StateError(
          'BCryptDeriveKeyPBKDF2 failed with NTSTATUS 0x'
          '${unsignedStatus.toRadixString(16).padLeft(8, '0')}.',
        );
      }

      return Uint8List.fromList(pbDerivedKey.asTypedList(keyLength));
    } finally {
      _zeroBytes(passphraseBytes);
      _zeroBytes(salt);
      if (pbPassword != null) {
        pbPassword.asTypedList(nativePassLen).fillRange(0, nativePassLen, 0);
        calloc.free(pbPassword);
      }
      if (pbSalt != null) {
        pbSalt.asTypedList(nativeSaltLen).fillRange(0, nativeSaltLen, 0);
        calloc.free(pbSalt);
      }
      if (pbDerivedKey != null) {
        pbDerivedKey.asTypedList(keyLength).fillRange(0, keyLength, 0);
        calloc.free(pbDerivedKey);
      }
      if (algId != null) {
        calloc.free(algId);
      }
      if (phAlg != null) {
        final Pointer<Void> hAlg = phAlg.value;
        if (hAlg != nullptr) {
          closeAlg(hAlg, 0);
        }
        calloc.free(phAlg);
      }
    }
  }
}

/// Android [MethodChannel] PBKDF2 engine delegating to a native
/// `ExecutorService` backed `HmacSHA256` implementation on the main isolate.
final class AndroidChannelPbkdf2Engine implements Pbkdf2Engine {
  AndroidChannelPbkdf2Engine({MethodChannel? channel})
      : _channel = channel ?? _defaultChannel;

  static const String channelName = 'io.github.yui0818.periodiq/crypto';

  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;

  @override
  Future<Uint8List> deriveKey({
    required String passphrase,
    required Uint8List salt,
    required int iterations,
    int keyLength = Pbkdf2Engine.requiredKeyLength,
  }) async {
    _validatePbkdf2Parameters(iterations: iterations, keyLength: keyLength);
    final Uint8List? derived = await _channel.invokeMethod<Uint8List>(
      'deriveKey',
      <String, Object?>{
        'passphrase': passphrase,
        'salt': Uint8List.fromList(salt),
        'iterations': iterations,
        'keyLength': keyLength,
      },
    );
    if (derived == null || derived.length != keyLength) {
      throw StateError(
        'Native PBKDF2 channel returned invalid key length '
        '(${derived?.length}).',
      );
    }
    return Uint8List.fromList(derived);
  }
}

void _zeroBytes(Uint8List bytes) {
  bytes.fillRange(0, bytes.length, 0);
}

const List<int> _sha256InitH = <int>[
  0x6a09e667,
  0xbb67ae85,
  0x3c6ef372,
  0xa54ff53a,
  0x510e527f,
  0x9b05688c,
  0x1f83d9ab,
  0x5be0cd19,
];

const List<int> _sha256RoundK = <int>[
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];

int _rotr32(int value, int shift) =>
    ((value & 0xffffffff) >>> shift) | ((value << (32 - shift)) & 0xffffffff);

void _initSha256State(Uint32List state) {
  for (int i = 0; i < 8; i++) {
    state[i] = _sha256InitH[i];
  }
}

void _compressBlock(
  Uint32List state,
  Uint8List bytes,
  int offset,
  Uint32List w,
) {
  for (int i = 0; i < 16; i++) {
    final int idx = offset + (i << 2);
    w[i] = ((bytes[idx] & 0xff) << 24) |
        ((bytes[idx + 1] & 0xff) << 16) |
        ((bytes[idx + 2] & 0xff) << 8) |
        (bytes[idx + 3] & 0xff);
  }
  for (int i = 16; i < 64; i++) {
    final int s0 = _rotr32(w[i - 15], 7) ^
        _rotr32(w[i - 15], 18) ^
        (w[i - 15] >>> 3);
    final int s1 = _rotr32(w[i - 2], 17) ^
        _rotr32(w[i - 2], 19) ^
        (w[i - 2] >>> 10);
    w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
  }

  int a = state[0];
  int b = state[1];
  int c = state[2];
  int d = state[3];
  int e = state[4];
  int f = state[5];
  int g = state[6];
  int h = state[7];

  for (int i = 0; i < 64; i++) {
    final int s1 = _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
    final int ch = (e & f) ^ ((~e) & g);
    final int temp1 = (h + s1 + ch + _sha256RoundK[i] + w[i]) & 0xffffffff;
    final int s0 = _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
    final int maj = (a & b) ^ (a & c) ^ (b & c);
    final int temp2 = (s0 + maj) & 0xffffffff;

    h = g;
    g = f;
    f = e;
    e = (d + temp1) & 0xffffffff;
    d = c;
    c = b;
    b = a;
    a = (temp1 + temp2) & 0xffffffff;
  }

  state[0] = (state[0] + a) & 0xffffffff;
  state[1] = (state[1] + b) & 0xffffffff;
  state[2] = (state[2] + c) & 0xffffffff;
  state[3] = (state[3] + d) & 0xffffffff;
  state[4] = (state[4] + e) & 0xffffffff;
  state[5] = (state[5] + f) & 0xffffffff;
  state[6] = (state[6] + g) & 0xffffffff;
  state[7] = (state[7] + h) & 0xffffffff;
}

void _writeStateDigest(Uint32List state, Uint8List out) {
  for (int i = 0; i < 8; i++) {
    final int word = state[i];
    final int base = i << 2;
    out[base] = (word >>> 24) & 0xff;
    out[base + 1] = (word >>> 16) & 0xff;
    out[base + 2] = (word >>> 8) & 0xff;
    out[base + 3] = word & 0xff;
  }
}

void _sha256OneShot(
  Uint8List input,
  Uint8List outDigest32,
  Uint32List state,
  Uint32List schedule,
  Uint8List block,
) {
  _initSha256State(state);
  int offset = 0;
  while (offset + 64 <= input.length) {
    _compressBlock(state, input, offset, schedule);
    offset += 64;
  }
  final int rem = input.length - offset;
  block.fillRange(0, 64, 0);
  if (rem > 0) {
    block.setRange(0, rem, input, offset);
  }
  block[rem] = 0x80;
  if (rem >= 56) {
    _compressBlock(state, block, 0, schedule);
    block.fillRange(0, 64, 0);
  }
  _writeBitLengthBe(block, input.length * 8);
  _compressBlock(state, block, 0, schedule);
  _writeStateDigest(state, outDigest32);
}

void _hmacFromMidstatesMultiBlock({
  required Uint32List ipadMidstate,
  required Uint32List opadMidstate,
  required Uint8List prefix,
  required bool suffixBe1,
  required Uint8List outDigest,
  required Uint32List state,
  required Uint8List block,
  required Uint32List schedule,
}) {
  state.setAll(0, ipadMidstate);

  final int suffixLen = suffixBe1 ? 4 : 0;
  final int totalMsgLen = prefix.length + suffixLen;
  int blockFill = 0;

  void pushByte(int byte) {
    block[blockFill++] = byte;
    if (blockFill == 64) {
      _compressBlock(state, block, 0, schedule);
      blockFill = 0;
    }
  }

  for (int i = 0; i < prefix.length; i++) {
    pushByte(prefix[i]);
  }
  if (suffixBe1) {
    pushByte(0);
    pushByte(0);
    pushByte(0);
    pushByte(1);
  }

  block[blockFill++] = 0x80;
  if (blockFill > 56) {
    block.fillRange(blockFill, 64, 0);
    _compressBlock(state, block, 0, schedule);
    blockFill = 0;
  }
  block.fillRange(blockFill, 64, 0);
  _writeBitLengthBe(block, (64 + totalMsgLen) * 8);
  _compressBlock(state, block, 0, schedule);

  // Outer hash: opadMidstate || innerDigest (32 bytes)
  block.fillRange(0, 64, 0);
  _writeStateDigest(state, block);
  block[32] = 0x80;
  block[62] = 0x03; // (64 + 32) * 8 = 768 = 0x0300
  block[63] = 0x00;

  state.setAll(0, opadMidstate);
  _compressBlock(state, block, 0, schedule);
  _writeStateDigest(state, outDigest);
}

void _hmac32ByteInput({
  required Uint32List ipadMidstate,
  required Uint32List opadMidstate,
  required Uint8List input32,
  required Uint8List out32,
  required Uint32List state,
  required Uint8List block,
  required Uint32List schedule,
}) {
  // Inner hash: ipadMidstate || input32 (32 bytes)
  block.setRange(0, 32, input32);
  block[32] = 0x80;
  block.fillRange(33, 62, 0);
  block[62] = 0x03; // (64 + 32) * 8 = 768 = 0x0300
  block[63] = 0x00;
  state.setAll(0, ipadMidstate);
  _compressBlock(state, block, 0, schedule);

  // Outer hash: opadMidstate || innerDigest (32 bytes)
  _writeStateDigest(state, block);
  block[32] = 0x80;
  block.fillRange(33, 62, 0);
  block[62] = 0x03;
  block[63] = 0x00;
  state.setAll(0, opadMidstate);
  _compressBlock(state, block, 0, schedule);
  _writeStateDigest(state, out32);
}

void _writeBitLengthBe(Uint8List block64, int bitLen) {
  final int hi = (bitLen ~/ 0x100000000) & 0xffffffff;
  final int lo = bitLen & 0xffffffff;
  block64[56] = (hi >>> 24) & 0xff;
  block64[57] = (hi >>> 16) & 0xff;
  block64[58] = (hi >>> 8) & 0xff;
  block64[59] = hi & 0xff;
  block64[60] = (lo >>> 24) & 0xff;
  block64[61] = (lo >>> 16) & 0xff;
  block64[62] = (lo >>> 8) & 0xff;
  block64[63] = lo & 0xff;
}
