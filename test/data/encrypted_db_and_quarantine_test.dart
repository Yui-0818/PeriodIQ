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
import 'package:periodiq/data/db/db_corruption_quarantine.dart';
import 'package:periodiq/data/db/encrypted_database.dart';
import 'package:periodiq/data/db/schema_v1.dart';
import 'package:periodiq/data/db/schema_v3.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('periodiq_m2_step4_db_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('EncryptedDatabase (sqlite3mc SQLCipher v4)', () {
    test('opens with active sqlite3mc cipher, fast raw DEK, and probes integrity',
        () {
      final dbPath = '${tempDir.path}/periodiq_v4.db';
      final dek = VaultCryptoIsolate.generateRandomBytes(32);

      final db = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
      addTearDown(db.close);
      final probe = db.probeCipherIntegrity();
      // Print empirical sqlite3mc behavior for audit verification.
      // ignore: avoid_print
      print('Empirical probe: $probe');

      expect(probe.cipher, equals('sqlcipher'));
      expect(probe.sqlite3mcVersion, isNotEmpty);
      expect(probe.quickCheck, equals('ok'));

      final userVersion =
          db.rawDb.select('PRAGMA user_version;').first.values.first;
      expect(userVersion, equals(SchemaV3.currentSchemaVersion));
      expect(
        db.rawDb.select('PRAGMA temp_store;').first.values.first,
        equals(2),
      );
      expect(
        db.rawDb.select('PRAGMA legacy;').first.values.first.toString(),
        equals('4'),
      );
      expect(
        db.rawDb.select('PRAGMA secure_delete;').first.values.first,
        equals(1),
      );

      final tables = db.rawDb
          .select(
            "SELECT name FROM sqlite_master WHERE type='table' "
            "AND name NOT LIKE 'sqlite_%' ORDER BY name;",
          )
          .map((Row r) => r['name'] as String)
          .toList();
      expect(
        tables,
        equals(<String>[
          'cycle_signals',
          'cycles',
          'daily_journal',
          'daily_records',
          'model_params',
          'predictions',
          'profile',
          'vault_security_state',
          'weight_logs',
        ]),
      );

      final indexes = db.rawDb
          .select(
            "SELECT name FROM sqlite_master WHERE type='index' "
            "AND name LIKE 'idx_%' ORDER BY name;",
          )
          .map((Row r) => r['name'] as String)
          .toList();
      expect(
        indexes,
        equals(<String>[
          'idx_cycle_signals_type_date',
          'idx_cycles_start',
          'idx_pred_created',
          'idx_pred_date',
          'idx_weight_logs_date',
        ]),
      );
      db.close();

      // Re-open existing encrypted DB using raw 64-hex DEK must be < 150ms.
      final sw = Stopwatch()..start();
      final reopened = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
      sw.stop();
      // ignore: avoid_print
      print('Empirical raw 64-hex DEK reopen elapsed: ${sw.elapsedMilliseconds} ms');
      expect(sw.elapsedMilliseconds, lessThan(150));
      reopened.close();
    });

    test('Patch #2: DB and WAL files contain zero plaintext tokens or table names',
        () {
      final dbPath = '${tempDir.path}/periodiq_v4.db';
      final walPath = '$dbPath-wal';
      final dek = VaultCryptoIsolate.generateRandomBytes(32);

      final db = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
      db.rawDb.execute('PRAGMA wal_autocheckpoint = 0;');

      db.runInTransaction((Database raw) {
        raw.execute(
          'INSERT INTO profile (id, nickname) VALUES (1, ?);',
          <Object?>['PIQ_SECRET_NICK_42'],
        );
        raw.execute(
          "INSERT INTO daily_journal (record_date, note) VALUES ('2026-12-11', ?);",
          <Object?>['PIQ_SECRET_DIARY_TOKEN_987654'],
        );
        raw.execute(
          "INSERT INTO cycles (period_start, period_end, period_days) "
          "VALUES ('2026-12-01', '2026-12-05', 5);",
        );
      });

      final walFile = File(walPath);
      expect(walFile.existsSync(), isTrue);
      final walBytes = walFile.readAsBytesSync();
      expect(walBytes.length, greaterThan(0));

      final dbBytes = File(dbPath).readAsBytesSync();
      expect(dbBytes.length, greaterThan(0));

      const forbiddenTokens = <String>[
        'daily_journal',
        'cycles',
        'profile',
        'PIQ_SECRET_DIARY_TOKEN_987654',
        'PIQ_SECRET_NICK_42',
      ];

      for (final token in forbiddenTokens) {
        final needle = utf8.encode(token);
        expect(
          _containsBytes(dbBytes, needle),
          isFalse,
          reason: 'Main DB leaked plaintext token "$token"',
        );
        expect(
          _containsBytes(walBytes, needle),
          isFalse,
          reason: 'WAL file leaked plaintext token "$token"',
        );
      }

      db.close();
    });

    test('enforces SchemaV1 constraints including 3-valued pain check and downgrade rejection',
        () {
      final dbPath = '${tempDir.path}/schema_checks.db';
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final db = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);

      // 3-valued-logic-safe pain check: pain_present=1 & pain_level=NULL MUST fail.
      expect(
        () => db.rawDb.execute(
          "INSERT INTO daily_records (record_date, pain_present, pain_level, flow_level, mood_level) "
          "VALUES ('2026-12-11', 1, NULL, 5, 5);",
        ),
        throwsA(isA<SqliteException>()),
      );
      // pain_present=0 & pain_level=3 MUST fail.
      expect(
        () => db.rawDb.execute(
          "INSERT INTO daily_records (record_date, pain_present, pain_level, flow_level, mood_level) "
          "VALUES ('2026-12-11', 0, 3, 5, 5);",
        ),
        throwsA(isA<SqliteException>()),
      );
      // cycle_length out of 7..90 MUST fail.
      expect(
        () => db.rawDb.execute(
          "INSERT INTO cycles (period_start, cycle_length) VALUES ('2026-12-11', 5);",
        ),
        throwsA(isA<SqliteException>()),
      );
      // period_end < period_start MUST fail.
      expect(
        () => db.rawDb.execute(
          "INSERT INTO cycles (period_start, period_end) VALUES ('2026-12-11', '2026-12-10');",
        ),
        throwsA(isA<SqliteException>()),
      );
      // daily_journal > 1000 chars MUST fail.
      expect(
        () => db.rawDb.execute(
          "INSERT INTO daily_journal (record_date, note) VALUES ('2026-12-11', ?);",
          <Object?>['a' * 1001],
        ),
        throwsA(isA<SqliteException>()),
      );

      // Forward-only migrator rejects dbVersion > currentSchemaVersion and < 0.
      db.rawDb.execute('PRAGMA user_version = 99;');
      db.close();

      expect(
        () => EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek),
        throwsStateError,
      );

      // Negative user_version also rejected (`DBM-017`).
      final negPath = '${tempDir.path}/neg_version.db';
      final negRaw = sqlite3.open(negPath);
      final negHex =
          dek.map((int b) => b.toRadixString(16).padLeft(2, '0')).join();
      negRaw.execute("PRAGMA cipher = 'sqlcipher';");
      negRaw.execute('PRAGMA legacy = 4;');
      negRaw.execute("PRAGMA key = \"x'$negHex'\";");
      negRaw.execute('PRAGMA user_version = -1;');
      negRaw.close();
      expect(
        () => EncryptedDatabase.openEncrypted(dbPath: negPath, dek: dek),
        throwsStateError,
      );
    });

    test('SchemaV3Migrator upgrades v1 DB to v3 idempotently preserving all rows and banning height_cm/bmi',
        () {
      final dbPath = '${tempDir.path}/v1_to_v2.db';
      final dek = VaultCryptoIsolate.generateRandomBytes(32);

      // Manually construct an authentic schema v1 encrypted database.
      final rawV1 = sqlite3.open(dbPath);
      final hexDek = dek
          .map((int b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      rawV1.execute("PRAGMA cipher = 'sqlcipher';");
      rawV1.execute('PRAGMA legacy = 4;');
      rawV1.execute("PRAGMA key = \"x'$hexDek'\";");
      SchemaMigrator.migrate(rawV1);
      expect(rawV1.select('PRAGMA user_version;').first.values.first, equals(1));
      rawV1.execute(
        "INSERT INTO profile (id, nickname, weight_kg) VALUES (1, 'Luna', 54.0);",
      );
      rawV1.execute(
        "INSERT INTO cycles (period_start, period_end, period_days) "
        "VALUES ('2026-11-01', '2026-11-05', 5);",
      );
      rawV1.execute(
        "INSERT INTO daily_journal (record_date, note) "
        "VALUES ('2026-11-01', 'Keep safe');",
      );
      rawV1.close();

      // Open via EncryptedDatabase -> migrates 1 -> 3 atomically.
      final db = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
      expect(
        db.rawDb.select('PRAGMA user_version;').first.values.first,
        equals(SchemaV3.currentSchemaVersion),
      );

      // Existing data preserved and new defaults applied.
      final prof = db.rawDb.select('SELECT * FROM profile WHERE id = 1;').single;
      expect(prof['nickname'], equals('Luna'));
      expect(prof['weight_kg'], equals(54.0));
      expect(prof['typical_cycle_days'], isNull);
      expect(prof['self_regularity'], isNull);

      final cycle = db.rawDb.select('SELECT * FROM cycles;').single;
      expect(cycle['period_start'], equals('2026-11-01'));
      expect(cycle['disruptor_flags'], equals(0));

      final journal = db.rawDb.select('SELECT * FROM daily_journal;').single;
      expect(journal['note'], equals('Keep safe'));

      // Verify ZERO height_cm or bmi columns across all tables.
      final tables = db.rawDb
          .select("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%';")
          .map((Row r) => r['name'] as String)
          .toList();
      for (final t in tables) {
        final cols = db.rawDb
            .select('PRAGMA table_info($t);')
            .map((Row r) => (r['name'] as String).toLowerCase())
            .toSet();
        expect(cols.contains('height_cm'), isFalse, reason: '$t has height_cm');
        expect(cols.contains('bmi'), isFalse, reason: '$t has bmi');
      }

      // Enforce v2 CHECK constraints.
      expect(
        () => db.rawDb.execute(
          "UPDATE profile SET typical_cycle_days = 10.0 WHERE id = 1;",
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => db.rawDb.execute(
          "UPDATE profile SET self_regularity = 'unknown' WHERE id = 1;",
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => db.rawDb.execute(
          "UPDATE cycles SET disruptor_flags = -1;",
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => db.rawDb.execute(
          "INSERT INTO weight_logs (recorded_date, weight_kg, created_at) "
          "VALUES ('2026-11-01', 10.0, '2026-11-01 00:00:00');",
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => db.rawDb.execute(
          "INSERT INTO cycle_signals (recorded_date, signal_type, value_num, sqi, accepted, created_at) "
          "VALUES ('2026-11-01', 'ppg_rhr', 60.0, 1.5, 0, '2026-11-01 00:00:00');",
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => db.rawDb.execute(
          "INSERT INTO cycle_signals (recorded_date, signal_type, value_num, created_at) "
          "VALUES ('2026-11-01', 'gps_coords', 1.0, '2026-11-01 00:00:00');",
        ),
        throwsA(isA<SqliteException>()),
      );

      // Idempotent second migrate call.
      SchemaV3Migrator.migrate(db.rawDb);
      expect(
        db.rawDb.select('PRAGMA user_version;').first.values.first,
        equals(SchemaV3.currentSchemaVersion),
      );
      db.close();
    });

    test('openPlaintextReadOnly reads unencrypted legacy SQLite without key', () {
      final legacyPath = '${tempDir.path}/legacy_app.db';
      final raw = sqlite3.open(legacyPath);
      raw.execute('CREATE TABLE users (id INTEGER PRIMARY KEY, username TEXT);');
      raw.execute("INSERT INTO users (id, username) VALUES (1, 'legacy_user');");
      raw.close();

      final ro = EncryptedDatabase.openPlaintextReadOnly(legacyPath);
      final rows = ro.select('SELECT username FROM users;');
      expect(rows.single['username'], equals('legacy_user'));
      ro.close();
    });
  });

  group('DbCorruptionQuarantine', () {
    test('quarantines corrupt .db and -wal/-shm, rebuilds fresh DB, and sets one-shot notice',
        () async {
      final dbPath = '${tempDir.path}/periodiq_v4.db';
      final metaPath = '${tempDir.path}/vault_meta.json';
      final metaStore = VaultMetaStore(metaPath);

      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final kek = VaultCryptoIsolate.generateRandomBytes(32);
      final salt = VaultCryptoIsolate.generateRandomBytes(16);
      final wrapped = await VaultCryptoIsolate.wrapDek(dek, kek);

      metaStore.writeSync(
        VaultMeta(
          saltBase64: base64Encode(salt),
          wrappedDekBase64: base64Encode(wrapped.cipherText),
          dekNonceBase64: base64Encode(wrapped.nonce),
          dekMacBase64: base64Encode(wrapped.macBytes),
        ),
      );

      // Create valid encrypted DB and capture real encrypted -wal/-shm sidecars.
      final db = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
      db.rawDb.execute('PRAGMA wal_autocheckpoint = 0;');
      db.rawDb.execute(
        "INSERT INTO profile (id, nickname) VALUES (1, 'Sky');",
      );
      final walBackup = File('$dbPath-wal').readAsBytesSync();
      final shmBackup = File('$dbPath-shm').readAsBytesSync();
      db.close();

      // Corrupt the main .db header and restore real -wal / -shm sidecars.
      final dbFile = File(dbPath);
      final bytes = Uint8List.fromList(dbFile.readAsBytesSync());
      for (var i = 0; i < 64 && i < bytes.length; i++) {
        bytes[i] ^= 0xff;
      }
      dbFile.writeAsBytesSync(bytes, flush: true);
      File('$dbPath-wal').writeAsBytesSync(walBackup, flush: true);
      File('$dbPath-shm').writeAsBytesSync(shmBackup, flush: true);

      final fixedTime = DateTime.utc(2026, 12, 11, 15, 30, 45);
      final res = await DbCorruptionQuarantine.openOrRecover(
        dbPath: dbPath,
        dek: dek,
        metaStore: metaStore,
        clock: () => fixedTime,
      );
      addTearDown(res.database.close);

      expect(res.recoveredFromCorruption, isTrue);
      expect(res.quarantinedFiles.length, equals(3));
      expect(
        File('$dbPath.corrupt-20261211_153045').existsSync(),
        isTrue,
      );
      expect(
        File('$dbPath-wal.corrupt-20261211_153045').existsSync(),
        isTrue,
      );
      expect(
        File('$dbPath-shm.corrupt-20261211_153045').existsSync(),
        isTrue,
      );

      // Fresh DB is open, empty, encrypted, and at schema v3.
      expect(res.database.rawDb.select('SELECT * FROM profile;'), isEmpty);
      expect(
        res.database.rawDb.select('PRAGMA user_version;').first.values.first,
        equals(SchemaV3.currentSchemaVersion),
      );
      res.database.close();

      // One-shot pendingCorruptionNotice recorded in vault_meta.json.
      final metaAfter = metaStore.readSync()!;
      expect(metaAfter.pendingCorruptionNotice, isNotNull);
      expect(metaAfter.pendingCorruptionNotice, contains('corrupt-20261211_153045'));

      // Acknowledge notice clears it once.
      metaStore.writeSync(
        metaAfter.copyWith(clearPendingCorruptionNotice: true),
      );
      expect(metaStore.readSync()!.pendingCorruptionNotice, isNull);

      // Second corruption at exact same timestamp appends -1 collision suffix.
      final dbBytes2 = Uint8List.fromList(File(dbPath).readAsBytesSync());
      dbBytes2[0] ^= 0xff;
      File(dbPath).writeAsBytesSync(dbBytes2, flush: true);

      final res2 = await DbCorruptionQuarantine.openOrRecover(
        dbPath: dbPath,
        dek: dek,
        metaStore: metaStore,
        clock: () => fixedTime,
      );
      addTearDown(res2.database.close);
      expect(res2.recoveredFromCorruption, isTrue);
      expect(
        File('$dbPath.corrupt-20261211_153045-1').existsSync(),
        isTrue,
      );
      res2.database.close();
    });
  });
}

bool _containsBytes(List<int> haystack, List<int> needle) {
  if (needle.isEmpty || haystack.length < needle.length) {
    return false;
  }
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    var matched = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) {
      return true;
    }
  }
  return false;
}
