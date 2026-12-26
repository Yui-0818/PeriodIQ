// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/backup/encrypted_snapshot_store.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/data/db/encrypted_database.dart';
import 'package:periodiq/data/repositories/sqlite_row_mappers.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/algo/algo_stats.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/feature_requirement.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/statistical_prediction_engine.dart';
import 'package:periodiq/domain/algo/v2/contracts_v2.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/cycle_signal.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/entities/prediction.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/entities/weight_log.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/rules/csv_cycle_codec.dart';
import 'package:periodiq/domain/rules/import_anomaly_gate.dart';
import 'package:periodiq/domain/rules/import_body_gate.dart';
import 'package:periodiq/domain/rules/import_model_params_validator.dart';
import 'package:periodiq/domain/rules/prediction_actual_backfill.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:sqlite3/sqlite3.dart';

/// SQLite-backed implementation of [BackupRepository] providing v3-compatible
/// JSON/CSV export and single-transaction full-replacement import guarded by
/// 8 MiB UTF-8 byte gate, G1–G5 self-baseline anomaly gate, and AES-256-GCM
/// rolling-15 pre-import snapshots (`V4-I05`).
final class BackupService implements BackupRepository {
  static const int maxExportCycles = 1000;
  static const int maxExportPredictions = 1000;
  static const int maxExportDailyRecords = 2000;
  static const int _maxCreatedAtLength = 32;
  static const int _maxCycleNoteLength = 2000;

  final SqliteVaultRepository _vault;
  final EncryptedSnapshotStore? _snapshotStore;
  final CyclePredictionEngine _engine;
  final DateTime Function() _clock;

  BackupService({
    required this._vault,
    this._snapshotStore,
    CyclePredictionEngine? engine,
    DateTime Function()? clock,
  })  : _engine = engine ?? const StatisticalPredictionEngine(),
        _clock = clock ?? DateTime.now;

  @override
  Future<String> exportJson({required CalendarDate today}) async {
    final db = _vault.requireOpenDatabase();
    final raw = db.rawDb;

    final allCycles = _readAllCyclesAscSync(raw);
    final cyclesTotal = allCycles.length;
    final cyclesTruncated = cyclesTotal > maxExportCycles;
    final exportedCycles = cyclesTruncated
        ? allCycles.sublist(cyclesTotal - maxExportCycles)
        : allCycles;

    final allPreds = _readPredictionsChronologicalSync(raw);
    final predictionsTotal = allPreds.length;
    final predictionsTruncated = predictionsTotal > maxExportPredictions;
    final exportedPreds = predictionsTruncated
        ? allPreds.sublist(predictionsTotal - maxExportPredictions)
        : allPreds;

    final allDaily = _readAllDailyRecordsAscSync(raw);
    final dailyTotal = allDaily.length;
    final dailyTruncated = dailyTotal > maxExportDailyRecords;
    final exportedDaily = dailyTruncated
        ? allDaily.sublist(dailyTotal - maxExportDailyRecords)
        : allDaily;

    final modelParams = _readModelParamsMapSync(raw);
    final profilePrior = _readProfilePriorMapSync(raw);
    final weightLogs = _readAllWeightLogsAscSync(raw);
    final cycleSignals = _readAllCycleSignalsAscSync(raw);

    final payload = <String, Object?>{
      'schema_version': 2,
      'cycles': exportedCycles.map(_cycleToExportMap).toList(growable: false),
      'predictions':
          exportedPreds.map(_predictionToExportMap).toList(growable: false),
      'model_params': modelParams,
      'profile_prior': profilePrior,
      'weight_logs':
          weightLogs.map(_weightLogToExportMap).toList(growable: false),
      'cycle_signals':
          cycleSignals.map(_cycleSignalToExportMap).toList(growable: false),
      'app_settings': <String, Object?>{},
      'exported_at': today.toIso(),
      'cycles_total': cyclesTotal,
      'cycles_truncated': cyclesTruncated,
      'predictions_total': predictionsTotal,
      'predictions_truncated': predictionsTruncated,
      'daily_records':
          exportedDaily.map(_dailyRecordToExportMap).toList(growable: false),
      'daily_records_total': dailyTotal,
      'daily_records_truncated': dailyTruncated,
    };
    return jsonEncode(payload);
  }

  @override
  Future<String> exportCsv({required CalendarDate today}) async {
    final db = _vault.requireOpenDatabase();
    final raw = db.rawDb;
    final cycles = _readAllCyclesAscSync(raw);
    final dailyRecords = _readAllDailyRecordsAscSync(raw);
    return CsvCycleCodec.exportCycles(
      cycles: cycles,
      dailyRecords: dailyRecords,
      today: today,
    );
  }

