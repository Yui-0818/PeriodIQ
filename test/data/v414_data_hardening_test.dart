// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/data/backup/backup_service.dart';
import 'package:periodiq/data/backup/encrypted_snapshot_store.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/data/crypto/vault_meta_store.dart';
import 'package:periodiq/data/db/encrypted_database.dart';
import 'package:periodiq/data/db/schema_v3.dart';
import 'package:periodiq/data/migration/legacy_v3_migrator.dart';
import 'package:periodiq/data/migration/legacy_v3_password_verifier.dart';
import 'package:periodiq/data/repositories/sqlite_cycle_repository.dart';
import 'package:periodiq/data/repositories/sqlite_daily_repository.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/entities/prediction.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/domain/reminder/reminder_planner.dart';
import 'package:periodiq/domain/rules/csv_cycle_codec.dart';
import 'package:periodiq/domain/rules/cycle_boundary_planner.dart';
import 'package:periodiq/domain/rules/import_body_gate.dart';
import 'package:periodiq/domain/vault/vault_lock_controller.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';
import 'package:sqlite3/sqlite3.dart';

/// SecureStore spy that can throw from `readBytes` to simulate Android
/// `KeyPermanentlyInvalidatedException` / DPAPI corruption (`ERR-06`).
final class _ThrowingReadSecureStore implements SecureStore {
  final MemorySecureStore _inner = MemorySecureStore();
  bool throwOnRead = false;
  final List<String> deletedKeys = <String>[];

  @override
  Future<void> writeBytes(String key, Uint8List bytes) =>
      _inner.writeBytes(key, bytes);

  @override
  Future<Uint8List?> readBytes(String key) async {
    if (throwOnRead) {
      throw const FileSystemException('Simulated KeyStore invalidation');
    }
    return _inner.readBytes(key);
  }

  @override
  Future<void> delete(String key) async {
    deletedKeys.add(key);
    await _inner.delete(key);
  }

  @override
  Future<void> deleteAll() => _inner.deleteAll();
}

/// Hookable PBKDF2 engine allowing tests to inject concurrent lock/wipe
/// transitions across PBKDF2 #2 inside `changePassphrase`.
final class _HookPbkdf2Engine implements Pbkdf2Engine {
  final Pbkdf2Engine _delegate = const PureDartPbkdf2Engine();
  int callCount = 0;
  Future<void> Function(int callIndex)? onBeforeDerive;

