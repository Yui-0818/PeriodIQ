// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/calendar_date.dart';
import '../../domain/algo/algo_eval.dart';
import '../../domain/algo/cycle_prediction_engine.dart';
import '../../domain/algo/prediction_result.dart';
import '../../domain/entities/entities.dart';
import '../../domain/repositories/repositories.dart';
import '../../domain/rules/cycle_boundary_planner.dart';
import '../../domain/vault/vault_models.dart';
import '../../platform/file_io/file_io_service.dart';
import '../kernel_providers.dart';

/// Immutable in-memory projection of all decrypted vault cycle, prediction,
/// daily-record, journal, and snapshot state.
///
/// Scrubbed immediately via [CycleDataNotifier.clearInMemory] whenever the
/// vault locks or wipes (`Patch #5`).
final class CycleDataSnapshot {
  const CycleDataSnapshot({
    this.loaded = false,
    this.busy = false,
    this.asOfToday,
    this.profile,
    this.cyclesAsc = const <Cycle>[],
    this.currentFuturePrediction,
    this.predictions = const <Prediction>[],
    this.evaluationReport,
    this.backtestSamples = const <BacktestSample>[],
    this.ovulationEstimate,
    this.predictionTrace,
    this.dailyRecordsByDate = const <CalendarDate, DailyRecord>{},
    this.journalsByDate = const <CalendarDate, DailyJournal>{},
    this.snapshots = const <BackupSnapshotInfo>[],
    this.pendingTodayJournalDraft,
    this.journalSaving = false,
    this.journalDirty = false,
    this.journalError,
    this.lastError,
  });

  final bool loaded;
  final bool busy;
  final CalendarDate? asOfToday;
  final VaultProfile? profile;
  final List<Cycle> cyclesAsc;
  final Prediction? currentFuturePrediction;
  final List<Prediction> predictions;
  final PredictionEvaluationReport? evaluationReport;
  final List<BacktestSample> backtestSamples;
  final OvulationEstimate? ovulationEstimate;
  final PredictionTrace? predictionTrace;
  final Map<CalendarDate, DailyRecord> dailyRecordsByDate;
  final Map<CalendarDate, DailyJournal> journalsByDate;
  final List<BackupSnapshotInfo> snapshots;
  final String? pendingTodayJournalDraft;
  final bool journalSaving;
  final bool journalDirty;
  final DomainErrorCode? journalError;
  final DomainErrorCode? lastError;

  List<Cycle> get cyclesDesc => cyclesAsc.reversed.toList(growable: false);

  /// Returns whether [date] falls within any persisted cycle (treating open
  /// `periodEnd == null` cycles as extending through [today] / [asOfToday]).
  bool isPeriodDay(CalendarDate date, {CalendarDate? today}) {
    final CalendarDate effectiveToday = today ?? asOfToday ?? date;
    for (final Cycle cycle in cyclesAsc) {
      final CalendarDate rawEnd = cycle.periodEnd ?? effectiveToday;
      final CalendarDate end =
          rawEnd < cycle.periodStart ? cycle.periodStart : rawEnd;
      if (date >= cycle.periodStart && date <= end) {
        return true;
      }
    }
    return false;
  }