  @override
  Future<BackupImportSummary> importJson({
    required String rawJson,
    required CalendarDate today,
    bool allowAnomalies = false,
  }) async {
    final db = _vault.requireOpenDatabase();
    final dek = _vault.requireActiveDekCopy();
    try {
      final rawBytes = Uint8List.fromList(utf8.encode(rawJson));
      final parsed = await VaultCryptoIsolate.parseImportPayloadInIsolate(
        rawBytes,
      );

      final cycleMaps = _requireMapList(parsed.cycles, 'cycles');
      final predMaps = _requireMapList(parsed.predictions, 'predictions');
      final dailyMaps = parsed.dailyRecords == null
          ? null
          : _requireMapList(parsed.dailyRecords!, 'daily_records');

      final effectiveAllowAnomalies = allowAnomalies || parsed.allowAnomalies;
      final anomalies = ImportAnomalyGate.evaluate(
        parsed.indexedCycleMaps,
        today: today,
      );
      if (anomalies.isNotEmpty && !effectiveAllowAnomalies) {
        throw DomainError(
          code: DomainErrorCode.dataAnomaly,
          message: 'Import data contains ${anomalies.length} anomaly warning(s).',
          field: 'cycles',
          details: anomalies,
        );
      }

      final nowUtc = PyMath.formatSqliteUtc(_clock());
      final validatedCycles = _validateImportedCycles(
        cycleMaps,
        today: today,
        fallbackCreatedAt: nowUtc,
      );
      final validatedPreds = _validateImportedPredictions(
        predMaps,
        fallbackCreatedAt: nowUtc,
      );
      final validatedDaily = dailyMaps == null
          ? null
          : _validateImportedDailyRecords(
              dailyMaps,
              today: today,
              fallbackTimestamp: nowUtc,
            );

      final v2Extras = _parseAndValidateV2Extras(
        rawJson,
        today: today,
        fallbackCreatedAt: nowUtc,
      );

      final snapshotStore = await _resolveSnapshotStore();
      final snapshotBytes = _buildPreImportSnapshotBytesSync(db.rawDb);
      final snapshot = await snapshotStore.createSnapshot(
        plaintextBytes: snapshotBytes,
        dek: dek,
      );

      try {
        _executeReplacementTransaction(
          db: db,
          cycles: validatedCycles,
          predictions: validatedPreds,
          dailyRecords: validatedDaily,
          replaceDailyRecords: validatedDaily != null,
          weightLogs: v2Extras.weightLogs,
          replaceWeightLogs: v2Extras.weightLogs != null,
          cycleSignals: v2Extras.cycleSignals,
          replaceCycleSignals: v2Extras.cycleSignals != null,
          profilePrior: v2Extras.profilePrior,
          hasProfilePrior: v2Extras.hasProfilePrior,
          today: today,
          nowUtc: nowUtc,
        );
      } catch (_) {
        try {
          await snapshotStore.deleteSnapshot(snapshot.snapshotId);
        } catch (_) {}
        rethrow;
      }

      return BackupImportSummary(
        cyclesCount: validatedCycles.length,
        predictionsCount: validatedPreds.length,
        dailyRecordsCount: validatedDaily?.length ?? 0,
        weightLogsCount: v2Extras.weightLogs?.length ?? 0,
        cycleSignalsCount: v2Extras.cycleSignals?.length ?? 0,
        snapshotId: snapshot.snapshotId,
      );
    } finally {
      VaultCryptoIsolate.zeroFill(dek);
    }
  }

