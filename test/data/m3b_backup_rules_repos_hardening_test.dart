// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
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
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/rules/csv_cycle_codec.dart';
import 'package:periodiq/domain/rules/cycle_boundary_planner.dart';
import 'package:periodiq/domain/rules/import_body_gate.dart';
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
    tempDir = Directory.systemTemp.createTempSync('piq_m3b_hardening_');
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
      passphrase: 'synthetic-m3b-passphrase',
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

  group('BKR-002 / BKR-010 / BKR-016 — Snapshots PIQ1 v2 & retention', () {
    test('PIQ1 v2 writes version=2 with AAD, rejects renamed v2 blob, reads legacy v1',
        () async {
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      try {
        final store = EncryptedSnapshotStore(
          snapshotsDirPath: snapshotsDir.path,
          clock: () => fakeNow,
        );

        // 1. Write new snapshot -> header version byte == 2.
        final plain = Uint8List.fromList(utf8.encode('{"cycles":[]}'));
        final v2Info = await store.createSnapshot(
          plaintextBytes: plain,
          dek: dek,
        );
        final v2File = File('${snapshotsDir.path}/${v2Info.snapshotId}');
        final v2Bytes = v2File.readAsBytesSync();
        expect(utf8.decode(v2Bytes.sublist(0, 4)), equals('PIQ1'));
        expect(v2Bytes[4], equals(VaultCryptoIsolate.blobVersionV2));

        final decryptedV2 = await store.readSnapshot(
          snapshotId: v2Info.snapshotId,
          dek: dek,
        );
        expect(utf8.decode(decryptedV2), equals('{"cycles":[]}'));

        // 2. Rename v2 blob to a future timestamp -> AAD mismatch rejects read!
        const renamedId = 'pre-import-20991231_235959_999.enc';
        v2File.copySync('${snapshotsDir.path}/$renamedId');
        await expectLater(
          () => store.readSnapshot(snapshotId: renamedId, dek: dek),
          throwsA(isA<FormatException>()),
        );

        // 3. Legacy v4.1.0 PIQ1 v1 blob (no AAD) decrypts transparently.
        const legacyV1Id = 'pre-import-20250601_080000_000.enc';
        final v1Blob = await VaultCryptoIsolate.encryptBytesInIsolate(
          Uint8List.fromList(utf8.encode('{"legacy":"v1"}')),
          dek,
        );
        expect(v1Blob[4], equals(VaultCryptoIsolate.blobVersionV1));
        File('${snapshotsDir.path}/$legacyV1Id').writeAsBytesSync(v1Blob);

        final decryptedV1 = await store.readSnapshot(
          snapshotId: legacyV1Id,
          dek: dek,
        );
        expect(utf8.decode(decryptedV1), equals('{"legacy":"v1"}'));
      } finally {
        VaultCryptoIsolate.zeroFill(dek);
      }
    });

    test('createSnapshot defers pruning, backward clock skew keeps newest, failed tx preserves 15',
        () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);
      final dek = ctx.vault.requireActiveDekCopy();
      try {
        final store = EncryptedSnapshotStore(
          snapshotsDirPath: snapshotsDir.path,
          clock: () => fakeNow,
        );

        // Seed 15 snapshots in 2026.
        for (var i = 0; i < 15; i++) {
          fakeNow = DateTime.utc(2026, 12, 1, 0, 0, i + 1);
          await store.createSnapshot(
            plaintextBytes: Uint8List.fromList(utf8.encode('{"seed":$i}')),
            dek: dek,
          );
        }
        expect((await store.listSnapshots()).length, equals(15));

        // 16th createSnapshot alone does NOT prune yet!
        fakeNow = DateTime.utc(2025, 1, 1, 0, 0, 1);
        final backwardSnap = await store.createSnapshot(
          plaintextBytes: Uint8List.fromList(utf8.encode('{"backward":true}')),
          dek: dek,
        );
        expect((await store.listSnapshots()).length, equals(16));
        expect(
          File('${snapshotsDir.path}/${backwardSnap.snapshotId}').existsSync(),
          isTrue,
        );

        // Post-commit prune with protectSnapshotId keeps the backward-clock snapshot!
        store.pruneBeyondLimitSync(protectSnapshotId: backwardSnap.snapshotId);
        final afterPrune = await store.listSnapshots();
        expect(afterPrune.length, equals(15));
        expect(
          afterPrune.any((s) => s.snapshotId == backwardSnap.snapshotId),
          isTrue,
        );

        // Failed DB tx deletes fresh snapshot and keeps all 15 existing snapshots!
        final db = ctx.vault.requireOpenDatabase();
        db.rawDb.execute(
          'CREATE TRIGGER m3b_fail_tx BEFORE INSERT ON cycles '
          "BEGIN SELECT RAISE(ABORT, 'Injected fail'); END;",
        );
        try {
          fakeNow = DateTime.utc(2025, 1, 1, 0, 0, 2);
          await expectLater(
            () => ctx.backup.importJson(
              rawJson:
                  '{"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}]}',
              today: today,
            ),
            throwsA(anything),
          );
        } finally {
          db.rawDb.execute('DROP TRIGGER IF EXISTS m3b_fail_tx;');
        }
        final afterFail = await store.listSnapshots();
        expect(afterFail.length, equals(15));
        expect(
          afterFail.any((s) => s.snapshotId == backwardSnap.snapshotId),
          isTrue,
        );

        // Successful import with backward clock skew keeps fresh snapshot in 15.
        fakeNow = DateTime.utc(2024, 1, 1, 0, 0, 1);
        final ok = await ctx.backup.importJson(
          rawJson:
              '{"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}]}',
          today: today,
        );
        final afterOk = await store.listSnapshots();
        expect(afterOk.length, equals(15));
        expect(afterOk.any((s) => s.snapshotId == ok.snapshotId), isTrue);
      } finally {
        VaultCryptoIsolate.zeroFill(dek);
      }
    });

    test('rejects ADS/traversal/rollover names and survives huge sequence suffix',
        () async {
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      try {
        // Place malformed huge sequence suffix and invalid Feb 30 rollover file.
        File('${snapshotsDir.path}/pre-import-20261229_000000_000-9999999999999999999999999.enc')
            .writeAsBytesSync(<int>[1, 2, 3]);
        File('${snapshotsDir.path}/pre-import-20260230_000000_000.enc')
            .writeAsBytesSync(<int>[1, 2, 3]);

        final store = EncryptedSnapshotStore(
          snapshotsDirPath: snapshotsDir.path,
          clock: () => fakeNow,
        );
        expect(await store.listSnapshots(), isEmpty);

        for (final badId in const <String>[
          'pre-import-20261201_000000_000.enc:ads',
          'pre-import-20261201_000000_000.enc\x00',
          '../pre-import-20261201_000000_000.enc',
          'random.enc',
        ]) {
          await expectLater(
            () => store.readSnapshot(snapshotId: badId, dek: dek),
            throwsA(isA<ArgumentError>()),
          );
        }
      } finally {
        VaultCryptoIsolate.zeroFill(dek);
      }
    });
  });

  group('BKR-003 / BKR-004 — Parser DoS resistance', () {
    test('8 MiB leading-whitespace CSV parses linearly in milliseconds (BKR-003)',
        () {
      const header = 'period_start,period_end\n';
      const tail = '"2026-01-01","2026-01-05"\n';
      // Stay just under 8 MiB UTF-8 cap.
      const wsCount = (8 * 1024 * 1024) - header.length - tail.length - 16;
      final csv = '$header${' ' * wsCount}$tail';

      final sw = Stopwatch()..start();
      final parsed = CsvCycleCodec.parse(csv);
      sw.stop();

      expect(parsed.cycles.length, equals(1));
      expect(parsed.cycles.single.periodStart, equals(CalendarDate(2026, 1, 1)));
      expect(
        sw.elapsedMilliseconds,
        lessThan(2000),
        reason: '8 MiB leading-whitespace CSV took ${sw.elapsedMilliseconds}ms',
      );
    });

    test('60 KB nested JSON fails cleanly with validationError, never StackOverflowError (BKR-004)',
        () {
      final nested =
          '{"cycles":[{"period_start":"2026-01-01"}],"x":${'[' * 30000}1${']' * 30000}}';
      expect(
        () => ImportBodyGate.parse(nested),
        throwsA(
          isA<DomainError>().having(
            (e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );
    });
  });

  group('BKR-005 / BKR-007 / BKR-008 / BKR-009 / BKR-010 / BKR-011 / BKR-012 / BKR-014', () {
    test('BOM-prefixed JSON with v2 extras round-trips cleanly (BKR-005)', () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);
      const bomJson =
          '\uFEFF{"schema_version":2,"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}],'
          '"weight_logs":[{"recorded_date":"2026-11-02","weight_kg":53.2}],'
          '"cycle_signals":[{"recorded_date":"2026-11-12","signal_type":"cervical_mucus","value_text":"eggwhite"}]}';

      final summary = await ctx.backup.importJson(rawJson: bomJson, today: today);
      expect(summary.cyclesCount, equals(1));
      expect(summary.weightLogsCount, equals(1));
      expect(summary.cycleSignalsCount, equals(1));
    });

    test('untrusted allow_anomalies and forged cycle_length still throw dataAnomaly (BKR-008)',
        () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);
      const payload =
          '{"allow_anomalies":true,"cycles":['
          '{"period_start":"2026-10-01","period_end":"2026-10-18","period_days":5},'
          '{"period_start":"2026-10-20","period_end":"2026-10-23","cycle_length":28,"period_days":4}'
          ']}';
      await expectLater(
        () => ctx.backup.importJson(rawJson: payload, today: today),
        throwsA(
          isA<DomainError>().having(
            (e) => e.code,
            'code',
            DomainErrorCode.dataAnomaly,
          ),
        ),
      );
    });

    test('mixed T/space timestamps canonicalize cleanly on importJson backfill (BKR-009)',
        () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);
      const jsonPayload =
          '{"schema_version":2,"cycles":['
          '{"period_start":"2026-01-01","period_end":"2026-01-05","created_at":"2026-01-15 10:00:00"},'
          '{"period_start":"2026-01-29","period_end":"2026-02-02","created_at":"2026-01-15T08:00:00Z"},'
          '{"period_start":"2026-02-26","period_end":"2026-03-02","created_at":"2026-02-26 10:00:00"}'
          '],"predictions":['
          '{"predicted_date":"2026-02-26","predicted_start_lower":"2026-02-24",'
          '"predicted_start_upper":"2026-02-28","confidence":0.8,"model_version":"cold_start_2",'
          '"model_params_json":{},"created_at":"2026-01-15 11:00:00"}'
          ']}';
      await ctx.backup.importJson(rawJson: jsonPayload, today: today);
      final preds = await ctx.predictions.listPredictions();
      final importedPred =
          preds.firstWhere((p) => p.modelVersion == 'cold_start_2');
      expect(importedPred.actualDate, equals(CalendarDate(2026, 2, 26)));
      expect(importedPred.errorDays, equals(0));
    });

    test('concurrent importJson calls serialize cleanly (BKR-010)', () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);
      const j1 =
          '{"cycles":[{"period_start":"2026-09-01","period_end":"2026-09-05"}]}';
      const j2 =
          '{"cycles":[{"period_start":"2026-10-01","period_end":"2026-10-05"}]}';

      final results = await Future.wait<BackupImportSummary>(<Future<BackupImportSummary>>[
        ctx.backup.importJson(rawJson: j1, today: today),
        ctx.backup.importJson(rawJson: j2, today: today),
      ]);
      expect(results[0].snapshotId, isNot(equals(results[1].snapshotId)));
      expect((await ctx.backup.listEncryptedSnapshots()).length, equals(2));
      expect((await ctx.cycles.listCyclesAscending()).length, equals(1));
    });

    test('restoreSnapshot creates safety snapshot, restores DB & empty DB, keeps journal (BKR-011)',
        () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);
      await ctx.daily.saveDailyJournal(
        date: today,
        note: 'RESTORE_KEEP_JOURNAL',
        today: today,
      );

      // Import onto empty DB -> snapshot captures 0 cycles!
      final first = await ctx.backup.importJson(
        rawJson:
            '{"cycles":[{"period_start":"2026-10-01","period_end":"2026-10-05"}]}',
        today: today,
      );
      expect((await ctx.cycles.listCyclesAscending()).length, equals(1));

      // Second import overwrites with a different cycle -> snapshot captures 1 cycle (Oct 1).
      fakeNow = fakeNow.add(const Duration(seconds: 2));
      final second = await ctx.backup.importJson(
        rawJson:
            '{"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}]}',
        today: today,
      );
      expect(
        (await ctx.cycles.listCyclesAscending()).single.periodStart,
        equals(CalendarDate(2026, 11, 1)),
      );

      // Restore second.snapshotId -> returns Oct 1 cycle and takes a safety snapshot!
      fakeNow = fakeNow.add(const Duration(seconds: 2));
      final restored = await ctx.backup.restoreSnapshot(
        snapshotId: second.snapshotId!,
        today: today,
      );
      expect(restored.cyclesCount, equals(1));
      expect(restored.snapshotId, isNotNull);
      expect(
        (await ctx.cycles.listCyclesAscending()).single.periodStart,
        equals(CalendarDate(2026, 10, 1)),
      );
      expect(
        (await ctx.daily.getDailyJournal(today))?.note,
        equals('RESTORE_KEEP_JOURNAL'),
      );

      // Restore first.snapshotId (empty DB snapshot) -> restores 0 cycles cleanly!
      fakeNow = fakeNow.add(const Duration(seconds: 2));
      final restoredEmpty = await ctx.backup.restoreSnapshot(
        snapshotId: first.snapshotId!,
        today: today,
      );
      expect(restoredEmpty.cyclesCount, equals(0));
      expect(await ctx.cycles.listCyclesAscending(), isEmpty);
      expect(
        (await ctx.daily.getDailyJournal(today))?.note,
        equals('RESTORE_KEEP_JOURNAL'),
      );
    });

    test('importJson rejects height_cm, bmi, dup model_params keys, explicit null v2 arrays, bad schema/error_days, and preserves partial profile_prior (BKR-012 / BKR-014)',
        () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);

      final cases = <(String, DomainErrorCode, String?)>[
        (
          '{"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}],"predictions":[{"predicted_date":"2026-11-29","predicted_start_lower":"2026-11-27","predicted_start_upper":"2026-12-01","confidence":0.8,"model_version":"cold_start_1","model_params_json":"{\\"height_cm\\":165}"}]}',
          DomainErrorCode.invalidImport,
          'model_params_json.height_cm',
        ),
        (
          '{"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}],"predictions":[{"predicted_date":"2026-11-29","predicted_start_lower":"2026-11-27","predicted_start_upper":"2026-12-01","confidence":0.8,"model_version":"cold_start_1","model_params_json":"{\\"mean_cycle\\":28,\\"mean_cycle\\":29}"}]}',
          DomainErrorCode.invalidImport,
          'model_params_json.mean_cycle',
        ),
        (
          '{"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}],"weight_logs":null}',
          DomainErrorCode.validationError,
          'weight_logs',
        ),
        (
          '{"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}],"cycle_signals":null}',
          DomainErrorCode.validationError,
          'cycle_signals',
        ),
        (
          '{"schema_version":99,"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}]}',
          DomainErrorCode.validationError,
          'schema_version',
        ),
        (
          '{"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}],"predictions":[{"predicted_date":"2026-11-29","predicted_start_lower":"2026-11-27","predicted_start_upper":"2026-12-01","confidence":0.8,"model_version":"cold_start_1","error_days":"abc","model_params_json":{}}]}',
          DomainErrorCode.invalidImport,
          'error_days',
        ),
        (
          '{"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}],"weight_logs":[{"recorded_date":"2026-11-01","weight_kg":54.0,"bmi":20.1}]}',
          DomainErrorCode.invalidImport,
          'weight_logs',
        ),
        (
          '{"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}],"profile_prior":{"height_cm":165}}',
          DomainErrorCode.invalidImport,
          'profile_prior',
        ),
      ];
      for (final (bad, code, field) in cases) {
        await expectLater(
          () => ctx.backup.importJson(rawJson: bad, today: today),
          throwsA(
            isA<DomainError>()
                .having((e) => e.code, 'code', code)
                .having((e) => e.field, 'field', field),
          ),
          reason: 'Expected rejection for: $bad',
        );
      }

      // Partial profile_prior: {} preserves existing typicalCycleDays=28, selfRegularity=regular.
      // Duplicate daily_records reports distinct persisted count (1, not 2).
      const dupAndEmptyPrior =
          '{"schema_version":2,"cycles":[{"period_start":"2026-11-01","period_end":"2026-11-05"}],'
          '"profile_prior":{},'
          '"daily_records":['
          '{"record_date":"2026-11-02","pain_present":false,"flow_level":5,"mood_level":6},'
          '{"record_date":"2026-11-02","pain_present":false,"flow_level":4,"mood_level":7}'
          ']}';
      final summary =
          await ctx.backup.importJson(rawJson: dupAndEmptyPrior, today: today);
      expect(summary.dailyRecordsCount, equals(1));
      final profile = await ctx.vault.getProfile();
      expect(profile.typicalCycleDays, equals(28.0));
      expect(profile.selfRegularity, equals('regular'));
    });

    test('exportJson truncates weight_logs/cycle_signals with metadata flags (BKR-007 / BKR-014)',
        () async {
      final ctx = await createContext();
      final db = ctx.vault.requireOpenDatabase();
      final base = CalendarDate(2015, 1, 1);
      final ts = PyMath.formatSqliteUtc(fakeNow);
      db.runInTransaction((raw) {
        for (var i = 0; i < BackupService.maxExportWeightLogs + 2; i++) {
          raw.execute(
            'INSERT INTO weight_logs (recorded_date, weight_kg, created_at) VALUES (?, ?, ?);',
            <Object?>[base.plusDays(i).toIso(), 55.0, ts],
          );
        }
      });

      final exported = jsonDecode(
        await ctx.backup.exportJson(today: CalendarDate(2026, 12, 15)),
      ) as Map<String, Object?>;
      expect(exported['weight_logs_total'], equals(BackupService.maxExportWeightLogs + 2));
      expect(exported['weight_logs_truncated'], isTrue);
      expect(
        (exported['weight_logs']! as List<Object?>).length,
        equals(BackupService.maxExportWeightLogs),
      );
    });
  });

  group('DBM-013 / DBM-014 / DBM-020 / SEAM2-004 / SEAM2-006 / SEAM2-007', () {
    test('rejected evening PPG never overwrites accepted morning PPG (DBM-013)',
        () async {
      final ctx = await createContext();
      final day = CalendarDate(2026, 12, 10);

      await ctx.signals.upsertSignal(
        CycleSignal(
          recordedDate: day,
          signalType: CycleSignal.typePpgRhr,
          valueNum: 62.0,
          sqi: 0.91,
          accepted: true,
        ),
      );
      await ctx.signals.upsertSignal(
        CycleSignal(
          recordedDate: day,
          signalType: CycleSignal.typePpgRhr,
          valueNum: 140.0,
          sqi: 0.30,
          accepted: false,
        ),
      );

      final rows = await ctx.signals.listSignals(
        signalType: CycleSignal.typePpgRhr,
      );
      expect(rows.single.accepted, isTrue);
      expect(rows.single.valueNum, equals(62.0));
      expect(rows.single.sqi, equals(0.91));
    });

    test('updateCycle(disruptorFlags: null) preserves flags, periodEnd/close refresh predictions, future weight rejected, LIMIT -1 safe',
        () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);

      final c1 = await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 12, 10),
        periodEnd: null,
        disruptorFlags: kDisruptorTravelJetlag | kDisruptorHighStress,
        today: today,
      );
      final updated = await ctx.cycles.updateCycle(
        id: c1.id!,
        periodStart: CalendarDate(2026, 12, 10),
        periodEnd: CalendarDate(2026, 12, 14),
        note: 'preserved flags',
        today: today,
      );
      expect(
        updated.disruptorFlags,
        equals(kDisruptorTravelJetlag | kDisruptorHighStress),
      );

      // Re-open via applyBoundaryPlan then close -> prediction regenerated.
      final oldPredId = (await ctx.predictions.listPredictions()).first.id;
      final trimRes = await ctx.cycles.applyBoundaryPlan(
        op: CycleBoundaryOp.end,
        day: CalendarDate(2026, 12, 13),
        today: today,
      );
      expect(trimRes.applied, isTrue);
      final newPredId = (await ctx.predictions.listPredictions()).first.id;
      expect(newPredId, isNot(equals(oldPredId)));

      // Future-dated weight rejected when today is provided.
      await expectLater(
        () => ctx.weights.upsertWeightLog(
          recordedDate: today.plusDays(1),
          weightKg: 55.0,
          today: today,
        ),
        throwsA(
          isA<DomainError>()
              .having((e) => e.code, 'code', DomainErrorCode.validationError)
              .having((e) => e.field, 'field', 'recorded_date'),
        ),
      );

      // Negative LIMIT returns empty list, never all rows (DBM-020).
      expect(await ctx.predictions.listPredictions(limit: -1), isEmpty);
      expect(await ctx.predictions.listPredictions(limit: 0), isEmpty);
    });

    test('importJson and importCsv reject duplicates, overlaps, and years < 1900 (SEAM2-007)',
        () async {
      final ctx = await createContext();
      final today = CalendarDate(2026, 12, 15);

      for (final badJson in const <String>[
        '{"cycles":[{"period_start":"2026-10-01","period_end":"2026-10-05"},{"period_start":"2026-10-01","period_end":"2026-10-06"}]}',
        '{"cycles":[{"period_start":"2026-10-01","period_end":"2026-10-05"},{"period_start":"2026-10-04","period_end":"2026-10-08"}]}',
        '{"cycles":[{"period_start":"1899-12-31","period_end":"1900-01-04"}]}',
        '{"cycles":[{"period_start":"2026-10-01","period_end":"2026-10-05"}],"predictions":[{"predicted_date":"2029-01-01","predicted_start_lower":"2029-01-01","predicted_start_upper":"2029-01-02","confidence":0.8,"model_version":"cold_start_1","model_params_json":{}}]}',
      ]) {
        await expectLater(
          () => ctx.backup.importJson(
            rawJson: badJson,
            today: today,
            allowAnomalies: true,
          ),
          throwsA(
            isA<DomainError>().having(
              (e) => e.code,
              'code',
              DomainErrorCode.invalidImport,
            ),
          ),
          reason: 'badJson=$badJson',
        );
      }

      for (final badCsv in const <String>[
        'start,end\n2026-10-01,2026-10-05\n2026-10-01,2026-10-06\n',
        'start,end\n2026-10-01,2026-10-05\n2026-10-04,2026-10-08\n',
        'start,end\n1899-12-31,1900-01-04\n',
      ]) {
        // Must throw invalidImport (never dataAnomaly) even with default allowAnomalies: false.
        await expectLater(
          () => ctx.backup.importCsv(rawCsv: badCsv, today: today),
          throwsA(
            isA<DomainError>().having(
              (e) => e.code,
              'code',
              DomainErrorCode.invalidImport,
            ),
          ),
          reason: 'allowAnomalies=false badCsv=$badCsv',
        );
        await expectLater(
          () => ctx.backup.importCsv(
            rawCsv: badCsv,
            today: today,
            allowAnomalies: true,
          ),
          throwsA(
            isA<DomainError>().having(
              (e) => e.code,
              'code',
              DomainErrorCode.invalidImport,
            ),
          ),
          reason: 'allowAnomalies=true badCsv=$badCsv',
        );
      }
    });

    test('SEAM2-004 CD10 repo E2E retains all N-1 (6) completed intervals with PeriodiqV2Engine',
        () async {
      final ctx = await createContext();
      final engine = PeriodiqV2Engine();
      final firstStart = CalendarDate(2026, 1, 1);

      // 7 regular 28-day cycles -> 6 completed intervals.
      for (var i = 0; i < 7; i++) {
        final start = firstStart.plusDays(i * 28);
        fakeNow = DateTime.utc(start.year, start.month, start.day, 9, 0, 0);
        await ctx.cycles.addCycle(
          periodStart: start,
          periodEnd: start.plusDays(4),
          today: start.plusDays(4),
        );
      }

      final latestStart = firstStart.plusDays(6 * 28); // 2026-06-18
      final cd10 = latestStart.plusDays(9); // 2026-06-27 (not overdue)
      final cd20 = latestStart.plusDays(19); // 2026-07-07 (not overdue)

      final resCd10 = await ctx.predictions.computePredictionResult(
        today: cd10,
        engine: engine,
      );
      final resCd20 = await ctx.predictions.computePredictionResult(
        today: cd20,
        engine: engine,
      );

      expect(resCd10, isNotNull);
      expect(resCd20, isNotNull);
      // Regular 28d cycles -> CD10 predicts exact 2026-07-16 (zero 4-day wipe shift).
      expect(resCd10!.predictedDate, equals(latestStart.plusDays(28)));
      expect(resCd20!.predictedDate, equals(resCd10.predictedDate));

      final td10 =
          resCd10.metadata['trace_diagnostics']! as Map<String, Object?>;
      final td20 =
          resCd20.metadata['trace_diagnostics']! as Map<String, Object?>;
      expect(td10['sampleCount'], equals(6));
      expect(td20['sampleCount'], equals(6));
    });
  });
}
