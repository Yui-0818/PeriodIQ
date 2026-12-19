// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/statistical_prediction_engine.dart';
import 'package:periodiq/domain/entities/cycle.dart';

/// Input row passed to [AlgoEval.evaluatePredictions].
final class PredictionEvaluationInput {
  final int? id;
  final CalendarDate predictedDate;
  final CalendarDate predictedStartLower;
  final CalendarDate predictedStartUpper;
  final CalendarDate? actualDate;
  final String? createdAt;

  const PredictionEvaluationInput({
    this.id,
    required this.predictedDate,
    required this.predictedStartLower,
    required this.predictedStartUpper,
    this.actualDate,
    this.createdAt,
  });
}

/// Accuracy trend comparing the second half of evaluated predictions to the first.
enum EvaluationTrend {
  improving('improving'),
  degrading('degrading'),
  stable('stable');

  final String wireName;

  const EvaluationTrend(this.wireName);
}

/// Accuracy evaluation report produced by [AlgoEval.evaluatePredictions].
final class PredictionEvaluationReport {
  final String? error;
  final int totalPredictions;
  final int evaluated;
  final Map<int, double> hitRates;
  final double? mae;
  final double? intervalCoverage;
  final double? bias;
  final EvaluationTrend? trend;

  const PredictionEvaluationReport({
    this.error,
    required this.totalPredictions,
    required this.evaluated,
    this.hitRates = const <int, double>{},
    this.mae,
    this.intervalCoverage,
    this.bias,
    this.trend,
  });

  bool get hasEvaluated => error == null && evaluated > 0;

  Map<String, Object?> toJsonMap() {
    if (error != null) {
      return <String, Object?>{'error': error};
    }
    final map = <String, Object?>{
      'total_predictions': totalPredictions,
      'evaluated': evaluated,
    };
    for (final entry in hitRates.entries) {
      map['hit_rate_pm${entry.key}'] = entry.value;
    }
    map['mae'] = mae;
    map['interval_coverage'] = intervalCoverage;
    map['bias'] = bias;
    map['trend'] = trend?.wireName;
    return map;
  }
}

/// Single backtest observation combining persisted verified predictions and
/// leak-free walk-forward replay.
///
/// [signedErrorDays] follows `actualDate - predictedDate` (matching
/// `AlgoEval.bias`): negative = actual earlier, positive = actual later.
final class BacktestSample {
  final CalendarDate predictedDate;
  final CalendarDate actualDate;
  final int signedErrorDays;
  final String source;

  const BacktestSample({
    required this.predictedDate,
    required this.actualDate,
    required this.signedErrorDays,
    required this.source,
  });

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'predictedDate': predictedDate.toIso(),
        'actualDate': actualDate.toIso(),
        'signedErrorDays': signedErrorDays,
        'source': source,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BacktestSample &&
          predictedDate == other.predictedDate &&
          actualDate == other.actualDate &&
          signedErrorDays == other.signedErrorDays &&
          source == other.source;

  @override
  int get hashCode =>
      Object.hash(predictedDate, actualDate, signedErrorDays, source);
}

/// Pure-Dart 1:1 port of `AlgoEval.kt` / `app/algo/eval.py`.
abstract final class AlgoEval {
  static const List<int> defaultNDays = <int>[1, 2, 3, 5, 7];
  static const int maxReplayCycles = 120;

