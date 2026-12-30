// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/algo/algo_config.dart';

/// Complete output of [AlgoStats.predictCore].
final class PredictCoreResult {
  final List<double> legalCycles;
  final List<double> robustWeights;
  final int n;
  final double nEff;
  final int window;
  final double? latestCycle;
  final int droppedIllegal;
  final double emaPrev;
  final double newEma;
  final double wMean;
  final double fused;
  final double muPost;
  final double sigmaPost;
  final double priorWeight;
  final double posteriorNEff;
  final double shrinkIrregularity;
  final bool bayesApplied;
  final double predictedCycle;
  final double std;
  final double intervalDays;
  final bool intervalNEffApplied;
  final double intervalMultApplied;
  final double confidence;
  final String stage;
  final String modelVersion;

  const PredictCoreResult({
    required this.legalCycles,
    required this.robustWeights,
    required this.n,
    required this.nEff,
    required this.window,
    required this.latestCycle,
    required this.droppedIllegal,
    required this.emaPrev,
    required this.newEma,
    required this.wMean,
    required this.fused,
    required this.muPost,
    required this.sigmaPost,
    required this.priorWeight,
    required this.posteriorNEff,
    required this.shrinkIrregularity,
    required this.bayesApplied,
    required this.predictedCycle,
    required this.std,
    required this.intervalDays,
    required this.intervalNEffApplied,
    required this.intervalMultApplied,
    required this.confidence,
    required this.stage,
    required this.modelVersion,
  });

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'legal_cycles': List<double>.of(legalCycles),
        'robust_weights': List<double>.of(robustWeights),
        'n': n,
        'n_eff': nEff,
        'window': window,
        'latest_cycle': latestCycle,
        'dropped_illegal': droppedIllegal,
        'ema_prev': emaPrev,
        'new_ema': newEma,
        'w_mean': wMean,
        'fused': fused,
        'mu_post': muPost,
        'sigma_post': sigmaPost,
        'prior_weight': priorWeight,
        'posterior_n_eff': posteriorNEff,
        'shrink_irregularity': shrinkIrregularity,
        'bayes_applied': bayesApplied,
        'predicted_cycle': predictedCycle,
        'std': std,
        'interval_days': intervalDays,
        'interval_n_eff_applied': intervalNEffApplied,
        'interval_mult_applied': intervalMultApplied,
        'confidence': confidence,
        'stage': stage,
        'model_version': modelVersion,
      };
}

/// Persisted statistical model parameters snapshot inside [PredictNextPeriodResult].
final class StatisticalParamsSnapshot {
  final double meanCycle;
  final double stdCycle;
  final int nRecords;
  final double emaCycle;
  final double priorWeight;
  final double? shrinkIrregularity;
  final double? nEff;
  final int? droppedIllegal;
  final bool? bayesApplied;

  const StatisticalParamsSnapshot({
    required this.meanCycle,
    required this.stdCycle,
    required this.nRecords,
    required this.emaCycle,
    required this.priorWeight,
    this.shrinkIrregularity,
    this.nEff,
    this.droppedIllegal,
    this.bayesApplied,
  });

  Map<String, Object?> toJsonMap() {
    final map = <String, Object?>{
      'mean_cycle': meanCycle,
      'std_cycle': stdCycle,
      'n_records': nRecords,
      'ema_cycle': emaCycle,
      'prior_weight': priorWeight,
    };
    if (shrinkIrregularity != null) {
      map['shrink_irregularity'] = shrinkIrregularity;
    }
    if (nEff != null) {
      map['n_eff'] = nEff;
    }
    if (droppedIllegal != null) {
      map['dropped_illegal'] = droppedIllegal;
    }
    if (bayesApplied != null) {
      map['bayes_applied'] = bayesApplied;
    }
    return map;
  }
}

/// Output of [AlgoStats.predictNextPeriod].
final class PredictNextPeriodResult {
  final CalendarDate? predictedDate;
  final CalendarDate? predictedStartLower;
  final CalendarDate? predictedStartUpper;
  final double confidence;
  final String modelVersion;
  final StatisticalParamsSnapshot modelParams;

