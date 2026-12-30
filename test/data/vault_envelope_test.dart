// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/data/crypto/vault_meta_store.dart';
import 'package:periodiq/data/db/encrypted_database.dart';
import 'package:periodiq/domain/rules/import_body_gate.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('periodiq_m2_step4_env_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('VaultMetaStore & Envelope Key lifecycle', () {
    test('vault_meta.json stores zero nickname/health data and zero-deletes cleanly',
        () async {
      final metaPath = '${tempDir.path}/vault_meta.json';
      final store = VaultMetaStore(metaPath);

      final salt = VaultCryptoIsolate.generateRandomBytes(16);
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final kek = VaultCryptoIsolate.generateRandomBytes(32);

      final meta = await VaultMetaStore.buildSignedMetaV2(
        dek: dek,
        kek: kek,
        salt: salt,
        kdfIterations: VaultMeta.defaultKdfIterations,
        metaEpoch: 1,
      );
      store.writeSync(meta);

      final rawJsonText = File(metaPath).readAsStringSync();
      final decoded = jsonDecode(rawJsonText) as Map<String, Object?>;
      expect(
        decoded.keys.toSet(),
        equals(<String>{
          'schemaVersion',
          'kdfAlgo',
          'kdfIterations',
          'saltBase64',
          'wrappedDekBase64',
          'dekNonceBase64',
          'dekMacBase64',
          'noPassphraseEnabled',
          'migrationPendingLegacyCleanup',
          'pendingCorruptionNotice',
          'metaEpoch',
          'migrationStage',
          'migrationMarkerId',
          'metaMacBase64',
        }),
      );
      expect(rawJsonText.toLowerCase(), isNot(contains('nickname')));
      expect(rawJsonText.toLowerCase(), isNot(contains('cycles')));
      expect(rawJsonText.toLowerCase(), isNot(contains('period_start')));
      expect(store.readSync(), equals(meta));
      expect(File(store.tempFilePath).existsSync(), isFalse);

      // Zero-overwrite delete removes meta, legacy .tmp, and CSPRNG .<hex>.tmp.
      File(store.tempFilePath).writeAsBytesSync(<int>[1, 2, 3, 4], flush: true);
      final File randTmp = File('$metaPath.abcdef0123456789.tmp')
        ..writeAsBytesSync(<int>[5, 6, 7, 8], flush: true);
      store.deleteZeroOverwriteSync();
      expect(File(metaPath).existsSync(), isFalse);
      expect(File(store.tempFilePath).existsSync(), isFalse);
      expect(randTmp.existsSync(), isFalse);
    });

    test('wrong passphrase fails at AEAD DEK unwrap and never touches DB or triggers quarantine',
        () async {
      final dbPath = '${tempDir.path}/periodiq_v4.db';
      final metaPath = '${tempDir.path}/vault_meta.json';
      final store = VaultMetaStore(metaPath);
      const engine = PureDartPbkdf2Engine();

      final salt = VaultCryptoIsolate.generateRandomBytes(16);
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final kek = await VaultCryptoIsolate.deriveKek(
        passphrase: 'correct-passphrase',
        salt: salt,
        iterations: 1000,
        engine: engine,
      );
      final wrapped = await VaultCryptoIsolate.wrapDek(dek, kek);
      store.writeSync(
        VaultMeta(
          kdfIterations: 1000,
          saltBase64: base64Encode(salt),
          wrappedDekBase64: base64Encode(wrapped.cipherText),
          dekNonceBase64: base64Encode(wrapped.nonce),
          dekMacBase64: base64Encode(wrapped.macBytes),
        ),
      );

      final db = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
      db.rawDb.execute("INSERT INTO profile (id, nickname) VALUES (1, 'Ada');");
      db.close();

      final beforeBytes = Uint8List.fromList(File(dbPath).readAsBytesSync());

      final storedMeta = store.readSync()!;
      final wrongKek = await VaultCryptoIsolate.deriveKek(
        passphrase: 'wrong-passphrase',
        salt: storedMeta.saltBytes,
        iterations: storedMeta.kdfIterations,
        engine: engine,
      );

      await expectLater(
        () => VaultCryptoIsolate.unwrapDek(storedMeta.wrappedDek, wrongKek),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.wrongPassphrase,
          ),
        ),
      );

      final afterBytes = File(dbPath).readAsBytesSync();
      expect(afterBytes, equals(beforeBytes));
      final corruptFiles = tempDir
          .listSync()
          .where((FileSystemEntity e) => e.path.contains('.corrupt-'))
          .toList();
      expect(corruptFiles, isEmpty);
    });

    test('passphrase change re-wraps same 32B DEK without PRAGMA rekey',
        () async {
      final dbPath = '${tempDir.path}/periodiq_v4.db';
      const engine = PureDartPbkdf2Engine();

      final salt1 = VaultCryptoIsolate.generateRandomBytes(16);
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final originalDekCopy = Uint8List.fromList(dek);
      final kek1 = await VaultCryptoIsolate.deriveKek(
        passphrase: 'old-passphrase',
        salt: salt1,
        iterations: 1000,
        engine: engine,
      );
      final wrapped1 = await VaultCryptoIsolate.wrapDek(dek, kek1);

      final db = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
      db.rawDb.execute("INSERT INTO profile (id, nickname) VALUES (1, 'Nora');");
      db.close();

      // Re-wrap same DEK under new passphrase + fresh salt.
      final unwrappedDek = await VaultCryptoIsolate.unwrapDek(wrapped1, kek1);
      final salt2 = VaultCryptoIsolate.generateRandomBytes(16);
      final kek2 = await VaultCryptoIsolate.deriveKek(
        passphrase: 'new-passphrase',
        salt: salt2,
        iterations: 1000,
        engine: engine,
      );
      final wrapped2 = await VaultCryptoIsolate.wrapDek(unwrappedDek, kek2);

      // Old KEK can no longer unwrap new WrappedDek.
      await expectLater(
        () => VaultCryptoIsolate.unwrapDek(wrapped2, kek1),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.wrongPassphrase,
          ),
        ),
      );

      // New KEK unwraps exact same DEK and opens existing DB without PRAGMA rekey.
      final dekFromNewPass =
          await VaultCryptoIsolate.unwrapDek(wrapped2, kek2);
      expect(dekFromNewPass, equals(originalDekCopy));

      final reopened =
          EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dekFromNewPass);
      final row = reopened.rawDb.select('SELECT nickname FROM profile;').single;
      expect(row['nickname'], equals('Nora'));
      reopened.close();

      VaultCryptoIsolate.zeroFill(dekFromNewPass);
      expect(dekFromNewPass.every((int b) => b == 0), isTrue);
    });

    test('Patch #1: isolate AES-GCM blob round-trip and 8 MiB import parser',
        () async {
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final plain = Uint8List.fromList(utf8.encode('{"cycles":[{"period_start":"2026-12-01"}]}'));

      final encrypted =
          await VaultCryptoIsolate.encryptBytesInIsolate(plain, dek);
      // [4B magic "PIQ1"][1B version=1][12B nonce][16B mac][ciphertext]
      expect(utf8.decode(encrypted.sublist(0, 4)), equals('PIQ1'));
      expect(encrypted[4], equals(1));
      expect(encrypted.length, equals(4 + 1 + 12 + 16 + plain.length));

      final decrypted =
          await VaultCryptoIsolate.decryptBytesInIsolate(encrypted, dek);
      expect(decrypted, equals(plain));

      // Tampering ciphertext fails authentication.
      final tampered = Uint8List.fromList(encrypted);
      tampered[tampered.length - 1] ^= 0x01;
      await expectLater(
        () => VaultCryptoIsolate.decryptBytesInIsolate(tampered, dek),
        throwsFormatException,
      );

      // Valid import payload parsed in isolate.
      final parsed = await VaultCryptoIsolate.parseImportPayloadInIsolate(plain);
      expect(parsed.cycles.length, equals(1));

      // > 8 MiB rejected in isolate with DomainErrorCode.importTooLarge.
      final oversized = Uint8List(ImportBodyGate.maxImportBytes + 1);
      await expectLater(
        () => VaultCryptoIsolate.parseImportPayloadInIsolate(oversized),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.importTooLarge,
          ),
        ),
      );
    });
  });
}
