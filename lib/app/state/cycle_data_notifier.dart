// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/calendar_date.dart';
import '../../data/prefs/device_prefs_store.dart';
import '../../data/repositories/sqlite_prediction_repository.dart';
import '../../data/repositories/sqlite_vault_repository.dart';
import '../../domain/algo/algo_eval.dart';
import '../../domain/algo/cycle_prediction_engine.dart';
import '../../domain/algo/prediction_result.dart';
import '../../domain/algo/v2/contracts_v2.dart';
import '../../domain/entities/entities.dart';
import '../../domain/reminder/reminder_models.dart';
import '../../domain/repositories/repositories.dart';
import '../../domain/rules/cycle_boundary_planner.dart';
import '../../domain/vault/vault_models.dart';
import '../../platform/file_io/file_io_service.dart';
import '../kernel_providers.dart';

/// Passive local timezone jump prompt metadata (`#4`; zero GPS/location data).
final class TzJumpPrompt {
  const TzJumpPrompt({
    required this.deltaHours,
    required this.currentOffsetMin,
    required this.previousOffsetMin,
    required this.cycleStartToken,
  });

  final double deltaHours;
  final int currentOffsetMin;
  final int previousOffsetMin;
  final String cycleStartToken;

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'deltaHours': deltaHours,
        'currentOffsetMin': currentOffsetMin,
        'previousOffsetMin': previousOffsetMin,
        'cycleStartToken': cycleStartToken,
      };
}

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
    this.weightLogs = const <WeightLog>[],
    this.cycleSignals = const <CycleSignal>[],
    this.modelVersion,
    this.activeModalityMask = 0,
    this.suggestDisruptorPrompt = false,
    this.weightShiftWidened = false,
    this.mucusNarrowed = false,
    this.ppgShiftDetected = false,
    this.tzJumpPrompt,
    this.traceDiagnostics,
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
  final List<WeightLog> weightLogs;
  final List<CycleSignal> cycleSignals;
  final String? modelVersion;
  final int activeModalityMask;
  final bool suggestDisruptorPrompt;
  final bool weightShiftWidened;
  final bool mucusNarrowed;
  final bool ppgShiftDetected;
  final TzJumpPrompt? tzJumpPrompt;
  final Map<String, Object?>? traceDiagnostics;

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
    List<WeightLog>? weightLogs,
    List<CycleSignal>? cycleSignals,
    String? modelVersion,
    bool clearModelVersion = false,
    int? activeModalityMask,
    bool? suggestDisruptorPrompt,
    bool? weightShiftWidened,
    bool? mucusNarrowed,
    bool? ppgShiftDetected,
    TzJumpPrompt? tzJumpPrompt,
    bool clearTzJumpPrompt = false,
    Map<String, Object?>? traceDiagnostics,
    bool clearTraceDiagnostics = false,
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
      weightLogs: weightLogs ?? this.weightLogs,
      cycleSignals: cycleSignals ?? this.cycleSignals,
      modelVersion:
          clearModelVersion ? null : (modelVersion ?? this.modelVersion),
      activeModalityMask: activeModalityMask ?? this.activeModalityMask,
      suggestDisruptorPrompt:
          suggestDisruptorPrompt ?? this.suggestDisruptorPrompt,
      weightShiftWidened: weightShiftWidened ?? this.weightShiftWidened,
      mucusNarrowed: mucusNarrowed ?? this.mucusNarrowed,
      ppgShiftDetected: ppgShiftDetected ?? this.ppgShiftDetected,
      tzJumpPrompt:
          clearTzJumpPrompt ? null : (tzJumpPrompt ?? this.tzJumpPrompt),
      traceDiagnostics: clearTraceDiagnostics
          ? null
          : (traceDiagnostics ?? this.traceDiagnostics),
    );
  }
}

/// Central reactive coordinator for decrypted cycle, prediction, daily record,
/// shared today-journal draft/flush (`Patch #3`), profile, and backup flows.
class CycleDataNotifier extends Notifier<CycleDataSnapshot> {
  static const Duration journalDebounceDuration = Duration(milliseconds: 450);

  Timer? _journalDebounceTimer;
  int _refreshEpoch = 0;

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

    final int epoch = ++_refreshEpoch;
    final CalendarDate currentToday = today;
    state = state.copyWith(busy: true, clearLastError: true);