  const PredictNextPeriodResult({
    required this.predictedDate,
    required this.predictedStartLower,
    required this.predictedStartUpper,
    required this.confidence,
    required this.modelVersion,
    required this.modelParams,
  });

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'predicted_date': predictedDate?.toIso(),
        'predicted_start_lower': predictedStartLower?.toIso(),
        'predicted_start_upper': predictedStartUpper?.toIso(),
        'confidence': confidence,
        'model_version': modelVersion,
        'model_params': modelParams.toJsonMap(),
      };
}

/// Pure-Dart 1:1 port of `AlgoStats.kt` / `app/algo/stats.py`.
abstract final class AlgoStats {
  static final CalendarDate _minDate = CalendarDate(CalendarDate.minYear, 1, 1);
  static final CalendarDate _maxDate =
      CalendarDate(CalendarDate.maxYear, 12, 31);

  static List<double> legalCycles(List<double> cycleLengths) {
    final lo = AlgoConfig.minCycleDays.toDouble();
    final hi = AlgoConfig.maxCycleDays.toDouble();
    return cycleLengths
        .where((double c) => c >= lo && c <= hi)
        .toList(growable: false);
  }

  static List<double> robustWeights(List<double> cycleLengths) {
    final n = cycleLengths.length;
    if (n <= 1) {
      return List<double>.filled(n, 1.0);
    }
    final med = PyMath.median(cycleLengths);
    final deviations = cycleLengths
        .map((double c) => (c - med).abs())
        .toList(growable: false);
    final mad = PyMath.median(deviations);
    final scale = math.max(
      AlgoConfig.robustMadScale * mad,
      AlgoConfig.robustMinScale,
    );
    return cycleLengths.map((double c) {
      final z = (c - med).abs() / scale;
      final excess = math.max(0.0, z - AlgoConfig.robustSoftZ);
      final w = 1.0 / (1.0 + excess * excess);
      return math.max(w, AlgoConfig.robustMinWeight);
    }).toList(growable: false);
  }

  static double effectiveSampleSize(List<double> weights) {
    var sw = 0.0;
    var sw2 = 0.0;
    for (final w in weights) {
      sw += w;
      sw2 += w * w;
    }
    if (sw2 <= 0.0) {
      return 0.0;
    }
    return sw * sw / sw2;
  }

  static double weightedMean(
    List<double> cycleLengths,
    int windowN, {
    double decay = AlgoConfig.weightDecay,
    List<double>? extraWeights,
  }) {
    final recent = windowN <= 0 ? const <double>[] : _takeLast(cycleLengths, windowN);
    if (recent.isEmpty) {
      return AlgoConfig.priorMean;
    }
    final len = recent.length;
    final tail = extraWeights == null ? null : _takeLast(extraWeights, len);
    if (tail != null && tail.length != len) {
      throw ArgumentError.value(
        extraWeights!.length,
        'extraWeights',
        'extraWeights must provide at least $len elements',
      );
    }
    var totalW = 0.0;
    var weightedSum = 0.0;
    for (var idx = 0; idx < len; idx++) {
      var w = math.pow(decay, len - 1 - idx).toDouble();
      if (tail != null) {
        w *= tail[idx];
      }
      totalW += w;
      weightedSum += recent[idx] * w;
    }
    if (totalW <= 0.0) {
      return AlgoConfig.priorMean;
    }
    return weightedSum / totalW;
  }

  static double emaUpdate(
    double? prevEma,
    double newCycle, {
    double alpha = AlgoConfig.emaAlpha,
  }) {
    if (prevEma == null || !prevEma.isFinite) {
      return newCycle;
    }
    return alpha * newCycle + (1.0 - alpha) * prevEma;
  }

  static double sampleStdev(List<double> values) {
    final n = values.length;
    if (n < 2) {
      throw ArgumentError('sampleStdev requires at least 2 values');
    }
    var sum = 0.0;
    for (final v in values) {
      sum += v;
    }
    final mean = sum / n;
    var sumSq = 0.0;
    for (final v in values) {
      final d = v - mean;
      sumSq += d * d;
    }
    return math.sqrt(sumSq / (n - 1));
  }

