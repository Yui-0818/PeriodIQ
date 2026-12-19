// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/algo/signal_value.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';

/// Optional persisted state snapshot used by statistical prediction engines.
final class StatisticalModelState {
  final double? prevEma;
  final double? meanCycle;
  final double? stdCycle;
  final int? nRecords;
  final double? priorMean;
  final double? priorStd;
  final double? priorWeight;

  const StatisticalModelState({
    this.prevEma,
    this.meanCycle,
    this.stdCycle,
    this.nRecords,
    this.priorMean,
    this.priorStd,
    this.priorWeight,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StatisticalModelState &&
          prevEma == other.prevEma &&
          meanCycle == other.meanCycle &&
          stdCycle == other.stdCycle &&
          nRecords == other.nRecords &&
          priorMean == other.priorMean &&
          priorStd == other.priorStd &&
          priorWeight == other.priorWeight;

  @override
  int get hashCode => Object.hash(
        prevEma,
        meanCycle,
        stdCycle,
        nRecords,
        priorMean,
        priorStd,
        priorWeight,
      );

  @override
  String toString() =>
      'StatisticalModelState(prevEma: $prevEma, meanCycle: $meanCycle, '
      'stdCycle: $stdCycle, nRecords: $nRecords, priorMean: $priorMean, '
      'priorStd: $priorStd, priorWeight: $priorWeight)';
}

/// Point-in-time prediction input snapshot passed to a [CyclePredictionEngine].
///
/// Only [referenceDate] is required; all feature fields are nullable so callers
/// and future engines can provide exactly the capabilities they require.
final class PredictionContext {
  final CalendarDate referenceDate;
  final List<Cycle>? cycles;
  final List<DailyRecord>? dailyRecords;
  final VaultProfile? profile;
  final StatisticalModelState? statisticalState;
  final Map<String, List<TimedSignal>>? extraSignals;

  const PredictionContext({
    required this.referenceDate,
    this.cycles,
    this.dailyRecords,
    this.profile,
    this.statisticalState,
    this.extraSignals,
  });

  /// Returns `true` if any cycle, daily observation, or extra signal contains
  /// information dated strictly after [referenceDate].
  bool get hasFutureLeakage {
    final cycleList = cycles;
    if (cycleList != null) {
      for (final cycle in cycleList) {
        if (cycle.periodStart > referenceDate) {
          return true;
        }
        if (cycle.periodEnd != null && cycle.periodEnd! > referenceDate) {
          return true;
        }
        if (_cycleLengthCrossesReferenceDate(cycle)) {
          return true;
        }
      }
    }

    final recordList = dailyRecords;
    if (recordList != null) {
      for (final record in recordList) {
        if (record.recordDate > referenceDate) {
          return true;
        }
      }
    }

    final signalsMap = extraSignals;
    if (signalsMap != null) {
      for (final list in signalsMap.values) {
        for (final signal in list) {
          if (signal.date > referenceDate) {
            return true;
          }
        }
      }
    }

    return false;
  }

  /// Returns an immutable point-in-time truncated copy containing zero data
  /// strictly after [referenceDate].
  ///
  /// - Cycles with `periodStart > referenceDate` are dropped.
  /// - Remaining cycles with `periodEnd > referenceDate` have both `periodEnd`
  ///   and `periodDays` cleared to `null`.
  /// - Remaining cycles whose `periodStart + roundHalfEven(cycleLength)` exceeds
  ///   [referenceDate] have `cycleLength` cleared to `null` and `isAnomalous`
  ///   reset to `false`.
  /// - Daily records and extra signals with dates after [referenceDate] are
  ///   excluded; signal map keys that become empty after filtering are omitted.
  PredictionContext asOfReferenceDate() {
    List<Cycle>? safeCycles;
    if (cycles != null) {
      final filtered = <Cycle>[];
      for (final cycle in cycles!) {
        if (cycle.periodStart > referenceDate) {
          continue;
        }
        final clearEnd =
            cycle.periodEnd != null && cycle.periodEnd! > referenceDate;
        final clearLength = _cycleLengthCrossesReferenceDate(cycle);
        if (!clearEnd && !clearLength) {
          filtered.add(cycle);
        } else {
          filtered.add(
            cycle.copyWith(
              clearPeriodEnd: clearEnd,
              clearPeriodDays: clearEnd,
              clearCycleLength: clearLength,
              isAnomalous: clearLength ? false : cycle.isAnomalous,
            ),
          );
        }
      }
      safeCycles = List<Cycle>.unmodifiable(filtered);
    }

    List<DailyRecord>? safeDailyRecords;
    if (dailyRecords != null) {
      safeDailyRecords = List<DailyRecord>.unmodifiable(
        dailyRecords!.where(
          (DailyRecord record) => record.recordDate <= referenceDate,
        ),
      );
    }

    Map<String, List<TimedSignal>>? safeSignals;
    if (extraSignals != null) {
      final filteredMap = <String, List<TimedSignal>>{};
      for (final entry in extraSignals!.entries) {
        final kept = entry.value
            .where((TimedSignal signal) => signal.date <= referenceDate)
            .toList();
        if (kept.isNotEmpty) {
          filteredMap[entry.key] = List<TimedSignal>.unmodifiable(kept);
        }
      }
      safeSignals = Map<String, List<TimedSignal>>.unmodifiable(filteredMap);
    }

    return PredictionContext(
      referenceDate: referenceDate,
      cycles: safeCycles,
      dailyRecords: safeDailyRecords,
      profile: profile,
      statisticalState: statisticalState,
      extraSignals: safeSignals,
    );
  }

  bool _cycleLengthCrossesReferenceDate(Cycle cycle) {
    final len = cycle.cycleLength;
    if (len == null) {
      return false;
    }
    return cycle.periodStart.plusDays(PyMath.roundHalfEven(len)) >
        referenceDate;
  }
}
