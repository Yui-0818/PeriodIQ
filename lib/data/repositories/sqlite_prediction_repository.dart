// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/repositories/sqlite_row_mappers.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:periodiq/domain/algo/algo_stats.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/feature_requirement.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/cycle_signal.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/entities/ovulation_window.dart';
import 'package:periodiq/domain/entities/prediction.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/entities/weight_log.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:sqlite3/sqlite3.dart';

/// Result returned by [SqlitePredictionRepository.getFreshPrediction].
final class FreshPredictionResult {
  final Cycle? latestCycle;
  final Prediction? latestPrediction;
  final bool isCorrected;
  final CalendarDate? correctedFrom;

  const FreshPredictionResult({
    required this.latestCycle,
    required this.latestPrediction,
    required this.isCorrected,
    this.correctedFrom,
  });
}

/// SQLite-backed implementation of [PredictionRepository] featuring demand-driven
/// [PredictionContext] construction, append-only stale prediction correction,
/// `model_params` drift self-healing, and single future-window lookup (`V4-I03`,
/// `V4-D05`).
final class SqlitePredictionRepository implements PredictionRepository {
  final SqliteVaultRepository _vault;
  final DateTime Function() _clock;
  final void Function(String tableName)? _onTableQueried;

  SqlitePredictionRepository({
    required this._vault,
    DateTime Function()? clock,
    this._onTableQueried,
  }) : _clock = clock ?? DateTime.now;

  /// Builds a point-in-time [PredictionContext] querying ONLY the SQLite tables
  /// requested by [engine.requiredFeatures].
  Future<PredictionContext> buildPredictionContext(
    CyclePredictionEngine engine,
    CalendarDate referenceDate, {
    void Function(String tableName)? onTableQueried,
  }) async {
    final db = _vault.requireOpenDatabase();
    return _buildPredictionContextSync(
      db.rawDb,
      engine,
      referenceDate,
      onTableQueried: onTableQueried ?? _onTableQueried,
    );
  }

  PredictionContext _buildPredictionContextSync(
    Database raw,
    CyclePredictionEngine engine,
    CalendarDate referenceDate, {
    void Function(String tableName)? onTableQueried,
  }) {
    final features = engine.requiredFeatures;
    final refIso = referenceDate.toIso();
    final recorder = onTableQueried ?? _onTableQueried;

    List<Cycle>? cycles;
    if (features.contains(FeatureRequirement.cycles)) {
      recorder?.call('cycles');
      final rows = raw.select(
        'SELECT * FROM cycles WHERE period_start <= ? '
        'ORDER BY period_start ASC, id ASC;',
        <Object?>[refIso],
      );
      cycles = rows.map(SqliteRowMappers.cycleFromRow).toList(growable: false);
    }

    List<DailyRecord>? dailyRecords;
    if (features.contains(FeatureRequirement.dailyRecords)) {
      recorder?.call('daily_records');
      final rows = raw.select(
        'SELECT * FROM daily_records WHERE record_date <= ? '
        'ORDER BY record_date ASC;',
        <Object?>[refIso],
      );
      dailyRecords =
          rows.map(SqliteRowMappers.dailyRecordFromRow).toList(growable: false);
    }

    VaultProfile? profile;
    if (features.contains(FeatureRequirement.profile)) {
      recorder?.call('profile');
      final rows = raw.select('SELECT * FROM profile WHERE id = 1;');
      if (rows.isNotEmpty) {
        profile = SqliteRowMappers.profileFromRow(rows.first);
      }
    }

    StatisticalModelState? statisticalState;
    if (features.contains(FeatureRequirement.statisticalState)) {
      recorder?.call('model_params');
      final rows = raw.select('SELECT * FROM model_params WHERE id = 1;');
      if (rows.isNotEmpty) {
        // Leave prevEma null so StatisticalPredictionEngine replays EMA cleanly
        // without double-counting the persisted ema_cycle column.
        statisticalState = SqliteRowMappers.modelStateFromRow(
          rows.first,
          includePrevEma: false,
        );
      }
    }

    List<WeightLog>? weightLogs;
    if (features.contains(FeatureRequirement.weightLogs)) {
      recorder?.call('weight_logs');
      final rows = raw.select(
        'SELECT * FROM weight_logs WHERE recorded_date <= ? '
        'ORDER BY recorded_date ASC;',
        <Object?>[refIso],
      );
      weightLogs =
          rows.map(SqliteRowMappers.weightLogFromRow).toList(growable: false);
    }

    List<CycleSignal>? cycleSignals;
    if (features.contains(FeatureRequirement.cycleSignals)) {
      recorder?.call('cycle_signals');
      final rows = raw.select(
        'SELECT * FROM cycle_signals WHERE recorded_date <= ? '
        'ORDER BY recorded_date ASC, signal_type ASC;',
        <Object?>[refIso],
      );
      cycleSignals = rows
          .map(SqliteRowMappers.cycleSignalFromRow)
          .toList(growable: false);
    }

    return PredictionContext(
      referenceDate: referenceDate,
      cycles: cycles,
      dailyRecords: dailyRecords,
      profile: profile,
      statisticalState: statisticalState,
      weightLogs: weightLogs,
      cycleSignals: cycleSignals,
    ).asOfReferenceDate();
  }