  /// Builds a leak-free walk-forward backtest combining all verified persisted
  /// predictions verbatim (`source: 'persisted'`) with replayed predictions
  /// (`source: 'replay'`) for uncovered legal historical cycle transitions.
  ///
  /// Does not mutate [cyclesAsc] or [persistedPredictions].
  static List<BacktestSample> buildWalkForwardBacktest({
    required List<Cycle> cyclesAsc,
    required List<PredictionEvaluationInput> persistedPredictions,
    required CyclePredictionEngine engine,
  }) {
    final samples = <BacktestSample>[];
    final coveredActualDates = <CalendarDate>{};

    for (final p in persistedPredictions) {
      final actual = p.actualDate;
      if (actual == null) continue;
      coveredActualDates.add(actual);
      samples.add(
        BacktestSample(
          predictedDate: p.predictedDate,
          actualDate: actual,
          signedErrorDays: PyMath.daysBetween(p.predictedDate, actual),
          source: 'persisted',
        ),
      );
    }

    final sorted = List<Cycle>.of(cyclesAsc)
      ..sort((Cycle a, Cycle b) {
        final cmp = a.periodStart.compareTo(b.periodStart);
        if (cmp != 0) return cmp;
        return (a.id ?? 0).compareTo(b.id ?? 0);
      });

    if (sorted.length >= 3) {
      final startIdx = math.max(2, sorted.length - maxReplayCycles);
      for (var i = startIdx; i < sorted.length; i++) {
        final prev = sorted[i - 1];
        final curr = sorted[i];
        final gap = PyMath.daysBetween(prev.periodStart, curr.periodStart);
        if (gap < AlgoConfig.minCycleDays || gap > AlgoConfig.maxCycleDays) {
          continue;
        }
        if (coveredActualDates.contains(curr.periodStart)) {
          continue;
        }

        final prefix = sorted.sublist(0, i);
        final prefixLegal = CycleDerivedCalculator.legalLengthsFrom(
          CycleDerivedCalculator.deriveAll(prefix),
        );
        if (prefixLegal.isEmpty) {
          continue;
        }

        final pred = engine.predict(
          PredictionContext(
            referenceDate: prev.periodStart,
            cycles: prefix,
          ),
        );
        if (pred == null) {
          continue;
        }

        samples.add(
          BacktestSample(
            predictedDate: pred.predictedDate,
            actualDate: curr.periodStart,
            signedErrorDays:
                PyMath.daysBetween(pred.predictedDate, curr.periodStart),
            source: 'replay',
          ),
        );
      }
    }

    samples.sort((BacktestSample a, BacktestSample b) {
      final actualCmp = a.actualDate.compareTo(b.actualDate);
      if (actualCmp != 0) return actualCmp;
      return a.predictedDate.compareTo(b.predictedDate);
    });

    return List<BacktestSample>.unmodifiable(samples);
  }

  static PredictionEvaluationReport evaluatePredictions(
    List<PredictionEvaluationInput> predictions, {
    List<int> nDays = defaultNDays,
  }) {
    final evaluated = predictions
        .where((PredictionEvaluationInput p) => p.actualDate != null)
        .toList()
      ..sort((PredictionEvaluationInput a, PredictionEvaluationInput b) {
        final dateCmp =
            a.predictedDate.toIso().compareTo(b.predictedDate.toIso());
        if (dateCmp != 0) return dateCmp;
        final createdCmp = (a.createdAt ?? '').compareTo(b.createdAt ?? '');
        if (createdCmp != 0) return createdCmp;
        return (a.id ?? 0).compareTo(b.id ?? 0);
      });

    final total = evaluated.length;
    if (total == 0) {
      return PredictionEvaluationReport(
        error: 'no_evaluated_predictions',
        totalPredictions: predictions.length,
        evaluated: 0,
      );
    }

    final errors = evaluated
        .map(
          (PredictionEvaluationInput p) =>
              PyMath.daysBetween(p.predictedDate, p.actualDate!).abs(),
        )
        .toList(growable: false);

    final hitRates = <int, double>{};
    for (final n in nDays) {
      final hits = errors.where((int e) => e <= n).length;
      hitRates[n] = PyMath.roundTo(hits.toDouble() / total, 4);
    }

    var errorSum = 0;
    for (final e in errors) {
      errorSum += e;
    }
    final mae = PyMath.roundTo(errorSum.toDouble() / total, 4);

    final inInterval = evaluated.where((PredictionEvaluationInput p) {
      final actual = p.actualDate!;
      return !(actual < p.predictedStartLower) &&
          !(actual > p.predictedStartUpper);
    }).length;
    final intervalCoverage =
        PyMath.roundTo(inInterval.toDouble() / total, 4);

    var biasSum = 0;
    for (final p in evaluated) {
      biasSum += PyMath.daysBetween(p.predictedDate, p.actualDate!);
    }
    final bias = PyMath.roundTo(biasSum.toDouble() / total, 4);

    final EvaluationTrend trend;
    if (total >= 4) {
      final half = total ~/ 2;
      var earlySum = 0;
      for (var i = 0; i < half; i++) {
        earlySum += errors[i];
      }
      var lateSum = 0;
      for (var i = half; i < total; i++) {
        lateSum += errors[i];
      }
      final maeEarly = earlySum.toDouble() / half;
      final maeLate = lateSum.toDouble() / (total - half);
      if (maeLate <= maeEarly - 0.5) {
        trend = EvaluationTrend.improving;
      } else if (maeLate >= maeEarly + 0.5) {
        trend = EvaluationTrend.degrading;
      } else {
        trend = EvaluationTrend.stable;
      }
    } else {
      trend = EvaluationTrend.stable;
    }

    return PredictionEvaluationReport(
      totalPredictions: predictions.length,
      evaluated: total,
      hitRates: Map<int, double>.unmodifiable(hitRates),
      mae: mae,
      intervalCoverage: intervalCoverage,
      bias: bias,
      trend: trend,
    );
  }
}