  CycleDataSnapshot copyWith({
    bool? loaded,
    bool? busy,
    CalendarDate? asOfToday,
    bool clearAsOfToday = false,
    VaultProfile? profile,
    bool clearProfile = false,
    List<Cycle>? cyclesAsc,
    Prediction? currentFuturePrediction,
    bool clearCurrentFuturePrediction = false,
    List<Prediction>? predictions,
    PredictionEvaluationReport? evaluationReport,
    bool clearEvaluationReport = false,
    List<BacktestSample>? backtestSamples,
    OvulationEstimate? ovulationEstimate,
    bool clearOvulationEstimate = false,
    PredictionTrace? predictionTrace,
    bool clearPredictionTrace = false,
    Map<CalendarDate, DailyRecord>? dailyRecordsByDate,
    Map<CalendarDate, DailyJournal>? journalsByDate,
    List<BackupSnapshotInfo>? snapshots,
    String? pendingTodayJournalDraft,
    bool clearPendingTodayJournalDraft = false,
    bool? journalSaving,
    bool? journalDirty,
    DomainErrorCode? journalError,
    bool clearJournalError = false,
    DomainErrorCode? lastError,
    bool clearLastError = false,
  }) {
    return CycleDataSnapshot(
      loaded: loaded ?? this.loaded,
      busy: busy ?? this.busy,
      asOfToday: clearAsOfToday ? null : (asOfToday ?? this.asOfToday),
      profile: clearProfile ? null : (profile ?? this.profile),
      cyclesAsc: cyclesAsc ?? this.cyclesAsc,
      currentFuturePrediction: clearCurrentFuturePrediction
          ? null
          : (currentFuturePrediction ?? this.currentFuturePrediction),
      predictions: predictions ?? this.predictions,
      evaluationReport: clearEvaluationReport
          ? null
          : (evaluationReport ?? this.evaluationReport),
      backtestSamples: backtestSamples ?? this.backtestSamples,
      ovulationEstimate: clearOvulationEstimate
          ? null
          : (ovulationEstimate ?? this.ovulationEstimate),
      predictionTrace: clearPredictionTrace
          ? null
          : (predictionTrace ?? this.predictionTrace),
      dailyRecordsByDate: dailyRecordsByDate ?? this.dailyRecordsByDate,
      journalsByDate: journalsByDate ?? this.journalsByDate,
      snapshots: snapshots ?? this.snapshots,
      pendingTodayJournalDraft: clearPendingTodayJournalDraft
          ? null
          : (pendingTodayJournalDraft ?? this.pendingTodayJournalDraft),
      journalSaving: journalSaving ?? this.journalSaving,
      journalDirty: journalDirty ?? this.journalDirty,
      journalError:
          clearJournalError ? null : (journalError ?? this.journalError),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Central reactive coordinator for decrypted cycle, prediction, daily record,
/// shared today-journal draft/flush (`Patch #3`), profile, and backup flows.
class CycleDataNotifier extends Notifier<CycleDataSnapshot> {
  static const Duration journalDebounceDuration = Duration(milliseconds: 450);

  Timer? _journalDebounceTimer;

  CalendarDate get today {
    final DateTime now = ref.read(clockProvider)();
    return CalendarDate(now.year, now.month, now.day);
  }

  @override
  CycleDataSnapshot build() {
    ref.onDispose(_cancelJournalDebounceTimer);
    return const CycleDataSnapshot();
  }

  void _cancelJournalDebounceTimer() {
    _journalDebounceTimer?.cancel();
    _journalDebounceTimer = null;
  }

  bool get _isUnlocked =>
      ref.mounted && ref.read(vaultSessionProvider).isUnlocked;

  /// Loads all unlocked vault data from repositories using [today] and
  /// [CyclePredictionEngine], checking unlock state before committing to RAM.
  Future<void> refreshAll() async {
    if (!_isUnlocked) {
      return;
    }

    final CalendarDate currentToday = today;
    state = state.copyWith(busy: true, clearLastError: true);

    try {
      final VaultRepository vaultRepo = ref.read(vaultRepositoryProvider);
      final CycleRepository cycleRepo = ref.read(cycleRepositoryProvider);
      final PredictionRepository predRepo =
          ref.read(predictionRepositoryProvider);
      final DailyRepository dailyRepo = ref.read(dailyRepositoryProvider);
      final BackupRepository backupRepo = ref.read(backupRepositoryProvider);
      final CyclePredictionEngine engine =
          ref.read(cyclePredictionEngineProvider);

      final VaultProfile profile = await vaultRepo.getProfile();
      final List<Cycle> cyclesAsc = await cycleRepo.listCyclesAscending();
      await predRepo.ensureCurrentPrediction(
        today: currentToday,
        engine: engine,
      );
      final Prediction? currentFuturePrediction =
          await predRepo.getCurrentFutureWindow(currentToday);
      final List<Prediction> predictions =
          await predRepo.listPredictions(limit: 200);
      final PredictionResult? predResult =
          await predRepo.computePredictionResult(
        today: currentToday,
        engine: engine,
      );
      final List<PredictionEvaluationInput> evalInputs = predictions
          .map(
            (Prediction p) => PredictionEvaluationInput(
              id: p.id,
              predictedDate: p.predictedDate,
              predictedStartLower: p.predictedStartLower,
              predictedStartUpper: p.predictedStartUpper,
              actualDate: p.actualDate,
              createdAt: p.createdAtUtc,
            ),
          )
          .toList(growable: false);
      final PredictionEvaluationReport evaluationReport =
          AlgoEval.evaluatePredictions(evalInputs);
      final List<BacktestSample> backtestSamples =
          AlgoEval.buildWalkForwardBacktest(
        cyclesAsc: cyclesAsc,
        persistedPredictions: evalInputs,
        engine: engine,
      );
      final List<DailyRecord> dailyRecords = await dailyRepo.listDailyRecords();
      final List<DailyJournal> journals = await dailyRepo.listDailyJournals();
      final List<BackupSnapshotInfo> snapshots =
          await backupRepo.listEncryptedSnapshots();

      if (!_isUnlocked) {
        return;
      }

      final Map<CalendarDate, DailyRecord> recordsMap =
          <CalendarDate, DailyRecord>{
        for (final DailyRecord r in dailyRecords) r.recordDate: r,
      };
      final Map<CalendarDate, DailyJournal> journalsMap =
          <CalendarDate, DailyJournal>{
        for (final DailyJournal j in journals) j.recordDate: j,
      };

      final String? nextDraft = state.journalDirty
          ? state.pendingTodayJournalDraft
          : journalsMap[currentToday]?.note;

      state = CycleDataSnapshot(
        loaded: true,
        busy: false,
        asOfToday: currentToday,
        profile: profile,
        cyclesAsc: List<Cycle>.unmodifiable(cyclesAsc),
        currentFuturePrediction: currentFuturePrediction,
        predictions: List<Prediction>.unmodifiable(predictions),
        evaluationReport: evaluationReport,
        backtestSamples: backtestSamples,
        ovulationEstimate: predResult?.ovulationEstimate,
        predictionTrace: predResult?.trace,
        dailyRecordsByDate:
            Map<CalendarDate, DailyRecord>.unmodifiable(recordsMap),
        journalsByDate:
            Map<CalendarDate, DailyJournal>.unmodifiable(journalsMap),
        snapshots: List<BackupSnapshotInfo>.unmodifiable(snapshots),
        pendingTodayJournalDraft: nextDraft,
        journalSaving: state.journalSaving,
        journalDirty: state.journalDirty,
        journalError: state.journalError,
      );
      unawaited(ref.read(devicePrefsProvider.notifier).rescheduleReminders());
    } on DomainError catch (e) {
      if (_isUnlocked) {
        state = state.copyWith(busy: false, lastError: e.code);
      }
    } catch (_) {
      if (_isUnlocked) {
        state = state.copyWith(
          busy: false,
          lastError: DomainErrorCode.validationError,
        );
      }
    }
  }

  /// Cancels any pending journal debounce timer and immediately scrubs all
  /// health/journal state from memory (`Patch #5`).
  void clearInMemory() {
    _cancelJournalDebounceTimer();
    state = const CycleDataSnapshot();
  }

  Future<Cycle> addCycle({
    required CalendarDate periodStart,
    CalendarDate? periodEnd,
    String? note,
  }) async {
    final Cycle created = await ref.read(cycleRepositoryProvider).addCycle(
          periodStart: periodStart,
          periodEnd: periodEnd,
          note: note,
          today: today,
        );
    await refreshAll();
    return created;
  }

  Future<Cycle> updateCycle({
    required int id,
    required CalendarDate periodStart,
    CalendarDate? periodEnd,
    String? note,
  }) async {
    final Cycle updated = await ref.read(cycleRepositoryProvider).updateCycle(
          id: id,
          periodStart: periodStart,
          periodEnd: periodEnd,
          note: note,
          today: today,
        );
    await refreshAll();
    return updated;
  }

  Future<void> deleteCycle(int id) async {
    await ref.read(cycleRepositoryProvider).deleteCycle(id);
    await refreshAll();
  }

  Future<CycleBoundaryResult> applyBoundaryOp({
    required CycleBoundaryOp op,
    required CalendarDate day,
  }) async {
    final CycleBoundaryResult result =
        await ref.read(cycleRepositoryProvider).applyBoundaryPlan(
              op: op,
              day: day,
              today: today,
            );
    if (result.applied) {
      await refreshAll();
    }
    return result;
  }

  /// Upserts a daily symptom/flow/mood record and patches
  /// `dailyRecordsByDate` in place for minimal rebuilds.
  Future<DailyRecord> saveDailyRecord(DailyRecord record) async {
    final DailyRecord saved =
        await ref.read(dailyRepositoryProvider).upsertDailyRecord(
              record,
              today: today,
            );
    if (_isUnlocked) {
      final Map<CalendarDate, DailyRecord> nextRecords =
          Map<CalendarDate, DailyRecord>.of(state.dailyRecordsByDate)
            ..[saved.recordDate] = saved;
      state = state.copyWith(
        dailyRecordsByDate:
            Map<CalendarDate, DailyRecord>.unmodifiable(nextRecords),
        clearLastError: true,
      );
    }
    return saved;
  }

  /// Updates the shared today-journal draft synchronously (shared between
  /// Calendar & Journal) and arms the 450ms debounce save timer when not in IME
  /// composition (`Patch #3`).
  void updateTodayJournalDraft(String text, {bool isComposing = false}) {
    if (!_isUnlocked) {
      return;
    }
    state = state.copyWith(
      pendingTodayJournalDraft: text,
      journalDirty: true,
      clearJournalError: true,
    );
    _cancelJournalDebounceTimer();
    if (!isComposing) {
      _journalDebounceTimer = Timer(journalDebounceDuration, () {
        unawaited(flushTodayJournal());
      });
    }
  }

  /// Flushes any dirty today-journal draft to SQLite, guarding unlock status
  /// both before writing and before committing in-memory state (`Patch #3`).
  Future<bool> flushTodayJournal() async {
    _cancelJournalDebounceTimer();
    if (!_isUnlocked) {
      return false;
    }
    if (!state.journalDirty) {
      return true;
    }

    final CalendarDate currentToday = today;
    final String? draftToSave = state.pendingTodayJournalDraft;
    state = state.copyWith(journalSaving: true, clearJournalError: true);

    try {
      if (!ref.mounted) {
        return false;
      }
      final DailyJournal? saved =
          await ref.read(dailyRepositoryProvider).saveDailyJournal(
                date: currentToday,
                note: draftToSave,
                today: currentToday,
              );
      if (!_isUnlocked) {
        return false;
      }

      final Map<CalendarDate, DailyJournal> nextJournals =
          Map<CalendarDate, DailyJournal>.of(state.journalsByDate);
      if (saved == null) {
        nextJournals.remove(currentToday);
      } else {
        nextJournals[currentToday] = saved;
      }

      final bool stillSameDraft = state.pendingTodayJournalDraft == draftToSave;
      state = state.copyWith(
        journalsByDate:
            Map<CalendarDate, DailyJournal>.unmodifiable(nextJournals),
        journalSaving: false,
        journalDirty: !stillSameDraft,
        clearJournalError: true,
      );
      unawaited(ref.read(devicePrefsProvider.notifier).rescheduleReminders());
      return true;
    } on DomainError catch (e) {
      if (_isUnlocked) {
        state = state.copyWith(journalSaving: false, journalError: e.code);
      }
      return false;
    } catch (_) {
      if (_isUnlocked) {
        state = state.copyWith(
          journalSaving: false,
          journalError: DomainErrorCode.validationError,
        );
      }
      return false;
    }
  }

  Future<VaultProfile> updateProfile(VaultProfile profile) async {
    final VaultProfile updated =
        await ref.read(vaultRepositoryProvider).updateProfile(profile);
    if (_isUnlocked) {
      state = state.copyWith(profile: updated);
      ref.read(vaultSessionProvider.notifier).syncNickname(updated.nickname);
    }
    return updated;
  }

  Future<String> exportBackup(BackupFileFormat format) {
    final BackupRepository repo = ref.read(backupRepositoryProvider);
    return switch (format) {
      BackupFileFormat.json => repo.exportJson(today: today),
      BackupFileFormat.csv => repo.exportCsv(today: today),
    };
  }

  Future<BackupImportSummary> importBackup({
    required BackupFileFormat format,
    required String rawText,
    bool allowAnomalies = false,
  }) async {
    final BackupRepository repo = ref.read(backupRepositoryProvider);
    final BackupImportSummary summary = switch (format) {
      BackupFileFormat.json => await repo.importJson(
          rawJson: rawText,
          today: today,
          allowAnomalies: allowAnomalies,
        ),
      BackupFileFormat.csv => await repo.importCsv(
          rawCsv: rawText,
          today: today,
          allowAnomalies: allowAnomalies,
        ),
    };
    await refreshAll();
    return summary;
  }
}