  @override
  Future<Prediction?> getCurrentPrediction() async {
    final db = _vault.requireOpenDatabase();
    return _readLatestPredictionSync(db.rawDb);
  }

  static const int maxListPredictionsLimit = 500;

  @override
  Future<List<Prediction>> listPredictions({int limit = 50}) async {
    if (limit <= 0) {
      return const <Prediction>[];
    }
    final safeLimit =
        limit > maxListPredictionsLimit ? maxListPredictionsLimit : limit;
    final db = _vault.requireOpenDatabase();
    final rows = db.rawDb.select(
      'SELECT * FROM predictions ORDER BY created_at DESC, id DESC LIMIT ?;',
      <Object?>[safeLimit],
    );
    return rows.map(SqliteRowMappers.predictionFromRow).toList(growable: false);
  }

  /// UI single prediction source (`predicted_start_lower > today && actual_date IS NULL`,
  /// matching `V4-I03` `start > TODAY` and `state.js` `w.s > todayN`).
  @override
  Future<Prediction?> getCurrentFutureWindow(CalendarDate today) async {
    final db = _vault.requireOpenDatabase();
    final rows = db.rawDb.select(
      'SELECT * FROM predictions '
      'WHERE actual_date IS NULL AND predicted_start_lower > ? '
      'ORDER BY created_at DESC, id DESC LIMIT 1;',
      <Object?>[today.toIso()],
    );
    if (rows.isEmpty) {
      return null;
    }
    return SqliteRowMappers.predictionFromRow(rows.first);
  }

  @override
  Future<Prediction?> ensureCurrentPrediction({
    required CalendarDate today,
    required CyclePredictionEngine engine,
  }) async {
    final res = await getFreshPrediction(engine, today);
    return res.latestPrediction;
  }

  /// Replaces ONLY unverified prediction rows (`actual_date IS NULL`) with the
  /// latest prediction computed at [today], strictly preserving all verified
  /// rows (`actual_date IS NOT NULL`).
  ///
  /// Invoked after S1 prior, `#3` weight, `#4` timezone, `#5` mucus, or
  /// accepted `#6` PPG updates so `getCurrentFutureWindow` /
  /// `analysis.snapshot.currentFuturePrediction` never stay stale.
  Future<Prediction?> refreshUnverifiedPrediction({
    required CalendarDate today,
    required CyclePredictionEngine engine,
  }) async {
    final db = _vault.requireOpenDatabase();
    return db.runInTransaction((Database raw) {
      final latestCycle = _readLatestCycleSync(raw);
      if (latestCycle == null) {
        return null;
      }

      final context = _buildPredictionContextSync(raw, engine, today);
      final fresh = engine.predict(context);
      if (fresh == null) {
        return _readLatestPredictionSync(raw);
      }

      final existingRows = raw.select(
        'SELECT * FROM predictions WHERE actual_date IS NULL '
        'ORDER BY created_at DESC, id DESC LIMIT 1;',
      );
      if (existingRows.isNotEmpty) {
        final existing = SqliteRowMappers.predictionFromRow(existingRows.first);
        final bool unchanged = existing.predictedDate == fresh.predictedDate &&
            existing.predictedStartLower == fresh.windowLower &&
            existing.predictedStartUpper == fresh.windowUpper &&
            (existing.confidence - fresh.confidence).abs() <= 1e-9 &&
            existing.modelVersion == fresh.modelVersion &&
            existing.modelParamsJson == fresh.modelParamsJson;
        if (unchanged) {
          return existing;
        }
      }

      raw.execute('DELETE FROM predictions WHERE actual_date IS NULL;');
      final nowUtc = PyMath.formatSqliteUtc(_clock());
      final newId = SqliteRowMappers.insertPrediction(
        raw,
        result: fresh,
        createdAtUtc: nowUtc,
      );
      return Prediction(
        id: newId,
        predictedDate: fresh.predictedDate,
        predictedStartLower: fresh.windowLower,
        predictedStartUpper: fresh.windowUpper,
        confidence: fresh.confidence,
        modelVersion: fresh.modelVersion,
        modelParamsJson: fresh.modelParamsJson,
        createdAtUtc: nowUtc,
      );
    });
  }