  static double cycleStd(
    List<double> cycleLengths,
    int windowN, {
    List<double>? extraWeights,
  }) {
    final recent = windowN <= 0 ? const <double>[] : _takeLast(cycleLengths, windowN);
    if (recent.length < 2) {
      return AlgoConfig.priorStd;
    }
    if (extraWeights == null) {
      return math.max(sampleStdev(recent), AlgoConfig.minStd);
    }
    final tail = _takeLast(extraWeights, recent.length);
    if (tail.length != recent.length) {
      throw ArgumentError.value(
        extraWeights.length,
        'extraWeights',
        'extraWeights must provide at least ${recent.length} elements',
      );
    }
    var sw = 0.0;
    for (final w in tail) {
      sw += w;
    }
    if (sw <= 0.0) {
      return AlgoConfig.priorStd;
    }
    var weightedSum = 0.0;
    for (var i = 0; i < recent.length; i++) {
      weightedSum += recent[i] * tail[i];
    }
    final mean = weightedSum / sw;
    var varianceSum = 0.0;
    for (var i = 0; i < recent.length; i++) {
      final d = recent[i] - mean;
      varianceSum += tail[i] * d * d;
    }
    var variance = varianceSum / sw;
    final nEff = effectiveSampleSize(tail);
    if (nEff > 1.0) {
      variance *= nEff / (nEff - 1.0);
    }
    return math.max(math.sqrt(variance), AlgoConfig.minStd);
  }

  static double replayEma(
    List<double> cycleLengths, {
    bool excludeLast = true,
  }) {
    final count = excludeLast
        ? math.max(0, cycleLengths.length - 1)
        : cycleLengths.length;
    var ema = AlgoConfig.priorMean;
    for (var i = 0; i < count; i++) {
      ema = emaUpdate(ema, cycleLengths[i], alpha: AlgoConfig.emaAlpha);
    }
    return ema;
  }

  static List<double> decayWeights(List<double> weights, double decay) {
    final n = weights.length;
    return List<double>.generate(
      n,
      (int i) => weights[i] * math.pow(decay, n - 1 - i).toDouble(),
      growable: false,
    );
  }

  static ({double muPost, double sigmaPost}) normalConjugatePosterior(
    double priorMean,
    double priorStd,
    List<double> observations, {
    double minSigma = AlgoConfig.minStd,
    List<double>? weights,
  }) {
    final n = observations.length;
    if (n == 0) {
      return (muPost: priorMean, sigmaPost: priorStd);
    }

    var sumObs = 0.0;
    for (final o in observations) {
      sumObs += o;
    }
    var xBar = sumObs / n;
    var sigma =
        n < 2 ? minSigma : math.max(sampleStdev(observations), minSigma);

    var nEff = n.toDouble();
    if (weights != null && weights.length == n) {
      var sw = 0.0;
      for (final w in weights) {
        sw += w;
      }
      if (sw > 0.0) {
        var weightedSum = 0.0;
        for (var i = 0; i < n; i++) {
          weightedSum += weights[i] * observations[i];
        }
        xBar = weightedSum / sw;
        nEff = effectiveSampleSize(weights);
        if (n >= 2 && nEff > 1.0) {
          var varSum = 0.0;
          for (var i = 0; i < n; i++) {
            final d = observations[i] - xBar;
            varSum += weights[i] * d * d;
          }
          var variance = varSum / sw;
          variance *= nEff / (nEff - 1.0);
          sigma = math.max(math.sqrt(variance), minSigma);
        } else {
          sigma = minSigma;
        }
      }
    }

    final priorVar = priorStd * priorStd;
    final obsVar = sigma * sigma;
    final numerator = priorMean / priorVar + nEff * xBar / obsVar;
    final denominator = 1.0 / priorVar + nEff / obsVar;
    return (
      muPost: numerator / denominator,
      sigmaPost: math.sqrt(1.0 / denominator),
    );
  }

