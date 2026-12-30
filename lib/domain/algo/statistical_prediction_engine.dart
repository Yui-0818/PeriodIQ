// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:periodiq/domain/algo/algo_ovulation.dart';
import 'package:periodiq/domain/algo/algo_stats.dart';
import 'package:periodiq/domain/algo/algo_trace.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/feature_requirement.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';
import 'package:periodiq/domain/entities/cycle.dart';

/// Pure-Dart 1:1 port of `ModelRecomputeService.recomputeDerivedFields`.
abstract final class CycleDerivedCalculator {
  /// Sorts [cycles] ascending by `periodStart` and deterministically derives
  /// `periodDays`, `cycleLength` (7..90 days, else `null`), and `isAnomalous`.
  static List<Cycle> deriveAll(List<Cycle> cycles) {
    if (cycles.isEmpty) {
      return const <Cycle>[];
    }

    final sorted = _sortCyclesDeterministically(cycles);

    CalendarDate? prevStart;
    final prevLegalLengths = <double>[];
    final derived = <Cycle>[];

    for (final cycle in sorted) {
      final int? periodDays = cycle.periodEnd == null
          ? null
          : PyMath.daysBetween(cycle.periodStart, cycle.periodEnd!) + 1;

      double? cycleLength;
      var isAnomalous = false;
      final prev = prevStart;
      if (prev != null) {
        final raw = PyMath.daysBetween(prev, cycle.periodStart);
        if (raw < AlgoConfig.minCycleDays || raw > AlgoConfig.maxCycleDays) {
          isAnomalous = true;
        } else {
          final rawDouble = raw.toDouble();
          cycleLength = rawDouble;
          if (prevLegalLengths.length >= 2 &&
              (rawDouble - PyMath.median(prevLegalLengths)).abs() >
                  AlgoConfig.anomalyDeviationThreshold) {
            isAnomalous = true;
          }
          prevLegalLengths.add(rawDouble);
        }
      }
      prevStart = cycle.periodStart;

      derived.add(
        Cycle(
          id: cycle.id,
          periodStart: cycle.periodStart,
          periodEnd: cycle.periodEnd,
          cycleLength: cycleLength,
          periodDays: periodDays,
          isAnomalous: isAnomalous,
          disruptorFlags: cycle.disruptorFlags,
          note: cycle.note,
          createdAtUtc: cycle.createdAtUtc,
        ),
      );
    }

    return List<Cycle>.unmodifiable(derived);
  }

  /// Extracts legal cycle lengths in `[7..90]` from [derivedCycles].
  static List<double> legalLengthsFrom(List<Cycle> derivedCycles) {
    final lo = AlgoConfig.minCycleDays.toDouble();
    final hi = AlgoConfig.maxCycleDays.toDouble();
    return derivedCycles
        .map((Cycle c) => c.cycleLength)
        .whereType<double>()
        .where((double len) => len >= lo && len <= hi)
        .toList(growable: false);
  }
  static List<Cycle> _sortCyclesDeterministically(List<Cycle> cycles) {
    if (cycles.length <= 1) {
      return List<Cycle>.of(cycles);
    }
    final indexed = List<({int index, Cycle cycle})>.generate(
      cycles.length,
      (int i) => (index: i, cycle: cycles[i]),
      growable: false,
    )..sort((a, b) {
        final cmp = a.cycle.periodStart.compareTo(b.cycle.periodStart);
        if (cmp != 0) return cmp;
        final idCmp = (a.cycle.id ?? 0).compareTo(b.cycle.id ?? 0);
        if (idCmp != 0) return idCmp;
        return a.index.compareTo(b.index);
      });
    return indexed.map((e) => e.cycle).toList(growable: false);
  }
}

/// Tracking maturity / anomaly status state machine matching `PiqRouter.kt`
/// and `analysis.py`.
enum CycleTrackingStatus {
  empty,
  cold,
  warming,
  stable,
  mature,
  anomalyAlert,
}

/// Summary statistics computed from cycle records.
final class CycleStatsSummary {
  final int totalRecords;
  final int totalCycles;
  final double? avgCycleLength;
  final double? avgPeriodDays;
  final double? shortestCycle;
  final double? longestCycle;
  final int anomalousCount;
  final int recentAnomalousCount;
  final CycleTrackingStatus status;