  /// Ensures the latest prediction is fresh (appending a NEW row with
  /// `stale_correction` metadata if stale, NEVER updating the old row's
  /// `predicted_date`), and self-heals `model_params` cache drift.
  Future<FreshPredictionResult> getFreshPrediction(
    CyclePredictionEngine engine,
    CalendarDate today,
  ) async {
    final db = _vault.requireOpenDatabase();
    final latestCycle = _readLatestCycleSync(db.rawDb);
    if (latestCycle == null) {
      return const FreshPredictionResult(
        latestCycle: null,
        latestPrediction: null,
        isCorrected: false,
      );
    }

    var latestPred = _readLatestPredictionSync(db.rawDb);
    var isCorrected = false;
    CalendarDate? correctedFrom;

    if (latestPred != null &&
        latestPred.actualDate == null &&
        latestPred.predictedDate.plusDays(AlgoConfig.predictionStaleGraceDays) <
            today) {
      db.runInTransaction((Database raw) {
        final rePred = _readLatestPredictionSync(raw);
        final reStale = rePred != null &&
            rePred.actualDate == null &&
            rePred.predictedDate.plusDays(AlgoConfig.predictionStaleGraceDays) <
                today;
        if (!reStale) {
          return;
        }

        final reCycle = _readLatestCycleSync(raw);
        if (reCycle == null) {
          return;
        }

        final context = _buildPredictionContextSync(raw, engine, today);
        final fresh = engine.predict(context);
        if (fresh == null || fresh.predictedDate == rePred.predictedDate) {
          return;
        }

        final auditMap = _decodeJsonMapOrEmpty(fresh.modelParamsJson);
        final validCountRows = raw.select(
          'SELECT COUNT(*) AS cnt FROM cycles WHERE cycle_length IS NOT NULL;',
        );
        final nValid = (validCountRows.first['cnt'] as num).toInt();
        final nowUtc = PyMath.formatSqliteUtc(_clock());
        auditMap['stale_correction'] = <String, Object?>{
          'from_predicted_date': rePred.predictedDate.toIso(),
          'corrected_at': nowUtc,
          'anchor_period_start': reCycle.periodStart.toIso(),
          'n_valid_cycles': nValid,
        };
        final auditJson = jsonEncode(auditMap);

        // Append-only stale correction: NEVER mutate old row's predicted_date.
        final newId = SqliteRowMappers.insertPrediction(
          raw,
          result: fresh,
          createdAtUtc: nowUtc,
          modelParamsJsonOverride: auditJson,
        );
        correctedFrom = rePred.predictedDate;
        isCorrected = true;
        latestPred = Prediction(
          id: newId,
          predictedDate: fresh.predictedDate,
          predictedStartLower: fresh.windowLower,
          predictedStartUpper: fresh.windowUpper,
          confidence: fresh.confidence,
          modelVersion: fresh.modelVersion,
          modelParamsJson: auditJson,
          createdAtUtc: nowUtc,
        );
      });
    }

    await healModelParamsCache();

    return FreshPredictionResult(
      latestCycle: latestCycle,
      latestPrediction: latestPred,
      isCorrected: isCorrected,
      correctedFrom: correctedFrom,
    );
  }

