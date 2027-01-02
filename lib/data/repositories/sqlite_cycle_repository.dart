// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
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
import 'package:periodiq/domain/entities/prediction.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/entities/weight_log.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/rules/cycle_boundary_planner.dart';
import 'package:periodiq/domain/rules/prediction_actual_backfill.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:sqlite3/sqlite3.dart';

/// SQLite-backed implementation of [CycleRepository] enforcing neighbor overlap
/// validation, derived field recomputation, deterministic actual backfill
/// (`V4-I03`), and prediction regeneration.
final class SqliteCycleRepository implements CycleRepository {
  static const int maxCycleNoteLength = 2000;

  final SqliteVaultRepository _vault;
  final CyclePredictionEngine _engine;
  final DateTime Function() _clock;

  SqliteCycleRepository({
    required this._vault,
    CyclePredictionEngine? engine,
    DateTime Function()? clock,
  })  : _engine = engine ?? const StatisticalPredictionEngine(),
        _clock = clock ?? DateTime.now;

  @override
  Future<List<Cycle>> listCyclesAscending() async {
    final db = _vault.requireOpenDatabase();
    return _readAllCyclesAscSync(db.rawDb);
  }

  Future<List<Cycle>> getAllCyclesAsc() => listCyclesAscending();

  @override
  Future<List<Cycle>> listCyclesDescending() async {
    final db = _vault.requireOpenDatabase();
    final rows = db.rawDb.select(
      'SELECT * FROM cycles ORDER BY period_start DESC, id DESC;',
    );
    return rows.map(SqliteRowMappers.cycleFromRow).toList(growable: false);
  }

  Future<List<Cycle>> getAllCyclesDesc() => listCyclesDescending();

  Future<Cycle?> getLatestCycle() async {
    final db = _vault.requireOpenDatabase();
    final rows = db.rawDb.select(
      'SELECT * FROM cycles ORDER BY period_start DESC, id DESC LIMIT 1;',
    );
    if (rows.isEmpty) {
      return null;
    }
    return SqliteRowMappers.cycleFromRow(rows.first);
  }

  @override
  Future<Cycle?> getCycleById(int id) async {
    final db = _vault.requireOpenDatabase();
    final rows = db.rawDb.select(
      'SELECT * FROM cycles WHERE id = ?;',
      <Object?>[id],
    );
    if (rows.isEmpty) {
      return null;
    }
    return SqliteRowMappers.cycleFromRow(rows.first);
  }

  @override
  Future<Cycle> addCycle({
    required CalendarDate periodStart,
    CalendarDate? periodEnd,
    int disruptorFlags = 0,
    String? note,
    CalendarDate? today,
  }) async {
    final db = _vault.requireOpenDatabase();
    _validateDateOrder(periodStart, periodEnd);
    _validateNotFuture(periodStart, periodEnd, today);
    _validateDisruptorFlags(disruptorFlags);
    _validateNoteLength(note);

    return db.runInTransaction((Database raw) {
      final existing = _readAllCyclesAscSync(raw);
      _checkDateOverlap(existing, periodStart, periodEnd);

      final nowUtc = PyMath.formatSqliteUtc(_clock());
      raw.execute(
        'INSERT INTO cycles (period_start, period_end, disruptor_flags, note, created_at) '
        'VALUES (?, ?, ?, ?, ?);',
        <Object?>[
          periodStart.toIso(),
          periodEnd?.toIso(),
          disruptorFlags,
          note,
          nowUtc,
        ],
      );
      final newId = raw.lastInsertRowId;

      final derived = _recomputeDerivedAndModelParamsSync(raw, nowUtc);
      final isLatest = derived.isNotEmpty && derived.last.id == newId;

      if (isLatest) {
        // Append path: verify all currently unverified predictions against
        // this newly arrived cycle, then generate the next prediction.
        final unverified = raw.select(
          'SELECT id, predicted_date FROM predictions WHERE actual_date IS NULL;',
        );
        for (final row in unverified) {
          final predId = row['id'] as int;
          final predictedDate =
              CalendarDate.parse(row['predicted_date'] as String);
          final errDays = periodStart.daysUntil(predictedDate).abs();
          raw.execute(
            'UPDATE predictions SET actual_date = ?, error_days = ? WHERE id = ?;',
            <Object?>[periodStart.toIso(), errDays, predId],
          );
        }
        _generateAndInsertPredictionSync(raw, derived, nowUtc, todayOverride: today);
      } else {
        // Historical backfill insert: run deterministic backfill first, then
        // clear remaining unverified predictions and regenerate current.
        _applyBackfillPlanSync(raw, derived, preserveExisting: false);
        raw.execute('DELETE FROM predictions WHERE actual_date IS NULL;');
        _generateAndInsertPredictionSync(raw, derived, nowUtc, todayOverride: today);
      }

      return derived.firstWhere((Cycle c) => c.id == newId);
    });
  }

