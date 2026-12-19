// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:periodiq/domain/algo/algo_stats.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/daily_journal.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/entities/prediction.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/rules/daily_record_gate.dart';
import 'package:sqlite3/sqlite3.dart';

/// Shared SQLite row mappers and model/prediction persistence helpers used
/// across `lib/data/repositories/`.
abstract final class SqliteRowMappers {
  static Cycle cycleFromRow(Row row) {
    final start = CalendarDate.parse(row['period_start'] as String);
    final endRaw = row['period_end'] as String?;
    final lenRaw = row['cycle_length'];
    final daysRaw = row['period_days'];
    final anomRaw = row['is_anomalous'];
    return Cycle(
      id: row['id'] as int,
      periodStart: start,
      periodEnd: endRaw == null ? null : CalendarDate.parse(endRaw),
      cycleLength: lenRaw is num ? lenRaw.toDouble() : null,
      periodDays: daysRaw is int ? daysRaw : (daysRaw is num ? daysRaw.toInt() : null),
      isAnomalous: anomRaw == 1 || anomRaw == true,
      note: row['note'] as String?,
      createdAtUtc: row['created_at'] as String?,
    );
  }

  static Prediction predictionFromRow(Row row) {
    final actualRaw = row['actual_date'] as String?;
    final errRaw = row['error_days'];
    return Prediction(
      id: row['id'] as int,
      predictedDate: CalendarDate.parse(row['predicted_date'] as String),
      predictedStartLower:
          CalendarDate.parse(row['predicted_start_lower'] as String),
      predictedStartUpper:
          CalendarDate.parse(row['predicted_start_upper'] as String),
      confidence: (row['confidence'] as num).toDouble(),
      modelVersion: row['model_version'] as String,
      modelParamsJson: row['model_params_json'] as String,
      actualDate: actualRaw == null ? null : CalendarDate.parse(actualRaw),
      errorDays: errRaw is int ? errRaw : (errRaw is num ? errRaw.toInt() : null),
      createdAtUtc: row['created_at'] as String?,
    );
  }

  static StatisticalModelState modelStateFromRow(
    Row row, {
    bool includePrevEma = true,
  }) {
    return StatisticalModelState(
      prevEma: includePrevEma ? (row['ema_cycle'] as num).toDouble() : null,
      meanCycle: (row['mean_cycle'] as num).toDouble(),
      stdCycle: (row['std_cycle'] as num).toDouble(),
      nRecords: (row['n_records'] as num).toInt(),
      priorMean: (row['prior_mean'] as num).toDouble(),
      priorStd: (row['prior_std'] as num).toDouble(),
      priorWeight: (row['prior_weight'] as num).toDouble(),
    );
  }

  static DailyRecord dailyRecordFromRow(Row row) {
    final painPresent = (row['pain_present'] as int) == 1;
    final painRaw = row['pain_level'];
    return DailyRecord(
      recordDate: CalendarDate.parse(row['record_date'] as String),
      painPresent: painPresent,
      painLevel: painRaw is num ? painRaw.toInt() : null,
      flowLevel: (row['flow_level'] as num).toInt(),
      moodLevel: (row['mood_level'] as num).toInt(),
      moodTags: DailyRecordGate.decodeMoodTags(row['mood_tags'] as String?),
      createdAtUtc: row['created_at'] as String?,
      updatedAtUtc: row['updated_at'] as String?,
    );
  }

  static DailyJournal dailyJournalFromRow(Row row) {
    return DailyJournal(
      recordDate: CalendarDate.parse(row['record_date'] as String),
      note: (row['note'] as String?) ?? '',
    );
  }

  static VaultProfile profileFromRow(Row row) {
    final rawBirthday = row['birthday'] as String?;
    final rawWeight = row['weight_kg'];
    return VaultProfile(
      nickname: (row['nickname'] as String?) ?? '',
      birthday:
          rawBirthday == null ? null : CalendarDate.tryParseStrictIso(rawBirthday),
      weightKg: rawWeight is num ? rawWeight.toDouble() : null,
      createdAtUtc: row['created_at'] as String?,
    );
  }

  static void upsertModelParamsFromCore(
    Database raw,
    PredictCoreResult core,
    String nowUtc,
  ) {
    raw.execute(
      'INSERT INTO model_params '
      '(id, mean_cycle, std_cycle, n_records, ema_cycle, prior_mean, prior_std, prior_weight, updated_at) '
      'VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'mean_cycle = excluded.mean_cycle, '
      'std_cycle = excluded.std_cycle, '
      'n_records = excluded.n_records, '
      'ema_cycle = excluded.ema_cycle, '
      'prior_mean = excluded.prior_mean, '
      'prior_std = excluded.prior_std, '
      'prior_weight = excluded.prior_weight, '
      'updated_at = excluded.updated_at;',
      <Object?>[
        core.predictedCycle,
        core.std,
        core.n,
        core.newEma,
        core.muPost,
        core.sigmaPost,
        core.priorWeight,
        nowUtc,
      ],
    );
  }

  static void resetModelParamsToDefault(Database raw, String nowUtc) {
    raw.execute(
      'INSERT INTO model_params '
      '(id, mean_cycle, std_cycle, n_records, ema_cycle, prior_mean, prior_std, prior_weight, updated_at) '
      'VALUES (1, ?, ?, 0, ?, ?, ?, 0.5, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'mean_cycle = excluded.mean_cycle, '
      'std_cycle = excluded.std_cycle, '
      'n_records = excluded.n_records, '
      'ema_cycle = excluded.ema_cycle, '
      'prior_mean = excluded.prior_mean, '
      'prior_std = excluded.prior_std, '
      'prior_weight = excluded.prior_weight, '
      'updated_at = excluded.updated_at;',
      <Object?>[
        AlgoConfig.priorMean,
        AlgoConfig.priorStd,
        AlgoConfig.priorMean,
        AlgoConfig.priorMean,
        AlgoConfig.priorStd,
        nowUtc,
      ],
    );
  }

  static int insertPrediction(
    Database raw, {
    required PredictionResult result,
    required String createdAtUtc,
    String? modelParamsJsonOverride,
  }) {
    raw.execute(
      'INSERT INTO predictions '
      '(predicted_date, predicted_start_lower, predicted_start_upper, '
      'confidence, model_version, model_params_json, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?);',
      <Object?>[
        result.predictedDate.toIso(),
        result.windowLower.toIso(),
        result.windowUpper.toIso(),
        result.confidence,
        result.modelVersion,
        modelParamsJsonOverride ?? result.modelParamsJson,
        createdAtUtc,
      ],
    );
    return raw.lastInsertRowId;
  }
}
