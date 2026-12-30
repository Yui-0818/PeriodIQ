// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/repositories/sqlite_cycle_repository.dart';
import 'package:periodiq/data/repositories/sqlite_daily_repository.dart';
import 'package:periodiq/data/repositories/sqlite_prediction_repository.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/feature_requirement.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';
import 'package:periodiq/domain/algo/statistical_prediction_engine.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';

void main() {
  late Directory tempDir;
  late Directory dataDir;
  late Directory snapshotsDir;
  late FixedAppStoragePaths storagePaths;
  late MemorySecureStore secureStore;
  late DateTime fakeNow;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('periodiq_m2_step5_repo_');
    dataDir = Directory('${tempDir.path}/data')..createSync(recursive: true);
    snapshotsDir = Directory('${tempDir.path}/snapshots')
      ..createSync(recursive: true);
    storagePaths = FixedAppStoragePaths(
      AppStorageLocations(
        dataDirPath: dataDir.path,
        legacyV3DbPath: '${tempDir.path}/legacy/app.db',
        snapshotsDirPath: snapshotsDir.path,
      ),
    );
    secureStore = MemorySecureStore();
    fakeNow = DateTime.utc(2026, 12, 11, 10, 0, 0);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  SqliteVaultRepository createVault({
    int kdfIterations = 1000,
    Pbkdf2Engine? pbkdf2Engine,
    void Function()? onLocked,
  }) {
    final repo = SqliteVaultRepository(
      storagePaths: storagePaths,
      secureStore: secureStore,
      pbkdf2Engine: pbkdf2Engine ?? const PureDartPbkdf2Engine(),
      kdfIterations: kdfIterations,
      clock: () => fakeNow,
      onLocked: onLocked,
    );
    addTearDown(repo.lock);
    return repo;
  }

  group('SqliteVaultRepository lifecycle, 300s lock & Patch #4 5-point wipe',
      () {
    test('supports real 600,000-iteration initialization and unlock', () async {
      final vault = createVault(
        kdfIterations: 600000,
        pbkdf2Engine: Pbkdf2Engine.createPlatformDefault(),
      );
      expect((await vault.getStatus()).state, equals(VaultState.uninitialized));

      final profile = await vault.initializeVault(
        nickname: 'Sky600k',
        passphrase: 'strong-passphrase-600k',
      );
      expect(profile.nickname, equals('Sky600k'));

      await vault.lock();
      expect(vault.isUnlocked, isFalse);
      expect(vault.hasActiveDekInMemory, isFalse);

      final status = await vault.unlock(passphrase: 'strong-passphrase-600k');
      expect(status.state, equals(VaultState.unlocked));
      expect(status.nickname, equals('Sky600k'));
    });

    test('handles lock, wrong passphrase, changePassphrase, and dual-step no-passphrase view',
        () async {
      final vault = createVault();
      final cycles = SqliteCycleRepository(vault: vault, clock: () => fakeNow);

      await vault.initializeVault(
        nickname: 'Lyra',
        passphrase: 'alpha-passphrase',
        birthday: CalendarDate(1998, 5, 12),
        weightKg: 52.5,
      );
      await cycles.addCycle(
        periodStart: CalendarDate(2026, 12, 1),
        periodEnd: CalendarDate(2026, 12, 5),
      );

      // Update profile.
      final updatedProfile = await vault.updateProfile(
        const VaultProfile(nickname: 'LyraUpdated', weightKg: 53.0),
      );
      expect(updatedProfile.nickname, equals('LyraUpdated'));
      expect(updatedProfile.weightKg, equals(53.0));

      // Wrong current passphrase rejected on changePassphrase & enableNoPassphraseView.
      await expectLater(
        () => vault.changePassphrase(
          currentPassphrase: 'wrong',
          newPassphrase: 'beta-passphrase',
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.wrongPassphrase,
          ),
        ),
      );

      // Risk ack required before enabling no-passphrase view.
      await expectLater(
        () => vault.enableNoPassphraseView(
          currentPassphrase: 'alpha-passphrase',
          riskAck: const NoPassphraseRiskAck(),
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.riskAckRequired,
          ),
        ),
      );

      await expectLater(
        () => vault.enableNoPassphraseView(
          currentPassphrase: 'wrong',
          riskAck: const NoPassphraseRiskAck(
            understoodLocalDiskExposure: true,
            acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
          ),
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.wrongPassphrase,
          ),
        ),
      );

      // Valid dual-step enable stores DEK in SecureStore.
      await vault.enableNoPassphraseView(
        currentPassphrase: 'alpha-passphrase',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
        ),
      );
      expect(
        await secureStore.readBytes(SqliteVaultRepository.hostedDekKey),
        isNotNull,
      );

      // Lock, then unlock via hosted key.
      await vault.lock();
      final hostedStatus = await vault.unlockWithHostedKey();
      expect(hostedStatus.state, equals(VaultState.unlocked));
      expect(hostedStatus.noPassphraseEnabled, isTrue);
      expect((await cycles.listCyclesAscending()).length, equals(1));

      // Disable immediately destroys hosted DEK in SecureStore.
      await vault.disableNoPassphraseView();
      expect(
        await secureStore.readBytes(SqliteVaultRepository.hostedDekKey),
        isNull,
      );
      await vault.lock();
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

      // Change passphrase & unlock with new passphrase.
      await vault.changePassphrase(
        currentPassphrase: 'alpha-passphrase',
        newPassphrase: 'beta-passphrase',
      );
      await expectLater(
        () => vault.unlock(passphrase: 'alpha-passphrase'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.wrongPassphrase,
          ),
        ),
      );
      final unlocked = await vault.unlock(passphrase: 'beta-passphrase');
      expect(unlocked.state, equals(VaultState.unlocked));
      expect((await vault.getProfile()).nickname, equals('LyraUpdated'));
    });

    test('299s stays unlocked and 300s auto-lock clears DEK and closes DB',
        () async {
      var lockCallbackCount = 0;
      final vault = createVault(onLocked: () => lockCallbackCount++);
      final cycles = SqliteCycleRepository(vault: vault, clock: () => fakeNow);

      await vault.initializeVault(
        nickname: 'TimerUser',
        passphrase: 'timer-passphrase',
      );

      // 299s background stays unlocked.
      vault.lockController.onAppPaused();
      fakeNow = fakeNow.add(const Duration(seconds: 299));
      vault.lockController.onAppResumed();
      expect(vault.isUnlocked, isTrue);
      expect(vault.hasActiveDekInMemory, isTrue);
      expect(lockCallbackCount, equals(0));

      // 300s background triggers auto-lock, fires callback, and clears DEK.
      vault.lockController.onAppPaused();
      fakeNow = fakeNow.add(const Duration(seconds: 300));
      vault.lockController.onAppResumed();
      expect(vault.isUnlocked, isFalse);
      expect(vault.hasActiveDekInMemory, isFalse);
      expect(lockCallbackCount, equals(1));
      expect(vault.lockController.state, equals(VaultState.locked));

      await expectLater(
        cycles.listCyclesAscending,
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.vaultLocked,
          ),
        ),
      );
    });

    test('Patch #4: 5-point wipe clears DB/sidecars, snapshots, vault_meta, SecureStore, and DEK (unlocked & locked)',
        () async {
      // Part A: wipeAllData when unlocked.
      final vault1 = createVault();
      await vault1.initializeVault(
        nickname: 'WipeMe',
        passphrase: 'wipe-passphrase',
      );
      await vault1.enableNoPassphraseView(
        currentPassphrase: 'wipe-passphrase',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
        ),
      );

      final dbPath = '${dataDir.path}/${SqliteVaultRepository.dbFileName}';
      final migratingFile = File('$dbPath.migrating')
        ..writeAsBytesSync(<int>[9, 8, 7], flush: true);
      final snapFile = File('${snapshotsDir.path}/snap_001.piq')
        ..writeAsBytesSync(<int>[1, 2, 3, 4, 5], flush: true);

      // Wrong passphrase must fail without wiping.
      await expectLater(
        () => vault1.wipeAllData(currentPassphrase: 'wrong-passphrase'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.wrongPassphrase,
          ),
        ),
      );
      expect(File(dbPath).existsSync(), isTrue);
      expect(snapFile.existsSync(), isTrue);

      await vault1.wipeAllData(currentPassphrase: 'wipe-passphrase');
      expect(File(dbPath).existsSync(), isFalse);
      expect(File('$dbPath-wal').existsSync(), isFalse);
      expect(File('$dbPath-shm').existsSync(), isFalse);
      expect(migratingFile.existsSync(), isFalse);
      expect(snapFile.existsSync(), isFalse);
      expect(
        File('${dataDir.path}/${SqliteVaultRepository.metaFileName}')
            .existsSync(),
        isFalse,
      );
      expect(
        await secureStore.readBytes(SqliteVaultRepository.hostedDekKey),
        isNull,
      );
      expect(vault1.hasActiveDekInMemory, isFalse);
      expect(vault1.isUnlocked, isFalse);
      expect(vault1.lockController.state, equals(VaultState.uninitialized));
      expect((await vault1.getStatus()).state, equals(VaultState.uninitialized));

      // Part B: emergencyWipeVaultWhenLocked when locked.
      await vault1.initializeVault(
        nickname: 'WipeLocked',
        passphrase: 'wipe-locked-pass',
      );
      await vault1.enableNoPassphraseView(
        currentPassphrase: 'wipe-locked-pass',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
        ),
      );
      final snapFile2 = File('${snapshotsDir.path}/snap_002.piq')
        ..writeAsBytesSync(<int>[10, 20, 30], flush: true);
      await vault1.lock();

      await expectLater(
        () => vault1.emergencyWipeVaultWhenLocked(confirmationToken: 'NOPE'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );
      expect(File(dbPath).existsSync(), isTrue);

      await vault1.emergencyWipeVaultWhenLocked(
        confirmationToken: SqliteVaultRepository.requiredEmergencyWipeToken,
      );
      expect(File(dbPath).existsSync(), isFalse);
      expect(snapFile2.existsSync(), isFalse);
      expect(
        File('${dataDir.path}/${SqliteVaultRepository.metaFileName}')
            .existsSync(),
        isFalse,
      );
      expect(
        await secureStore.readBytes(SqliteVaultRepository.hostedDekKey),
        isNull,
      );
      expect(vault1.hasActiveDekInMemory, isFalse);
      expect((await vault1.getStatus()).state, equals(VaultState.uninitialized));
    });

    test('preserves lockController identity across emergencyWipeVaultWhenLocked and fires 300s lock after re-init',
        () async {
      var lockCallbackCount = 0;
      final vault = createVault(onLocked: () => lockCallbackCount++);
      final beforeRef = vault.lockController;

      await vault.initializeVault(
        nickname: 'BeforeWipe',
        passphrase: 'before-wipe-pass',
      );
      await vault.enableNoPassphraseView(
        currentPassphrase: 'before-wipe-pass',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.zhCnConfirmationPhrase,
        ),
      );
      await vault.lock();
      expect(lockCallbackCount, equals(1));

      await vault.emergencyWipeVaultWhenLocked(
        confirmationToken: SqliteVaultRepository.requiredEmergencyWipeToken,
      );

      expect(identical(vault.lockController, beforeRef), isTrue);
      expect(beforeRef.state, equals(VaultState.uninitialized));
      expect(beforeRef.noPassphraseEnabled, isFalse);
      expect(beforeRef.pausedAt, isNull);

      await vault.initializeVault(
        nickname: 'AfterWipe',
        passphrase: 'after-wipe-pass',
      );
      expect(identical(vault.lockController, beforeRef), isTrue);
      expect(beforeRef.state, equals(VaultState.unlocked));

      beforeRef.onAppPaused();
      fakeNow = fakeNow.add(const Duration(seconds: 300));
      beforeRef.onAppResumed();

      expect(beforeRef.state, equals(VaultState.locked));
      expect(lockCallbackCount, equals(2));
      expect(vault.isUnlocked, isFalse);
      expect(vault.hasActiveDekInMemory, isFalse);
    });
  });

  group('Demand-driven M1 engine wiring', () {
    test('StatisticalPredictionEngine queries ONLY cycles & model_params; custom AI engine queries daily_records & profile',
        () async {
      final queriedTables = <String>[];
      final vault = createVault();
      await vault.initializeVault(
        nickname: 'AlgoUser',
        passphrase: 'algo-passphrase',
      );

      final cyclesRepo = SqliteCycleRepository(vault: vault, clock: () => fakeNow);
      final dailyRepo = SqliteDailyRepository(
        vault: vault,
        clock: () => fakeNow,
        todayProvider: () => CalendarDate(2026, 12, 2),
      );
      final predRepo = SqlitePredictionRepository(
        vault: vault,
        clock: () => fakeNow,
        onTableQueried: queriedTables.add,
      );

      await cyclesRepo.addCycle(
        periodStart: CalendarDate(2026, 11, 1),
        periodEnd: CalendarDate(2026, 11, 5),
      );
      await cyclesRepo.addCycle(
        periodStart: CalendarDate(2026, 12, 1),
        periodEnd: CalendarDate(2026, 12, 5),
      );
      await dailyRepo.upsertDailyRecord(
        DailyRecord(
          recordDate: CalendarDate(2026, 12, 2),
          painPresent: true,
          painLevel: 4,
          flowLevel: 6,
          moodLevel: 7,
          moodTags: const <String>['calm'],
        ),
      );

      queriedTables.clear();
      const statsEngine = StatisticalPredictionEngine();
      final statsCtx = await predRepo.buildPredictionContext(
        statsEngine,
        CalendarDate(2026, 12, 11),
      );
      expect(
        queriedTables.toSet(),
        equals(<String>{'cycles', 'model_params'}),
      );
      expect(statsCtx.cycles, hasLength(2));
      expect(statsCtx.dailyRecords, isNull);
      expect(statsCtx.profile, isNull);
      expect(statsCtx.statisticalState, isNotNull);

      queriedTables.clear();
      final aiEngine = _MockHybridAiEngine();
      final aiCtx = await predRepo.buildPredictionContext(
        aiEngine,
        CalendarDate(2026, 12, 11),
      );
      expect(
        queriedTables.toSet(),
        equals(<String>{'cycles', 'daily_records', 'profile'}),
      );
      expect(aiCtx.cycles, hasLength(2));
      expect(aiCtx.dailyRecords, hasLength(1));
      expect(aiCtx.profile?.nickname, equals('AlgoUser'));
      expect(aiCtx.statisticalState, isNull);
      expect(aiEngine.predict(aiCtx), isNotNull);
    });
  });

  group('Cycle CRUD, Win-parity deterministic backfill, stale & self-heal',
      () {
    test('early arrival, same-second created_at tie, PUT editedOldStart/editedNewStart, and DELETE preserving verified predictions',
        () async {
      final vault = createVault();
      await vault.initializeVault(
        nickname: 'CycleUser',
        passphrase: 'cycle-passphrase',
      );
      final cyclesRepo = SqliteCycleRepository(vault: vault, clock: () => fakeNow);
      final predRepo = SqlitePredictionRepository(vault: vault, clock: () => fakeNow);

      // C1 (open period initially) -> isPeriodDay works with open end.
      fakeNow = DateTime.utc(2026, 1, 1, 8, 0, 0);
      final c1 = await cyclesRepo.addCycle(periodStart: CalendarDate(2026, 1, 1));
      expect(await cyclesRepo.isPeriodDay(CalendarDate(2026, 1, 3)), isTrue);
      expect(await cyclesRepo.isPeriodDay(CalendarDate(2025, 12, 31)), isFalse);

      // Close C1 -> isPeriodDay respects periodEnd.
      await cyclesRepo.updateCycle(
        id: c1.id!,
        periodStart: CalendarDate(2026, 1, 1),
        periodEnd: CalendarDate(2026, 1, 5),
      );
      expect(await cyclesRepo.isPeriodDay(CalendarDate(2026, 1, 5)), isTrue);
      expect(await cyclesRepo.isPeriodDay(CalendarDate(2026, 1, 6)), isFalse);

      // P1 predicted 2026-01-29 (28d cold start).
      final p1Before = (await predRepo.listPredictions()).single;
      expect(p1Before.predictedDate, equals(CalendarDate(2026, 1, 29)));
      expect(p1Before.actualDate, isNull);

      // C2 arrives EARLY on 2026-01-26 -> P1 backfilled with actual=2026-01-26, error=3.
      fakeNow = DateTime.utc(2026, 1, 26, 8, 0, 0);
      final c2 = await cyclesRepo.addCycle(
        periodStart: CalendarDate(2026, 1, 26),
        periodEnd: CalendarDate(2026, 1, 30),
      );
      expect(c2.cycleLength, equals(25.0));

      final predsAfterC2 = await predRepo.listPredictions();
      final p1AfterC2 = predsAfterC2.firstWhere((p) => p.id == p1Before.id);
      expect(p1AfterC2.actualDate, equals(CalendarDate(2026, 1, 26)));
      expect(p1AfterC2.errorDays, equals(3));

      // PUT editedOldStart/editedNewStart updates matching verified prediction.
      await cyclesRepo.updateCycle(
        id: c2.id!,
        periodStart: CalendarDate(2026, 1, 27),
        periodEnd: CalendarDate(2026, 1, 31),
      );
      final p1AfterEdit =
          (await predRepo.listPredictions()).firstWhere((p) => p.id == p1Before.id);
      expect(p1AfterEdit.actualDate, equals(CalendarDate(2026, 1, 27)));
      expect(p1AfterEdit.errorDays, equals(2));

      // DELETE C2 preserves verified P1, clears unverified P2, regenerates current for C1.
      final predsBeforeDelete = await predRepo.listPredictions();
      expect(predsBeforeDelete.length, equals(2));
      await cyclesRepo.deleteCycle(c2.id!);

      final predsAfterDelete = await predRepo.listPredictions();
      expect(
        predsAfterDelete.any((p) => p.id == p1Before.id && p.actualDate == CalendarDate(2026, 1, 27)),
        isTrue,
      );
      expect(predsAfterDelete.where((p) => p.actualDate == null), hasLength(1));

      // Same-second created_at tie protection: seed 2 cycles + 1 unverified prediction
      // all sharing exact same created_at second -> rebackfillPredictions refuses to guess.
      final db = vault.requireOpenDatabase();
      const tiedTs = '2026-03-01 12:00:00';
      db.runInTransaction((raw) {
        raw.execute('DELETE FROM predictions;');
        raw.execute('DELETE FROM cycles;');
        raw.execute(
          "INSERT INTO cycles (period_start, created_at) VALUES ('2026-02-01', ?);",
          <Object?>[tiedTs],
        );
        raw.execute(
          "INSERT INTO cycles (period_start, created_at) VALUES ('2026-03-01', ?);",
          <Object?>[tiedTs],
        );
        raw.execute(
          "INSERT INTO predictions (predicted_date, predicted_start_lower, "
          "predicted_start_upper, confidence, model_version, model_params_json, created_at) "
          "VALUES ('2026-03-29', '2026-03-26', '2026-04-01', 0.4, 'cold_start_2', '{}', ?);",
          <Object?>[tiedTs],
        );
      });
      final changed = await cyclesRepo.rebackfillPredictions();
      expect(changed, equals(0));
      expect((await predRepo.listPredictions()).single.actualDate, isNull);
    });

    test('stale prediction appends new row with stale_correction, getCurrentFutureWindow filters strictly, and model_params self-heals',
        () async {
      final vault = createVault();
      await vault.initializeVault(
        nickname: 'HealUser',
        passphrase: 'heal-passphrase',
      );
      final cyclesRepo = SqliteCycleRepository(vault: vault, clock: () => fakeNow);
      final predRepo = SqlitePredictionRepository(vault: vault, clock: () => fakeNow);

      fakeNow = DateTime.utc(2026, 10, 1, 9, 0, 0);
      await cyclesRepo.addCycle(periodStart: CalendarDate(2026, 10, 1));
      fakeNow = DateTime.utc(2026, 10, 29, 9, 0, 0);
      await cyclesRepo.addCycle(periodStart: CalendarDate(2026, 10, 29));

      // Prediction is for 2026-11-26 (cold_start_2 window starts at 2026-11-19).
      // Strictly before predictedStartLower, future window returns it (SEAM2-006 / V4-I03 `start > TODAY`).
      final futureBefore =
          await predRepo.getCurrentFutureWindow(CalendarDate(2026, 11, 10));
      expect(futureBefore, isNotNull);
      expect(futureBefore!.predictedDate, equals(CalendarDate(2026, 11, 26)));

      // One day before predictedStartLower is still strictly in the future.
      expect(
        await predRepo.getCurrentFutureWindow(
          futureBefore.predictedStartLower.minusDays(1),
        ),
        isNotNull,
      );

      // On predictedStartLower itself (start == today) and on predictedDate,
      // future window is null.
      expect(
        await predRepo.getCurrentFutureWindow(futureBefore.predictedStartLower),
        isNull,
      );
      expect(
        await predRepo.getCurrentFutureWindow(CalendarDate(2026, 11, 26)),
        isNull,
      );

      // After predictedDate (2026-12-01), prediction is stale -> getFreshPrediction
      // appends a NEW row without mutating old row's predicted_date.
      final predsBefore = await predRepo.listPredictions();
      final oldPred = predsBefore.first;
      expect(oldPred.predictedDate, equals(CalendarDate(2026, 11, 26)));

      // Note: StatisticalPredictionEngine computes 2026-10-29 + 28 = 2026-11-26,
      // which matches oldPred.predictedDate, so use a custom engine whose
      // fresh prediction moves forward when stale (mirroring real-world shift).
      final shiftingEngine = _ShiftingPredictionEngine(
        fixedDate: CalendarDate(2026, 12, 10),
      );
      fakeNow = DateTime.utc(2026, 12, 1, 9, 0, 0);
      final fresh =
          await predRepo.getFreshPrediction(shiftingEngine, CalendarDate(2026, 12, 1));
      expect(fresh.isCorrected, isTrue);
      expect(fresh.correctedFrom, equals(CalendarDate(2026, 11, 26)));
      expect(fresh.latestPrediction!.predictedDate, equals(CalendarDate(2026, 12, 10)));

      final predsAfter = await predRepo.listPredictions();
      expect(predsAfter.length, equals(predsBefore.length + 1));
      final oldAfter = predsAfter.firstWhere((p) => p.id == oldPred.id);
      expect(oldAfter.predictedDate, equals(CalendarDate(2026, 11, 26)));
      expect(oldAfter.actualDate, isNull);

      final auditJson =
          jsonDecode(fresh.latestPrediction!.modelParamsJson) as Map<String, Object?>;
      expect(auditJson.containsKey('stale_correction'), isTrue);

      // Corrupt model_params row directly and verify healModelParamsCache repairs it.
      final db = vault.requireOpenDatabase();
      db.runInTransaction((raw) {
        raw.execute(
          'UPDATE model_params SET mean_cycle = 99.0, prior_weight = 0.99, n_records = 999 WHERE id = 1;',
        );
      });
      expect(await predRepo.healModelParamsCache(), isTrue);
      expect(await predRepo.healModelParamsCache(), isFalse);

      final healedState = await predRepo.getModelState();
      expect(healedState!.nRecords, equals(1));
      expect(healedState.meanCycle, closeTo(28.0, 1e-6));
    });
  });

  group('DailyRecord & DailyJournal gates and persistence', () {
    test('enforces 2-day period window, 18 mood tags, and 1000-rune today-only journal',
        () async {
      final vault = createVault();
      await vault.initializeVault(
        nickname: 'DailyUser',
        passphrase: 'daily-passphrase',
      );
      final cyclesRepo = SqliteCycleRepository(vault: vault, clock: () => fakeNow);
      final today = CalendarDate(2026, 12, 11);
      final dailyRepo = SqliteDailyRepository(
        vault: vault,
        clock: () => fakeNow,
        todayProvider: () => today,
      );

      await cyclesRepo.addCycle(
        periodStart: CalendarDate(2026, 12, 10),
        periodEnd: CalendarDate(2026, 12, 12),
      );

      // Valid today and yesterday records with mood tags.
      final savedToday = await dailyRepo.upsertDailyRecord(
        DailyRecord(
          recordDate: today,
          painPresent: true,
          painLevel: 5,
          flowLevel: 7,
          moodLevel: 6,
          moodTags: const <String>['calm', 'cramps'],
        ),
      );
      expect(savedToday.moodTags, equals(const <String>['calm', 'cramps']));

      final fetched = await dailyRepo.getDailyRecord(today);
      expect(fetched, isNotNull);
      expect(fetched!.painLevel, equals(5));
      expect(fetched.moodTags, equals(const <String>['calm', 'cramps']));

      // Outside 2-day window rejected.
      await expectLater(
        () => dailyRepo.upsertDailyRecord(
          DailyRecord(
            recordDate: CalendarDate(2026, 12, 9),
            painPresent: false,
            flowLevel: 3,
            moodLevel: 5,
          ),
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.dailyWindow,
          ),
        ),
      );

      // Non-period day inside window rejected.
      final nonPeriodDaily = SqliteDailyRepository(
        vault: vault,
        clock: () => fakeNow,
        todayProvider: () => CalendarDate(2026, 12, 14),
      );
      await expectLater(
        () => nonPeriodDaily.upsertDailyRecord(
          DailyRecord(
            recordDate: CalendarDate(2026, 12, 13),
            painPresent: false,
            flowLevel: 3,
            moodLevel: 5,
          ),
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.notPeriodDay,
          ),
        ),
      );

      // Journal: 1000 emoji runes allowed, 1001 rejected, yesterday readonly, blank deletes.
      final emoji1000 = '🌙' * 1000;
      expect(PyMath.unicodeCodePointLength(emoji1000), equals(1000));
      final journal = await dailyRepo.upsertDailyJournal(
        date: today,
        note: emoji1000,
        today: today,
      );
      expect(journal!.note, equals(emoji1000));
      expect((await dailyRepo.getDailyJournal(today))!.note, equals(emoji1000));

      await expectLater(
        () => dailyRepo.upsertDailyJournal(
          date: today,
          note: '$emoji1000🌙',
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      await expectLater(
        () => dailyRepo.upsertDailyJournal(
          date: CalendarDate(2026, 12, 10),
          note: 'past edit',
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.journalReadonly,
          ),
        ),
      );

      final cleared = await dailyRepo.upsertDailyJournal(
        date: today,
        note: '   ',
        today: today,
      );
      expect(cleared, isNull);
      expect(await dailyRepo.getDailyJournal(today), isNull);
    });
  });
}