  Future<Cycle> createCycle({
    required CalendarDate periodStart,
    CalendarDate? periodEnd,
    String? note,
    CalendarDate? today,
  }) =>
      addCycle(
        periodStart: periodStart,
        periodEnd: periodEnd,
        note: note,
        today: today,
      );

  @override
  Future<Cycle> updateCycle({
    required int id,
    required CalendarDate periodStart,
    CalendarDate? periodEnd,
    int? disruptorFlags,
    String? note,
    CalendarDate? today,
  }) async {
    final db = _vault.requireOpenDatabase();
    _validateDateOrder(periodStart, periodEnd);
    _validateNotFuture(periodStart, periodEnd, today);
    if (disruptorFlags != null) {
      _validateDisruptorFlags(disruptorFlags);
    }
    _validateNoteLength(note);

    return db.runInTransaction((Database raw) {
      final currentRows = raw.select(
        'SELECT * FROM cycles WHERE id = ?;',
        <Object?>[id],
      );
      if (currentRows.isEmpty) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message: 'Cycle $id not found.',
          field: 'id',
        );
      }
      final existing = SqliteRowMappers.cycleFromRow(currentRows.first);
      final effectiveFlags = disruptorFlags ?? existing.disruptorFlags;
      final others = _readAllCyclesAscSync(raw)
          .where((Cycle c) => c.id != id)
          .toList(growable: false);
      _checkDateOverlap(others, periodStart, periodEnd);

      raw.execute(
        'UPDATE cycles SET period_start = ?, period_end = ?, disruptor_flags = ?, note = ? '
        'WHERE id = ?;',
        <Object?>[
          periodStart.toIso(),
          periodEnd?.toIso(),
          effectiveFlags,
          note,
          id,
        ],
      );

      final nowUtc = PyMath.formatSqliteUtc(_clock());
      final derived = _recomputeDerivedAndModelParamsSync(raw, nowUtc);
      final startChanged = existing.periodStart != periodStart;
      final endChanged = existing.periodEnd != periodEnd;
      final flagsChanged = existing.disruptorFlags != effectiveFlags;

      if (startChanged) {
        _applyBackfillPlanSync(
          raw,
          derived,
          preserveExisting: false,
          editedOldStart: existing.periodStart,
          editedNewStart: periodStart,
        );
        raw.execute('DELETE FROM predictions WHERE actual_date IS NULL;');
        _generateAndInsertPredictionSync(raw, derived, nowUtc, todayOverride: today);
      } else if (flagsChanged || endChanged) {
        raw.execute('DELETE FROM predictions WHERE actual_date IS NULL;');
        _generateAndInsertPredictionSync(raw, derived, nowUtc, todayOverride: today);
      }

      return derived.firstWhere((Cycle c) => c.id == id);
    });
  }

  @override
  Future<Cycle> setCycleDisruptors({
    required int id,
    required int disruptorFlags,
    CalendarDate? today,
  }) async {
    final db = _vault.requireOpenDatabase();
    _validateDisruptorFlags(disruptorFlags);

    return db.runInTransaction((Database raw) {
      final currentRows = raw.select(
        'SELECT * FROM cycles WHERE id = ?;',
        <Object?>[id],
      );
      if (currentRows.isEmpty) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message: 'Cycle $id not found.',
          field: 'id',
        );
      }
      raw.execute(
        'UPDATE cycles SET disruptor_flags = ? WHERE id = ?;',
        <Object?>[disruptorFlags, id],
      );
      final nowUtc = PyMath.formatSqliteUtc(_clock());
      final derived = _recomputeDerivedAndModelParamsSync(raw, nowUtc);
      raw.execute('DELETE FROM predictions WHERE actual_date IS NULL;');
      _generateAndInsertPredictionSync(raw, derived, nowUtc, todayOverride: today);
      return derived.firstWhere((Cycle c) => c.id == id);
    });
  }

  @override
  Future<void> deleteCycle(int id, {CalendarDate? today}) async {
    final db = _vault.requireOpenDatabase();
    db.runInTransaction((Database raw) {
      final exists = raw.select(
        'SELECT 1 FROM cycles WHERE id = ?;',
        <Object?>[id],
      );
      if (exists.isEmpty) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message: 'Cycle $id not found.',
          field: 'id',
        );
      }

      raw.execute('DELETE FROM cycles WHERE id = ?;', <Object?>[id]);
      final nowUtc = PyMath.formatSqliteUtc(_clock());
      final derived = _recomputeDerivedAndModelParamsSync(raw, nowUtc);

      // Preserve verified predictions (actual_date IS NOT NULL); clear
      // unverified rows and regenerate the current prediction.
      raw.execute('DELETE FROM predictions WHERE actual_date IS NULL;');
      if (derived.isNotEmpty) {
        _generateAndInsertPredictionSync(
          raw,
          derived,
          nowUtc,
          todayOverride: today,
        );
      }
    });
  }

  @override
  Future<bool> isPeriodDay(CalendarDate date) async {
    final db = _vault.requireOpenDatabase();
    final iso = date.toIso();
    // Only the chronologically latest open cycle (`period_end IS NULL`) extends
    // forward; historical non-latest open rows match only their `period_start`
    // while keeping `period_end = NULL` untouched in SQLite (`V4-I03`).
    final rows = db.rawDb.select(
      'SELECT 1 FROM cycles c '
      'WHERE c.period_start <= ? '
      'AND ('
      '  (c.period_end IS NOT NULL AND c.period_end >= ?) '
      '  OR ('
      '    c.period_end IS NULL '
      '    AND ('
      '      c.period_start = ? '
      '      OR NOT EXISTS ('
      '        SELECT 1 FROM cycles c2 WHERE c2.period_start > c.period_start'
      '      )'
      '    )'
      '  )'
      ') LIMIT 1;',
      <Object?>[iso, iso, iso],
    );
    return rows.isNotEmpty;
  }

  @override
  Future<CycleBoundaryResult> applyBoundaryPlan({
    required CycleBoundaryOp op,
    required CalendarDate day,
    required CalendarDate today,
  }) async {
    final db = _vault.requireOpenDatabase();
    return db.runInTransaction((Database raw) {
      final existingAsc = _readAllCyclesAscSync(raw);
      final plan = CycleBoundaryPlanner.plan(
        cyclesAsc: existingAsc,
        op: op,
        day: day,
        today: today,
      );
      if (plan.isNoop) {
        return CycleBoundaryResult(
          kind: plan.kind,
          applied: false,
          noopErrorCode: plan.noopReasonCode,
          noopKey: plan.noopKey,
        );
      }

      final nowUtc = PyMath.formatSqliteUtc(_clock());
      int? createdId;
      CalendarDate? editedOldStart;
      CalendarDate? editedNewStart;

      for (final step in plan.steps) {
        switch (step) {
          case CreateCycleStep(:final periodStart, :final periodEnd):
            _validateDateOrder(periodStart, periodEnd);
            _validateNotFuture(periodStart, periodEnd, today);
            final currentAsc = _readAllCyclesAscSync(raw);
            _checkDateOverlap(currentAsc, periodStart, periodEnd);
            raw.execute(
              'INSERT INTO cycles (period_start, period_end, note, created_at) '
              'VALUES (?, ?, ?, ?);',
              <Object?>[
                periodStart.toIso(),
                periodEnd?.toIso(),
                null,
                nowUtc,
              ],
            );
            createdId = raw.lastInsertRowId;

          case UpdateCycleStep(
              :final id,
              :final periodStart,
              :final periodEnd,
            ):
            final currentRows = raw.select(
              'SELECT * FROM cycles WHERE id = ?;',
              <Object?>[id],
            );
            if (currentRows.isEmpty) {
              throw DomainError(
                code: DomainErrorCode.validationError,
                message: 'Cycle $id not found.',
                field: 'id',
              );
            }
            final current = SqliteRowMappers.cycleFromRow(currentRows.first);
            final nextStart = periodStart ?? current.periodStart;
            final nextEnd = periodEnd ?? current.periodEnd;
            _validateDateOrder(nextStart, nextEnd);
            _validateNotFuture(nextStart, nextEnd, today);
            final others = _readAllCyclesAscSync(raw)
                .where((Cycle c) => c.id != id)
                .toList(growable: false);
            _checkDateOverlap(others, nextStart, nextEnd);
            raw.execute(
              'UPDATE cycles SET period_start = ?, period_end = ? WHERE id = ?;',
              <Object?>[nextStart.toIso(), nextEnd?.toIso(), id],
            );
            if (nextStart != current.periodStart) {
              editedOldStart = current.periodStart;
              editedNewStart = nextStart;
            }

          case DeleteCycleStep(:final id):
            final exists = raw.select(
              'SELECT 1 FROM cycles WHERE id = ?;',
              <Object?>[id],
            );
            if (exists.isEmpty) {
              throw DomainError(
                code: DomainErrorCode.validationError,
                message: 'Cycle $id not found.',
                field: 'id',
              );
            }
            raw.execute('DELETE FROM cycles WHERE id = ?;', <Object?>[id]);
        }
      }

      final derived = _recomputeDerivedAndModelParamsSync(raw, nowUtc);
      switch (plan.kind!) {
        case CycleBoundaryKind.create:
          final isLatest = createdId != null &&
              derived.isNotEmpty &&
              derived.last.id == createdId;
          if (isLatest) {
            final latestStart = derived.last.periodStart;
            final unverified = raw.select(
              'SELECT id, predicted_date FROM predictions WHERE actual_date IS NULL;',
            );
            for (final row in unverified) {
              final predId = row['id'] as int;
              final predictedDate =
                  CalendarDate.parse(row['predicted_date'] as String);
              final errDays = latestStart.daysUntil(predictedDate).abs();
              raw.execute(
                'UPDATE predictions SET actual_date = ?, error_days = ? WHERE id = ?;',
                <Object?>[latestStart.toIso(), errDays, predId],
              );
            }
            _generateAndInsertPredictionSync(raw, derived, nowUtc, todayOverride: today);
          } else {
            _applyBackfillPlanSync(raw, derived, preserveExisting: false);
            raw.execute('DELETE FROM predictions WHERE actual_date IS NULL;');
            _generateAndInsertPredictionSync(raw, derived, nowUtc, todayOverride: today);
          }

        case CycleBoundaryKind.trimHead:
        case CycleBoundaryKind.pullStart:
          if (editedOldStart != null && editedNewStart != null) {
            _applyBackfillPlanSync(
              raw,
              derived,
              preserveExisting: false,
              editedOldStart: editedOldStart,
              editedNewStart: editedNewStart,
            );
            raw.execute('DELETE FROM predictions WHERE actual_date IS NULL;');
            _generateAndInsertPredictionSync(raw, derived, nowUtc, todayOverride: today);
          }

        case CycleBoundaryKind.delete:
        case CycleBoundaryKind.split:
          raw.execute('DELETE FROM predictions WHERE actual_date IS NULL;');
          if (derived.isNotEmpty) {
            _generateAndInsertPredictionSync(raw, derived, nowUtc, todayOverride: today);
          }

        case CycleBoundaryKind.close:
        case CycleBoundaryKind.trimTail:
        case CycleBoundaryKind.extend:
          raw.execute('DELETE FROM predictions WHERE actual_date IS NULL;');
          if (derived.isNotEmpty) {
            _generateAndInsertPredictionSync(
              raw,
              derived,
              nowUtc,
              todayOverride: today,
            );
          }
      }

      return CycleBoundaryResult(
        kind: plan.kind,
        applied: true,
      );
    });
  }

  /// Runs [PredictionActualBackfill.plan] directly inside a write transaction
  /// (used by import and deterministic anchor verification).
  Future<int> rebackfillPredictions({
    bool preserveExisting = false,
    CalendarDate? editedOldStart,
    CalendarDate? editedNewStart,
  }) async {
    final db = _vault.requireOpenDatabase();
    return db.runInTransaction((Database raw) {
      final cycles = _readAllCyclesAscSync(raw);
      return _applyBackfillPlanSync(
        raw,
        cycles,
        preserveExisting: preserveExisting,
        editedOldStart: editedOldStart,
        editedNewStart: editedNewStart,
      );
    });
  }

  List<Cycle> _readAllCyclesAscSync(Database raw) {
    final rows = raw.select(
      'SELECT * FROM cycles ORDER BY period_start ASC, id ASC;',
    );
    return rows.map(SqliteRowMappers.cycleFromRow).toList(growable: false);
  }

  List<Cycle> _recomputeDerivedAndModelParamsSync(
    Database raw,
    String nowUtc,
  ) {
    final all = _readAllCyclesAscSync(raw);
    final derived = CycleDerivedCalculator.deriveAll(all);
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
    return derived;
  }

  void _generateAndInsertPredictionSync(
    Database raw,
    List<Cycle> derivedAsc,
    String nowUtc, {
    CalendarDate? todayOverride,
  }) {
    if (derivedAsc.isEmpty) {
      return;
    }
    final latest = derivedAsc.last;
    var refDate = latest.periodStart;
    if (latest.periodEnd != null && latest.periodEnd! > refDate) {
      refDate = latest.periodEnd!;
    }
    if (todayOverride != null && todayOverride > refDate) {
      refDate = todayOverride;
    }
    final features = _engine.requiredFeatures;
    final refIso = refDate.toIso();
    VaultProfile? profile;
    if (features.contains(FeatureRequirement.profile)) {
      final pRows = raw.select('SELECT * FROM profile WHERE id = 1;');
      if (pRows.isNotEmpty) {
        profile = SqliteRowMappers.profileFromRow(pRows.first);
      }
    }
    List<WeightLog>? weightLogs;
    if (features.contains(FeatureRequirement.weightLogs)) {
      final wRows = raw.select(
        'SELECT * FROM weight_logs WHERE recorded_date <= ? ORDER BY recorded_date ASC;',
        <Object?>[refIso],
      );
      weightLogs =
          wRows.map(SqliteRowMappers.weightLogFromRow).toList(growable: false);
    }
    List<CycleSignal>? cycleSignals;
    if (features.contains(FeatureRequirement.cycleSignals)) {
      final sRows = raw.select(
        'SELECT * FROM cycle_signals WHERE recorded_date <= ? ORDER BY recorded_date ASC, signal_type ASC;',
        <Object?>[refIso],
      );
      cycleSignals = sRows
          .map(SqliteRowMappers.cycleSignalFromRow)
          .toList(growable: false);
    }
    final context = PredictionContext(
      referenceDate: refDate,
      cycles: derivedAsc,
      profile: profile,
      weightLogs: weightLogs,
      cycleSignals: cycleSignals,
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

  int _applyBackfillPlanSync(
    Database raw,
    List<Cycle> cycles, {
    required bool preserveExisting,
    CalendarDate? editedOldStart,
    CalendarDate? editedNewStart,
  }) {
    if (cycles.isEmpty) {
      return 0;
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
      preserveExisting: preserveExisting,
      editedOldStart: editedOldStart,
      editedNewStart: editedNewStart,
    );

    for (final u in updates) {
      raw.execute(
        'UPDATE predictions SET actual_date = ?, error_days = ? WHERE id = ?;',
        <Object?>[u.actualDate.toIso(), u.errorDays, u.predictionId],
      );
    }
    return updates.length;
  }

  static void _validateNoteLength(String? note) {
    if (note != null && PyMath.unicodeCodePointLength(note) > maxCycleNoteLength) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Cycle note exceeds $maxCycleNoteLength characters.',
        field: 'note',
      );
    }
  }

  static void _validateDisruptorFlags(int flags) {
    if (flags < 0 || flags > kDisruptorAllValidMask) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'disruptorFlags must be in 0..$kDisruptorAllValidMask.',
        field: 'disruptor_flags',
      );
    }
  }

  static void _validateDateOrder(
    CalendarDate periodStart,
    CalendarDate? periodEnd,
  ) {
    if (periodEnd != null && periodEnd < periodStart) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'periodEnd cannot precede periodStart.',
        field: 'period_end',
      );
    }
  }

  static void _validateNotFuture(
    CalendarDate periodStart,
    CalendarDate? periodEnd,
    CalendarDate? today,
  ) {
    if (today == null) {
      return;
    }
    if (periodStart > today) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message:
            'periodStart (${periodStart.toIso()}) cannot be after today '
            '(${today.toIso()}).',
        field: 'period_start',
      );
    }
    if (periodEnd != null && periodEnd > today) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message:
            'periodEnd (${periodEnd.toIso()}) cannot be after today '
            '(${today.toIso()}).',
        field: 'period_end',
      );
    }
  }

  static void _checkDateOverlap(
    List<Cycle> existingAsc,
    CalendarDate periodStart,
    CalendarDate? periodEnd,
  ) {
    Cycle? prevRec;
    Cycle? nextRec;
    for (final r in existingAsc) {
      if (r.periodStart < periodStart) {
        if (prevRec == null || r.periodStart > prevRec.periodStart) {
          prevRec = r;
        }
      } else if (nextRec == null || r.periodStart < nextRec.periodStart) {
        nextRec = r;
      }
    }

    if (prevRec != null) {
      final prevEnd = prevRec.periodEnd ?? prevRec.periodStart;
      if (periodStart <= prevEnd) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message:
              'periodStart (${periodStart.toIso()}) overlaps previous cycle '
              '(${prevRec.periodStart.toIso()}..${prevEnd.toIso()}).',
          field: 'period_start',
        );
      }
    }

    if (nextRec != null) {
      final occupiedUntil = periodEnd ?? periodStart;
      if (occupiedUntil >= nextRec.periodStart) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message:
              'Period range ending ${occupiedUntil.toIso()} overlaps next cycle '
              'starting ${nextRec.periodStart.toIso()}.',
          field: 'period_end',
        );
      }
    }
  }
}
