// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/data/backup/backup_service.dart';
import 'package:periodiq/data/backup/encrypted_snapshot_store.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/data/repositories/sqlite_cycle_repository.dart';
import 'package:periodiq/data/repositories/sqlite_cycle_signal_repository.dart';
import 'package:periodiq/data/repositories/sqlite_daily_repository.dart';
import 'package:periodiq/data/repositories/sqlite_prediction_repository.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/data/repositories/sqlite_weight_log_repository.dart';
import 'package:periodiq/domain/algo/v2/contracts_v2.dart';
import 'package:periodiq/domain/algo/v2/periodiq_v2_engine.dart';
import 'package:periodiq/domain/entities/cycle_signal.dart';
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
    tempDir = Directory.systemTemp.createTempSync('periodiq_v41_data_');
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
    fakeNow = DateTime.utc(2026, 12, 15, 9, 0, 0);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  Future<
      ({
        SqliteVaultRepository vault,
        SqliteCycleRepository cycles,
        SqliteDailyRepository daily,
        SqlitePredictionRepository predictions,
        SqliteWeightLogRepository weights,
        SqliteCycleSignalRepository signals,
        BackupService backup,
      })> createContext() async {
    final vault = SqliteVaultRepository(
      storagePaths: storagePaths,
      secureStore: secureStore,
      pbkdf2Engine: const PureDartPbkdf2Engine(),
      kdfIterations: 1000,
      clock: () => fakeNow,
    );
    addTearDown(vault.lock);

    await vault.initializeVault(
      nickname: 'Luna',
      passphrase: 'synthetic-passphrase-v41',
      typicalCycleDays: 28.0,
      selfRegularity: 'regular',
    );
    final engine = PeriodiqV2Engine();
    return (
      vault: vault,
      cycles: SqliteCycleRepository(
        vault: vault,
        engine: engine,
        clock: () => fakeNow,
      ),
      daily: SqliteDailyRepository(vault: vault, clock: () => fakeNow),
      predictions: SqlitePredictionRepository(
        vault: vault,
        clock: () => fakeNow,
      ),
      weights: SqliteWeightLogRepository(vault: vault, clock: () => fakeNow),
      signals: SqliteCycleSignalRepository(vault: vault, clock: () => fakeNow),
      backup: BackupService(
        vault: vault,
        engine: engine,
        clock: () => fakeNow,
      ),
    );
  }

  group('v4.1.0 SQLite Repositories (S1, #1, #3, #4, #5, #6)', () {
    test('S1 priors persist on initializeVault and updateProfile auto-logs weight_logs', () async {
      final ctx = await createContext();

      final initial = await ctx.vault.getProfile();
      expect(initial.typicalCycleDays, equals(28.0));
      expect(initial.selfRegularity, equals('regular'));

      await ctx.vault.updateProfile(
        const VaultProfile(
          nickname: 'Luna',
          weightKg: 54.5,
          typicalCycleDays: 30.0,
          selfRegularity: 'moderate',
        ),
      );
      final updated = await ctx.vault.getProfile();
      expect(updated.weightKg, equals(54.5));
      expect(updated.typicalCycleDays, equals(30.0));
      expect(updated.selfRegularity, equals('moderate'));

      final wLogs = await ctx.weights.listWeightLogs();
      expect(wLogs.length, equals(1));
      expect(wLogs.single.recordedDate, equals(CalendarDate(2026, 12, 15)));
      expect(wLogs.single.weightKg, equals(54.5));

      // Upsert on same day updates cleanly, delete removes cleanly.
      await ctx.weights.upsertWeightLog(
        recordedDate: CalendarDate(2026, 12, 15),
        weightKg: 55.2,
      );
      expect((await ctx.weights.listWeightLogs()).single.weightKg, equals(55.2));
      expect(
        await ctx.weights.deleteWeightLog(CalendarDate(2026, 12, 15)),
        isTrue,
      );
      expect(await ctx.weights.listWeightLogs(), isEmpty);

      // Invalid weight rejected cleanly.
      await expectLater(
        () => ctx.weights.upsertWeightLog(
          recordedDate: CalendarDate(2026, 12, 15),
          weightKg: 10.0,
        ),
        throwsA(
          isA<DomainError>()
              .having((e) => e.code, 'code', DomainErrorCode.validationError),
        ),
      );
    });

    test('#1 cycle disruptorFlags persist on add, update, and setCycleDisruptors', () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);

      final c1 = await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 10, 10),
        periodEnd: CalendarDate(2026, 10, 14),
        disruptorFlags: kDisruptorTravelJetlag,
        today: today,
      );
      expect(c1.disruptorFlags, equals(kDisruptorTravelJetlag));

      final updated = await ctx.cycles.setCycleDisruptors(
        id: c1.id!,
        disruptorFlags: kDisruptorIllness | kDisruptorHighStress,
        today: today,
      );
      expect(
        updated.disruptorFlags,
        equals(kDisruptorIllness | kDisruptorHighStress),
      );

      await expectLater(
        () => ctx.cycles.setCycleDisruptors(
          id: c1.id!,
          disruptorFlags: kDisruptorAllValidMask + 1,
          today: today,
        ),
        throwsA(
          isA<DomainError>()
              .having((e) => e.code, 'code', DomainErrorCode.validationError),
        ),
      );
    });

    test('#4-#6 cycle_signals CRUD and buildPredictionContext truncates future signals', () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);

      await ctx.signals.upsertSignal(
        CycleSignal(
          recordedDate: CalendarDate(2026, 12, 10),
          signalType: CycleSignal.typeCervicalMucus,
          valueText: 'eggwhite',
        ),
      );
      await ctx.signals.upsertSignal(
        CycleSignal(
          recordedDate: CalendarDate(2026, 12, 15),
          signalType: CycleSignal.typePpgRhr,
          valueNum: 62.5,
          sqi: 0.88,
          accepted: true,
        ),
      );
      // Rejected low-SQI PPG reading is allowed with accepted=false.
      await ctx.signals.upsertSignal(
        CycleSignal(
          recordedDate: CalendarDate(2026, 12, 14),
          signalType: CycleSignal.typePpgRhr,
          valueNum: null,
          sqi: 0.42,
          accepted: false,
        ),
      );
      // Future weight & signal must NOT leak into buildPredictionContext(today).
      await ctx.weights.upsertWeightLog(
        recordedDate: CalendarDate(2026, 12, 10),
        weightKg: 54.0,
      );
      await ctx.weights.upsertWeightLog(
        recordedDate: CalendarDate(2026, 12, 20),
        weightKg: 60.0,
      );
      await ctx.signals.upsertSignal(
        CycleSignal(
          recordedDate: CalendarDate(2026, 12, 20),
          signalType: CycleSignal.typeTzOffsetMin,
          valueNum: 480.0,
        ),
      );

      final queriedTables = <String>[];
      final predCtx = await ctx.predictions.buildPredictionContext(
        PeriodiqV2Engine(),
        today,
        onTableQueried: queriedTables.add,
      );
      expect(queriedTables, contains('weight_logs'));
      expect(queriedTables, contains('cycle_signals'));
      expect(predCtx.weightLogs!.length, equals(1));
      expect(predCtx.cycleSignals!.length, equals(3));
      expect(predCtx.hasFutureLeakage, isFalse);

      // Fail-Closed PPG gate rejects accepted=true with sqi < 0.75.
      expect(
        () => CycleSignal(
          recordedDate: today,
          signalType: CycleSignal.typePpgRhr,
          valueNum: 65.0,
          sqi: 0.60,
          accepted: true,
        ),
        throwsArgumentError,
      );
    });
  });

  group('v4.1.0 BackupService compatibility & DEK snapshots', () {
    test('v4.1 export/import round-trips v2 fields, excludes journal, and embeds v2 tables in encrypted snapshot', () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);

      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 11, 1),
        periodEnd: CalendarDate(2026, 11, 5),
        disruptorFlags: kDisruptorTravelJetlag,
        today: today,
      );
      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 12, 1),
        periodEnd: CalendarDate(2026, 12, 5),
        today: today,
      );
      await ctx.weights.upsertWeightLog(
        recordedDate: CalendarDate(2026, 12, 1),
        weightKg: 53.5,
      );
      await ctx.signals.upsertSignal(
        CycleSignal(
          recordedDate: CalendarDate(2026, 12, 10),
          signalType: CycleSignal.typeCervicalMucus,
          valueText: 'sticky',
        ),
      );
      await ctx.daily.saveDailyJournal(
        date: today,
        note: 'PRIVATE_V41_JOURNAL_TOKEN',
        today: today,
      );

      final exportedRaw = await ctx.backup.exportJson(today: today);
      expect(exportedRaw, isNot(contains('PRIVATE_V41_JOURNAL_TOKEN')));
      expect(exportedRaw, isNot(contains('daily_journal')));
      expect(exportedRaw, isNot(contains('height_cm')));
      expect(exportedRaw, isNot(contains('bmi')));

      final exported = jsonDecode(exportedRaw) as Map<String, Object?>;
      expect(exported['schema_version'], equals(2));
      expect((exported['weight_logs']! as List).length, equals(1));
      expect((exported['cycle_signals']! as List).length, equals(1));

      // Mutate and restore from v4.1 export.
      await ctx.weights.deleteWeightLog(CalendarDate(2026, 12, 1));
      await ctx.signals.deleteSignal(
        recordedDate: CalendarDate(2026, 12, 10),
        signalType: CycleSignal.typeCervicalMucus,
      );

      final summary = await ctx.backup.importJson(
        rawJson: exportedRaw,
        today: today,
      );
      expect(summary.cyclesCount, equals(2));
      expect(summary.weightLogsCount, equals(1));
      expect(summary.cycleSignalsCount, equals(1));
      expect(summary.snapshotId, isNotNull);

      final restoredCycles = await ctx.cycles.listCyclesAscending();
      expect(restoredCycles.first.disruptorFlags, equals(kDisruptorTravelJetlag));
      expect((await ctx.weights.listWeightLogs()).single.weightKg, equals(53.5));
      expect(
        (await ctx.signals.listSignals()).single.valueText,
        equals('sticky'),
      );
      expect(
        (await ctx.daily.getDailyJournal(today))?.note,
        equals('PRIVATE_V41_JOURNAL_TOKEN'),
      );

      // Verify pre-import encrypted snapshot decrypts and includes v2 keys.
      final dek = ctx.vault.requireActiveDekCopy();
      try {
        final store = EncryptedSnapshotStore(
          snapshotsDirPath: snapshotsDir.path,
        );
        final decrypted = await store.readSnapshot(
          snapshotId: summary.snapshotId!,
          dek: dek,
        );
        final snapMap =
            jsonDecode(utf8.decode(decrypted)) as Map<String, Object?>;
        expect(snapMap['schema_version'], equals(2));
        expect(snapMap.containsKey('weight_logs'), isTrue);
        expect(snapMap.containsKey('cycle_signals'), isTrue);
        expect(snapMap.containsKey('daily_journal'), isFalse);
      } finally {
        VaultCryptoIsolate.zeroFill(dek);
      }
    });

    test('v4.0 backup JSON without v2 fields imports cleanly and preserves existing v2 rows', () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);

      await ctx.weights.upsertWeightLog(
        recordedDate: CalendarDate(2026, 12, 10),
        weightKg: 54.0,
      );
      await ctx.signals.upsertSignal(
        CycleSignal(
          recordedDate: CalendarDate(2026, 12, 10),
          signalType: CycleSignal.typeCervicalMucus,
          valueText: 'dry',
        ),
      );

      const legacyV40Json =
          '{"cycles":[{"period_start":"2026-10-01","period_end":"2026-10-05"},'
          '{"period_start":"2026-10-29","period_end":"2026-11-02"}],'
          '"predictions":[]}';
      final summary = await ctx.backup.importJson(
        rawJson: legacyV40Json,
        today: today,
      );
      expect(summary.cyclesCount, equals(2));
      expect(summary.weightLogsCount, equals(0));
      expect(summary.cycleSignalsCount, equals(0));

      final cycles = await ctx.cycles.listCyclesAscending();
      expect(cycles.every((c) => c.disruptorFlags == 0), isTrue);
      // Absent v2 arrays preserve existing rows.
      expect((await ctx.weights.listWeightLogs()).length, equals(1));
      expect((await ctx.signals.listSignals()).length, equals(1));
    });

    test('importJson rejects future-dated weight_logs and cycle_signals', () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);

      const futureWeightJson =
          '{"cycles":[{"period_start":"2026-12-01","period_end":"2026-12-05"}],'
          '"weight_logs":[{"recorded_date":"2026-12-20","weight_kg":55.0}]}';
      await expectLater(
        () => ctx.backup.importJson(rawJson: futureWeightJson, today: today),
        throwsA(
          isA<DomainError>()
              .having((e) => e.code, 'code', DomainErrorCode.invalidImport)
              .having((e) => e.field, 'field', 'weight_logs'),
        ),
      );

      const futureSignalJson =
          '{"cycles":[{"period_start":"2026-12-01","period_end":"2026-12-05"}],'
          '"cycle_signals":[{"recorded_date":"2026-12-20","signal_type":"cervical_mucus","value_text":"dry"}]}';
      await expectLater(
        () => ctx.backup.importJson(rawJson: futureSignalJson, today: today),
        throwsA(
          isA<DomainError>()
              .having((e) => e.code, 'code', DomainErrorCode.invalidImport)
              .having((e) => e.field, 'field', 'cycle_signals'),
        ),
      );
    });
  });
}