  /// Self-heals `model_params` row `id = 1` when any of its 7 fields drift
  /// beyond tolerance (`0.01` / `0.001` for `prior_weight` / exact `n_records`).
  /// No-op when no valid cycle lengths exist.
  Future<bool> healModelParamsCache() async {
    final db = _vault.requireOpenDatabase();
    return db.runInTransaction((Database raw) {
      final lengthRows = raw.select(
        'SELECT cycle_length FROM cycles '
        'WHERE cycle_length IS NOT NULL ORDER BY period_start ASC, id ASC;',
      );
      if (lengthRows.isEmpty) {
        return false;
      }
      final lengths = lengthRows
          .map((Row r) => (r['cycle_length'] as num).toDouble())
          .toList(growable: false);

      final prevEma = AlgoStats.replayEma(lengths, excludeLast: true);
      final core = AlgoStats.predictCore(lengths, prevEma);

      final mpRows = raw.select('SELECT * FROM model_params WHERE id = 1;');
      final nowUtc = PyMath.formatSqliteUtc(_clock());
      if (mpRows.isEmpty) {
        SqliteRowMappers.upsertModelParamsFromCore(raw, core, nowUtc);
        return true;
      }

      final mp = SqliteRowMappers.modelStateFromRow(mpRows.first);
      const eps = AlgoConfig.modelParamsDriftEps;
      const epsPw = AlgoConfig.modelParamsDriftEpsPriorWeight;
      final drifted =
          ((mp.meanCycle ?? 0.0) - core.predictedCycle).abs() > eps ||
              ((mp.stdCycle ?? 0.0) - core.std).abs() > eps ||
              ((mp.prevEma ?? 0.0) - core.newEma).abs() > eps ||
              ((mp.priorMean ?? 0.0) - core.muPost).abs() > eps ||
              ((mp.priorStd ?? 0.0) - core.sigmaPost).abs() > eps ||
              ((mp.priorWeight ?? 0.0) - core.priorWeight).abs() > epsPw ||
              (mp.nRecords ?? -1) != core.n;

      if (!drifted) {
        return false;
      }
      SqliteRowMappers.upsertModelParamsFromCore(raw, core, nowUtc);
      return true;
    });
  }

  @override
  Future<StatisticalModelState?> getModelState() async {
    final db = _vault.requireOpenDatabase();
    final rows = db.rawDb.select('SELECT * FROM model_params WHERE id = 1;');
    if (rows.isEmpty) {
      return null;
    }
    return SqliteRowMappers.modelStateFromRow(rows.first);
  }

  @override
  Future<PredictionResult?> computePredictionResult({
    required CalendarDate today,
    required CyclePredictionEngine engine,
  }) async {
    final context = await buildPredictionContext(engine, today);
    return engine.predict(context);
  }

  @override
  Future<OvulationEstimate?> computeOvulationEstimate({
    required CalendarDate today,
    required CyclePredictionEngine engine,
  }) async {
    final result = await computePredictionResult(today: today, engine: engine);
    return result?.ovulationEstimate;
  }

  Cycle? _readLatestCycleSync(Database raw) {
    final rows = raw.select(
      'SELECT * FROM cycles ORDER BY period_start DESC, id DESC LIMIT 1;',
    );
    if (rows.isEmpty) {
      return null;
    }
    return SqliteRowMappers.cycleFromRow(rows.first);
  }

  Prediction? _readLatestPredictionSync(Database raw) {
    final rows = raw.select(
      'SELECT * FROM predictions ORDER BY created_at DESC, id DESC LIMIT 1;',
    );
    if (rows.isEmpty) {
      return null;
    }
    return SqliteRowMappers.predictionFromRow(rows.first);
  }

  static Map<String, Object?> _decodeJsonMapOrEmpty(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return Map<String, Object?>.of(decoded);
      }
    } catch (_) {}
    return <String, Object?>{};
  }
}