  @override
  Future<BackupImportSummary> importCsv({
    required String rawCsv,
    required CalendarDate today,
    bool allowAnomalies = false,
  }) async {
    final db = _vault.requireOpenDatabase();
    final dek = _vault.requireActiveDekCopy();
    try {
      final rawBytes = Uint8List.fromList(utf8.encode(rawCsv));
      final parsed = await _parseCsvInIsolate(rawBytes);

      if (parsed.cycles.length > ImportBodyGate.maxImportCycles) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message:
              'cycles exceeds maximum import count '
              '(${ImportBodyGate.maxImportCycles}).',
          field: 'cycles',
        );
      }
      if (parsed.dailyRecords.length > ImportBodyGate.maxImportDailyRecords) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message:
              'daily_records exceeds maximum import count '
              '(${ImportBodyGate.maxImportDailyRecords}).',
          field: 'daily_records',
        );
      }

      final gateRows = <(int, Map<String, Object?>)>[
        for (var i = 0; i < parsed.cycles.length; i++)
          (
            i,
            <String, Object?>{
              'period_start': parsed.cycles[i].periodStart.toIso(),
              'period_end': parsed.cycles[i].periodEnd?.toIso(),
              'period_days': parsed.cycles[i].periodDays,
            },
          ),
      ];

      final anomalies = ImportAnomalyGate.evaluate(gateRows, today: today);
      if (anomalies.isNotEmpty && !allowAnomalies) {
        throw DomainError(
          code: DomainErrorCode.dataAnomaly,
          message: 'Import data contains ${anomalies.length} anomaly warning(s).',
          field: 'cycles',
          details: anomalies,
        );
      }

      final nowUtc = PyMath.formatSqliteUtc(_clock());
      final validatedCycles = <_ValidatedImportCycle>[];
      for (final cycle in parsed.cycles) {
        if (cycle.periodStart > today) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'Cycle ${cycle.periodStart.toIso()} period_start cannot be '
                'after today (${today.toIso()}).',
            field: 'period_start',
          );
        }
        if (cycle.periodEnd != null && cycle.periodEnd! > today) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'Cycle ${cycle.periodStart.toIso()} period_end '
                '(${cycle.periodEnd!.toIso()}) cannot be after today '
                '(${today.toIso()}).',
            field: 'period_end',
          );
        }
        validatedCycles.add(
          _ValidatedImportCycle(
            periodStart: cycle.periodStart,
            periodEnd: cycle.periodEnd,
            disruptorFlags: 0,
            note: null,
            createdAtUtc: nowUtc,
          ),
        );
      }

      final snapshotStore = await _resolveSnapshotStore();
      final snapshotBytes = _buildPreImportSnapshotBytesSync(db.rawDb);
      final snapshot = await snapshotStore.createSnapshot(
        plaintextBytes: snapshotBytes,
        dek: dek,
      );

      try {
        _executeReplacementTransaction(
          db: db,
          cycles: validatedCycles,
          predictions: const <_ValidatedImportPrediction>[],
          dailyRecords: null,
          replaceDailyRecords: false,
          today: today,
          nowUtc: nowUtc,
        );
      } catch (_) {
        try {
          await snapshotStore.deleteSnapshot(snapshot.snapshotId);
        } catch (_) {}
        rethrow;
      }

      return BackupImportSummary(
        cyclesCount: validatedCycles.length,
        predictionsCount: 0,
        dailyRecordsCount: 0,
        snapshotId: snapshot.snapshotId,
      );
    } finally {
      VaultCryptoIsolate.zeroFill(dek);
    }
  }

  @override
  Future<List<BackupSnapshotInfo>> listEncryptedSnapshots() async {
    final store = await _resolveSnapshotStore();
    return store.listSnapshots();
  }

  Future<EncryptedSnapshotStore> _resolveSnapshotStore() async {
    if (_snapshotStore != null) {
      return _snapshotStore;
    }
    final locations = await _vault.storagePaths.resolve();
    return EncryptedSnapshotStore(
      snapshotsDirPath: locations.snapshotsDirPath,
      clock: _clock,
    );
  }

  static Future<CsvCycleImportResult> _parseCsvInIsolate(Uint8List rawBytes) {
    final bytesCopy = Uint8List.fromList(rawBytes);
    return Isolate.run<CsvCycleImportResult>(() {
      if (bytesCopy.length > ImportBodyGate.maxImportBytes) {
        throw const DomainError(
          code: DomainErrorCode.importTooLarge,
          message: 'Import payload exceeds the 8 MiB size limit.',
          field: 'body',
        );
      }
      final text = utf8.decode(bytesCopy, allowMalformed: true);
      if (text.contains('\uFFFD')) {
        throw const DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Import text contains U+FFFD replacement characters; save as UTF-8.',
          field: 'body',
        );
      }
      return CsvCycleCodec.parse(text);
    });
  }

  Uint8List _buildPreImportSnapshotBytesSync(Database raw) {
    final cycles = _readAllCyclesAscSync(raw);
    final predictions = _readPredictionsChronologicalSync(raw);
    final dailyRecords = _readAllDailyRecordsAscSync(raw);
    final weightLogs = _readAllWeightLogsAscSync(raw);
    final cycleSignals = _readAllCycleSignalsAscSync(raw);
    final profilePrior = _readProfilePriorMapSync(raw);

    // Exclude daily_journal and strip mood_tags from daily_records (V4-I05).
    final payload = <String, Object?>{
      'snapshot_kind': 'pre-import',
      'schema_version': 2,
      'created_at': _clock().toUtc().toIso8601String(),
      'counts': <String, int>{
        'cycles': cycles.length,
        'predictions': predictions.length,
        'daily_records': dailyRecords.length,
        'weight_logs': weightLogs.length,
        'cycle_signals': cycleSignals.length,
      },
      'cycles': cycles.map(_cycleToExportMap).toList(growable: false),
      'predictions':
          predictions.map(_predictionToExportMap).toList(growable: false),
      'daily_records':
          dailyRecords.map(_dailyRecordToExportMap).toList(growable: false),
      'profile_prior': profilePrior,
      'weight_logs':
          weightLogs.map(_weightLogToExportMap).toList(growable: false),
      'cycle_signals':
          cycleSignals.map(_cycleSignalToExportMap).toList(growable: false),
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(payload)));
  }

  void _executeReplacementTransaction({
    required EncryptedDatabase db,
    required List<_ValidatedImportCycle> cycles,
    required List<_ValidatedImportPrediction> predictions,
    required List<_ValidatedImportDailyRecord>? dailyRecords,
    required bool replaceDailyRecords,
    List<WeightLog>? weightLogs,
    bool replaceWeightLogs = false,
    List<CycleSignal>? cycleSignals,
    bool replaceCycleSignals = false,
    _ValidatedProfilePrior? profilePrior,
    bool hasProfilePrior = false,
    required CalendarDate today,
    required String nowUtc,
  }) {
    db.runInTransaction((Database raw) {
      raw.execute('DELETE FROM cycles;');
      raw.execute('DELETE FROM predictions;');

      for (final cycle in cycles) {
        raw.execute(
          'INSERT INTO cycles (period_start, period_end, disruptor_flags, note, created_at) '
          'VALUES (?, ?, ?, ?, ?);',
          <Object?>[
            cycle.periodStart.toIso(),
            cycle.periodEnd?.toIso(),
            cycle.disruptorFlags,
            cycle.note,
            cycle.createdAtUtc,
          ],
        );
      }

      for (final pred in predictions) {
        raw.execute(
          'INSERT INTO predictions '
          '(predicted_date, predicted_start_lower, predicted_start_upper, '
          'confidence, model_version, model_params_json, actual_date, '
          'error_days, created_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);',
          <Object?>[
            pred.predictedDate.toIso(),
            pred.predictedStartLower.toIso(),
            pred.predictedStartUpper.toIso(),
            pred.confidence,
            pred.modelVersion,
            pred.modelParamsJson,
            pred.actualDate?.toIso(),
            pred.errorDays,
            pred.createdAtUtc,
          ],
        );
      }

      if (replaceDailyRecords && dailyRecords != null) {
        raw.execute('DELETE FROM daily_records;');
        for (final record in dailyRecords) {
          raw.execute(
            'INSERT INTO daily_records '
            '(record_date, pain_present, pain_level, flow_level, mood_level, '
            'mood_tags, created_at, updated_at) '
            "VALUES (?, ?, ?, ?, ?, '[]', ?, ?) "
            'ON CONFLICT(record_date) DO UPDATE SET '
            'pain_present = excluded.pain_present, '
            'pain_level = excluded.pain_level, '
            'flow_level = excluded.flow_level, '
            'mood_level = excluded.mood_level, '
            "mood_tags = '[]', "
            'created_at = excluded.created_at, '
            'updated_at = excluded.updated_at;',
            <Object?>[
              record.recordDate.toIso(),
              record.painPresent ? 1 : 0,
              record.painLevel,
              record.flowLevel,
              record.moodLevel,
              record.createdAtUtc,
              record.updatedAtUtc,
            ],
          );
        }
      }

      if (replaceWeightLogs && weightLogs != null) {
        raw.execute('DELETE FROM weight_logs;');
        for (final w in weightLogs) {
          raw.execute(
            'INSERT INTO weight_logs (recorded_date, weight_kg, created_at) '
            'VALUES (?, ?, ?) '
            'ON CONFLICT(recorded_date) DO UPDATE SET '
            'weight_kg = excluded.weight_kg, created_at = excluded.created_at;',
            <Object?>[
              w.recordedDate.toIso(),
              w.weightKg,
              w.createdAtUtc ?? nowUtc,
            ],
          );
        }
      }

      if (replaceCycleSignals && cycleSignals != null) {
        raw.execute('DELETE FROM cycle_signals;');
        for (final s in cycleSignals) {
          raw.execute(
            'INSERT INTO cycle_signals '
            '(recorded_date, signal_type, value_num, value_text, sqi, accepted, created_at) '
            'VALUES (?, ?, ?, ?, ?, ?, ?) '
            'ON CONFLICT(recorded_date, signal_type) DO UPDATE SET '
            'value_num = excluded.value_num, '
            'value_text = excluded.value_text, '
            'sqi = excluded.sqi, '
            'accepted = excluded.accepted, '
            'created_at = excluded.created_at;',
            <Object?>[
              s.recordedDate.toIso(),
              s.signalType,
              s.valueNum,
              s.valueText,
              s.sqi,
              s.accepted ? 1 : 0,
              s.createdAtUtc ?? nowUtc,
            ],
          );
        }
      }

      if (hasProfilePrior && profilePrior != null) {
        raw.execute(
          'UPDATE profile SET typical_cycle_days = ?, self_regularity = ?, '
          'updated_at = ? WHERE id = 1;',
          <Object?>[
            profilePrior.typicalCycleDays,
            profilePrior.selfRegularity,
            nowUtc,
          ],
        );
      }

      // Recompute derived cycle fields & heal model_params cache in the same tx.
      final allInsertedCycles = _readAllCyclesAscSync(raw);
      final derived = CycleDerivedCalculator.deriveAll(allInsertedCycles);
      for (final c in derived) {
        raw.execute(
          'UPDATE cycles SET cycle_length = ?, period_days = ?, is_anomalous = ? '
          'WHERE id = ?;',
          <Object?>[
            c.cycleLength,
            c.periodDays,
            c.isAnomalous ? 1 : 0,
            c.id,
          ],
        );
      }

      final legalLengths = CycleDerivedCalculator.legalLengthsFrom(derived);
      if (legalLengths.isEmpty) {
        SqliteRowMappers.resetModelParamsToDefault(raw, nowUtc);
      } else {
        final prevEma = AlgoStats.replayEma(legalLengths, excludeLast: true);
        final core = AlgoStats.predictCore(legalLengths, prevEma);
        SqliteRowMappers.upsertModelParamsFromCore(raw, core, nowUtc);
      }

      // Deterministic actual backfill preserving existing imported actual_date.
      _applyBackfillPreserveExistingSync(raw, derived);

      // Regenerate current prediction if no unverified prediction remains.
      final unverified = raw.select(
        'SELECT 1 FROM predictions WHERE actual_date IS NULL LIMIT 1;',
      );
      if (unverified.isEmpty && derived.isNotEmpty) {
        final features = _engine.requiredFeatures;
        VaultProfile? profile;
        if (features.contains(FeatureRequirement.profile)) {
          final pRows = raw.select('SELECT * FROM profile WHERE id = 1;');
          if (pRows.isNotEmpty) {
            profile = SqliteRowMappers.profileFromRow(pRows.first);
          }
        }
        final context = PredictionContext(
          referenceDate: today,
          cycles: derived,
          profile: profile,
          weightLogs: features.contains(FeatureRequirement.weightLogs)
              ? _readAllWeightLogsAscSync(raw)
              : null,
          cycleSignals: features.contains(FeatureRequirement.cycleSignals)
              ? _readAllCycleSignalsAscSync(raw)
              : null,
        ).asOfReferenceDate();
        final result = _engine.predict(context);
        if (result != null) {
          SqliteRowMappers.insertPrediction(
            raw,
            result: result,
            createdAtUtc: nowUtc,
          );
        }
      }
    });
  }

  static void _applyBackfillPreserveExistingSync(
    Database raw,
    List<Cycle> cycles,
  ) {
    if (cycles.isEmpty) {
      return;
    }
    final predRows = raw.select(
      'SELECT * FROM predictions ORDER BY created_at ASC, predicted_date ASC, id ASC;',
    );
    final predictions =
        predRows.map(SqliteRowMappers.predictionFromRow).toList(growable: false);

    final cycleInputs = cycles
        .map(
          (Cycle c) => BackfillCycleRow(
            periodStart: c.periodStart,
            createdAtUtc: c.createdAtUtc,
          ),
        )
        .toList(growable: false);
    final predInputs = predictions
        .where((Prediction p) => p.id != null)
        .map(
          (Prediction p) => BackfillPredictionRow(
            id: p.id!,
            predictedDate: p.predictedDate,
            actualDate: p.actualDate,
            errorDays: p.errorDays,
            createdAtUtc: p.createdAtUtc,
          ),
        )
        .toList(growable: false);

    final updates = PredictionActualBackfill.plan(
      cycles: cycleInputs,
      predictions: predInputs,
      preserveExisting: true,
    );
    for (final u in updates) {
      raw.execute(
        'UPDATE predictions SET actual_date = ?, error_days = ? WHERE id = ?;',
        <Object?>[u.actualDate.toIso(), u.errorDays, u.predictionId],
      );
    }
  }

  static List<Map<String, Object?>> _requireMapList(
    List<Object?> raw,
    String field,
  ) {
    final out = <Map<String, Object?>>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map<String, Object?>) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message: '$field[$i] must be a JSON object.',
          field: field,
        );
      }
      out.add(item);
    }
    return out;
  }

  static List<_ValidatedImportCycle> _validateImportedCycles(
    List<Map<String, Object?>> rows, {
    required CalendarDate today,
    required String fallbackCreatedAt,
  }) {
    final out = <_ValidatedImportCycle>[];
    for (final row in rows) {
      final start = _requireImportDate(
        row['period_start'],
        'cycles[].period_start',
      );
      final end = _optionalImportDate(
        row['period_end'],
        'cycles[].period_end',
      );
      if (start > today) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Cycle ${start.toIso()} period_start cannot be after today '
              '(${today.toIso()}).',
          field: 'period_start',
        );
      }
      if (end != null && end > today) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Cycle ${start.toIso()} period_end (${end.toIso()}) cannot be '
              'after today (${today.toIso()}).',
          field: 'period_end',
        );
      }
      if (end != null && end < start) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Cycle ${start.toIso()} period_end (${end.toIso()}) precedes '
              'period_start.',
          field: 'period_end',
        );
      }

      final rawLen = row['cycle_length'];
      if (rawLen != null && (rawLen is! num || !rawLen.isFinite)) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Cycle ${start.toIso()} cycle_length must be a finite number.',
          field: 'cycle_length',
        );
      }

      final rawAnom = row['is_anomalous'];
      if (rawAnom != null &&
          rawAnom is! bool &&
          !(rawAnom is int && (rawAnom == 0 || rawAnom == 1))) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Cycle ${start.toIso()} is_anomalous must be a boolean or 0/1.',
          field: 'is_anomalous',
        );
      }

      final rawNote = row['note'];
      final String? note;
      if (rawNote == null) {
        note = null;
      } else if (rawNote is String) {
        if (PyMath.unicodeCodePointLength(rawNote) > _maxCycleNoteLength) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'Cycle ${start.toIso()} note exceeds $_maxCycleNoteLength '
                'characters.',
            field: 'note',
          );
        }
        note = rawNote;
      } else {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message: 'Cycle ${start.toIso()} note must be a string or null.',
          field: 'note',
        );
      }

      final createdAt = _validateCreatedAt(
        row['created_at'],
        fallbackCreatedAt,
        'Cycle ${start.toIso()}',
      );

      final rawDisruptor = row['disruptor_flags'];
      final int disruptorFlags;
      if (rawDisruptor == null) {
        disruptorFlags = 0;
      } else if (rawDisruptor is int &&
          rawDisruptor >= 0 &&
          rawDisruptor <= kDisruptorAllValidMask) {
        disruptorFlags = rawDisruptor;
      } else {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Cycle ${start.toIso()} disruptor_flags must be an integer in '
              '0..$kDisruptorAllValidMask.',
          field: 'disruptor_flags',
        );
      }

      out.add(
        _ValidatedImportCycle(
          periodStart: start,
          periodEnd: end,
          disruptorFlags: disruptorFlags,
          note: note,
          createdAtUtc: createdAt,
        ),
      );
    }
    return out;
  }

  static List<_ValidatedImportPrediction> _validateImportedPredictions(
    List<Map<String, Object?>> rows, {
    required String fallbackCreatedAt,
  }) {
    final out = <_ValidatedImportPrediction>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final predicted = _requireImportDate(
        row['predicted_date'],
        'predictions[].predicted_date',
      );
      final lower = _requireImportDate(
        row['predicted_start_lower'],
        'predictions[].predicted_start_lower',
      );
      final upper = _requireImportDate(
        row['predicted_start_upper'],
        'predictions[].predicted_start_upper',
      );
      if (lower > predicted || predicted > upper) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Prediction ${predicted.toIso()} has inverted prediction window.',
          field: 'predicted_date',
        );
      }

      final conf = row['confidence'];
      if (conf is! num || !conf.isFinite || conf < 0.0 || conf > 1.0) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message:
              'Prediction ${predicted.toIso()} confidence must be in [0, 1].',
          field: 'confidence',
        );
      }

      final modelVersion = ImportModelParamsValidator.validateModelVersion(
        row,
        predicted,
      );
      final modelParamsJson = ImportModelParamsValidator.normalize(
        row['model_params_json'],
        predicted,
      );
      final actual = _optionalImportDate(
        row['actual_date'],
        'predictions[].actual_date',
      );
      final rawErr = row['error_days'];
      final int? errorDays = rawErr is int ? rawErr : null;
      final createdAt = _validateCreatedAt(
        row['created_at'],
        fallbackCreatedAt,
        'Prediction ${predicted.toIso()}',
      );

      out.add(
        _ValidatedImportPrediction(
          originalOrder: i,
          predictedDate: predicted,
          predictedStartLower: lower,
          predictedStartUpper: upper,
          confidence: conf.toDouble(),
          modelVersion: modelVersion,
          modelParamsJson: modelParamsJson,
          actualDate: actual,
          errorDays: errorDays,
          createdAtUtc: createdAt,
        ),
      );
    }

    out.sort((_ValidatedImportPrediction a, _ValidatedImportPrediction b) {
      final predCmp = a.predictedDate.compareTo(b.predictedDate);
      if (predCmp != 0) return predCmp;
      final createdCmp = a.createdAtUtc.compareTo(b.createdAtUtc);
      if (createdCmp != 0) return createdCmp;
      return a.originalOrder.compareTo(b.originalOrder);
    });
    return out;
  }

  static List<_ValidatedImportDailyRecord> _validateImportedDailyRecords(
    List<Map<String, Object?>> rows, {
    required CalendarDate today,
    required String fallbackTimestamp,
  }) {
    final out = <_ValidatedImportDailyRecord>[];
    for (final row in rows) {
      final recordDate = _requireImportDate(
        row['record_date'],
        'daily_records[].record_date',
      );
      if (recordDate > today) {
        throw DomainError(
          code: DomainErrorCode.invalidDaily,
          message:
              'Daily record ${recordDate.toIso()} cannot be after today '
              '(${today.toIso()}).',
          field: 'record_date',
        );
      }

      final rawPainPresent = row['pain_present'];
      final bool painPresent;
      if (rawPainPresent is bool) {
        painPresent = rawPainPresent;
      } else if (rawPainPresent is int &&
          (rawPainPresent == 0 || rawPainPresent == 1)) {
        painPresent = rawPainPresent == 1;
      } else {
        throw DomainError(
          code: DomainErrorCode.invalidDaily,
          message:
              'Daily record ${recordDate.toIso()} pain_present must be bool or 0/1.',
          field: 'pain_present',
        );
      }

      final painLevel = _parseDailyLevel(
        row['pain_level'],
        'pain_level',
        recordDate,
        required: false,
      );
      if (painPresent && painLevel == null) {
        throw DomainError(
          code: DomainErrorCode.invalidDaily,
          message:
              'Daily record ${recordDate.toIso()} requires pain_level (1..10) '
              'when pain_present is true.',
          field: 'pain_level',
        );
      }
      if (!painPresent && painLevel != null) {
        throw DomainError(
          code: DomainErrorCode.invalidDaily,
          message:
              'Daily record ${recordDate.toIso()} pain_level must be null when '
              'pain_present is false.',
          field: 'pain_level',
        );
      }

      final flowLevel = _parseDailyLevel(
        row['flow_level'],
        'flow_level',
        recordDate,
        required: true,
      )!;
      final moodLevel = _parseDailyLevel(
        row['mood_level'],
        'mood_level',
        recordDate,
        required: true,
      )!;

      final createdAt = _validateCreatedAt(
        row['created_at'],
        fallbackTimestamp,
        'Daily record ${recordDate.toIso()}',
      );
      final updatedAt = _validateCreatedAt(
        row['updated_at'],
        fallbackTimestamp,
        'Daily record ${recordDate.toIso()}',
      );

      out.add(
        _ValidatedImportDailyRecord(
          recordDate: recordDate,
          painPresent: painPresent,
          painLevel: painLevel,
          flowLevel: flowLevel,
          moodLevel: moodLevel,
          createdAtUtc: createdAt,
          updatedAtUtc: updatedAt,
        ),
      );
    }
    return out;
  }

  static CalendarDate _requireImportDate(Object? raw, String field) {
    final parsed = PyMath.parseDateFromIsoFormat(raw);
    if (parsed == null) {
      throw DomainError(
        code: DomainErrorCode.invalidImport,
        message: '$field is missing or not a valid ISO date.',
        field: field,
      );
    }
    return parsed;
  }

  static CalendarDate? _optionalImportDate(Object? raw, String field) {
    if (raw == null) {
      return null;
    }
    final parsed = PyMath.parseDateFromIsoFormat(raw);
    if (parsed == null) {
      throw DomainError(
        code: DomainErrorCode.invalidImport,
        message: '$field is not a valid ISO date.',
        field: field,
      );
    }
    return parsed;
  }

  static int? _parseDailyLevel(
    Object? raw,
    String field,
    CalendarDate recordDate, {
    required bool required,
  }) {
    if (raw == null) {
      if (required) {
        throw DomainError(
          code: DomainErrorCode.invalidDaily,
          message:
              'Daily record ${recordDate.toIso()} $field is required (1..10).',
          field: field,
        );
      }
      return null;
    }
    if (raw is! int || raw < 1 || raw > 10) {
      throw DomainError(
        code: DomainErrorCode.invalidDaily,
        message:
            'Daily record ${recordDate.toIso()} $field must be an integer in 1..10.',
        field: field,
      );
    }
    return raw;
  }

  static String _validateCreatedAt(
    Object? raw,
    String fallback,
    String subject,
  ) {
    if (raw is! String || raw.isEmpty) {
      return fallback;
    }
    if (raw.length > _maxCreatedAtLength) {
      throw DomainError(
        code: DomainErrorCode.invalidImport,
        message: '$subject created_at exceeds $_maxCreatedAtLength characters.',
        field: 'created_at',
      );
    }
    for (var i = 0; i < raw.length; i++) {
      final code = raw.codeUnitAt(i);
      if (code < 0x20 || code == 0x7f) {
        throw DomainError(
          code: DomainErrorCode.invalidImport,
          message: '$subject created_at contains invalid control characters.',
          field: 'created_at',
        );
      }
    }
    return raw;
  }

  static List<Cycle> _readAllCyclesAscSync(Database raw) {
    final rows = raw.select(
      'SELECT * FROM cycles ORDER BY period_start ASC, id ASC;',
    );
    return rows.map(SqliteRowMappers.cycleFromRow).toList(growable: false);
  }

  static List<Prediction> _readPredictionsChronologicalSync(Database raw) {
    final rows = raw.select(
      'SELECT * FROM predictions '
      'ORDER BY predicted_date ASC, created_at ASC, id ASC;',
    );
    return rows.map(SqliteRowMappers.predictionFromRow).toList(growable: false);
  }

  static List<DailyRecord> _readAllDailyRecordsAscSync(Database raw) {
    final rows = raw.select(
      'SELECT * FROM daily_records ORDER BY record_date ASC;',
    );
    return rows
        .map(SqliteRowMappers.dailyRecordFromRow)
        .toList(growable: false);
  }

  static Map<String, Object?> _readModelParamsMapSync(Database raw) {
    final rows = raw.select('SELECT * FROM model_params WHERE id = 1;');
    if (rows.isEmpty) {
      return <String, Object?>{};
    }
    final row = rows.first;
    return <String, Object?>{
      'mean_cycle': (row['mean_cycle'] as num).toDouble(),
      'std_cycle': (row['std_cycle'] as num).toDouble(),
      'n_records': (row['n_records'] as num).toInt(),
      'ema_cycle': (row['ema_cycle'] as num).toDouble(),
      'prior_mean': (row['prior_mean'] as num).toDouble(),
      'prior_std': (row['prior_std'] as num).toDouble(),
      'prior_weight': (row['prior_weight'] as num).toDouble(),
      'updated_at': row['updated_at'] as String?,
    };
  }

  static Map<String, Object?> _cycleToExportMap(Cycle cycle) =>
      <String, Object?>{
        'id': cycle.id,
        'period_start': cycle.periodStart.toIso(),
        'period_end': cycle.periodEnd?.toIso(),
        'cycle_length': cycle.cycleLength,
        'period_days': cycle.periodDays,
        'disruptor_flags': cycle.disruptorFlags,
        'note': cycle.note,
        'is_anomalous': cycle.isAnomalous ? 1 : 0,
        'created_at': cycle.createdAtUtc,
      };

  static Map<String, Object?> _weightLogToExportMap(WeightLog log) =>
      <String, Object?>{
        'recorded_date': log.recordedDate.toIso(),
        'weight_kg': log.weightKg,
        'created_at': log.createdAtUtc,
      };

  static Map<String, Object?> _cycleSignalToExportMap(CycleSignal signal) =>
      <String, Object?>{
        'recorded_date': signal.recordedDate.toIso(),
        'signal_type': signal.signalType,
        'value_num': signal.valueNum,
        'value_text': signal.valueText,
        'sqi': signal.sqi,
        'accepted': signal.accepted,
        'created_at': signal.createdAtUtc,
      };

  static List<WeightLog> _readAllWeightLogsAscSync(Database raw) {
    final rows = raw.select(
      'SELECT * FROM weight_logs ORDER BY recorded_date ASC;',
    );
    return rows.map(SqliteRowMappers.weightLogFromRow).toList(growable: false);
  }

  static List<CycleSignal> _readAllCycleSignalsAscSync(Database raw) {
    final rows = raw.select(
      'SELECT * FROM cycle_signals ORDER BY recorded_date ASC, signal_type ASC;',
    );
    return rows
        .map(SqliteRowMappers.cycleSignalFromRow)
        .toList(growable: false);
  }

  static Map<String, Object?> _readProfilePriorMapSync(Database raw) {
    final rows = raw.select(
      'SELECT typical_cycle_days, self_regularity FROM profile WHERE id = 1;',
    );
    if (rows.isEmpty) {
      return <String, Object?>{
        'typical_cycle_days': null,
        'self_regularity': null,
      };
    }
    final row = rows.first;
    final rawTyp = row['typical_cycle_days'];
    return <String, Object?>{
      'typical_cycle_days': rawTyp is num ? rawTyp.toDouble() : null,
      'self_regularity': row['self_regularity'] as String?,
    };
  }

  static _ParsedV2Extras _parseAndValidateV2Extras(
    String rawJson, {
    required CalendarDate today,
    required String fallbackCreatedAt,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, Object?>) {
      return const _ParsedV2Extras();
    }

    List<WeightLog>? weightLogs;
    if (decoded.containsKey('weight_logs')) {
      final rawWeights = decoded['weight_logs'];
      if (rawWeights is! List<Object?>) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'weight_logs must be a list.',
          field: 'weight_logs',
        );
      }
      final parsed = <WeightLog>[];
      for (final item in rawWeights) {
        if (item is! Map<String, Object?>) {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'Each weight_logs entry must be an object.',
            field: 'weight_logs',
          );
        }
        final date = _requireImportDate(
          item['recorded_date'],
          'weight_logs[].recorded_date',
        );
        if (date > today) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'WeightLog ${date.toIso()} recorded_date cannot be after today '
                '(${today.toIso()}).',
            field: 'weight_logs',
          );
        }
        final rawKg = item['weight_kg'];
        if (rawKg is! num ||
            !rawKg.isFinite ||
            rawKg < WeightLog.minWeightKg ||
            rawKg > WeightLog.maxWeightKg) {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'weight_logs[].weight_kg must be in [25.0, 250.0].',
            field: 'weight_logs',
          );
        }
        final createdAt = _validateCreatedAt(
          item['created_at'],
          fallbackCreatedAt,
          'WeightLog ${date.toIso()}',
        );
        parsed.add(
          WeightLog(
            recordedDate: date,
            weightKg: rawKg.toDouble(),
            createdAtUtc: createdAt,
          ),
        );
      }
      weightLogs = parsed;
    }

    List<CycleSignal>? cycleSignals;
    if (decoded.containsKey('cycle_signals')) {
      final rawSignals = decoded['cycle_signals'];
      if (rawSignals is! List<Object?>) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'cycle_signals must be a list.',
          field: 'cycle_signals',
        );
      }
      final parsed = <CycleSignal>[];
      for (final item in rawSignals) {
        if (item is! Map<String, Object?>) {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'Each cycle_signals entry must be an object.',
            field: 'cycle_signals',
          );
        }
        final date = _requireImportDate(
          item['recorded_date'],
          'cycle_signals[].recorded_date',
        );
        if (date > today) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'CycleSignal ${date.toIso()} recorded_date cannot be after today '
                '(${today.toIso()}).',
            field: 'cycle_signals',
          );
        }
        final signalType = item['signal_type'];
        if (signalType is! String ||
            !CycleSignal.allowedSignalTypes.contains(signalType)) {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'Invalid cycle_signals[].signal_type.',
            field: 'cycle_signals',
          );
        }
        final rawNum = item['value_num'];
        final double? valueNum =
            rawNum == null ? null : (rawNum is num ? rawNum.toDouble() : null);
        if (rawNum != null && (valueNum == null || !valueNum.isFinite)) {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'cycle_signals[].value_num must be finite number or null.',
            field: 'cycle_signals',
          );
        }
        final rawText = item['value_text'];
        if (rawText != null && rawText is! String) {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'cycle_signals[].value_text must be a string or null.',
            field: 'cycle_signals',
          );
        }
        final rawSqi = item['sqi'];
        final double? sqi =
            rawSqi == null ? null : (rawSqi is num ? rawSqi.toDouble() : null);
        if (rawSqi != null && (sqi == null || !sqi.isFinite)) {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'cycle_signals[].sqi must be a finite number or null.',
            field: 'cycle_signals',
          );
        }
        final rawAccepted = item['accepted'];
        final bool accepted;
        if (rawAccepted == null) {
          accepted = true;
        } else if (rawAccepted is bool) {
          accepted = rawAccepted;
        } else if (rawAccepted is int && (rawAccepted == 0 || rawAccepted == 1)) {
          accepted = rawAccepted == 1;
        } else {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'cycle_signals[].accepted must be boolean or 0/1.',
            field: 'cycle_signals',
          );
        }
        final createdAt = _validateCreatedAt(
          item['created_at'],
          fallbackCreatedAt,
          'CycleSignal ${date.toIso()}',
        );
        try {
          parsed.add(
            CycleSignal(
              recordedDate: date,
              signalType: signalType,
              valueNum: valueNum,
              valueText: rawText as String?,
              sqi: sqi,
              accepted: accepted,
              createdAtUtc: createdAt,
            ),
          );
        } on ArgumentError catch (e) {
          throw DomainError(
            code: DomainErrorCode.invalidImport,
            message: e.message?.toString() ?? 'Invalid cycle_signal entry.',
            field: 'cycle_signals',
          );
        }
      }
      cycleSignals = parsed;
    }

    bool hasProfilePrior = false;
    _ValidatedProfilePrior? profilePrior;
    if (decoded.containsKey('profile_prior') && decoded['profile_prior'] != null) {
      final rawPrior = decoded['profile_prior'];
      if (rawPrior is! Map<String, Object?>) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'profile_prior must be an object or null.',
          field: 'profile_prior',
        );
      }
      final rawTyp = rawPrior['typical_cycle_days'];
      double? typicalDays;
      if (rawTyp != null) {
        if (rawTyp is! num ||
            !rawTyp.isFinite ||
            rawTyp < VaultProfile.minTypicalCycleDays ||
            rawTyp > VaultProfile.maxTypicalCycleDays) {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'profile_prior.typical_cycle_days must be in [18, 60].',
            field: 'profile_prior',
          );
        }
        typicalDays = rawTyp.toDouble();
      }
      final rawReg = rawPrior['self_regularity'];
      String? selfReg;
      if (rawReg != null) {
        if (rawReg is! String ||
            !VaultProfile.allowedRegularities.contains(rawReg)) {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message: 'Invalid profile_prior.self_regularity.',
            field: 'profile_prior',
          );
        }
        selfReg = rawReg;
      }
      hasProfilePrior = true;
      profilePrior = _ValidatedProfilePrior(
        typicalCycleDays: typicalDays,
        selfRegularity: selfReg,
      );
    }

    return _ParsedV2Extras(
      weightLogs: weightLogs,
      cycleSignals: cycleSignals,
      hasProfilePrior: hasProfilePrior,
      profilePrior: profilePrior,
    );
  }

  static Map<String, Object?> _predictionToExportMap(Prediction pred) =>
      <String, Object?>{
        'id': pred.id,
        'predicted_date': pred.predictedDate.toIso(),
        'predicted_start_lower': pred.predictedStartLower.toIso(),
        'predicted_start_upper': pred.predictedStartUpper.toIso(),
        'confidence': pred.confidence,
        'model_version': pred.modelVersion,
        'model_params_json': pred.modelParamsJson,
        'actual_date': pred.actualDate?.toIso(),
        'error_days': pred.errorDays,
        'created_at': pred.createdAtUtc,
      };

  // Intentionally omits `mood_tags` and any journal text (V4-I05).
  static Map<String, Object?> _dailyRecordToExportMap(DailyRecord record) =>
      <String, Object?>{
        'record_date': record.recordDate.toIso(),
        'pain_present': record.painPresent,
        'pain_level': record.painLevel,
        'flow_level': record.flowLevel,
        'mood_level': record.moodLevel,
        'created_at': record.createdAtUtc,
        'updated_at': record.updatedAtUtc,
      };
}

