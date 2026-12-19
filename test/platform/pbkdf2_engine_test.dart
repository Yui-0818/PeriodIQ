// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const List<_Pbkdf2Vector> vectors = <_Pbkdf2Vector>[
    _Pbkdf2Vector(
      name: 'RFC-style 1 iter',
      passphrase: 'password',
      saltAscii: 'salt',
      iterations: 1,
      expectedHex:
          '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
    ),
    _Pbkdf2Vector(
      name: 'RFC-style 2 iters',
      passphrase: 'password',
      saltAscii: 'salt',
      iterations: 2,
      expectedHex:
          'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
    ),
    _Pbkdf2Vector(
      name: 'RFC-style 4096 iters',
      passphrase: 'password',
      saltAscii: 'salt',
      iterations: 4096,
      expectedHex:
          'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
    ),
    _Pbkdf2Vector(
      name: 'RFC-style long ASCII',
      passphrase: 'passwordPASSWORDpassword',
      saltAscii: 'saltSALTsaltSALTsaltSALTsaltSALTsalt',
      iterations: 4096,
      expectedHex:
          '348c89dbcbd32b2f32d814b8116e84cf2b17347ebc1800181c4e2a1fb8dd53e1',
    ),
    _Pbkdf2Vector(
      name: 'Chinese UTF-8',
      passphrase: '你好密保2026',
      saltAscii: '0123456789abcdef',
      iterations: 2048,
      expectedHex:
          '37ec526a2a482e229add01f1442e391663018ebdb280bb9c41923984c5fc9a7d',
    ),
    _Pbkdf2Vector(
      name: 'Emoji UTF-8',
      passphrase: '🔐🌙✨',
      saltAscii: 'salt_emoji',
      iterations: 2048,
      expectedHex:
          'c47cd9b581138e2d201e673025531f148f1fe42855386961cba459fd38a34ed4',
    ),
    _Pbkdf2Vector(
      name: 'Empty passphrase',
      passphrase: '',
      saltAscii: 'salt',
      iterations: 1,
      expectedHex:
          'f135c27993baf98773c5cdb40a5706ce6a345cde61b000a67858650cd6a324d7',
    ),
    _Pbkdf2Vector(
      name: 'Passphrase >64 bytes and multi-block salt',
      passphrase:
          'long_passphrase_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
      saltAscii:
          'salt_long_key_over_64_bytes_0123456789012345678901234567890123456789',
      iterations: 16,
      expectedHex:
          '4864cf332fd3e360633fd662e19f581efbcf3d6ba2631793e7f143bb329e7f6b',
    ),
  ];

  group('PureDartPbkdf2Engine', () {
    const PureDartPbkdf2Engine engine = PureDartPbkdf2Engine();

    for (final _Pbkdf2Vector v in vectors) {
      test('matches hashlib vector: ${v.name}', () async {
        final Uint8List salt = Uint8List.fromList(utf8.encode(v.saltAscii));
        final Uint8List syncKey = PureDartPbkdf2Engine.deriveKeySync(
          passphrase: v.passphrase,
          salt: salt,
          iterations: v.iterations,
        );
        final Uint8List asyncKey = await engine.deriveKey(
          passphrase: v.passphrase,
          salt: salt,
          iterations: v.iterations,
        );
        expect(_toHex(syncKey), equals(v.expectedHex));
        expect(_toHex(asyncKey), equals(v.expectedHex));
      });
    }

    test('rejects invalid iterations and keyLength', () async {
      final Uint8List salt = Uint8List.fromList(utf8.encode('salt'));
      await expectLater(
        engine.deriveKey(passphrase: 'abc123', salt: salt, iterations: 0),
        throwsRangeError,
      );
      await expectLater(
        engine.deriveKey(
          passphrase: 'abc123',
          salt: salt,
          iterations: 2000001,
        ),
        throwsRangeError,
      );
      await expectLater(
        engine.deriveKey(
          passphrase: 'abc123',
          salt: salt,
          iterations: 1,
          keyLength: 16,
        ),
        throwsArgumentError,
      );
    });
  });

  if (Platform.isWindows) {
    group('WindowsBcryptPbkdf2Engine', () {
      const WindowsBcryptPbkdf2Engine winEngine = WindowsBcryptPbkdf2Engine();
      const PureDartPbkdf2Engine dartEngine = PureDartPbkdf2Engine();

      for (final _Pbkdf2Vector v in vectors) {
        test('matches vector and PureDart parity: ${v.name}', () async {
          final Uint8List salt = Uint8List.fromList(utf8.encode(v.saltAscii));
          final Uint8List winKey = await winEngine.deriveKey(
            passphrase: v.passphrase,
            salt: salt,
            iterations: v.iterations,
          );
          final Uint8List dartKey = await dartEngine.deriveKey(
            passphrase: v.passphrase,
            salt: salt,
            iterations: v.iterations,
          );
          expect(_toHex(winKey), equals(v.expectedHex));
          expect(winKey, equals(dartKey));
        });
      }

      test('derives 600,000 iterations accurately and reports timing', () async {
        final Uint8List salt = Uint8List.fromList(
          utf8.encode('0123456789abcdef'),
        );
        final Stopwatch sw = Stopwatch()..start();
        final Uint8List derived = await winEngine.deriveKey(
          passphrase: '你好密保2026🔐',
          salt: salt,
          iterations: 600000,
        );
        sw.stop();
        // ignore: avoid_print
        print(
          '[WindowsBcryptPbkdf2Engine] 600,000 iterations elapsed: '
          '${sw.elapsedMilliseconds} ms',
        );
        expect(
          _toHex(derived),
          equals(
            'da8ba9fe0050990bd1aa42b5980fda5b7bb709bf96aec4344842f171376a4cf0',
          ),
        );
      });

      test('rejects invalid iterations and keyLength', () async {
        final Uint8List salt = Uint8List.fromList(utf8.encode('salt'));
        await expectLater(
          winEngine.deriveKey(passphrase: 'abc123', salt: salt, iterations: 0),
          throwsRangeError,
        );
        await expectLater(
          winEngine.deriveKey(
            passphrase: 'abc123',
            salt: salt,
            iterations: 2000001,
          ),
          throwsRangeError,
        );
        await expectLater(
          winEngine.deriveKey(
            passphrase: 'abc123',
            salt: salt,
            iterations: 1,
            keyLength: 64,
          ),
          throwsArgumentError,
        );
      });
    });
  }

  group('AndroidChannelPbkdf2Engine & PlatformDefault', () {
    test('rejects invalid iterations before hitting MethodChannel', () async {
      final AndroidChannelPbkdf2Engine engine = AndroidChannelPbkdf2Engine();
      final Uint8List salt = Uint8List.fromList(utf8.encode('salt'));
      await expectLater(
        engine.deriveKey(passphrase: 'abc123', salt: salt, iterations: 0),
        throwsRangeError,
      );
      await expectLater(
        engine.deriveKey(passphrase: 'abc123', salt: salt, iterations: 2000001),
        throwsRangeError,
      );
      await expectLater(
        engine.deriveKey(
          passphrase: 'abc123',
          salt: salt,
          iterations: 100,
          keyLength: 16,
        ),
        throwsArgumentError,
      );
    });

    test('createPlatformDefault returns expected implementation', () {
      final Pbkdf2Engine engine = Pbkdf2Engine.createPlatformDefault();
      if (Platform.isWindows) {
        expect(engine, isA<WindowsBcryptPbkdf2Engine>());
      } else if (Platform.isAndroid) {
        expect(engine, isA<AndroidChannelPbkdf2Engine>());
      } else {
        expect(engine, isA<PureDartPbkdf2Engine>());
      }
    });
  });

  group('MemorySecureStore & AppStoragePaths', () {
    test('write, read, defensive copy, delete, and deleteAll', () async {
      final MemorySecureStore store = MemorySecureStore();
      final Uint8List input = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
      await store.writeBytes('vault_dek', input);
      input.fillRange(0, input.length, 0);

      final Uint8List? read1 = await store.readBytes('vault_dek');
      expect(read1, equals(Uint8List.fromList(<int>[1, 2, 3, 4, 5])));
      read1![0] = 99;

      final Uint8List? read2 = await store.readBytes('vault_dek');
      expect(read2, equals(Uint8List.fromList(<int>[1, 2, 3, 4, 5])));

      await store.writeBytes(
        'second_key',
        Uint8List.fromList(<int>[9, 8, 7]),
      );
      await store.delete('vault_dek');
      expect(await store.readBytes('vault_dek'), isNull);
      expect(
        await store.readBytes('second_key'),
        equals(Uint8List.fromList(<int>[9, 8, 7])),
      );

      await store.deleteAll();
      expect(await store.readBytes('second_key'), isNull);
    });

    test('FixedAppStoragePaths resolves exact locations', () async {
      const AppStorageLocations locations = AppStorageLocations(
        dataDirPath: 'tmp_data',
        legacyV3DbPath: 'tmp_data/app.db',
        snapshotsDirPath: 'tmp_data/snapshots',
      );
      const FixedAppStoragePaths paths = FixedAppStoragePaths(locations);
      expect(await paths.resolve(), equals(locations));
    });

    test('MethodChannelStorage & MethodChannelSecureStore round-trip', () async {
      const MethodChannel storageChannel = MethodChannel(
        MethodChannelAppStoragePaths.channelName,
      );
      const MethodChannel secureChannel = MethodChannel(
        MethodChannelSecureStore.channelName,
      );
      final Map<String, Uint8List> fakeNative = <String, Uint8List>{};

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(storageChannel, (MethodCall call) async {
        expect(call.method, equals('resolveLocations'));
        return <String, Object?>{
          'dataDirPath': '/data/user/0/app/files/data',
          'legacyV3DbPath': '/data/user/0/app/files/data/app.db',
          'snapshotsDirPath': '/data/user/0/app/files/data/snapshots',
        };
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(secureChannel, (MethodCall call) async {
        final Map<Object?, Object?>? args =
            call.arguments as Map<Object?, Object?>?;
        switch (call.method) {
          case 'writeBytes':
            fakeNative[args!['key']! as String] =
                Uint8List.fromList(args['bytes']! as Uint8List);
            return null;
          case 'readBytes':
            return fakeNative[args!['key']! as String];
          case 'delete':
            fakeNative.remove(args!['key']! as String);
            return null;
          case 'deleteAll':
            fakeNative.clear();
            return null;
          default:
            return null;
        }
      });

      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(storageChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(secureChannel, null);
      });

      final MethodChannelAppStoragePaths storage =
          MethodChannelAppStoragePaths();
      final AppStorageLocations resolved = await storage.resolve();
      expect(resolved.legacyV3DbPath, endsWith('app.db'));

      final MethodChannelSecureStore secureStore = MethodChannelSecureStore();
      await secureStore.writeBytes('dek', Uint8List.fromList(<int>[10, 20]));
      expect(
        await secureStore.readBytes('dek'),
        equals(Uint8List.fromList(<int>[10, 20])),
      );
      await secureStore.delete('dek');
      expect(await secureStore.readBytes('dek'), isNull);
    });
  });
}

final class _Pbkdf2Vector {
  const _Pbkdf2Vector({
    required this.name,
    required this.passphrase,
    required this.saltAscii,
    required this.iterations,
    required this.expectedHex,
  });

  final String name;
  final String passphrase;
  final String saltAscii;
  final int iterations;
  final String expectedHex;
}

String _toHex(Uint8List bytes) {
  final StringBuffer sb = StringBuffer();
  for (final int b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}
