// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:periodiq/domain/algo/algo_stats.dart';

/// Existing statistical model state supplied to [AlgoBayesian.onNewCycleAdded].
final class CurrentModelParams {
  final List<double> cycleLengths;
  final double meanCycle;
  final double stdCycle;
  final int nRecords;
  final double emaCycle;
  final double priorMean;
  final double priorStd;
  final double priorWeight;

  const CurrentModelParams({
    required this.cycleLengths,
    required this.meanCycle,
    required this.stdCycle,
    required this.nRecords,
    required this.emaCycle,
    required this.priorMean,
    required this.priorStd,
    required this.priorWeight,
  });
}

/// Updated model parameters returned by [AlgoBayesian.onNewCycleAdded].
final class UpdatedModelParams {
  final double meanCycle;
  final double stdCycle;
  final int nRecords;
  final double emaCycle;
  final double priorMean;
  final double priorStd;
  final double priorWeight;
  final double? nEff;
  final int? droppedIllegal;
  final bool? bayesApplied;
  final double? shrinkIrregularity;

  const UpdatedModelParams({
    required this.meanCycle,
    required this.stdCycle,
    required this.nRecords,
    required this.emaCycle,
    required this.priorMean,
    required this.priorStd,
    required this.priorWeight,
    this.nEff,
    this.droppedIllegal,
    this.bayesApplied,
    this.shrinkIrregularity,
  });

  Map<String, Object?> toJsonMap() {
    final map = <String, Object?>{
      'mean_cycle': meanCycle,
      'std_cycle': stdCycle,
      'n_records': nRecords,
      'ema_cycle': emaCycle,
      'prior_mean': priorMean,
      'prior_std': priorStd,
      'prior_weight': priorWeight,
    };
    if (nEff != null) {
      map['n_eff'] = nEff;
    }
    if (droppedIllegal != null) {
      map['dropped_illegal'] = droppedIllegal;
    }
    if (bayesApplied != null) {
      map['bayes_applied'] = bayesApplied;
    }
    if (shrinkIrregularity != null) {
      map['shrink_irregularity'] = shrinkIrregularity;
    }
    return map;
  }
}

/// Combined incremental update output returned by [AlgoBayesian.onNewCycleAdded].
final class OnNewCycleResult {
  final UpdatedModelParams modelParams;
  final PredictNextPeriodResult prediction;
  final bool isAnomalous;
  final bool isHardInvalid;
  final int? cycleLength;

  const OnNewCycleResult({
    required this.modelParams,
    required this.prediction,
    required this.isAnomalous,
    required this.isHardInvalid,
    required this.cycleLength,
  });

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'model_params': modelParams.toJsonMap(),
        'prediction': prediction.toJsonMap(),
        'is_anomalous': isAnomalous,
        'is_hard_invalid': isHardInvalid,
        'cycle_length': cycleLength,
      };
}

/// Pure-Dart 1:1 port of `AlgoBayesian.kt` / `app/algo/bayesian.py`.
abstract final class AlgoBayesian {
  static ({double muPost, double sigmaPost}) bayesianUpdate(
    double priorMean,
    double priorStd,
    List<double> observations, {
    double minSigma = AlgoConfig.minStd,
    List<double>? weights,
  }) =>
      AlgoStats.normalConjugatePosterior(
        priorMean,
        priorStd,
        observations,
        minSigma: minSigma,
        weights: weights,
      );

  static double priorWeight(
    double n, {
    double k = AlgoConfig.priorDecayK,
  }) =>
      1.0 / (1.0 + n / k);

  /// Legacy incremental helper retained for frozen `stat-v1` golden-vector
  /// parity (no live production callers).
  ///
  /// Filters illegal/non-finite entries from [CurrentModelParams.cycleLengths],
  /// sanitizes non-finite model parameters when returning preserved state, and
  /// avoids pulling the prediction anchor backward on negative intervals.
  /// Positive hard-invalid intervals (`5`, `95`, etc.) continue to echo
  /// [currentParams] verbatim on `modelParams` to preserve `0/13` drift on
  /// `on_new_cycle_added` golden vectors.
  static OnNewCycleResult onNewCycleAdded({
    required CalendarDate newStart,
    required CalendarDate? prevStart,
    required CurrentModelParams currentParams,
  }) {
    final int? cycleLength =
        prevStart == null ? null : PyMath.daysBetween(prevStart, newStart);

    final historicalCycles = AlgoStats.legalCycles(currentParams.cycleLengths);
    var isAnomalous = false;
    var isHardInvalid = false;

    if (cycleLength != null) {
      if (cycleLength < AlgoConfig.minCycleDays ||
          cycleLength > AlgoConfig.maxCycleDays) {
        isAnomalous = true;
        isHardInvalid = true;
      } else if (historicalCycles.length >= 2 &&
          (cycleLength.toDouble() - PyMath.median(historicalCycles)).abs() >
              AlgoConfig.anomalyDeviationThreshold) {
        isAnomalous = true;
      }
    }

    final allCycles = cycleLength != null && !isHardInvalid
        ? <double>[...historicalCycles, cycleLength.toDouble()]
        : List<double>.of(historicalCycles);

    final UpdatedModelParams newModelParams;
    if (cycleLength == null || isHardInvalid) {
      newModelParams = UpdatedModelParams(
        meanCycle: _finiteOr(currentParams.meanCycle, AlgoConfig.priorMean),
        stdCycle: _finiteOr(currentParams.stdCycle, AlgoConfig.priorStd),
        nRecords: currentParams.nRecords,
        emaCycle: _finiteOr(currentParams.emaCycle, AlgoConfig.priorMean),
        priorMean: _finiteOr(currentParams.priorMean, AlgoConfig.priorMean),
        priorStd: _finiteOr(currentParams.priorStd, AlgoConfig.priorStd),
        priorWeight: _finiteOr(currentParams.priorWeight, 1.0),
      );
    } else {
      final prevEma = AlgoStats.replayEma(allCycles, excludeLast: true);
      final core = AlgoStats.predictCore(allCycles, prevEma);
      newModelParams = UpdatedModelParams(
        meanCycle: core.predictedCycle,
        stdCycle: core.std,
        nRecords: core.n,
        emaCycle: core.newEma,
        priorMean: core.muPost,
        priorStd: core.sigmaPost,
        priorWeight: core.priorWeight,
        nEff: core.nEff,
        droppedIllegal: core.droppedIllegal,
        bayesApplied: core.bayesApplied,
        shrinkIrregularity: core.shrinkIrregularity,
      );
    }

    final anchorStart =
        (cycleLength != null && cycleLength < 0 && prevStart != null)
            ? prevStart
            : newStart;
    final prediction = AlgoStats.predictNextPeriod(
      lastPeriodStart: anchorStart,
      cycleLengths: allCycles,
      prevEma: AlgoStats.replayEma(allCycles, excludeLast: true),
    );

    return OnNewCycleResult(
      modelParams: newModelParams,
      prediction: prediction,
      isAnomalous: isAnomalous,
      isHardInvalid: isHardInvalid,
      cycleLength: cycleLength,
    );
  }

  static double _finiteOr(double value, double fallback) =>
      value.isFinite ? value : fallback;
}