final class _ValidatedImportCycle {
  final CalendarDate periodStart;
  final CalendarDate? periodEnd;
  final int disruptorFlags;
  final String? note;
  final String createdAtUtc;

  const _ValidatedImportCycle({
    required this.periodStart,
    required this.periodEnd,
    this.disruptorFlags = 0,
    required this.note,
    required this.createdAtUtc,
  });
}

final class _ValidatedProfilePrior {
  final double? typicalCycleDays;
  final String? selfRegularity;

  const _ValidatedProfilePrior({
    this.typicalCycleDays,
    this.selfRegularity,
  });
}

final class _ParsedV2Extras {
  final List<WeightLog>? weightLogs;
  final List<CycleSignal>? cycleSignals;
  final bool hasProfilePrior;
  final _ValidatedProfilePrior? profilePrior;

  const _ParsedV2Extras({
    this.weightLogs,
    this.cycleSignals,
    this.hasProfilePrior = false,
    this.profilePrior,
  });
}

final class _ValidatedImportPrediction {
  final int originalOrder;
  final CalendarDate predictedDate;
  final CalendarDate predictedStartLower;
  final CalendarDate predictedStartUpper;
  final double confidence;
  final String modelVersion;
  final String modelParamsJson;
  final CalendarDate? actualDate;
  final int? errorDays;
  final String createdAtUtc;

  const _ValidatedImportPrediction({
    required this.originalOrder,
    required this.predictedDate,
    required this.predictedStartLower,
    required this.predictedStartUpper,
    required this.confidence,
    required this.modelVersion,
    required this.modelParamsJson,
    required this.actualDate,
    required this.errorDays,
    required this.createdAtUtc,
  });
}

final class _ValidatedImportDailyRecord {
  final CalendarDate recordDate;
  final bool painPresent;
  final int? painLevel;
  final int flowLevel;
  final int moodLevel;
  final String createdAtUtc;
  final String updatedAtUtc;

  const _ValidatedImportDailyRecord({
    required this.recordDate,
    required this.painPresent,
    required this.painLevel,
    required this.flowLevel,
    required this.moodLevel,
    required this.createdAtUtc,
    required this.updatedAtUtc,
  });
}
