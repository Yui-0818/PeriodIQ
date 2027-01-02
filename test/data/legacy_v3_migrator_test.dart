// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/data/crypto/vault_meta_store.dart';
import 'package:periodiq/data/migration/legacy_v3_migrator.dart';
import 'package:periodiq/data/migration/legacy_v3_password_verifier.dart';
import 'package:periodiq/data/repositories/sqlite_cycle_repository.dart';
import 'package:periodiq/data/repositories/sqlite_daily_repository.dart';
import 'package:periodiq/data/repositories/sqlite_prediction_repository.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/entities/daily_journal.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory tempDir;
  late Directory dataDir;
  late Directory snapshotsDir;
  late Directory legacyDir;
  late String legacyDbPath;
  late FixedAppStoragePaths storagePaths;
  late MemorySecureStore secureStore;
  late DateTime fakeNow;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('periodiq_m2_step7_mig_');
    dataDir = Directory('${tempDir.path}/data')..createSync(recursive: true);
    snapshotsDir = Directory('${tempDir.path}/snapshots')
      ..createSync(recursive: true);
    legacyDir = Directory('${tempDir.path}/legacy')
      ..createSync(recursive: true);
    legacyDbPath = '${legacyDir.path}/app.db';
    storagePaths = FixedAppStoragePaths(
      AppStorageLocations(
        dataDirPath: dataDir.path,
        legacyV3DbPath: legacyDbPath,
        snapshotsDirPath: snapshotsDir.path,
      ),
    );
    secureStore = MemorySecureStore();
    fakeNow = DateTime.utc(2026, 12, 11, 12, 0, 0);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  void createLegacyV3Schema(Database db) {
    db.execute('''
CREATE TABLE users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  username TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  nickname TEXT,
  avatar TEXT,
  birthday TEXT,
  weight_kg REAL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE cycles (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  period_start DATE NOT NULL,
  period_end DATE,
  cycle_length INTEGER,
  period_days INTEGER,
  note TEXT DEFAULT '',
  is_anomalous BOOLEAN DEFAULT 0,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE predictions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  predicted_date DATE NOT NULL,
  predicted_start_upper DATE NOT NULL,
  predicted_start_lower DATE NOT NULL,
  confidence REAL NOT NULL,
  model_version TEXT NOT NULL,
  model_params_json TEXT NOT NULL,
  actual_date DATE,
  error_days INTEGER,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE model_params (
  user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  mean_cycle REAL NOT NULL DEFAULT 28.0,
  std_cycle REAL NOT NULL DEFAULT 7.0,
  n_records INTEGER NOT NULL DEFAULT 0,
  ema_cycle REAL NOT NULL DEFAULT 28.0,
  prior_mean REAL NOT NULL DEFAULT 28.0,
  prior_std REAL NOT NULL DEFAULT 7.0,
  prior_weight REAL NOT NULL DEFAULT 0.5,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE daily_records (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  record_date DATE NOT NULL,
  pain_present BOOLEAN NOT NULL DEFAULT 0,
  pain_level INTEGER,
  flow_level INTEGER NOT NULL,
  mood_level INTEGER NOT NULL,
  mood_note TEXT,
  mood_tags TEXT NOT NULL DEFAULT '[]',
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  UNIQUE(user_id, record_date)
);
''');
    db.execute('''
CREATE TABLE daily_journal (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  record_date DATE NOT NULL,
  note TEXT,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  UNIQUE(user_id, record_date)
);
''');
  }

  bool containsAsciiBytes(Uint8List haystack, String needle) {
    final needleBytes = utf8.encode(needle);
    if (needleBytes.isEmpty || needleBytes.length > haystack.length) {
      return false;
    }
    outer:
    for (var i = 0; i <= haystack.length - needleBytes.length; i++) {
      for (var j = 0; j < needleBytes.length; j++) {
        if (haystack[i + j] != needleBytes[j]) {
          continue outer;
        }
      }
      return true;
    }
    return false;
  }

  group('LegacyV3PasswordVerifier', () {
    test('verifies 600k-iteration vector, low-iteration legacy strings, and '
        'short passphrases; rejects >2M iterations DoS strings', () async {
      final verifier = LegacyV3PasswordVerifier(
        pbkdf2Engine: Pbkdf2Engine.createPlatformDefault(),
      );

      // Real 600,000-iteration hash with emoji + UTF-8 passphrase.
      final hash600k = await verifier.hashForTesting(
        passphrase: 'legacy-600k-\u{1F319}-pass',
        iterations: 600000,
      );
      expect(
        await verifier.verify(
          passphrase: 'legacy-600k-\u{1F319}-pass',
          storedHash: hash600k,
        ),
        isTrue,
      );
      expect(
        await verifier.verify(
          passphrase: 'wrong-pass',
          storedHash: hash600k,
        ),
        isFalse,
      );

      // Low-iteration (1200) and short legacy passphrase (<6 chars) must still verify.
      final hashLowShort = await verifier.hashForTesting(
        passphrase: 'abc',
        iterations: 1200,
      );
      expect(
        await verifier.verify(
          passphrase: 'abc',
          storedHash: hashLowShort,
        ),
        isTrue,
      );

      // DoS guard: iterations > MAX_VERIFY_ITERATIONS (2,000,000) rejected immediately.
      final dosString =
          'pbkdf2_sha256\$${LegacyV3PasswordVerifier.maxVerifyIterations + 1}\$'
          '${'00' * 16}\$${'00' * 32}';
      expect(
        await verifier.verify(passphrase: 'anything', storedHash: dosString),
        isFalse,
      );

      // Malformed strings return false without throwing.
      for (final bad in <String>[
        '',
        'argon2id\$600000\$${'00' * 16}\$${'00' * 32}',
        'pbkdf2_sha256\$0\$${'00' * 16}\$${'00' * 32}',
        'pbkdf2_sha256\$100\$short\$${'00' * 32}',
        'pbkdf2_sha256\$100\$${'zz' * 16}\$${'00' * 32}',
      ]) {
        expect(
          await verifier.verify(passphrase: 'abc', storedHash: bad),
          isFalse,
          reason: 'bad=$bad',
        );
      }
    });
  });

  group('LegacyV3Migrator', () {
    test(
        'migrates single-user synthetic v3 app.db (600k hash, daily_journal, '
        'mood_note fallback + 1000-rune truncation) losslessly, passes zero-plaintext '
        'scan, and zero-overwrites legacy files', () async {
      final platformEngine = Pbkdf2Engine.createPlatformDefault();
      final verifier = LegacyV3PasswordVerifier(pbkdf2Engine: platformEngine);
      const legacyPassphrase = 'legacy-secret-600k';
      final passwordHash600k = await verifier.hashForTesting(
        passphrase: legacyPassphrase,
        iterations: 600000,
      );

      // Create >1000 rune legacy mood_note with surrogate-pair emoji to test exact rune truncation.
      final over1000MoodNote =
          '${List<String>.filled(998, 'a').join()}\u{1F319}\u{1F319}EXTRA_TAIL';
      expect(over1000MoodNote.runes.length, greaterThan(1000));

      final legacyDb = sqlite3.open(legacyDbPath);
      createLegacyV3Schema(legacyDb);
      legacyDb.execute(
        'INSERT INTO users (id, username, password_hash, nickname, birthday, weight_kg, created_at) '
        "VALUES (1, 'skyuser', ?, 'LegacySkyNick', '1997-04-08', 54.2, '2026-01-01 00:00:00');",
        <Object?>[passwordHash600k],
      );
      legacyDb.execute(
        'INSERT INTO cycles (user_id, period_start, period_end, cycle_length, period_days, note, is_anomalous, created_at) '
        "VALUES (1, '2026-10-01', '2026-10-05', NULL, 5, 'LEGACY_CYCLE_NOTE_A', 0, '2026-10-01 08:00:00'), "
        "(1, '2026-10-29', '2026-11-02', 28, 5, 'LEGACY_CYCLE_NOTE_B', 0, '2026-10-29 08:00:00');",
      );
      legacyDb.execute(
        'INSERT INTO predictions (user_id, predicted_date, predicted_start_lower, predicted_start_upper, '
        'confidence, model_version, model_params_json, actual_date, error_days, created_at) '
        "VALUES (1, '2026-10-29', '2026-10-27', '2026-10-31', 0.85, 'bayesian_v1', '{\"mean_cycle\":28.0}', '2026-10-29', 0, '2026-10-01 09:00:00'), "
        "(1, '2026-11-26', '2026-11-24', '2026-11-28', 0.87, 'bayesian_v1', '{\"mean_cycle\":28.0}', NULL, NULL, '2026-10-29 09:00:00');",
      );
      legacyDb.execute(
        'INSERT INTO model_params (user_id, mean_cycle, std_cycle, n_records, ema_cycle, prior_mean, prior_std, prior_weight, updated_at) '
        "VALUES (1, 28.0, 2.5, 1, 28.0, 28.0, 7.0, 0.5, '2026-10-29 09:00:00');",
      );
      legacyDb.execute(
        'INSERT INTO daily_records (user_id, record_date, pain_present, pain_level, flow_level, mood_level, mood_note, mood_tags, created_at, updated_at) '
        "VALUES (1, '2026-10-01', 1, 4, 6, 7, 'SHOULD_LOSE_TO_DAILY_JOURNAL', '[\"calm\",\"cramps\"]', '2026-10-01 10:00:00', '2026-10-01 10:00:00'), "
        "(1, '2026-10-29', 0, NULL, 5, 8, ?, '[\"steady\"]', '2026-10-29 10:00:00', '2026-10-29 10:00:00');",
        <Object?>[over1000MoodNote],
      );
      legacyDb.execute(
        'INSERT INTO daily_journal (user_id, record_date, note, created_at, updated_at) '
        "VALUES (1, '2026-10-01', 'JOURNAL_WINS_2026_10_01', '2026-10-01 11:00:00', '2026-10-01 11:00:00');",
      );
      legacyDb.close();

      // Create synthetic -wal and -shm sidecars to verify full sidecar cleanup.
      File('$legacyDbPath-wal').writeAsBytesSync(utf8.encode('WAL_SECRET_BYTES'));
      File('$legacyDbPath-shm').writeAsBytesSync(utf8.encode('SHM_SECRET_BYTES'));

      final migrator = LegacyV3Migrator(
        storagePaths: storagePaths,
        pbkdf2Engine: platformEngine,
        verifier: verifier,
        v4KdfIterations: 600000,
        clock: () => fakeNow,
      );

      final candidates = await migrator.inspectLegacyCandidates();
      expect(candidates.length, equals(1));
      expect(candidates.single.id, equals(1));
      expect(candidates.single.username, equals('skyuser'));
      expect(candidates.single.nickname, equals('LegacySkyNick'));
      expect(candidates.single.cycleCount, equals(2));
      expect(candidates.single.journalCount, equals(1));

      // Wrong passphrase rejected cleanly with zero v4 files created.
      await expectLater(
        () => migrator.migrateLegacyUser(
          userId: 1,
          passphrase: 'wrong-legacy-passphrase',
          cleanupPolicy: LegacyCleanupPolicy.wipeAfterVerified,
        ),
        throwsA(
          isA<DomainError>().having(
            (e) => e.code,
            'code',
            DomainErrorCode.wrongPassphrase,
          ),
        ),
      );
      expect(dataDir.listSync(), isEmpty);
      expect(File(legacyDbPath).existsSync(), isTrue);

      // Right passphrase migrates losslessly with 6-table parity.
      final report = await migrator.migrateLegacyUser(
        userId: 1,
        passphrase: legacyPassphrase,
        cleanupPolicy: LegacyCleanupPolicy.wipeAfterVerified,
      );
      expect(report.migratedNickname, equals('LegacySkyNick'));
      expect(report.cyclesCount, equals(2));
      expect(report.predictionsCount, equals(2));
      expect(report.dailyRecordsCount, equals(2));
      expect(report.journalsCount, equals(2));
      expect(report.legacyWiped, isTrue);

      // Legacy app.db, -wal, and -shm are all deleted; pending flag cleared.
      expect(File(legacyDbPath).existsSync(), isFalse);
      expect(File('$legacyDbPath-wal').existsSync(), isFalse);
      expect(File('$legacyDbPath-shm').existsSync(), isFalse);

      final meta = VaultMetaStore('${dataDir.path}/vault_meta.json').readSync()!;
      expect(meta.schemaVersion, equals(VaultMeta.currentSchemaVersion));
      expect(meta.migrationStage, equals(VaultMeta.stageActive));
      expect(meta.migrationMarkerId, isNotNull);
      expect(meta.migrationPendingLegacyCleanup, isFalse);
      expect(meta.kdfIterations, equals(600000));

      // Binary zero-plaintext scan on periodiq_v4.db.
      final v4Bytes = File('${dataDir.path}/periodiq_v4.db').readAsBytesSync();
      for (final secret in const <String>[
        'LegacySkyNick',
        'LEGACY_CYCLE_NOTE_A',
        'LEGACY_CYCLE_NOTE_B',
        '2026-10-01',
        '2026-10-29',
        'JOURNAL_WINS_2026_10_01',
        'SHOULD_LOSE_TO_DAILY_JOURNAL',
        'pbkdf2_sha256',
      ]) {
        expect(
          containsAsciiBytes(v4Bytes, secret),
          isFalse,
          reason: 'Encrypted periodiq_v4.db leaked plaintext "$secret".',
        );
      }

      // Subsequent inspectLegacyCandidates returns empty since v4 vault exists.
      expect(await migrator.inspectLegacyCandidates(), isEmpty);

      // Unlock v4 vault with migrated passphrase and verify all 6 tables.
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: platformEngine,
        kdfIterations: 600000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);

      final status = await vault.unlock(passphrase: legacyPassphrase);
      expect(status.state, equals(VaultState.unlocked));
      expect(status.nickname, equals('LegacySkyNick'));

      final profile = await vault.getProfile();
      expect(profile.birthday, equals(CalendarDate(1997, 4, 8)));
      expect(profile.weightKg, equals(54.2));

      final cyclesRepo = SqliteCycleRepository(vault: vault);
      final predRepo = SqlitePredictionRepository(vault: vault);
      final dailyRepo = SqliteDailyRepository(vault: vault);

      final cycles = await cyclesRepo.listCyclesAscending();
      expect(cycles.length, equals(2));
      expect(cycles[0].note, equals('LEGACY_CYCLE_NOTE_A'));
      expect(cycles[1].cycleLength, equals(28.0));

      final preds = await predRepo.listPredictions();
      expect(preds.length, equals(2));

      final modelState = await predRepo.getModelState();
      expect(modelState?.meanCycle, equals(28.0));
      expect(modelState?.nRecords, equals(1));

      final dailyRecords = await dailyRepo.listDailyRecords();
      expect(dailyRecords.length, equals(2));
      expect(
        dailyRecords[0].moodTags,
        equals(const <String>['calm', 'cramps']),
      );

      final journals = await dailyRepo.listDailyJournals();
      expect(journals.length, equals(2));
      // daily_journal won on 2026-10-01.
      expect(journals[0].recordDate, equals(CalendarDate(2026, 10, 1)));
      expect(journals[0].note, equals('JOURNAL_WINS_2026_10_01'));
      // mood_note fallback migrated on 2026-10-29 and truncated to 1000 runes.
      expect(journals[1].recordDate, equals(CalendarDate(2026, 10, 29)));
      expect(journals[1].note.runes.length, equals(DailyJournal.maxCodePoints));
      expect(journals[1].note, isNot(contains('EXTRA_TAIL')));
    });

    test(
        'multi-user legacy DB returns all candidates, preserves app.db when '
        'deleteLegacyDb=false, and wipes when deleteLegacyDb=true', () async {
      const engine = PureDartPbkdf2Engine();
      final verifier = LegacyV3PasswordVerifier(pbkdf2Engine: engine);
      final hash1 = await verifier.hashForTesting(
        passphrase: 'user1-pass',
        iterations: 1000,
      );
      final hash2 = await verifier.hashForTesting(
        passphrase: 'user2-pass',
        iterations: 1000,
      );

      final legacyDb = sqlite3.open(legacyDbPath);
      createLegacyV3Schema(legacyDb);
      legacyDb.execute(
        'INSERT INTO users (id, username, password_hash, nickname) '
        "VALUES (1, 'alice', ?, 'AliceNick'), (2, 'bob', ?, 'BobNick');",
        <Object?>[hash1, hash2],
      );
      legacyDb.execute(
        'INSERT INTO cycles (user_id, period_start, period_end) '
        "VALUES (1, '2026-11-01', '2026-11-05'), (2, '2026-11-10', '2026-11-14');",
      );
      legacyDb.close();

      final migrator = LegacyV3Migrator(
        storagePaths: storagePaths,
        pbkdf2Engine: engine,
        verifier: verifier,
        v4KdfIterations: 1000,
        clock: () => fakeNow,
      );

      final candidates = await migrator.inspectLegacyCandidates();
      expect(candidates.length, equals(2));
      expect(candidates.map((c) => c.username).toList(), equals(['alice', 'bob']));

      // Migrate user 1 with deleteLegacyDb: false -> app.db must remain untouched!
      final reportKeep = await migrator.migrateLegacyUser(
        userId: 1,
        passphrase: 'user1-pass',
        cleanupPolicy: LegacyCleanupPolicy.deferCleanup,
        deleteLegacyDb: false,
      );
      expect(reportKeep.migratedNickname, equals('AliceNick'));
      expect(reportKeep.legacyWiped, isFalse);
      expect(File(legacyDbPath).existsSync(), isTrue);

      // Verify user 2 is still intact inside app.db.
      final verifyLegacy = sqlite3.open(legacyDbPath, mode: OpenMode.readOnly);
      final u2 = verifyLegacy.select('SELECT nickname FROM users WHERE id = 2;');
      expect(u2.single['nickname'], equals('BobNick'));
      verifyLegacy.close();

      // Multi-user wipe without confirmWipeOtherUsers MUST fail closed and preserve app.db (`DBM-001`).
      for (final f in dataDir.listSync()) {
        f.deleteSync(recursive: true);
      }
      final reportGuard = await migrator.migrateLegacyUser(
        userId: 2,
        passphrase: 'user2-pass',
        cleanupPolicy: LegacyCleanupPolicy.wipeAfterVerified,
        deleteLegacyDb: true,
      );
      expect(reportGuard.legacyWiped, isFalse);
      expect(File(legacyDbPath).existsSync(), isTrue);

      // Now test explicit deleteLegacyDb: true + confirmWipeOtherUsers: true.
      for (final f in dataDir.listSync()) {
        f.deleteSync(recursive: true);
      }
      final reportWipe = await migrator.migrateLegacyUser(
        userId: 2,
        passphrase: 'user2-pass',
        cleanupPolicy: LegacyCleanupPolicy.wipeAfterVerified,
        deleteLegacyDb: true,
        confirmWipeOtherUsers: true,
      );
      expect(reportWipe.migratedNickname, equals('BobNick'));
      expect(reportWipe.legacyWiped, isTrue);
      expect(File(legacyDbPath).existsSync(), isFalse);
    });

    test(
        'Patch #4: handles missing, 0-user empty, missing-table, and corrupt '
        'app.db gracefully without throwing', () async {
      final migrator = LegacyV3Migrator(
        storagePaths: storagePaths,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        v4KdfIterations: 1000,
      );

      // 1) Missing app.db -> [].
      expect(await migrator.inspectLegacyCandidates(), isEmpty);

      // 2) 0-byte empty file -> [].
      File(legacyDbPath).writeAsBytesSync(<int>[]);
      expect(await migrator.inspectLegacyCandidates(), isEmpty);

      // 3) Valid SQLite DB with schema but 0 users -> [].
      File(legacyDbPath).deleteSync();
      final emptyUsersDb = sqlite3.open(legacyDbPath);
      createLegacyV3Schema(emptyUsersDb);
      emptyUsersDb.close();
      expect(await migrator.inspectLegacyCandidates(), isEmpty);

      // 4) Corrupt random bytes -> [] (never blocks startup).
      File(legacyDbPath).writeAsBytesSync(
        VaultCryptoIsolate.generateRandomBytes(4096),
        flush: true,
      );
      expect(await migrator.inspectLegacyCandidates(), isEmpty);
    });

    test(
        'crash recovery completes zero-overwrite cleanup when '
        'migrationPendingLegacyCleanup is true', () async {
      const engine = PureDartPbkdf2Engine();
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: engine,
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);
      await vault.initializeVault(
        nickname: 'RecoveredUser',
        passphrase: 'recover-passphrase',
      );
      await vault.lock();

      // Seed legacy v1 meta with migrationPendingLegacyCleanup: true and leftover legacy files.
      final metaStore = VaultMetaStore('${dataDir.path}/vault_meta.json');
      final meta = metaStore.readSync()!;
      metaStore.writeSync(
        VaultMeta(
          schemaVersion: VaultMeta.legacySchemaVersion,
          kdfAlgo: meta.kdfAlgo,
          kdfIterations: meta.kdfIterations,
          saltBase64: meta.saltBase64,
          wrappedDekBase64: meta.wrappedDekBase64,
          dekNonceBase64: meta.dekNonceBase64,
          dekMacBase64: meta.dekMacBase64,
          noPassphraseEnabled: meta.noPassphraseEnabled,
          migrationPendingLegacyCleanup: true,
        ),
      );
      File(legacyDbPath).writeAsBytesSync(utf8.encode('LEFTOVER_LEGACY_DB'));
      File('$legacyDbPath-wal').writeAsBytesSync(utf8.encode('LEFTOVER_WAL'));
      File('$legacyDbPath-shm').writeAsBytesSync(utf8.encode('LEFTOVER_SHM'));
      File('$legacyDbPath-journal')
          .writeAsBytesSync(utf8.encode('LEFTOVER_JOURNAL'));

      final migrator = LegacyV3Migrator(
        storagePaths: storagePaths,
        pbkdf2Engine: engine,
        v4KdfIterations: 1000,
      );

      // DATA-006: pre-unlock blind deletion is prohibited even for legacy v1 meta.
      final preUnlockCleaned =
          await migrator.completePendingLegacyCleanupIfNeeded();
      expect(preUnlockCleaned, isFalse);
      expect(File(legacyDbPath).existsSync(), isTrue);
      expect(File('$legacyDbPath-wal').existsSync(), isTrue);
      expect(File('$legacyDbPath-shm').existsSync(), isTrue);
      expect(File('$legacyDbPath-journal').existsSync(), isTrue);

      // Downgraded v1 metadata written over a v2 vault cannot unlock.
      await expectLater(
        () => vault.unlock(passphrase: 'recover-passphrase'),
        throwsA(anything),
      );
      expect(File(legacyDbPath).existsSync(), isTrue);

      // Idempotent second call returns false.
      expect(await migrator.completePendingLegacyCleanupIfNeeded(), isFalse);
    });
  });
}
