// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/data/migration/legacy_v3_password_verifier.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';

typedef _PiqPbkdf2Native = Int32 Function(
  Pointer<Uint8> passphrase,
  Size passphraseLen,
  Pointer<Uint8> salt,
  Size saltLen,
  Uint32 iterations,
  Pointer<Uint8> outKey,
);

typedef _PiqPbkdf2Dart = int Function(
  Pointer<Uint8> passphrase,
  int passphraseLen,
  Pointer<Uint8> salt,
  int saltLen,
  int iterations,
  Pointer<Uint8> outKey,
);

final class _CPbkdf2Vector {
  const _CPbkdf2Vector({
    required this.name,
    required this.passphrase,
    required this.saltAscii,
    required this.iterations,
    this.expectedHex,
  });

  final String name;
  final String passphrase;
  final String saltAscii;
  final int iterations;
  final String? expectedHex;
}

String _toHex(Uint8List bytes) {
  final StringBuffer sb = StringBuffer();
  for (final int b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

String _resolveProjectRoot() {
  final Directory cwd = Directory.current;
  if (File(
    '${cwd.path}${Platform.pathSeparator}android${Platform.pathSeparator}app${Platform.pathSeparator}src${Platform.pathSeparator}main${Platform.pathSeparator}cpp${Platform.pathSeparator}piq_pbkdf2_core.c',
  ).existsSync()) {
    return cwd.path;
  }
  throw StateError('Unable to resolve repository root from ${cwd.path}');
}

String? _locateVcvars64Bat() {
  if (!Platform.isWindows) return null;
  final String pf86 =
      Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';
  final File vswhere = File(
    '$pf86\\Microsoft Visual Studio\\Installer\\vswhere.exe',
  );
  if (!vswhere.existsSync()) return null;
  final ProcessResult vsRes = Process.runSync(vswhere.path, const <String>[
    '-latest',
    '-products',
    '*',
    '-requires',
    'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
    '-property',
    'installationPath',
  ]);
  if (vsRes.exitCode != 0) return null;
  final String vsPath = vsRes.stdout.toString().trim();
  if (vsPath.isEmpty) return null;
  final File vcvars = File('$vsPath\\VC\\Auxiliary\\Build\\vcvars64.bat');
  return vcvars.existsSync() ? vcvars.path : null;
}

Future<({DynamicLibrary? lib, Directory? tempDir})> _compileHostSharedLib(
  String repoRoot,
) async {
  final String cSource =
      '$repoRoot${Platform.pathSeparator}android${Platform.pathSeparator}app${Platform.pathSeparator}src${Platform.pathSeparator}main${Platform.pathSeparator}cpp${Platform.pathSeparator}piq_pbkdf2_core.c';
  final Directory tempDir =
      await Directory.systemTemp.createTemp('piq_pbkdf2_c_test_');

  if (Platform.isWindows) {
    final String? vcvars = _locateVcvars64Bat();
    if (vcvars == null) {
      return (lib: null, tempDir: tempDir);
    }
    final String dllPath = '${tempDir.path}\\piq_pbkdf2_core.dll';
    final String objPath = '${tempDir.path}\\piq_pbkdf2_core.obj';
    final String batPath = '${tempDir.path}\\build_c_dll.bat';
    await File(batPath).writeAsString(
      '@echo off\r\n'
      'call "$vcvars" >nul\r\n'
      'cl.exe /nologo /O2 /W4 /WX /DPIQ_PBKDF2_BUILD_DLL /LD "$cSource" /Fo"$objPath" /Fe"$dllPath"\r\n',
    );
    final ProcessResult res = await Process.run(batPath, const <String>[]);
    if (res.exitCode != 0) {
      fail('Failed to compile piq_pbkdf2_core.c on Windows:\n${res.stdout}\n${res.stderr}');
    }
    return (lib: DynamicLibrary.open(dllPath), tempDir: tempDir);
  }

  if (Platform.isLinux) {
    final String cppDir =
        '$repoRoot/android/app/src/main/cpp';
    final String soPath = '${tempDir.path}/libpiq_pbkdf2_core.so';
    final ProcessResult soRes = await Process.run('gcc', <String>[
      '-std=c11',
      '-O2',
      '-Wall',
      '-Wextra',
      '-Werror',
      '-shared',
      '-fPIC',
      '-I$cppDir',
      cSource,
      '-o',
      soPath,
    ]);
    if (soRes.exitCode != 0) {
      fail('Failed to compile libpiq_pbkdf2_core.so on Linux:\n${soRes.stdout}\n${soRes.stderr}');
    }

    // Run a standalone C11 ASan/UBSan binary because dlopen() of an ASan .so
    // into a non-instrumented Dart VM process fails without LD_PRELOAD.
    final String harnessPath = '${tempDir.path}/piq_pbkdf2_asan_harness.c';
    final String binPath = '${tempDir.path}/piq_pbkdf2_asan_harness';
    await File(harnessPath).writeAsString('''
#include <stdio.h>
#include <string.h>
#include "piq_pbkdf2_core.h"

static void to_hex(const uint8_t in[32], char out[65]) {
  static const char *hex = "0123456789abcdef";
  for (int i = 0; i < 32; ++i) {
    out[i * 2] = hex[(in[i] >> 4) & 0xf];
    out[i * 2 + 1] = hex[in[i] & 0xf];
  }
  out[64] = '\\0';
}

static int check_vec(const char *pass, const char *salt, uint32_t iters, const char *expected) {
  uint8_t out[32];
  char got[65];
  if (piq_pbkdf2_hmac_sha256((const uint8_t *)pass, strlen(pass),
                             (const uint8_t *)salt, strlen(salt),
                             iters, out) != 0) {
    fprintf(stderr, "derive failed for iters=%u\\n", iters);
    return 1;
  }
  to_hex(out, got);
  if (strcmp(got, expected) != 0) {
    fprintf(stderr, "mismatch: got %s expected %s\\n", got, expected);
    return 1;
  }
  return 0;
}

int main(void) {
  uint8_t out[32];
  if (check_vec("password", "salt", 1u,
      "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b") != 0) return 1;
  if (check_vec("password", "salt", 4096u,
      "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a") != 0) return 1;
  if (check_vec("", "salt", 1u,
      "f135c27993baf98773c5cdb40a5706ce6a345cde61b000a67858650cd6a324d7") != 0) return 1;
  if (check_vec(
      "long_passphrase_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
      "salt_long_key_over_64_bytes_0123456789012345678901234567890123456789", 16u,
      "4864cf332fd3e360633fd662e19f581efbcf3d6ba2631793e7f143bb329e7f6b") != 0) return 1;
  if (piq_pbkdf2_hmac_sha256(NULL, 0u, NULL, 0u, 0u, out) != -1) return 2;
  if (piq_pbkdf2_hmac_sha256(NULL, 0u, NULL, 0u, 2000001u, out) != -1) return 3;
  if (piq_pbkdf2_hmac_sha256(NULL, 1u, NULL, 0u, 1u, out) != -1) return 4;
  if (piq_pbkdf2_hmac_sha256(NULL, 0u, NULL, 1u, 1u, out) != -1) return 5;
  if (piq_pbkdf2_hmac_sha256(NULL, 0u, NULL, 0u, 1u, NULL) != -1) return 6;
  return 0;
}
''');
    final ProcessResult sanCompile = await Process.run('gcc', <String>[
      '-std=c11',
      '-O2',
      '-Wall',
      '-Wextra',
      '-Werror',
      '-fsanitize=address,undefined',
      '-fno-omit-frame-pointer',
      '-I$cppDir',
      cSource,
      harnessPath,
      '-o',
      binPath,
    ]);
    if (sanCompile.exitCode != 0) {
      fail('Failed to compile C11 ASan/UBSan harness on Linux:\n${sanCompile.stdout}\n${sanCompile.stderr}');
    }
    final ProcessResult sanRun = await Process.run(binPath, const <String>[]);
    if (sanRun.exitCode != 0) {
      fail('C11 ASan/UBSan harness failed (exit ${sanRun.exitCode}):\n${sanRun.stdout}\n${sanRun.stderr}');
    }

    return (lib: DynamicLibrary.open(soPath), tempDir: tempDir);
  }

  return (lib: null, tempDir: tempDir);
}

final class _HostCPbkdf2Engine implements Pbkdf2Engine {
  _HostCPbkdf2Engine(this._fn);

  final _PiqPbkdf2Dart _fn;

  @override
  Future<Uint8List> deriveKey({
    required String passphrase,
    required Uint8List salt,
    required int iterations,
    int keyLength = Pbkdf2Engine.requiredKeyLength,
  }) async {
    if (keyLength != Pbkdf2Engine.requiredKeyLength) {
      throw ArgumentError.value(keyLength, 'keyLength');
    }
    final Uint8List passBytes = Uint8List.fromList(utf8.encode(passphrase));
    final Pointer<Uint8> passPtr =
        passBytes.isEmpty ? nullptr : calloc<Uint8>(passBytes.length);
    final Pointer<Uint8> saltPtr =
        salt.isEmpty ? nullptr : calloc<Uint8>(salt.length);
    final Pointer<Uint8> outPtr = calloc<Uint8>(keyLength);
    try {
      if (passBytes.isNotEmpty) {
        passPtr.asTypedList(passBytes.length).setAll(0, passBytes);
      }
      if (salt.isNotEmpty) {
        saltPtr.asTypedList(salt.length).setAll(0, salt);
      }
      final int rc = _fn(
        passPtr,
        passBytes.length,
        saltPtr,
        salt.length,
        iterations,
        outPtr,
      );
      if (rc != 0) {
        throw StateError('piq_pbkdf2_hmac_sha256 returned $rc');
      }
      return Uint8List.fromList(outPtr.asTypedList(keyLength));
    } finally {
      passBytes.fillRange(0, passBytes.length, 0);
      if (passPtr != nullptr) {
        passPtr.asTypedList(passBytes.length).fillRange(0, passBytes.length, 0);
        calloc.free(passPtr);
      }
      if (saltPtr != nullptr) {
        calloc.free(saltPtr);
      }
      outPtr.asTypedList(keyLength).fillRange(0, keyLength, 0);
      calloc.free(outPtr);
    }
  }
}

void main() {
  const List<_CPbkdf2Vector> vectors = <_CPbkdf2Vector>[
    _CPbkdf2Vector(
      name: 'RFC-style 1 iter',
      passphrase: 'password',
      saltAscii: 'salt',
      iterations: 1,
      expectedHex:
          '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
    ),
    _CPbkdf2Vector(
      name: 'RFC-style 2 iters',
      passphrase: 'password',
      saltAscii: 'salt',
      iterations: 2,
      expectedHex:
          'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
    ),
    _CPbkdf2Vector(
      name: 'RFC-style 4096 iters',
      passphrase: 'password',
      saltAscii: 'salt',
      iterations: 4096,
      expectedHex:
          'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
    ),
    _CPbkdf2Vector(
      name: 'RFC-style long ASCII',
      passphrase: 'passwordPASSWORDpassword',
      saltAscii: 'saltSALTsaltSALTsaltSALTsaltSALTsalt',
      iterations: 4096,
      expectedHex:
          '348c89dbcbd32b2f32d814b8116e84cf2b17347ebc1800181c4e2a1fb8dd53e1',
    ),
    _CPbkdf2Vector(
      name: 'Empty passphrase',
      passphrase: '',
      saltAscii: 'salt',
      iterations: 1,
      expectedHex:
          'f135c27993baf98773c5cdb40a5706ce6a345cde61b000a67858650cd6a324d7',
    ),
    _CPbkdf2Vector(
      name: 'Passphrase >64 bytes and multi-block salt',
      passphrase:
          'long_passphrase_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
      saltAscii:
          'salt_long_key_over_64_bytes_0123456789012345678901234567890123456789',
      iterations: 16,
      expectedHex:
          '4864cf332fd3e360633fd662e19f581efbcf3d6ba2631793e7f143bb329e7f6b',
    ),
    _CPbkdf2Vector(
      name: 'Chinese UTF-8',
      passphrase: '你好密保2026',
      saltAscii: '0123456789abcdef',
      iterations: 2048,
      expectedHex:
          '37ec526a2a482e229add01f1442e391663018ebdb280bb9c41923984c5fc9a7d',
    ),
    _CPbkdf2Vector(
      name: 'Emoji UTF-8',
      passphrase: '🔐🌙✨',
      saltAscii: 'salt_emoji',
      iterations: 2048,
      expectedHex:
          'c47cd9b581138e2d201e673025531f148f1fe42855386961cba459fd38a34ed4',
    ),
    _CPbkdf2Vector(
      name: 'Mixed Chinese + Emoji + ASCII >64B UTF-8',
      passphrase:
          '经期助手🌸密码_Phase0_超过六十四字节UTF8边界校验_2026_🔐🌙✨_0123456789abcdef',
      saltAscii: 'mixed_salt_16b__',
      iterations: 1000,
    ),
  ];

  late String repoRoot;
  DynamicLibrary? compiledLib;
  Directory? tempDir;
  _PiqPbkdf2Dart? cDeriveFn;

  setUpAll(() async {
    repoRoot = _resolveProjectRoot();
    final built = await _compileHostSharedLib(repoRoot);
    compiledLib = built.lib;
    tempDir = built.tempDir;
    if (compiledLib != null) {
      cDeriveFn = compiledLib!
          .lookupFunction<_PiqPbkdf2Native, _PiqPbkdf2Dart>(
        'piq_pbkdf2_hmac_sha256',
      );
    }
  });

  tearDownAll(() async {
    compiledLib?.close();
    final Directory? dir = tempDir;
    if (dir != null && await dir.exists()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('C JNI core piq_pbkdf2_hmac_sha256 byte-for-byte parity', () {
    for (final _CPbkdf2Vector v in vectors) {
      test('matches RFC, PureDart, Windows BCrypt: ${v.name}', () async {
        expect(
          cDeriveFn,
          isNotNull,
          reason: 'C core compilation failed or compiler unavailable.',
        );
        final _HostCPbkdf2Engine cEngine = _HostCPbkdf2Engine(cDeriveFn!);
        final Uint8List salt = Uint8List.fromList(utf8.encode(v.saltAscii));

        final Uint8List cKey = await cEngine.deriveKey(
          passphrase: v.passphrase,
          salt: salt,
          iterations: v.iterations,
        );
        final Uint8List dartKey = PureDartPbkdf2Engine.deriveKeySync(
          passphrase: v.passphrase,
          salt: salt,
          iterations: v.iterations,
        );
        expect(cKey, equals(dartKey));
        if (v.expectedHex != null) {
          expect(_toHex(cKey), equals(v.expectedHex));
        }

        if (Platform.isWindows) {
          final Uint8List winKey = await const WindowsBcryptPbkdf2Engine()
              .deriveKey(
                passphrase: v.passphrase,
                salt: salt,
                iterations: v.iterations,
              );
          expect(cKey, equals(winKey));
        }
      });
    }

    test('matches LegacyV3PasswordVerifier cross-implementation hashes', () async {
      expect(cDeriveFn, isNotNull);
      final _HostCPbkdf2Engine cEngine = _HostCPbkdf2Engine(cDeriveFn!);
      final LegacyV3PasswordVerifier cVerifier = LegacyV3PasswordVerifier(
        pbkdf2Engine: cEngine,
      );
      final LegacyV3PasswordVerifier dartVerifier = LegacyV3PasswordVerifier(
        pbkdf2Engine: const PureDartPbkdf2Engine(),
      );
      final LegacyV3PasswordVerifier winVerifier = LegacyV3PasswordVerifier(
        pbkdf2Engine: const WindowsBcryptPbkdf2Engine(),
      );

      for (final String pass in const <String>[
        '',
        '123456',
        '你好🌸密保',
        'over_64_bytes_utf8_key_经期助手🌸_0123456789_0123456789_0123456789_0123456789',
      ]) {
        final String stored = await cVerifier.hashForTesting(
          passphrase: pass,
          salt: Uint8List.fromList(List<int>.generate(16, (int i) => i * 17)),
          iterations: 5000,
        );
        expect(
          await dartVerifier.verify(passphrase: pass, storedHash: stored),
          isTrue,
        );
        if (Platform.isWindows) {
          expect(
            await winVerifier.verify(passphrase: pass, storedHash: stored),
            isTrue,
          );
        }
      }
    });

    test('rejects zero/overflow iterations cleanly', () {
      expect(cDeriveFn, isNotNull);
      final Pointer<Uint8> out = calloc<Uint8>(32);
      try {
        expect(cDeriveFn!(nullptr, 0, nullptr, 0, 0, out), equals(-1));
        expect(cDeriveFn!(nullptr, 0, nullptr, 0, 2000001, out), equals(-1));
        expect(cDeriveFn!(nullptr, 0, nullptr, 0, 1, nullptr), equals(-1));
      } finally {
        calloc.free(out);
      }
    });
  });
}