  const CycleStatsSummary({
    required this.totalRecords,
    required this.totalCycles,
    this.avgCycleLength,
    this.avgPeriodDays,
    this.shortestCycle,
    this.longestCycle,
    required this.anomalousCount,
    required this.recentAnomalousCount,
    required this.status,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CycleStatsSummary &&
          totalRecords == other.totalRecords &&
          totalCycles == other.totalCycles &&
          avgCycleLength == other.avgCycleLength &&
          avgPeriodDays == other.avgPeriodDays &&
          shortestCycle == other.shortestCycle &&
          longestCycle == other.longestCycle &&
          anomalousCount == other.anomalousCount &&
          recentAnomalousCount == other.recentAnomalousCount &&
          status == other.status;

  @override
  int get hashCode => Object.hash(
        totalRecords,
        totalCycles,
        avgCycleLength,
        avgPeriodDays,
        shortestCycle,
        longestCycle,
        anomalousCount,
        recentAnomalousCount,
        status,
      );
}

/// Pure-Dart 1:1 port of `PiqRouter.cycleStats` & `analysis.py` stats logic.
abstract final class CycleStatsCalculator {
  static const int _recordsColdMax = 2;
  static const int _recordsWarmingMax = 5;
  static const int _recordsStableMax = 10;

  static CycleStatsSummary summarize(List<Cycle> cycles) {
    if (cycles.isEmpty) {
      return const CycleStatsSummary(
        totalRecords: 0,
        totalCycles: 0,
        anomalousCount: 0,
        recentAnomalousCount: 0,
        status: CycleTrackingStatus.empty,
      );
    }

    final sortedAsc = CycleDerivedCalculator._sortCyclesDeterministically(cycles);

    final lo = AlgoConfig.minCycleDays.toDouble();
    final hi = AlgoConfig.maxCycleDays.toDouble();
    final validLengths = <double>[];
    final periodDaysList = <int>[];
    var anomalousCount = 0;

    for (final c in sortedAsc) {
      final len = c.cycleLength;
      if (len != null && len >= lo && len <= hi) {
        validLengths.add(len);
      }
      if (c.periodEnd != null && c.periodDays != null && c.periodDays! >= 1) {
        periodDaysList.add(c.periodDays!);
      }
      if (c.isAnomalous) {
        anomalousCount++;
      }
    }

    double? avgCycle;
    double? shortest;
    double? longest;
    if (validLengths.isNotEmpty) {
      var sum = 0.0;
      var minVal = validLengths.first;
      var maxVal = validLengths.first;
      for (final len in validLengths) {
        sum += len;
        if (len < minVal) minVal = len;
        if (len > maxVal) maxVal = len;
      }
      avgCycle = PyMath.roundTo(sum / validLengths.length, 2);
      shortest = minVal;
      longest = maxVal;
    }

    double? avgPeriod;
    if (periodDaysList.isNotEmpty) {
      var sum = 0;
      for (final d in periodDaysList) {
        sum += d;
      }
      avgPeriod = PyMath.roundTo(sum.toDouble() / periodDaysList.length, 2);
    }

    final recentStart = sortedAsc.length > AlgoConfig.anomalyConsecutiveThreshold
        ? sortedAsc.length - AlgoConfig.anomalyConsecutiveThreshold
        : 0;
    var recentAnomalous = 0;
    for (var i = recentStart; i < sortedAsc.length; i++) {
      if (sortedAsc[i].isAnomalous) {
        recentAnomalous++;
      }
    }

    final status = determineStatus(sortedAsc.length, recentAnomalous);

    return CycleStatsSummary(
      totalRecords: sortedAsc.length,
      totalCycles: validLengths.length,
      avgCycleLength: avgCycle,
      avgPeriodDays: avgPeriod,
      shortestCycle: shortest,
      longestCycle: longest,
      anomalousCount: anomalousCount,
      recentAnomalousCount: recentAnomalous,
      status: status,
    );
  }

  static CycleTrackingStatus determineStatus(
    int totalRecords,
    int recentAnomalous,
  ) {
    if (totalRecords == 0) {
      return CycleTrackingStatus.empty;
    }
    if (recentAnomalous >= AlgoConfig.anomalyConsecutiveThreshold) {
      return CycleTrackingStatus.anomalyAlert;
    }
    if (totalRecords <= _recordsColdMax) {
      return CycleTrackingStatus.cold;
    }
    if (totalRecords <= _recordsWarmingMax) {
      return CycleTrackingStatus.warming;
    }
    if (totalRecords <= _recordsStableMax) {
      return CycleTrackingStatus.stable;
    }
    return CycleTrackingStatus.mature;
  }
}

/// Pure-Dart statistical Bayesian prediction engine implementing
/// [CyclePredictionEngine].
final class StatisticalPredictionEngine implements CyclePredictionEngine {
  static final Set<FeatureRequirement> _requiredFeatures =
      Set<FeatureRequirement>.unmodifiable(<FeatureRequirement>{
    FeatureRequirement.cycles,
    FeatureRequirement.statisticalState,
  });

  const StatisticalPredictionEngine();

  @override
  String get engineId => 'statistical_bayesian_v1';

  @override
  Set<FeatureRequirement> get requiredFeatures => _requiredFeatures;

  @override
  PredictionResult? predict(PredictionContext context) {
    final prepared = _prepareInputs(context);
    if (prepared == null) {
      return null;
    }

    final next = AlgoStats.predictNextPeriod(
      lastPeriodStart: prepared.latest.periodStart,
      cycleLengths: prepared.lengths,
      prevEma: prepared.prevEma,
    );
    final predictedDate = next.predictedDate;
    final windowLower = next.predictedStartLower;
    final windowUpper = next.predictedStartUpper;
    if (predictedDate == null || windowLower == null || windowUpper == null) {
      return null;
    }

    final periodDaysHistory = prepared.derived
        .where(
          (Cycle c) =>
              c.periodEnd != null && c.periodDays != null && c.periodDays! >= 1,
        )
        .map((Cycle c) => c.periodDays!.toDouble())
        .toList(growable: false);
    final int? predictedPeriodDays = periodDaysHistory.isEmpty
        ? null
        : PyMath.intRound(PyMath.median(periodDaysHistory));

    final ovulationEstimate = AlgoOvulation.compute(
      predictedPeriodDate: predictedDate,
      currentPeriodStart: prepared.latest.periodStart,
      currentPeriodEnd: prepared.latest.periodEnd,
      cycleStd: next.modelParams.stdCycle,
      predictedPeriodDays: predictedPeriodDays,
      confidence: next.confidence,
    );

    final trace = AlgoTrace.predictionTrace(
      lastPeriodStart: prepared.latest.periodStart,
      cycleLengths: prepared.lengths,
      prevEma: prepared.prevEma,
    );

    return PredictionResult(
      predictedDate: predictedDate,
      windowLower: windowLower,
      windowUpper: windowUpper,
      confidence: next.confidence,
      ovulationWindow: ovulationEstimate.ovulationWindow,
      ovulationEstimate: ovulationEstimate,
      modelVersion: next.modelVersion,
      modelParamsJson: jsonEncode(next.modelParams.toJsonMap()),
      trace: trace,
    );
  }

  @override
  PredictionTrace? explain(PredictionContext context) {
    final prepared = _prepareInputs(context);
    if (prepared == null) {
      return null;
    }

    return AlgoTrace.predictionTrace(
      lastPeriodStart: prepared.latest.periodStart,
      cycleLengths: prepared.lengths,
      prevEma: prepared.prevEma,
    );
  }

  _PreparedStatisticalInputs? _prepareInputs(PredictionContext context) {
    final safe = context.asOfReferenceDate();
    final safeCycles = safe.cycles;
    if (safeCycles == null || safeCycles.isEmpty) {
      return null;
    }

    final derived = CycleDerivedCalculator.deriveAll(safeCycles);
    final lengths = CycleDerivedCalculator.legalLengthsFrom(derived);
    final latest = derived.last;
    final rawPrevEma = safe.statisticalState?.prevEma;
    final prevEma = (rawPrevEma != null && rawPrevEma.isFinite)
        ? rawPrevEma
        : AlgoStats.replayEma(lengths, excludeLast: true);

    return (
      derived: derived,
      lengths: lengths,
      latest: latest,
      prevEma: prevEma,
    );
  }
}

typedef _PreparedStatisticalInputs = ({
  List<Cycle> derived,
  List<double> lengths,
  Cycle latest,
  double prevEma,
});