    try {
      final VaultRepository vaultRepo = ref.read(vaultRepositoryProvider);
      final CycleRepository cycleRepo = ref.read(cycleRepositoryProvider);
      final PredictionRepository predRepo =
          ref.read(predictionRepositoryProvider);
      final DailyRepository dailyRepo = ref.read(dailyRepositoryProvider);
      final WeightLogRepository weightRepo =
          ref.read(weightLogRepositoryProvider);
      final CycleSignalRepository signalRepo =
          ref.read(cycleSignalRepositoryProvider);
      final BackupRepository backupRepo = ref.read(backupRepositoryProvider);
      final CyclePredictionEngine engine =
          ref.read(cyclePredictionEngineProvider);

      final VaultProfile profile = await vaultRepo.getProfile();
      final List<Cycle> cyclesAsc = await cycleRepo.listCyclesAscending();
      final List<WeightLog> weightLogs = await weightRepo.listWeightLogs();
      final List<CycleSignal> cycleSignals = await signalRepo.listSignals();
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
      // SEAM2-005: derive actual cycle gaps from `cyclesAsc` so abnormal
      // `<7 || >90d` gaps are excluded from both evaluationReport & backtest.
      final Map<CalendarDate, int> gapByActualDate =
          AlgoEval.resolveActualCycleGapDays(cyclesAsc);
      final List<PredictionEvaluationInput> evalInputs = predictions
          .map(
            (Prediction p) => PredictionEvaluationInput(
              id: p.id,
              predictedDate: p.predictedDate,
              predictedStartLower: p.predictedStartLower,
              predictedStartUpper: p.predictedStartUpper,
              actualDate: p.actualDate,
              createdAt: p.createdAtUtc,
              actualCycleGapDays: p.actualDate == null
                  ? null
                  : gapByActualDate[p.actualDate!],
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

      CalendarDate? dismissedCycleStart;
      if (vaultRepo is SqliteVaultRepository) {
        final DevicePrefsRepository devicePrefsRepo =
            ref.read(devicePrefsRepositoryProvider);
        if (devicePrefsRepo is JsonDevicePrefsRepository) {
          try {
            dismissedCycleStart =
                await vaultRepo.migrateLegacyDismissedTzTokenIfMatched(
              devicePrefsStore: devicePrefsRepo,
              latestCycleStart:
                  cyclesAsc.isEmpty ? null : cyclesAsc.last.periodStart,
            );
          } catch (_) {
            // Non-critical device_prefs errors must never brick hydration (`BRG-007`).
            dismissedCycleStart = await vaultRepo.getDismissedTzCycleStart();
          }
        } else {
          dismissedCycleStart = await vaultRepo.getDismissedTzCycleStart();
        }
      }

      if (!_isUnlocked || epoch != _refreshEpoch) {
        return;
      }

      if (vaultRepo is SqliteVaultRepository) {
        ref.read(devicePrefsProvider.notifier).setDismissedTzPromptCycleStart(
              dismissedCycleStart == null
                  ? null
                  : JsonDevicePrefsRepository.opaqueCycleStartToken(
                      dismissedCycleStart,
                    ),
            );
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

      final Map<String, Object?> meta =
          predResult?.metadata ?? const <String, Object?>{};
      final int modalityMask = meta['active_modality_mask'] is int
          ? meta['active_modality_mask']! as int
          : 0;
      final bool suggestDisruptor = meta['suggest_disruptor_prompt'] == true;
      final Object? rawWeightDelta = meta['weight_delta_90d_pct'];
      final bool weightShiftWidened = rawWeightDelta is num &&
          rawWeightDelta.isFinite &&
          rawWeightDelta.abs() >= 0.05;
      final bool mucusNarrowed = meta['mucus_peak_confirmed'] == true;
      final bool ppgShiftDetected = meta['ppg_shift_detected'] == true;
      final Object? rawDiagnostics = meta['trace_diagnostics'];
      final Map<String, Object?>? traceDiagnostics =
          rawDiagnostics is Map<String, Object?>
              ? Map<String, Object?>.unmodifiable(rawDiagnostics)
              : null;

      final TzJumpPrompt? effectiveTzPrompt = _reconcileTzJumpPrompt(
        existing: state.tzJumpPrompt,
        cyclesAsc: cyclesAsc,
        devicePrefs: ref.read(devicePrefsProvider),
        encryptedDismissedCycleStart: dismissedCycleStart,
      );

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
        weightLogs: List<WeightLog>.unmodifiable(weightLogs),
        cycleSignals: List<CycleSignal>.unmodifiable(cycleSignals),
        modelVersion: predResult?.modelVersion ??
            currentFuturePrediction?.modelVersion,
        activeModalityMask: modalityMask,
        suggestDisruptorPrompt: suggestDisruptor,
        weightShiftWidened: weightShiftWidened,
        mucusNarrowed: mucusNarrowed,
        ppgShiftDetected: ppgShiftDetected,
        tzJumpPrompt: effectiveTzPrompt,
        traceDiagnostics: traceDiagnostics,
      );
      unawaited(ref.read(devicePrefsProvider.notifier).rescheduleReminders());
    } on DomainError catch (e) {
      if (_isUnlocked && epoch == _refreshEpoch) {
        state = state.copyWith(busy: false, lastError: e.code);
      }
    } catch (_) {
      if (_isUnlocked && epoch == _refreshEpoch) {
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
    _refreshEpoch += 1;
    _cancelJournalDebounceTimer();
    state = const CycleDataSnapshot();
  }

  Future<Cycle> addCycle({
    required CalendarDate periodStart,
    CalendarDate? periodEnd,
    int disruptorFlags = 0,
    String? note,
  }) async {
    final Cycle created = await ref.read(cycleRepositoryProvider).addCycle(
          periodStart: periodStart,
          periodEnd: periodEnd,
          disruptorFlags: disruptorFlags,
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
    int disruptorFlags = 0,
    String? note,
  }) async {
    final Cycle updated = await ref.read(cycleRepositoryProvider).updateCycle(
          id: id,
          periodStart: periodStart,
          periodEnd: periodEnd,
          disruptorFlags: disruptorFlags,
          note: note,
          today: today,
        );
    await refreshAll();
    return updated;
  }

  Future<Cycle> setCycleDisruptors({
    required int id,
    required int disruptorFlags,
  }) async {
    final Cycle updated =
        await ref.read(cycleRepositoryProvider).setCycleDisruptors(
              id: id,
              disruptorFlags: disruptorFlags,
              today: today,
            );
    await refreshAll();
    return updated;
  }

  Future<void> _refreshPredictionForSignalChange() async {
    final PredictionRepository predRepo =
        ref.read(predictionRepositoryProvider);
    if (predRepo is SqlitePredictionRepository) {
      await predRepo.refreshUnverifiedPrediction(
        today: today,
        engine: ref.read(cyclePredictionEngineProvider),
      );
    }
  }

  Future<WeightLog> upsertWeightLog({
    required CalendarDate recordedDate,
    required double weightKg,
  }) async {
    final CalendarDate currentToday = today;
    if (recordedDate > currentToday) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'recordedDate cannot be after today.',
        field: 'recordedDate',
      );
    }
    final WeightLog saved =
        await ref.read(weightLogRepositoryProvider).upsertWeightLog(
              recordedDate: recordedDate,
              weightKg: weightKg,
              today: currentToday,
            );
    await _refreshPredictionForSignalChange();
    await refreshAll();
    return saved;
  }

  Future<bool> deleteWeightLog(CalendarDate recordedDate) async {
    final bool deleted =
        await ref.read(weightLogRepositoryProvider).deleteWeightLog(recordedDate);
    if (deleted) {
      await _refreshPredictionForSignalChange();
      await refreshAll();
    }
    return deleted;
  }

  Future<CycleSignal?> upsertMucus({
    required CalendarDate recordedDate,
    required String? tier,
  }) async {
    if (recordedDate != today) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Cervical mucus observation can only be recorded for today.',
        field: 'recordedDate',
      );
    }
    final CycleSignalRepository repo = ref.read(cycleSignalRepositoryProvider);
    if (tier == null) {
      await repo.deleteSignal(
        recordedDate: recordedDate,
        signalType: CycleSignal.typeCervicalMucus,
      );
      await _refreshPredictionForSignalChange();
      await refreshAll();
      return null;
    }
    final CycleSignal saved = await repo.upsertSignal(
      CycleSignal(
        recordedDate: recordedDate,
        signalType: CycleSignal.typeCervicalMucus,
        valueText: tier,
        accepted: true,
      ),
    );
    await _refreshPredictionForSignalChange();
    await refreshAll();
    return saved;
  }

  /// Reports passive local UTC offset (`#4`; zero GPS/network/city info).
  /// Detects jumps `>= 240 min` (4 h) without repeating once dismissed for the
  /// current cycle or once travel/jet-lag disruptor flag is already set.
  Future<({
    bool jumpDetected,
    double deltaHours,
    bool promptPending,
    String? cycleStartToken,
  })> reportTimezoneOffset(int utcOffsetMinutes) async {
    if (utcOffsetMinutes < -720 || utcOffsetMinutes > 840) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'utcOffsetMinutes must be in [-720, 840].',
        field: 'utcOffsetMinutes',
      );
    }

    final DevicePrefs prefs = ref.read(devicePrefsProvider);
    final int? previous = prefs.lastTzOffsetMin;
    final CalendarDate currentToday = today;

    await ref.read(cycleSignalRepositoryProvider).upsertSignal(
          CycleSignal(
            recordedDate: currentToday,
            signalType: CycleSignal.typeTzOffsetMin,
            valueNum: utcOffsetMinutes.toDouble(),
            accepted: true,
          ),
        );
    await ref
        .read(devicePrefsProvider.notifier)
        .setLastTzOffsetMin(utcOffsetMinutes);

    final int deltaMin =
        previous == null ? 0 : (utcOffsetMinutes - previous).abs();
    final double deltaHours = deltaMin / 60.0;
    final bool jumpDetected = previous != null && deltaMin >= 240;

    if (!state.loaded) {
      await refreshAll();
    }
    final List<Cycle> cyclesAsc = state.cyclesAsc;
    if (!jumpDetected || cyclesAsc.isEmpty) {
      return (
        jumpDetected: jumpDetected,
        deltaHours: deltaHours,
        promptPending: false,
        cycleStartToken: null,
      );
    }

    final Cycle latest = cyclesAsc.last;
    final String token =
        JsonDevicePrefsRepository.opaqueCycleStartToken(latest.periodStart);
    final bool alreadyTravel =
        (latest.disruptorFlags & kDisruptorTravelJetlag) != 0;
    final VaultRepository vaultRepo = ref.read(vaultRepositoryProvider);
    bool alreadyDismissed;
    if (vaultRepo is SqliteVaultRepository) {
      final CalendarDate? dismissedDate =
          await vaultRepo.getDismissedTzCycleStart();
      alreadyDismissed = dismissedDate == latest.periodStart;
    } else {
      alreadyDismissed = prefs.dismissedTzPromptCycleStart == token;
    }
    final bool promptPending = !alreadyTravel && !alreadyDismissed;

    if (_isUnlocked) {
      if (promptPending) {
        state = state.copyWith(
          tzJumpPrompt: TzJumpPrompt(
            deltaHours: deltaHours,
            currentOffsetMin: utcOffsetMinutes,
            previousOffsetMin: previous,
            cycleStartToken: token,
          ),
        );
      } else {
        state = state.copyWith(clearTzJumpPrompt: true);
      }
    }

    if (jumpDetected) {
      await _refreshPredictionForSignalChange();
    }
    await refreshAll();
    return (
      jumpDetected: true,
      deltaHours: deltaHours,
      promptPending: promptPending,
      cycleStartToken: token,
    );
  }

  Future<void> dismissTzPrompt(String cycleStartToken) async {
    if (!JsonDevicePrefsRepository.isValidOpaqueTzToken(cycleStartToken)) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Invalid cycleStartToken.',
        field: 'cycleStartToken',
      );
    }
    if (!state.loaded) {
      await refreshAll();
    }
    CalendarDate? matchedCycleStart;
    for (final Cycle cycle in state.cyclesAsc.reversed) {
      if (JsonDevicePrefsRepository.opaqueCycleStartToken(cycle.periodStart) ==
          cycleStartToken) {
        matchedCycleStart = cycle.periodStart;
        break;
      }
    }
    final VaultRepository vaultRepo = ref.read(vaultRepositoryProvider);
    if (vaultRepo is SqliteVaultRepository) {
      if (matchedCycleStart != null) {
        await vaultRepo.setDismissedTzCycleStart(matchedCycleStart);
        ref
            .read(devicePrefsProvider.notifier)
            .setDismissedTzPromptCycleStart(cycleStartToken);
      }
    } else {
      ref
          .read(devicePrefsProvider.notifier)
          .setDismissedTzPromptCycleStart(cycleStartToken);
    }
    if (_isUnlocked && state.tzJumpPrompt?.cycleStartToken == cycleStartToken) {
      state = state.copyWith(clearTzJumpPrompt: true);
    }
  }

  static TzJumpPrompt? _reconcileTzJumpPrompt({
    required TzJumpPrompt? existing,
    required List<Cycle> cyclesAsc,
    required DevicePrefs devicePrefs,
    CalendarDate? encryptedDismissedCycleStart,
  }) {
    if (existing == null || cyclesAsc.isEmpty) {
      return null;
    }
    final Cycle latest = cyclesAsc.last;
    final String token =
        JsonDevicePrefsRepository.opaqueCycleStartToken(latest.periodStart);
    if (existing.cycleStartToken != token) {
      return null;
    }
    if ((latest.disruptorFlags & kDisruptorTravelJetlag) != 0) {
      return null;
    }
    if (encryptedDismissedCycleStart != null &&
        encryptedDismissedCycleStart == latest.periodStart) {
      return null;
    }
    if (devicePrefs.dismissedTzPromptCycleStart == token) {
      return null;
    }
    return existing;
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
      unawaited(ref.read(devicePrefsProvider.notifier).rescheduleReminders());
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
      await _refreshPredictionForSignalChange();
      await refreshAll();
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
