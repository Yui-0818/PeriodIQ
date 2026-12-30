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
import 'package:periodiq/data/repositories/sqlite_daily_repository.dart';
import 'package:periodiq/data/repositories/sqlite_prediction_repository.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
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
    tempDir = Directory.systemTemp.createTempSync('periodiq_m2_step6_backup_');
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

  Future<
      ({
        SqliteVaultRepository vault,
        SqliteCycleRepository cycles,
        SqliteDailyRepository daily,
        SqlitePredictionRepository predictions,
        BackupService backup,
      })> createUnlockedContext({
    String nickname = 'SynthUser',
    String passphrase = 'synth-passphrase-123',
  }) async {
    final vault = SqliteVaultRepository(
      storagePaths: storagePaths,
      secureStore: secureStore,
      pbkdf2Engine: const PureDartPbkdf2Engine(),
      kdfIterations: 1000,
      clock: () => fakeNow,
    );
    addTearDown(vault.lock);

    await vault.initializeVault(
      nickname: nickname,
      passphrase: passphrase,
    );

    return (
      vault: vault,
      cycles: SqliteCycleRepository(vault: vault, clock: () => fakeNow),
      daily: SqliteDailyRepository(vault: vault, clock: () => fakeNow),
      predictions: SqlitePredictionRepository(
        vault: vault,
        clock: () => fakeNow,
      ),
      backup: BackupService(vault: vault, clock: () => fakeNow),
    );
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

  group('BackupService & EncryptedSnapshotStore', () {
    test(
        'v3-compatible JSON export strips mood_tags, excludes daily_journal, '
        'and round-trips losslessly', () async {
      final ctx = await createUnlockedContext(nickname: 'SecretSkyName');
      final today = CalendarDate(2026, 12, 11);

      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 10, 10),
        periodEnd: CalendarDate(2026, 10, 14),
        note: 'October synthetic note',
      );
      fakeNow = fakeNow.add(const Duration(seconds: 5));
      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 11, 8),
        periodEnd: CalendarDate(2026, 11, 12),
      );
      fakeNow = fakeNow.add(const Duration(seconds: 5));
      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 12, 10),
        periodEnd: CalendarDate(2026, 12, 11),
      );

      await ctx.daily.upsertDailyRecord(
        DailyRecord(
          recordDate: CalendarDate(2026, 12, 11),
          painPresent: true,
          painLevel: 4,
          flowLevel: 6,
          moodLevel: 7,
          moodTags: const <String>['calm', 'cramps'],
        ),
        today: today,
      );
      await ctx.daily.saveDailyJournal(
        date: today,
        note: 'SUPER_PRIVATE_JOURNAL_TOKEN_999',
        today: today,
      );

      final exportedRaw = await ctx.backup.exportJson(today: today);
      expect(exportedRaw, isNot(contains('SUPER_PRIVATE_JOURNAL_TOKEN_999')));
      expect(exportedRaw, isNot(contains('daily_journal')));
      expect(exportedRaw, isNot(contains('mood_tags')));
      expect(exportedRaw, isNot(contains('cramps')));

      final exported = jsonDecode(exportedRaw) as Map<String, Object?>;
      expect(exported['app_settings'], equals(<String, Object?>{}));
      expect(exported['exported_at'], equals('2026-12-11'));
      expect(exported['cycles_total'], equals(3));
      expect(exported['cycles_truncated'], isFalse);
      expect(exported['daily_records_total'], equals(1));
      expect(exported['daily_records_truncated'], isFalse);

      final exportedCycles = exported['cycles']! as List<Object?>;
      expect(exportedCycles.length, equals(3));
      expect(
        (exportedCycles[0]! as Map<String, Object?>)['period_start'],
        equals('2026-10-10'),
      );
      expect(
        (exportedCycles[2]! as Map<String, Object?>)['period_start'],
        equals('2026-12-10'),
      );

      final exportedDaily = exported['daily_records']! as List<Object?>;
      expect(exportedDaily.length, equals(1));
      final dailyRow = exportedDaily.single! as Map<String, Object?>;
      expect(dailyRow.containsKey('mood_tags'), isFalse);
      expect(dailyRow['pain_present'], isTrue);
      expect(dailyRow['pain_level'], equals(4));

      final beforeCycles = await ctx.cycles.listCyclesAscending();
      final beforePreds = await ctx.predictions.listPredictions(limit: 100);
      final beforeDaily = await ctx.daily.listDailyRecords();
      final beforeModel = await ctx.predictions.getModelState();

      // Mutate DB before re-importing exported JSON to prove full replacement
      // restores exact pre-mutation state while preserving daily_journal.
      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 9, 10),
        periodEnd: CalendarDate(2026, 9, 14),
      );
      expect((await ctx.cycles.listCyclesAscending()).length, equals(4));

      final summary = await ctx.backup.importJson(
        rawJson: exportedRaw,
        today: today,
      );
      expect(summary.cyclesCount, equals(3));
      expect(summary.predictionsCount, equals(beforePreds.length));
      expect(summary.dailyRecordsCount, equals(1));
      expect(summary.snapshotId, isNotNull);

      final afterCycles = await ctx.cycles.listCyclesAscending();
      final afterPreds = await ctx.predictions.listPredictions(limit: 100);
      final afterDaily = await ctx.daily.listDailyRecords();
      final afterModel = await ctx.predictions.getModelState();
      final afterJournal = await ctx.daily.getDailyJournal(today);

      expect(
        afterCycles.map((c) => (c.periodStart, c.periodEnd, c.cycleLength, c.periodDays, c.note)).toList(),
        equals(
          beforeCycles
              .map((c) => (c.periodStart, c.periodEnd, c.cycleLength, c.periodDays, c.note))
              .toList(),
        ),
      );
      expect(
        afterPreds
            .map((p) => (
                  p.predictedDate,
                  p.predictedStartLower,
                  p.predictedStartUpper,
                  p.actualDate,
                  p.errorDays,
                  p.modelVersion,
                  p.modelParamsJson,
                ))
            .toList(),
        equals(
          beforePreds
              .map((p) => (
                    p.predictedDate,
                    p.predictedStartLower,
                    p.predictedStartUpper,
                    p.actualDate,
                    p.errorDays,
                    p.modelVersion,
                    p.modelParamsJson,
                  ))
              .toList(),
        ),
      );
      expect(afterDaily.single.recordDate, equals(beforeDaily.single.recordDate));
      expect(afterDaily.single.painLevel, equals(beforeDaily.single.painLevel));
      // mood_tags stripped on export -> empty upon re-import.
      expect(afterDaily.single.moodTags, isEmpty);
      expect(afterModel, equals(beforeModel));
      expect(afterJournal?.note, equals('SUPER_PRIVATE_JOURNAL_TOKEN_999'));
    });

    test('JSON export slices ascending latest 1000 cycles with truncation flags',
        () async {
      final ctx = await createUnlockedContext();
      final db = ctx.vault.requireOpenDatabase();
      // Insert 1002 cycles separated by 10 days starting in 1995.
      final startBase = CalendarDate(1995, 1, 1);
      db.runInTransaction((raw) {
        for (var i = 0; i < 1002; i++) {
          final start = startBase.plusDays(i * 10);
          final end = start.plusDays(3);
          raw.execute(
            'INSERT INTO cycles (period_start, period_end, cycle_length, period_days, created_at) '
            'VALUES (?, ?, ?, 4, ?);',
            <Object?>[
              start.toIso(),
              end.toIso(),
              i == 0 ? null : 10.0,
              PyMath.formatSqliteUtc(fakeNow),
            ],
          );
        }
      });

      final exported = jsonDecode(
        await ctx.backup.exportJson(today: CalendarDate(2026, 12, 11)),
      ) as Map<String, Object?>;

      expect(exported['cycles_total'], equals(1002));
      expect(exported['cycles_truncated'], isTrue);
      final cycles = exported['cycles']! as List<Object?>;
      expect(cycles.length, equals(BackupService.maxExportCycles));
      expect(
        (cycles.first! as Map<String, Object?>)['period_start'],
        equals(startBase.plusDays(2 * 10).toIso()),
      );
      expect(
        (cycles.last! as Map<String, Object?>)['period_start'],
        equals(startBase.plusDays(1001 * 10).toIso()),
      );
    });

    test('daily_records absent preserves rows, [] clears rows, null rejects',
        () async {
      final ctx = await createUnlockedContext();
      final today = CalendarDate(2026, 12, 11);

      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 12, 10),
        periodEnd: CalendarDate(2026, 12, 11),
      );
      await ctx.daily.upsertDailyRecord(
        DailyRecord(
          recordDate: CalendarDate(2026, 12, 10),
          painPresent: false,
          flowLevel: 5,
          moodLevel: 5,
          moodTags: const <String>['happy'],
        ),
        today: today,
      );
      await ctx.daily.saveDailyJournal(
        date: today,
        note: 'KEEP_JOURNAL_SAFE',
        today: today,
      );

      // 1) Absent daily_records preserves existing rows.
      const importAbsentDaily =
          '{"cycles":[{"period_start":"2026-11-10","period_end":"2026-11-14"},'
          '{"period_start":"2026-12-08","period_end":"2026-12-11"}]}';
      final resAbsent = await ctx.backup.importJson(
        rawJson: importAbsentDaily,
        today: today,
      );
      expect(resAbsent.dailyRecordsCount, equals(0));
      final preservedDaily = await ctx.daily.listDailyRecords();
      expect(preservedDaily.length, equals(1));
      expect(preservedDaily.single.moodTags, equals(const <String>['happy']));

      // 2) Explicit null rejects with validationError without modifying DB.
      const importNullDaily =
          '{"cycles":[{"period_start":"2026-12-08"}],"daily_records":null}';
      await expectLater(
        () => ctx.backup.importJson(rawJson: importNullDaily, today: today),
        throwsA(
          isA<DomainError>()
              .having(
                (e) => e.code,
                'code',
                DomainErrorCode.validationError,
              )
              .having((e) => e.field, 'field', 'daily_records'),
        ),
      );
      expect((await ctx.daily.listDailyRecords()).length, equals(1));

      // 3) Explicit [] clears daily_records while preserving daily_journal.
      const importEmptyDaily =
          '{"cycles":[{"period_start":"2026-12-08","period_end":"2026-12-11"}],'
          '"daily_records":[]}';
      final resEmpty = await ctx.backup.importJson(
        rawJson: importEmptyDaily,
        today: today,
      );
      expect(resEmpty.dailyRecordsCount, equals(0));
      expect(await ctx.daily.listDailyRecords(), isEmpty);
      expect(
        (await ctx.daily.getDailyJournal(today))?.note,
        equals('KEEP_JOURNAL_SAFE'),
      );
    });

    test('8 MiB byte gate rejects oversized JSON and CSV imports', () async {
      final ctx = await createUnlockedContext();
      final today = CalendarDate(2026, 12, 11);

      final oversizedJson = '{${' ' * ImportBodyGate.maxImportBytes}}';
      await expectLater(
        () => ctx.backup.importJson(rawJson: oversizedJson, today: today),
        throwsA(
          isA<DomainError>().having(
            (e) => e.code,
            'code',
            DomainErrorCode.importTooLarge,
          ),
        ),
      );

      final oversizedCsv =
          'period_start,period_end\n${'x' * ImportBodyGate.maxImportBytes}';
      await expectLater(
        () => ctx.backup.importCsv(rawCsv: oversizedCsv, today: today),
        throwsA(
          isA<DomainError>().having(
            (e) => e.code,
            'code',
            DomainErrorCode.importTooLarge,
          ),
        ),
      );
    });

    test('G1-G5 anomaly gate blocks unconfirmed imports and passes when confirmed',
        () async {
      final ctx = await createUnlockedContext();
      final today = CalendarDate(2026, 12, 11);

      // 1-day period triggers G5 (<2 days).
      const anomalousJson =
          '{"cycles":[{"period_start":"2026-10-01","period_end":"2026-10-05"},'
          '{"period_start":"2026-10-29","period_end":"2026-10-29"}]}';

      await expectLater(
        () => ctx.backup.importJson(rawJson: anomalousJson, today: today),
        throwsA(
          isA<DomainError>().having(
            (e) => e.code,
            'code',
            DomainErrorCode.dataAnomaly,
          ),
        ),
      );
      expect(await ctx.cycles.listCyclesAscending(), isEmpty);

      final confirmed = await ctx.backup.importJson(
        rawJson: anomalousJson,
        today: today,
        allowAnomalies: true,
      );
      expect(confirmed.cyclesCount, equals(2));
      expect((await ctx.cycles.listCyclesAscending()).length, equals(2));

      // CSV anomaly block + confirmed pass (G1: 4-day cycle length).
      const anomalousCsv =
          'period_start,period_end\n'
          '2026-11-01,2026-11-03\n'
          '2026-11-05,2026-11-07\n';
      await expectLater(
        () => ctx.backup.importCsv(rawCsv: anomalousCsv, today: today),
        throwsA(
          isA<DomainError>().having(
            (e) => e.code,
            'code',
            DomainErrorCode.dataAnomaly,
          ),
        ),
      );

      final confirmedCsv = await ctx.backup.importCsv(
        rawCsv: anomalousCsv,
        today: today,
        allowAnomalies: true,
      );
      expect(confirmedCsv.cyclesCount, equals(2));
    });

    test(
        'CSV 7-col replaces daily_records (stripping mood_tags), 2-col '
        'preserves daily_records, and both protect daily_journal', () async {
      final ctx = await createUnlockedContext();
      final today = CalendarDate(2026, 12, 11);

      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 10, 1),
        periodEnd: CalendarDate(2026, 10, 5),
      );
      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 12, 10),
        periodEnd: CalendarDate(2026, 12, 11),
      );
      await ctx.daily.upsertDailyRecord(
        DailyRecord(
          recordDate: CalendarDate(2026, 12, 11),
          painPresent: true,
          painLevel: 3,
          flowLevel: 5,
          moodLevel: 8,
          moodTags: const <String>['steady'],
        ),
        today: today,
      );
      await ctx.daily.saveDailyJournal(
        date: today,
        note: 'CSV_PROTECTED_JOURNAL',
        today: today,
      );

      final csv7 = await ctx.backup.exportCsv(today: today);
      expect(csv7, isNot(contains('CSV_PROTECTED_JOURNAL')));
      expect(csv7, isNot(contains('steady')));

      // Add an extra cycle and delete daily_records, then import 7-col CSV back.
      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 11, 1),
        periodEnd: CalendarDate(2026, 11, 4),
      );
      await ctx.daily.deleteDailyRecord(today);
      expect((await ctx.cycles.listCyclesAscending()).length, equals(3));
      expect(await ctx.daily.listDailyRecords(), isEmpty);

      final res7 = await ctx.backup.importCsv(rawCsv: csv7, today: today);
      expect(res7.cyclesCount, equals(2));
      expect(res7.dailyRecordsCount, equals(1));
      expect((await ctx.cycles.listCyclesAscending()).length, equals(2));
      // 7-col CSV persists daily_records (with mood_tags stripped) & preserves journal (BKR-011).
      final dailyAfter7 = await ctx.daily.listDailyRecords();
      expect(dailyAfter7.length, equals(1));
      expect(dailyAfter7.single.painLevel, equals(3));
      expect(dailyAfter7.single.flowLevel, equals(5));
      expect(dailyAfter7.single.moodLevel, equals(8));
      expect(dailyAfter7.single.moodTags, isEmpty);
      expect(
        (await ctx.daily.getDailyJournal(today))?.note,
        equals('CSV_PROTECTED_JOURNAL'),
      );

      // Add mood_tags locally and confirm 2-col CSV preserves daily_records & mood_tags.
      await ctx.daily.upsertDailyRecord(
        DailyRecord(
          recordDate: CalendarDate(2026, 12, 11),
          painPresent: true,
          painLevel: 3,
          flowLevel: 5,
          moodLevel: 8,
          moodTags: const <String>['steady'],
        ),
        today: today,
      );

      // 2-col CSV round-trip preserves daily_records & daily_journal and
      // regenerates prediction.
      const csv2 = '\uFEFFstart,end\r\n'
          '2026/08/01,2026/08/05\r\n'
          '2026/08/29,2026/09/02\r\n';
      final res2 = await ctx.backup.importCsv(rawCsv: csv2, today: today);
      expect(res2.cyclesCount, equals(2));
      expect(res2.dailyRecordsCount, equals(0));
      final cyclesAfter2 = await ctx.cycles.listCyclesAscending();
      expect(cyclesAfter2.length, equals(2));
      expect(cyclesAfter2[1].cycleLength, equals(28.0));
      expect(await ctx.predictions.getCurrentPrediction(), isNotNull);
      final dailyAfter2 = await ctx.daily.listDailyRecords();
      expect(dailyAfter2.length, equals(1));
      expect(dailyAfter2.single.moodTags, equals(const <String>['steady']));
      expect(
        (await ctx.daily.getDailyJournal(today))?.note,
        equals('CSV_PROTECTED_JOURNAL'),
      );
    });

    test(
        'encrypted .enc snapshot passes binary zero-plaintext scan and '
        'decrypts with vault DEK', () async {
      const secretNickname = 'SECRET_NICKNAME_XYZ';
      final ctx = await createUnlockedContext(nickname: secretNickname);
      final today = CalendarDate(2026, 12, 11);

      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 11, 10),
        periodEnd: CalendarDate(2026, 11, 14),
        note: 'SECRET_CYCLE_TOKEN_777',
      );

      final summary = await ctx.backup.importJson(
        rawJson:
            '{"cycles":[{"period_start":"2026-10-01","period_end":"2026-10-05"}]}',
        today: today,
      );
      expect(summary.snapshotId, isNotNull);

      final snapshots = await ctx.backup.listEncryptedSnapshots();
      expect(snapshots.length, equals(1));
      expect(snapshots.single.snapshotId, equals(summary.snapshotId));

      final encFile = File('${snapshotsDir.path}/${summary.snapshotId}');
      expect(encFile.existsSync(), isTrue);
      final encBytes = encFile.readAsBytesSync();

      // Binary zero-plaintext scan on raw .enc bytes.
      for (final forbidden in const <String>[
        'SECRET_NICKNAME_XYZ',
        'SECRET_CYCLE_TOKEN_777',
        '2026-11-10',
        '2026-11-14',
        '"cycles"',
        'cycles',
        'predictions',
        'daily_records',
      ]) {
        expect(
          containsAsciiBytes(encBytes, forbidden),
          isFalse,
          reason: 'Encrypted snapshot leaked plaintext token "$forbidden".',
        );
      }

      // Decrypting with vault DEK recovers pre-import snapshot JSON.
      final dek = ctx.vault.requireActiveDekCopy();
      try {
        final store = EncryptedSnapshotStore(
          snapshotsDirPath: snapshotsDir.path,
        );
        final decryptedBytes = await store.readSnapshot(
          snapshotId: summary.snapshotId!,
          dek: dek,
        );
        final snapshotJson =
            jsonDecode(utf8.decode(decryptedBytes)) as Map<String, Object?>;
        expect(snapshotJson['snapshot_kind'], equals('pre-import'));
        expect(
          (snapshotJson['counts']! as Map<String, Object?>)['cycles'],
          equals(1),
        );
        final snapCycles = snapshotJson['cycles']! as List<Object?>;
        expect(
          (snapCycles.single! as Map<String, Object?>)['period_start'],
          equals('2026-11-10'),
        );
      } finally {
        VaultCryptoIsolate.zeroFill(dek);
      }
    });

    test('rolling-15 retention prunes oldest snapshots beyond 15', () async {
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      var clockNow = DateTime.utc(2026, 12, 11, 10, 0, 0);
      final store = EncryptedSnapshotStore(
        snapshotsDirPath: snapshotsDir.path,
        clock: () => clockNow,
      );

      final createdIds = <String>[];
      for (var i = 0; i < 17; i++) {
        if (i < 14) {
          clockNow = clockNow.add(const Duration(seconds: 1));
        }
        // Last 3 writes intentionally share identical timestamp to exercise
        // collision-suffix chronological pruning as well.
        final info = await store.createSnapshot(
          plaintextBytes: Uint8List.fromList(utf8.encode('{"idx":$i}')),
          dek: dek,
        );
        store.pruneBeyondLimitSync(protectSnapshotId: info.snapshotId);
        createdIds.add(info.snapshotId);
      }

      final remaining = await store.listSnapshots();
      expect(remaining.length, equals(15));

      final remainingIds = remaining.map((s) => s.snapshotId).toSet();
      expect(remainingIds.contains(createdIds[0]), isFalse);
      expect(remainingIds.contains(createdIds[1]), isFalse);
      for (var i = 2; i < 17; i++) {
        expect(remainingIds.contains(createdIds[i]), isTrue);
      }
      VaultCryptoIsolate.zeroFill(dek);
    });

    test('snapshot write failure aborts import without touching DB', () async {
      final ctx = await createUnlockedContext();
      final today = CalendarDate(2026, 12, 11);

      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 11, 1),
        periodEnd: CalendarDate(2026, 11, 5),
        note: 'ORIGINAL_BEFORE_FAILED_SNAPSHOT',
      );

      final failingStore = EncryptedSnapshotStore(
        snapshotsDirPath: snapshotsDir.path,
        clock: () => fakeNow,
        writeAtomicBytes: (_, _) {
          throw const FileSystemException('Simulated disk full');
        },
      );
      final failingBackup = BackupService(
        vault: ctx.vault,
        snapshotStore: failingStore,
        clock: () => fakeNow,
      );

      await expectLater(
        () => failingBackup.importJson(
          rawJson:
              '{"cycles":[{"period_start":"2026-12-01","period_end":"2026-12-05"}]}',
          today: today,
        ),
        throwsA(isA<FileSystemException>()),
      );

      // DB completely untouched and no snapshot files left behind.
      final cycles = await ctx.cycles.listCyclesAscending();
      expect(cycles.length, equals(1));
      expect(cycles.single.note, equals('ORIGINAL_BEFORE_FAILED_SNAPSHOT'));
      expect(snapshotsDir.listSync(), isEmpty);
    });

    test('transaction failure deletes newly created snapshot and rolls back DB',
        () async {
      final ctx = await createUnlockedContext();
      final today = CalendarDate(2026, 12, 11);

      await ctx.cycles.addCycle(
        periodStart: CalendarDate(2026, 11, 1),
        periodEnd: CalendarDate(2026, 11, 5),
        note: 'ORIGINAL_BEFORE_TX_FAIL',
      );
      await ctx.daily.upsertDailyRecord(
        DailyRecord(
          recordDate: CalendarDate(2026, 11, 2),
          painPresent: false,
          flowLevel: 4,
          moodLevel: 6,
        ),
        today: CalendarDate(2026, 11, 2),
      );

      // Inject a SQLite trigger that aborts mid-transaction on predictions insert.
      final db = ctx.vault.requireOpenDatabase();
      db.rawDb.execute(
        'CREATE TRIGGER fail_import_tx BEFORE INSERT ON predictions '
        "BEGIN SELECT RAISE(ABORT, 'Injected transaction failure'); END;",
      );

      try {
        await expectLater(
          () => ctx.backup.importJson(
            rawJson:
                '{"cycles":[{"period_start":"2026-12-01","period_end":"2026-12-05"}],'
                '"predictions":[{"predicted_date":"2026-12-29",'
                '"predicted_start_lower":"2026-12-27",'
                '"predicted_start_upper":"2026-12-31",'
                '"confidence":0.8,"model_version":"cold_start_1",'
                '"model_params_json":{}}],"daily_records":[]}',
            today: today,
          ),
          throwsA(isNot(isA<DomainError>())),
        );
      } finally {
        db.rawDb.execute('DROP TRIGGER IF EXISTS fail_import_tx;');
      }

      // Newly created snapshot was unlinked on tx failure.
      expect(await ctx.backup.listEncryptedSnapshots(), isEmpty);
      expect(snapshotsDir.listSync(), isEmpty);

      // Original DB data rolled back intact.
      final cycles = await ctx.cycles.listCyclesAscending();
      expect(cycles.length, equals(1));
      expect(cycles.single.note, equals('ORIGINAL_BEFORE_TX_FAIL'));
      expect((await ctx.daily.listDailyRecords()).length, equals(1));
    });
  });
}
