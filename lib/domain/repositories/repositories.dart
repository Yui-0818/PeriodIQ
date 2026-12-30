// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';
import 'package:periodiq/domain/entities/entities.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/domain/rules/cycle_boundary_planner.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

/// Metadata describing a DEK-encrypted pre-import snapshot stored locally.
final class BackupSnapshotInfo {
  final String snapshotId;
  final String createdAtUtc;
  final int sizeBytes;

  const BackupSnapshotInfo({
    required this.snapshotId,
    required this.createdAtUtc,
    required this.sizeBytes,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupSnapshotInfo &&
          snapshotId == other.snapshotId &&
          createdAtUtc == other.createdAtUtc &&
          sizeBytes == other.sizeBytes;

  @override
  int get hashCode => Object.hash(snapshotId, createdAtUtc, sizeBytes);

  @override
  String toString() =>
      'BackupSnapshotInfo(snapshotId: $snapshotId, '
      'createdAtUtc: $createdAtUtc, sizeBytes: $sizeBytes)';
}

/// Row counts produced by a completed JSON or CSV full-replacement import.
final class BackupImportSummary {
  final int cyclesCount;
  final int predictionsCount;
  final int dailyRecordsCount;
  final int weightLogsCount;
  final int cycleSignalsCount;
  final String? snapshotId;

  const BackupImportSummary({
    required this.cyclesCount,
    required this.predictionsCount,
    required this.dailyRecordsCount,
    this.weightLogsCount = 0,
    this.cycleSignalsCount = 0,
    this.snapshotId,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupImportSummary &&
          cyclesCount == other.cyclesCount &&
          predictionsCount == other.predictionsCount &&
          dailyRecordsCount == other.dailyRecordsCount &&
          weightLogsCount == other.weightLogsCount &&
          cycleSignalsCount == other.cycleSignalsCount &&
          snapshotId == other.snapshotId;

  @override
  int get hashCode => Object.hash(
        cyclesCount,
        predictionsCount,
        dailyRecordsCount,
        weightLogsCount,
        cycleSignalsCount,
        snapshotId,
      );

  @override
  String toString() =>
      'BackupImportSummary(cyclesCount: $cyclesCount, '
      'predictionsCount: $predictionsCount, '
      'dailyRecordsCount: $dailyRecordsCount, '
      'weightLogsCount: $weightLogsCount, '
      'cycleSignalsCount: $cycleSignalsCount, '
      'snapshotId: $snapshotId)';
}

/// Abstract repository managing the single-user local encrypted vault,
/// passphrase lifecycle, no-passphrase escrow, and emergency reset.
abstract interface class VaultRepository {
  Future<VaultStatusSnapshot> getStatus();

  Future<VaultProfile> initializeVault({
    required String nickname,
    required String passphrase,
    CalendarDate? birthday,
    double? weightKg,
    double? typicalCycleDays,
    String? selfRegularity,
  });

  Future<VaultStatusSnapshot> unlock({required String passphrase});

  Future<VaultStatusSnapshot> unlockWithHostedKey();

  Future<void> lock();

  Future<void> changePassphrase({
    required String currentPassphrase,
    required String newPassphrase,
  });

  Future<void> enableNoPassphraseView({
    required String currentPassphrase,
    required NoPassphraseRiskAck riskAck,
  });

  Future<void> disableNoPassphraseView();

  Future<VaultProfile> getProfile();

  Future<VaultProfile> updateProfile(VaultProfile profile);

  Future<void> wipeAllData({required String currentPassphrase});

  Future<void> emergencyWipeVaultWhenLocked();

  Future<void> acknowledgeCorruptionNotice();
}

/// Abstract repository for menstrual cycle CRUD and period-day lookup.
abstract interface class CycleRepository {
  Future<List<Cycle>> listCyclesAscending();

  Future<List<Cycle>> listCyclesDescending();

  Future<Cycle?> getCycleById(int id);

  Future<Cycle> addCycle({
    required CalendarDate periodStart,
    CalendarDate? periodEnd,
    int disruptorFlags = 0,
    String? note,
    CalendarDate? today,
  });

  Future<Cycle> updateCycle({
    required int id,
    required CalendarDate periodStart,
    CalendarDate? periodEnd,
    int? disruptorFlags,
    String? note,
    CalendarDate? today,
  });

  Future<Cycle> setCycleDisruptors({
    required int id,
    required int disruptorFlags,
    CalendarDate? today,
  });

  Future<void> deleteCycle(int id, {CalendarDate? today});

  Future<bool> isPeriodDay(CalendarDate date);

  Future<CycleBoundaryResult> applyBoundaryPlan({
    required CycleBoundaryOp op,
    required CalendarDate day,
    required CalendarDate today,
  });
}

/// Abstract repository for persisted predictions and demand-driven computation
/// via [CyclePredictionEngine].
abstract interface class PredictionRepository {
  Future<Prediction?> getCurrentPrediction();

  Future<Prediction?> getCurrentFutureWindow(CalendarDate today);

  Future<List<Prediction>> listPredictions({int limit = 50});

  Future<Prediction?> ensureCurrentPrediction({
    required CalendarDate today,
    required CyclePredictionEngine engine,
  });

  Future<StatisticalModelState?> getModelState();

  Future<PredictionResult?> computePredictionResult({
    required CalendarDate today,
    required CyclePredictionEngine engine,
  });

  Future<OvulationEstimate?> computeOvulationEstimate({
    required CalendarDate today,
    required CyclePredictionEngine engine,
  });
}

/// Abstract repository for daily flow/pain/mood records and today-only
/// private journals.
abstract interface class DailyRepository {
  Future<DailyRecord?> getDailyRecord(CalendarDate date);

  Future<List<DailyRecord>> listDailyRecords({
    CalendarDate? from,
    CalendarDate? to,
  });

  Future<DailyRecord> upsertDailyRecord(
    DailyRecord record, {
    CalendarDate? today,
  });

  Future<void> deleteDailyRecord(CalendarDate date);

  Future<DailyJournal?> getDailyJournal(CalendarDate date);

  Future<List<DailyJournal>> listDailyJournals({
    CalendarDate? from,
    CalendarDate? to,
  });

  Future<DailyJournal?> saveDailyJournal({
    required CalendarDate date,
    required String? note,
    required CalendarDate today,
  });
}

/// Abstract repository for JSON/CSV backup import/export and encrypted
/// pre-import snapshot inspection.
abstract interface class BackupRepository {
  Future<String> exportJson({required CalendarDate today});

  Future<String> exportCsv({required CalendarDate today});

  Future<BackupImportSummary> importJson({
    required String rawJson,
    required CalendarDate today,
    bool allowAnomalies = false,
  });

  Future<BackupImportSummary> importCsv({
    required String rawCsv,
    required CalendarDate today,
    bool allowAnomalies = false,
  });

  Future<List<BackupSnapshotInfo>> listEncryptedSnapshots();

  Future<BackupImportSummary> restoreSnapshot({
    required String snapshotId,
    required CalendarDate today,
  });
}

/// Abstract repository for inspecting and migrating legacy v3 (`app.db`) data
/// into the encrypted v4 vault (`V4-D10`).
abstract interface class LegacyMigrationRepository {
  Future<bool> completePendingLegacyCleanupIfNeeded();

  Future<List<LegacyUserCandidate>> inspectLegacyCandidates();

  Future<LegacyMigrationReport> migrateLegacyUser({
    required int userId,
    required String passphrase,
    required LegacyCleanupPolicy cleanupPolicy,
  });
}

/// Abstract repository persisting non-sensitive pre-unlock UI preferences
/// (`V4-D11`).
abstract interface class UiPrefsRepository {
  Future<UiPrefs> load();

  Future<void> save(UiPrefs prefs);
}

/// Abstract repository persisting non-sensitive device interaction preferences
/// (`device_prefs.json`, strictly independent of `ui_prefs.json`).
abstract interface class DevicePrefsRepository {
  Future<DevicePrefs> load();

  Future<void> save(DevicePrefs prefs);

  Future<void> reset();
}

/// Abstract repository for timestamped body-weight logs (`weight_logs`, `#3`).
abstract interface class WeightLogRepository {
  Future<List<WeightLog>> listWeightLogs({
    CalendarDate? from,
    CalendarDate? to,
  });

  Future<WeightLog> upsertWeightLog({
    required CalendarDate recordedDate,
    required double weightKg,
    CalendarDate? today,
  });

  Future<bool> deleteWeightLog(CalendarDate recordedDate);
}

/// Abstract repository for causal multi-signal observations (`cycle_signals`,
/// `#4 tz_offset_min`, `#5 cervical_mucus`, `#6 ppg_rhr`).
abstract interface class CycleSignalRepository {
  Future<List<CycleSignal>> listSignals({
    String? signalType,
    CalendarDate? from,
    CalendarDate? to,
  });

  Future<CycleSignal> upsertSignal(CycleSignal signal);

  Future<bool> deleteSignal({
    required CalendarDate recordedDate,
    required String signalType,
  });
}