  @override
  Future<Uint8List> deriveKey({
    required String passphrase,
    required Uint8List salt,
    required int iterations,
    int keyLength = Pbkdf2Engine.requiredKeyLength,
  }) async {
    callCount++;
    final int idx = callCount;
    final hook = onBeforeDerive;
    if (hook != null) {
      await hook(idx);
    }
    return _delegate.deriveKey(
      passphrase: passphrase,
      salt: salt,
      iterations: iterations,
      keyLength: keyLength,
    );
  }
}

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
    tempDir = Directory.systemTemp.createTempSync('piq_m2_hardening_');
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
    fakeNow = DateTime.utc(2026, 6, 15, 10, 0, 0);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  String metaPath() => '${dataDir.path}/${SqliteVaultRepository.metaFileName}';

  void createLegacyV3Schema(Database db) {
    db.execute('''
CREATE TABLE users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  username TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  nickname TEXT,
  birthday TEXT,
  weight_kg REAL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE cycles (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL,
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
  user_id INTEGER NOT NULL,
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
  user_id INTEGER PRIMARY KEY,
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
  user_id INTEGER NOT NULL,
  record_date DATE NOT NULL,
  pain_present BOOLEAN NOT NULL DEFAULT 0,
  pain_level INTEGER,
  flow_level INTEGER NOT NULL,
  mood_level INTEGER NOT NULL,
  mood_note TEXT,
  mood_tags TEXT NOT NULL DEFAULT '[]',
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE daily_journal (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL,
  record_date DATE NOT NULL,
  note TEXT,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
  }

  group('DATA-001 — POSIX FFI ABI safety', () {
    test('native_file_wiper binds lseek64 on 32-bit Android/Linux and VarArgs open', () {
      final src = File('lib/platform/storage/native_file_wiper.dart')
          .readAsStringSync();
      expect(src, contains('VarArgs<(Uint32,)>'));
      expect(src, contains('_lseek = _resolveLseek();'));
      final int resolveIdx = src.indexOf('_resolveLseek()');
      expect(resolveIdx, greaterThan(-1));
      final String resolveBody = src.substring(resolveIdx);
      expect(resolveBody, contains('Abi.androidArm'));
      expect(resolveBody, contains('Abi.androidIA32'));
      final int lseek64Idx = resolveBody.indexOf("'lseek64'");
      final int lseekIdx = resolveBody.indexOf("'lseek'");
      expect(lseek64Idx, greaterThan(-1));
      expect(lseekIdx, greaterThan(lseek64Idx));
    });
  });

  group('DATA-002 — Dual-clock 300s auto-lock fail-closed', () {
    test('locks on partial wall rollback when monotonic >= 300s, and on Doze jump when wall >= 300s', () async {
      var wall = DateTime.utc(2026, 6, 15, 12, 0, 0);
      var mono = const Duration(seconds: 100);
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => wall,
        monotonicClock: () => mono,
      );
      addTearDown(vault.lock);

      await vault.initializeVault(
        nickname: 'DualClock',
        passphrase: 'dual-clock-passphrase',
      );

      // 1) Normal resume under timeout stays unlocked.
      vault.lockController.onAppPaused();
      wall = wall.add(const Duration(seconds: 120));
      mono += const Duration(seconds: 120);
      vault.lockController.onAppResumed();
      expect(vault.isUnlocked, isTrue);

      // 2) Partial wall-clock rollback attack: 1h real elapsed, wall set to +60s.
      vault.lockController.onAppPaused();
      wall = wall.add(const Duration(seconds: 60));
      mono += const Duration(seconds: 301);
      vault.lockController.onAppResumed();
      expect(vault.isUnlocked, isFalse);
      expect(vault.hasActiveDekInMemory, isFalse);

      // 3) Android Doze / OS suspend: monotonic paused at +10s, wall jumped +360s.
      await vault.unlock(passphrase: 'dual-clock-passphrase');
      vault.lockController.onAppPaused();
      wall = wall.add(const Duration(seconds: 360));
      mono += const Duration(seconds: 10);
      vault.lockController.onAppResumed();
      expect(vault.isUnlocked, isFalse);
      expect(vault.hasActiveDekInMemory, isFalse);

      // 4) Negative wall rollback with small positive mono fails closed.
      await vault.unlock(passphrase: 'dual-clock-passphrase');
      vault.lockController.onAppPaused();
      wall = wall.subtract(const Duration(seconds: 10));
      mono += const Duration(seconds: 10);
      vault.lockController.onAppResumed();
      expect(vault.isUnlocked, isFalse);

      // 5) Negative monotonic delta with small positive wall fails closed.
      final ctrl = VaultLockController(
        clock: () => wall,
        monotonicClock: () => mono,
      );
      ctrl.onUnlocked();
      ctrl.onAppPaused();
      wall = wall.add(const Duration(seconds: 10));
      mono -= const Duration(seconds: 10);
      ctrl.onAppResumed();
      expect(ctrl.state, equals(VaultState.locked));
    });
  });

  group('DATA-003 — Historical non-latest open cycles across all consumers', () {
    test('preserves period_end/period_days NULL in SQLite while fixing all consumers', () async {
      final today = CalendarDate(2026, 2, 20);
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);
      await vault.initializeVault(
        nickname: 'OpenCycleUser',
        passphrase: 'open-cycle-passphrase',
      );
      final cyclesRepo = SqliteCycleRepository(vault: vault, clock: () => fakeNow);
      final dailyRepo = SqliteDailyRepository(vault: vault, clock: () => fakeNow);
      final backup = BackupService(vault: vault, clock: () => fakeNow);

      final c1 = await cyclesRepo.addCycle(
        periodStart: CalendarDate(2026, 1, 1),
        periodEnd: null,
        today: today,
      );
      final c2 = await cyclesRepo.addCycle(
        periodStart: CalendarDate(2026, 2, 1),
        periodEnd: CalendarDate(2026, 2, 5),
        today: today,
      );

      // SQLite retains NULL period_end & period_days for V4-I03 parity.
      final stored = await cyclesRepo.getCycleById(c1.id!);
      expect(stored!.periodEnd, isNull);
      expect(stored.periodDays, isNull);

      // isPeriodDay matches only C1's start day, not days after it.
      expect(await cyclesRepo.isPeriodDay(CalendarDate(2026, 1, 1)), isTrue);
      expect(await cyclesRepo.isPeriodDay(CalendarDate(2026, 1, 15)), isFalse);
      expect(await cyclesRepo.isPeriodDay(CalendarDate(2026, 2, 3)), isTrue);
      expect(await cyclesRepo.isPeriodDay(CalendarDate(2026, 2, 20)), isFalse);

      // DailyRecordGate rejects non-period day after historical open cycle.
      await expectLater(
        () => dailyRepo.upsertDailyRecord(
          DailyRecord(
            recordDate: CalendarDate(2026, 2, 20),
            painPresent: false,
            flowLevel: 3,
            moodLevel: 5,
          ),
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.notPeriodDay,
          ),
        ),
      );

      // CycleBoundaryPlanner edits C2 and creates C3 without hijacking C1.
      final allCycles = await cyclesRepo.listCyclesAscending();
      final clearInC2 = CycleBoundaryPlanner.plan(
        cyclesAsc: allCycles,
        op: CycleBoundaryOp.clear,
        day: CalendarDate(2026, 2, 3),
        today: today,
      );
      expect(clearInC2.kind, equals(CycleBoundaryKind.split));
      expect(
        (clearInC2.steps.first as UpdateCycleStep).id,
        equals(c2.id),
      );
      final startC3 = CycleBoundaryPlanner.plan(
        cyclesAsc: allCycles,
        op: CycleBoundaryOp.start,
        day: today,
        today: today,
      );
      expect(startC3.kind, equals(CycleBoundaryKind.create));

      // ReminderPlanner emits upcoming/onDay/overdue legs despite historical open C1.
      final pred = Prediction(
        id: 1,
        predictedDate: CalendarDate(2026, 3, 1),
        predictedStartLower: CalendarDate(2026, 2, 27),
        predictedStartUpper: CalendarDate(2026, 3, 3),
        confidence: 0.85,
        modelVersion: 'stat',
        modelParamsJson: '{}',
      );
      final slots = ReminderPlanner.plan(
        settings: const ReminderSettings(
          enabled: true,
          advanceEnabled: true,
          advanceDays: 2,
          onDayEnabled: true,
          overdueEnabled: true,
          dailyFillEnabled: false,
        ),
        nowLocal: DateTime(2026, 2, 20, 8, 0),
        today: today,
        cycles: allCycles,
        currentPrediction: pred,
        hasTodayDailyEntry: false,
      );
      expect(slots.map((s) => s.kind), contains(ReminderKind.upcoming));
      expect(slots.map((s) => s.kind), contains(ReminderKind.onDay));

      // ReminderPlanner still suppresses when the LATEST cycle is open.
      final withLatestOpen = <Cycle>[
        ...allCycles,
        Cycle(id: 99, periodStart: today, periodEnd: null),
      ];
      final suppressedSlots = ReminderPlanner.plan(
        settings: const ReminderSettings(
          enabled: true,
          advanceEnabled: true,
          onDayEnabled: true,
          overdueEnabled: true,
          dailyFillEnabled: false,
        ),
        nowLocal: DateTime(2026, 2, 20, 8, 0),
        today: today,
        cycles: withLatestOpen,
        currentPrediction: pred,
        hasTodayDailyEntry: false,
      );
      expect(suppressedSlots, isEmpty);

      // CSV export succeeds and round-trips cleanly without overlap error.
      final csv = await backup.exportCsv(today: today);
      final reparsed = CsvCycleCodec.parse(csv);
      expect(reparsed.cycles.length, equals(2));
      expect(reparsed.cycles[0].periodStart, equals(CalendarDate(2026, 1, 1)));
      expect(reparsed.cycles[1].periodStart, equals(CalendarDate(2026, 2, 1)));

      // JSON export/import round-trips historical open cycle losslessly.
      final exportedJson = await backup.exportJson(today: today);
      final summary = await backup.importJson(rawJson: exportedJson, today: today);
      expect(summary.cyclesCount, equals(2));
    });
  });

  group('DATA-004 & DATA-007 — Hosted DEK mismatch safety & reconciliation', () {
    test('locked disableNoPassphraseView refuses to re-sign with corrupt hosted DEK and unlock succeeds', () async {
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);
      await vault.initializeVault(
        nickname: 'EscrowUser',
        passphrase: 'escrow-passphrase',
      );
      await vault.enableNoPassphraseView(
        currentPassphrase: 'escrow-passphrase',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
        ),
      );
      await vault.lock();

      // Corrupt hosted key in SecureStore.
      await secureStore.writeBytes(
        SqliteVaultRepository.hostedDekKey,
        Uint8List.fromList(List<int>.filled(32, 0xAB)),
      );

      await vault.disableNoPassphraseView();
      expect(await secureStore.readBytes(SqliteVaultRepository.hostedDekKey), isNull);
      expect(vault.lockController.noPassphraseEnabled, isFalse);

      // Passphrase unlock MUST still succeed (no vaultMetaMacInvalid lockout!)
      // and reconcile vault_meta.json.noPassphraseEnabled -> false (`DATA-007`).
      final status = await vault.unlock(passphrase: 'escrow-passphrase');
      expect(status.state, equals(VaultState.unlocked));
      expect(status.noPassphraseEnabled, isFalse);
      expect(vault.lockController.noPassphraseEnabled, isFalse);
      expect(VaultMetaStore(metaPath()).readSync()!.noPassphraseEnabled, isFalse);
    });

    test('passphrase unlock reconciles noPassphraseEnabled=false when hosted key is missing', () async {
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);
      await vault.initializeVault(
        nickname: 'ReconcileUser',
        passphrase: 'reconcile-passphrase',
      );
      await vault.enableNoPassphraseView(
        currentPassphrase: 'reconcile-passphrase',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
        ),
      );
      await vault.lock();
      await secureStore.delete(SqliteVaultRepository.hostedDekKey);

      await expectLater(
        vault.unlockWithHostedKey,
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.vaultLocked,
          ),
        ),
      );

      final status = await vault.unlock(passphrase: 'reconcile-passphrase');
      expect(status.noPassphraseEnabled, isFalse);
      expect(vault.lockController.noPassphraseEnabled, isFalse);
      expect(VaultMetaStore(metaPath()).readSync()!.noPassphraseEnabled, isFalse);
    });

    test('ERR-06: throwing SecureStore.readBytes does not delete on hosted unlock, and passphrase unlock + locked disable still succeed', () async {
      final flakyStore = _ThrowingReadSecureStore();
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: flakyStore,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);
      await vault.initializeVault(
        nickname: 'InvalidatedKeyUser',
        passphrase: 'invalidated-key-pass',
      );
      await vault.enableNoPassphraseView(
        currentPassphrase: 'invalidated-key-pass',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
        ),
      );
      await vault.lock();

      // 1) Hosted read throws: unlockWithHostedKey fails closed WITHOUT deleting key (`ERR-06`).
      flakyStore.throwOnRead = true;
      flakyStore.deletedKeys.clear();
      await expectLater(
        vault.unlockWithHostedKey,
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.vaultLocked,
          ),
        ),
      );
      expect(flakyStore.deletedKeys, isEmpty);

      // 2) Locked disableNoPassphraseView still deletes key & clears flag despite throwing read.
      await vault.disableNoPassphraseView();
      expect(flakyStore.deletedKeys, contains(SqliteVaultRepository.hostedDekKey));
      expect(vault.lockController.noPassphraseEnabled, isFalse);

      // 3) Valid passphrase unlock succeeds and reconciles vault_meta.json (`DATA-007`).
      final status = await vault.unlock(passphrase: 'invalidated-key-pass');
      expect(status.state, equals(VaultState.unlocked));
      expect(status.noPassphraseEnabled, isFalse);
      expect(VaultMetaStore(metaPath()).readSync()!.noPassphraseEnabled, isFalse);

      // 4) Re-enable, lock, and verify direct passphrase unlock reconciles even if readBytes throws.
      flakyStore.throwOnRead = false;
      await vault.enableNoPassphraseView(
        currentPassphrase: 'invalidated-key-pass',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
        ),
      );
      await vault.lock();
      flakyStore.throwOnRead = true;
      flakyStore.deletedKeys.clear();
      final status2 = await vault.unlock(passphrase: 'invalidated-key-pass');
      expect(status2.state, equals(VaultState.unlocked));
      expect(status2.noPassphraseEnabled, isFalse);
      expect(flakyStore.deletedKeys, contains(SqliteVaultRepository.hostedDekKey));
      expect(VaultMetaStore(metaPath()).readSync()!.noPassphraseEnabled, isFalse);
    });
  });

  group('DATA-005 — Legacy v3 weight_logs UTC timestamp parsing', () {
    test('migrates 19-char UTC created_at into real recorded_date instead of 1970-01-01', () async {
      const engine = PureDartPbkdf2Engine();
      final verifier = LegacyV3PasswordVerifier(pbkdf2Engine: engine);
      final hash = await verifier.hashForTesting(
        passphrase: 'legacy-weight-pass',
        iterations: 1000,
      );
      final legacyDb = sqlite3.open(legacyDbPath);
      createLegacyV3Schema(legacyDb);
      legacyDb.execute(
        "INSERT INTO users (id, username, password_hash, nickname, weight_kg, created_at) "
        "VALUES (1, 'luna', ?, 'Luna', 55.0, '2026-06-15 10:20:30');",
        <Object?>[hash],
      );
      legacyDb.close();

      final migrator = LegacyV3Migrator(
        storagePaths: storagePaths,
        pbkdf2Engine: engine,
        verifier: verifier,
        v4KdfIterations: 1000,
        clock: () => fakeNow,
      );
      await migrator.migrateLegacyUser(
        userId: 1,
        passphrase: 'legacy-weight-pass',
      );

      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: engine,
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);
      await vault.unlock(passphrase: 'legacy-weight-pass');
      final row = vault
          .requireOpenDatabase()
          .rawDb
          .select('SELECT recorded_date, weight_kg FROM weight_logs;')
          .single;
      expect(row['recorded_date'], equals('2026-06-15'));
      expect((row['weight_kg'] as num).toDouble(), equals(55.0));
    });
  });

  group('DATA-006 — VaultMeta v2->v1 downgrade blocked on hosted-key unlock', () {
    test('stripped v1 meta fails pre-unlock wipe and throws vaultMetaRollbackDetected', () async {
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);
      await vault.initializeVault(
        nickname: 'EpochUser',
        passphrase: 'epoch-passphrase',
      );
      await vault.enableNoPassphraseView(
        currentPassphrase: 'epoch-passphrase',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
        ),
      );
      final metaV2 = VaultMetaStore(metaPath()).readSync()!;
      expect(metaV2.metaEpoch, greaterThanOrEqualTo(2));
      await vault.lock();

      // Strip VaultMeta v2 down to v1 with forged migrationPendingLegacyCleanup.
      final downgraded = <String, Object?>{
        'schemaVersion': 1,
        'kdfAlgo': metaV2.kdfAlgo,
        'kdfIterations': metaV2.kdfIterations,
        'saltBase64': metaV2.saltBase64,
        'wrappedDekBase64': metaV2.wrappedDekBase64,
        'dekNonceBase64': metaV2.dekNonceBase64,
        'dekMacBase64': metaV2.dekMacBase64,
        'noPassphraseEnabled': true,
        'migrationPendingLegacyCleanup': true,
      };
      File(metaPath()).writeAsStringSync(jsonEncode(downgraded), flush: true);
      File(legacyDbPath).writeAsBytesSync(utf8.encode('LEGACY'), flush: true);

      final migrator = LegacyV3Migrator(
        storagePaths: storagePaths,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        v4KdfIterations: 1000,
      );
      expect(await migrator.completePendingLegacyCleanupIfNeeded(), isFalse);
      expect(File(legacyDbPath).existsSync(), isTrue);

      await expectLater(
        vault.unlockWithHostedKey,
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.message,
            'message',
            contains('vaultMetaRollbackDetected'),
          ),
        ),
      );
      expect(File(legacyDbPath).existsSync(), isTrue);
    });

    test('existing Meta v2 vault (metaEpoch=1, noPassphraseEnabled=true) upgrades seamlessly', () async {
      const engine = PureDartPbkdf2Engine();
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final salt = VaultCryptoIsolate.generateRandomBytes(16);
      const pass = 'existing-v413-pass';
      final kek = await VaultCryptoIsolate.deriveKek(
        passphrase: pass,
        salt: salt,
        iterations: 1000,
        engine: engine,
      );
      final v2Epoch1 = await VaultMetaStore.buildSignedMetaV2(
        dek: dek,
        kek: kek,
        salt: salt,
        kdfIterations: 1000,
        metaEpoch: 1,
        noPassphraseEnabled: true,
      );
      VaultCryptoIsolate.zeroFill(kek);
      VaultMetaStore(metaPath()).writeSync(v2Epoch1);
      await secureStore.writeBytes(SqliteVaultRepository.hostedDekKey, dek);

      final db = EncryptedDatabase.openEncrypted(
        dbPath: '${dataDir.path}/${SqliteVaultRepository.dbFileName}',
        dek: dek,
      );
      db.runInTransaction((Database raw) {
        raw.execute(
          "INSERT INTO profile (id, nickname, created_at, updated_at) "
          "VALUES (1, 'UpgradeLuna', '2026-06-01 00:00:00', '2026-06-01 00:00:00');",
        );
        SchemaV3.upsertMetaEpoch(
          raw,
          metaEpoch: 1,
          updatedAtUtc: '2026-06-01 00:00:00',
        );
      });
      db.close();

      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: engine,
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);

      // Cold-boot hosted-key unlock succeeds smoothly without rollback error.
      final hostedStatus = await vault.unlockWithHostedKey();
      expect(hostedStatus.state, equals(VaultState.unlocked));
      expect(hostedStatus.nickname, equals('UpgradeLuna'));
      expect(hostedStatus.noPassphraseEnabled, isTrue);
      await vault.lock();

      // Passphrase unlock bumps metaEpoch 1 -> 2 in BOTH meta & DB while preserving noPassphraseEnabled.
      final passStatus = await vault.unlock(passphrase: pass);
      expect(passStatus.state, equals(VaultState.unlocked));
      expect(passStatus.noPassphraseEnabled, isTrue);
      final upgraded = VaultMetaStore(metaPath()).readSync()!;
      expect(upgraded.metaEpoch, equals(2));
      expect(upgraded.noPassphraseEnabled, isTrue);
      expect(
        SchemaV3.readSecurityState(vault.requireOpenDatabase().rawDb).metaEpoch,
        equals(2),
      );
    });
  });

  group('DATA-008 — CSV inline blank skip & 65,536 row cap', () {
    test('rejects 2M blank newlines as emptyImport and >65,536 rows as validationError', () {
      final blankCsv = '\n' * 2000000;
      expect(
        () => CsvCycleCodec.parse(blankCsv),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.emptyImport,
          ),
        ),
      );

      final buf = StringBuffer('start,end\n');
      for (var i = 0; i < CsvCycleCodec.maxRows + 5; i++) {
        buf.writeln('2026-01-01,2026-01-05');
      }
      expect(
        () => CsvCycleCodec.parse(buf.toString()),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );
    });
  });

  group('DATA-009 — Snapshot 8 MiB pre-read cap, +1d TZ tolerance & legacy long note', () {
    test('restores own snapshot across -1d TZ rollback with legacy >2000-rune note and rejects oversized .enc', () async {
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);
      await vault.initializeVault(
        nickname: 'SnapUser',
        passphrase: 'snap-passphrase',
      );
      final cyclesRepo = SqliteCycleRepository(vault: vault, clock: () => fakeNow);
      final backup = BackupService(vault: vault, clock: () => fakeNow);

      // Write-path cap rejects new >2000-rune notes.
      final tooLongNote = 'a' * (SqliteCycleRepository.maxCycleNoteLength + 1);
      await expectLater(
        () => cyclesRepo.addCycle(
          periodStart: CalendarDate(2026, 6, 15),
          periodEnd: CalendarDate(2026, 6, 15),
          note: tooLongNote,
          today: CalendarDate(2026, 6, 15),
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      // Seed a legacy 2500-rune note directly in SQLite (simulating pre-cap DB),
      // plus > maxImportPredictions predictions and > maxImportWeightLogs weight_logs.
      final legacyNote = 'L' * 2500;
      final db = vault.requireOpenDatabase();
      db.runInTransaction((Database raw) {
        raw.execute(
          "INSERT INTO cycles (period_start, period_end, period_days, note, created_at) "
          "VALUES ('2026-06-15', '2026-06-15', 1, ?, '2026-06-15 10:00:00');",
          <Object?>[legacyNote],
        );
        for (var i = 0; i < ImportBodyGate.maxImportPredictions + 1; i++) {
          raw.execute(
            "INSERT INTO predictions "
            "(predicted_date, predicted_start_lower, predicted_start_upper, "
            "confidence, model_version, model_params_json, created_at) "
            "VALUES ('2026-07-13', '2026-07-11', '2026-07-15', 0.8, 'cold_start_1', '{}', '2026-06-15 10:00:00');",
          );
        }
        final baseWeightDate = CalendarDate(2015, 1, 1);
        for (var i = 0; i < ImportBodyGate.maxImportWeightLogs + 1; i++) {
          raw.execute(
            "INSERT INTO weight_logs (recorded_date, weight_kg, created_at) "
            "VALUES (?, 55.0, '2026-06-15 10:00:00');",
            <Object?>[baseWeightDate.plusDays(i).toIso()],
          );
        }
      });

      // updateCycle also rejects >2000-rune notes on write.
      final legacyRowId = (await cyclesRepo.listCyclesAscending()).single.id!;
      await expectLater(
        () => cyclesRepo.updateCycle(
          id: legacyRowId,
          periodStart: CalendarDate(2026, 6, 15),
          periodEnd: CalendarDate(2026, 6, 15),
          note: tooLongNote,
          today: CalendarDate(2026, 6, 15),
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      // Lossless read & export (`DEC-06`).
      expect((await cyclesRepo.listCyclesAscending()).single.note, equals(legacyNote));
      expect(await backup.exportJson(today: CalendarDate(2026, 6, 15)), contains(legacyNote));

      // Trigger a pre-import snapshot capturing the 2026-06-15 legacy long-note row,
      // 2001 predictions, and 2001 weight_logs.
      final snap = await backup.importJson(
        rawJson: '{"cycles":[{"period_start":"2026-05-01","period_end":"2026-05-05"}]}',
        today: CalendarDate(2026, 6, 15),
      );

      // Restore snapshot with today rolled back -1 day (2026-06-14) across IDL.
      final restored = await backup.restoreSnapshot(
        snapshotId: snap.snapshotId!,
        today: CalendarDate(2026, 6, 14),
      );
      expect(restored.cyclesCount, equals(1));
      expect(
        restored.predictionsCount,
        equals(ImportBodyGate.maxImportPredictions + 1),
      );
      expect(
        restored.weightLogsCount,
        equals(ImportBodyGate.maxImportWeightLogs + 1),
      );
      final restoredCycle = (await cyclesRepo.listCyclesAscending()).single;
      expect(restoredCycle.periodStart, equals(CalendarDate(2026, 6, 15)));
      expect(restoredCycle.note, equals(legacyNote));

      // Oversized snapshot file rejected before reading into memory.
      const oversizedName = 'pre-import-20260615_120000_000.enc';
      final oversizedFile = File('${snapshotsDir.path}/$oversizedName');
      final raf = oversizedFile.openSync(mode: FileMode.write);
      raf.truncateSync(EncryptedSnapshotStore.maxSnapshotFileBytes + 1);
      raf.closeSync();

      final store = EncryptedSnapshotStore(snapshotsDirPath: snapshotsDir.path);
      final dek = vault.requireActiveDekCopy();
      try {
        await expectLater(
          () => store.readSnapshot(snapshotId: oversizedName, dek: dek),
          throwsA(isA<FileSystemException>()),
        );
      } finally {
        oversizedFile.deleteSync();
      }
    });
  });

  group('BRG-003 (Part A) — changePassphrase safe across concurrent lock/wipe', () {
    test('aborts cleanly with vaultLocked when lock() occurs during PBKDF2 #2', () async {
      final hookEngine = _HookPbkdf2Engine();
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: hookEngine,
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);

      await vault.initializeVault(
        nickname: 'RaceUser',
        passphrase: 'old-race-passphrase',
      );
      final epochBefore = VaultMetaStore(metaPath()).readSync()!.metaEpoch;

      hookEngine.callCount = 0;
      hookEngine.onBeforeDerive = (int callIndex) async {
        // Call #1 verifies current passphrase; call #2 derives new KEK.
        if (callIndex == 2) {
          await vault.lock();
        }
      };

      await expectLater(
        () => vault.changePassphrase(
          currentPassphrase: 'old-race-passphrase',
          newPassphrase: 'new-race-passphrase',
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.vaultLocked,
          ),
        ),
      );
      hookEngine.onBeforeDerive = null;

      // Old passphrase and metaEpoch remain completely intact.
      expect(VaultMetaStore(metaPath()).readSync()!.metaEpoch, equals(epochBefore));
      final unlocked = await vault.unlock(passphrase: 'old-race-passphrase');
      expect(unlocked.state, equals(VaultState.unlocked));
    });

    test('does not resurrect vault_meta.json when wipe occurs during PBKDF2 #2', () async {
      final hookEngine = _HookPbkdf2Engine();
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: hookEngine,
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);

      await vault.initializeVault(
        nickname: 'WipeRaceUser',
        passphrase: 'old-wipe-passphrase',
      );
      await vault.lock();

      hookEngine.callCount = 0;
      hookEngine.onBeforeDerive = (int callIndex) async {
        if (callIndex == 2) {
          await vault.emergencyWipeVaultWhenLocked(
            confirmationToken: SqliteVaultRepository.requiredEmergencyWipeToken,
            requireConfirmationToken: true,
          );
        }
      };

      await expectLater(
        () => vault.changePassphrase(
          currentPassphrase: 'old-wipe-passphrase',
          newPassphrase: 'new-wipe-passphrase',
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.vaultLocked,
          ),
        ),
      );
      hookEngine.onBeforeDerive = null;

      expect(File(metaPath()).existsSync(), isFalse);
      expect((await vault.getStatus()).state, equals(VaultState.uninitialized));
    });
  });
}