final class _MockHybridAiEngine implements CyclePredictionEngine {
  static final Set<FeatureRequirement> _features =
      Set<FeatureRequirement>.unmodifiable(<FeatureRequirement>{
    FeatureRequirement.cycles,
    FeatureRequirement.dailyRecords,
    FeatureRequirement.profile,
  });

  @override
  String get engineId => 'mock_hybrid_ai_v1';

  @override
  Set<FeatureRequirement> get requiredFeatures => _features;

  @override
  PredictionResult? predict(PredictionContext context) {
    final base = context.cycles?.last.periodStart ?? context.referenceDate;
    final target = base.plusDays(28);
    return PredictionResult(
      predictedDate: target,
      windowLower: target.minusDays(2),
      windowUpper: target.plusDays(2),
      confidence: 0.85,
      modelVersion: 'hybrid_ai_v1',
      modelParamsJson: '{"daily_count":${context.dailyRecords?.length ?? 0}}',
    );
  }

  @override
  PredictionTrace? explain(PredictionContext context) => null;
}

final class _ShiftingPredictionEngine implements CyclePredictionEngine {
  static final Set<FeatureRequirement> _features =
      Set<FeatureRequirement>.unmodifiable(<FeatureRequirement>{
    FeatureRequirement.cycles,
  });

  final CalendarDate fixedDate;

  const _ShiftingPredictionEngine({required this.fixedDate});

  @override
  String get engineId => 'shifting_test_engine';

  @override
  Set<FeatureRequirement> get requiredFeatures => _features;

  @override
  PredictionResult? predict(PredictionContext context) {
    return PredictionResult(
      predictedDate: fixedDate,
      windowLower: fixedDate.minusDays(2),
      windowUpper: fixedDate.plusDays(2),
      confidence: 0.75,
      modelVersion: 'bayesian_v1',
      modelParamsJson: '{"mean_cycle":28.0}',
    );
  }

  @override
  PredictionTrace? explain(PredictionContext context) => null;
}