  static PredictCoreResult predictCore(
    List<double> cycleLengths,
    double? prevEma,
  ) {
    final legal = legalCycles(cycleLengths);
    final n = legal.length;
    final rw = robustWeights(legal);
    final nEff = n > 0 ? effectiveSampleSize(rw) : 0.0;
    const window = AlgoConfig.statsWindowNV080;

    final double? latestCycle = legal.isEmpty ? null : legal.last;
    final baseEma = (prevEma != null && prevEma.isFinite)
        ? prevEma
        : AlgoConfig.priorMean;

    // Step 1: weighted mean
    final wMean = weightedMean(
      legal,
      window,
      decay: AlgoConfig.weightDecay,
      extraWeights: rw,
    );

    // Step 2: EMA update
    final double emaPrev;
    final double newEma;
    if (n == 0) {
      emaPrev = baseEma;
      newEma = baseEma;
    } else if (n == 1) {
      emaPrev = AlgoConfig.priorMean;
      newEma = emaUpdate(emaPrev, latestCycle!, alpha: AlgoConfig.emaAlpha);
    } else {
      emaPrev = baseEma;
      newEma = emaUpdate(emaPrev, latestCycle!, alpha: AlgoConfig.emaAlpha);
    }

    // Step 3: fused prediction
    final double fused = switch (n) {
      0 => AlgoConfig.priorMean,
      1 => latestCycle!,
      _ => (1.0 - AlgoConfig.emaFusionWeight) * wMean +
          AlgoConfig.emaFusionWeight * newEma,
    };

    // Step 4 pre: std
    final std = n <= 1
        ? AlgoConfig.priorStd
        : cycleStd(legal, window, extraWeights: rw);

    // Step 4: Bayesian shrinkage
    final pw = nEff > 0.0 ? 1.0 / (1.0 + nEff / AlgoConfig.priorDecayK) : 1.0;
    final posteriorWeights = decayWeights(rw, AlgoConfig.weightDecay);
    final (:muPost, :sigmaPost) = normalConjugatePosterior(
      AlgoConfig.priorMean,
      AlgoConfig.priorStd,
      legal,
      minSigma: AlgoConfig.minStd,
      weights: posteriorWeights,
    );
    final bayesApplied = n >= AlgoConfig.coldStartThreshold;
    const shrinkSpan =
        AlgoConfig.adaptiveShrinkIrregularStd - AlgoConfig.adaptiveShrinkRegularStd;
    final shrinkIrregularity = shrinkSpan > 0.0
        ? _clamp((std - AlgoConfig.adaptiveShrinkRegularStd) / shrinkSpan, 0.0, 1.0)
        : 0.0;
    final predictedCycle = bayesApplied
        ? muPost + shrinkIrregularity * pw * (AlgoConfig.priorMean - muPost)
        : fused;

    // Step 5: prediction interval
    final intervalMultEff = AlgoConfig.intervalStdMult +
        AlgoConfig.intervalIrregularExtra * shrinkIrregularity;
    final intervalNEffApplied = n > 1 && nEff >= 1.0;
    final double intervalDays;
    final double intervalMultApplied;
    if (intervalNEffApplied) {
      intervalDays = std * intervalMultEff * math.sqrt(1.0 + 1.0 / nEff);
      intervalMultApplied = intervalMultEff;
    } else {
      intervalDays = std * AlgoConfig.intervalStdMult;
      intervalMultApplied = AlgoConfig.intervalStdMult;
    }

    // Step 6: confidence
    final double confidence = switch (n) {
      0 => AlgoConfig.confidenceCold1,
      1 => AlgoConfig.confidenceCold2,
      _ => _clamp(
          1.0 - std / AlgoConfig.confidenceStdScale,
          AlgoConfig.confidenceMin,
          AlgoConfig.confidenceMax,
        ),
    };

    // Golden-locked stat-v1 contract (AL1-017): n=2 intentionally emits
    // stage='cold_2', modelVersion='bayesian_v1', and bayesApplied=false to
    // preserve exact 71/71 frozen vector parity.
    final (String stage, String modelVersion) = switch (n) {
      0 => ('empty', AlgoConfig.modelVersionCold1),
      1 => ('cold_1', AlgoConfig.modelVersionCold2),
      2 => ('cold_2', AlgoConfig.modelVersionBayesian),
      _ => ('bayesian', AlgoConfig.modelVersionBayesian),
    };

    return PredictCoreResult(
      legalCycles: legal,
      robustWeights: rw,
      n: n,
      nEff: nEff,
      window: window,
      latestCycle: latestCycle,
      droppedIllegal: cycleLengths.length - n,
      emaPrev: emaPrev,
      newEma: newEma,
      wMean: wMean,
      fused: fused,
      muPost: muPost,
      sigmaPost: sigmaPost,
      priorWeight: pw,
      posteriorNEff: effectiveSampleSize(posteriorWeights),
      shrinkIrregularity: shrinkIrregularity,
      bayesApplied: bayesApplied,
      predictedCycle: predictedCycle,
      std: std,
      intervalDays: intervalDays,
      intervalNEffApplied: intervalNEffApplied,
      intervalMultApplied: intervalMultApplied,
      confidence: confidence,
      stage: stage,
      modelVersion: modelVersion,
    );
  }

  static PredictNextPeriodResult predictNextPeriod({
    required CalendarDate? lastPeriodStart,
    required List<double> cycleLengths,
    double? prevEma,
  }) {
    if (lastPeriodStart == null) {
      return const PredictNextPeriodResult(
        predictedDate: null,
        predictedStartLower: null,
        predictedStartUpper: null,
        confidence: 0.0,
        modelVersion: AlgoConfig.modelVersionNone,
        modelParams: StatisticalParamsSnapshot(
          meanCycle: AlgoConfig.priorMean,
          stdCycle: AlgoConfig.priorStd,
          nRecords: 0,
          emaCycle: AlgoConfig.priorMean,
          priorWeight: 1.0,
        ),
      );
    }

    final core = predictCore(cycleLengths, prevEma);
    final intervalHalfDays = PyMath.roundHalfEven(core.intervalDays);

    final predictedDate = _shiftClamped(
      lastPeriodStart,
      PyMath.roundHalfEven(core.predictedCycle),
    );
    final predictedStartLower = _shiftClamped(predictedDate, -intervalHalfDays);
    final predictedStartUpper = _shiftClamped(predictedDate, intervalHalfDays);

    return PredictNextPeriodResult(
      predictedDate: predictedDate,
      predictedStartLower: predictedStartLower,
      predictedStartUpper: predictedStartUpper,
      confidence: PyMath.roundTo(core.confidence, 4),
      modelVersion: core.modelVersion,
      modelParams: StatisticalParamsSnapshot(
        meanCycle: PyMath.roundTo(core.predictedCycle, 4),
        stdCycle: PyMath.roundTo(core.std, 4),
        nRecords: core.n,
        emaCycle: PyMath.roundTo(core.newEma, 4),
        priorWeight: PyMath.roundTo(core.priorWeight, 4),
        shrinkIrregularity: PyMath.roundTo(core.shrinkIrregularity, 4),
        nEff: PyMath.roundTo(core.nEff, 4),
        droppedIllegal: core.droppedIllegal,
        bayesApplied: core.bayesApplied,
      ),
    );
  }

  static double _clamp(double value, double low, double high) =>
      math.max(low, math.min(high, value));

  static List<double> _takeLast(List<double> list, int count) {
    if (count <= 0 || list.isEmpty) {
      return const <double>[];
    }
    if (count >= list.length) {
      return list;
    }
    return list.sublist(list.length - count);
  }

  static CalendarDate _shiftClamped(CalendarDate date, int days) {
    if (days == 0) {
      return date;
    }
    if (days > 0) {
      final maxForward = date.daysUntil(_maxDate);
      return days >= maxForward ? _maxDate : date.plusDays(days);
    }
    final maxBackward = _minDate.daysUntil(date);
    return days < -maxBackward ? _minDate : date.plusDays(days);
  }
}
