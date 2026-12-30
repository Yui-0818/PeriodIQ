// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/py_math.dart';

/// Minimal emergency Level 2 fallback mirroring PeriodIQ's frozen `stat-v1`.
///
/// Guarantees a bounded, finite `(lo, pred, hi)` triple whenever Level 1
/// (`statistical_adaptive_v2`) experiences a numerical fault or physiological
/// hard-invariant violation.
abstract final class StatV1Emergency {
  static const double priorMean = 28.0;
  static const double priorStd = 7.0;
  static const int windowN = 6;
  static const double weightDecay = 0.85;
  static const double emaAlpha = 0.3;
  static const double emaFusionWeight = 0.4;
  static const double intervalStdMult = 1.5;
  static const double priorDecayK = 5.0;
  static const double minCycleDays = 7.0;
  static const double maxCycleDays = 90.0;
  static const double minStd = 2.0;
  static const double robustMadScale = 1.4826;
  static const double robustMinScale = 2.0;
  static const double robustSoftZ = 1.5;
  static const double robustMinWeight = 0.15;
  static const double adaptiveShrinkRegularStd = 3.0;
  static const double adaptiveShrinkIrregularStd = 7.0;
  static const double intervalIrregularExtra = 0.5;

  /// Returns `(lower, pred, upper)` in continuous cycle-length days.
  static (double, double, double) predictTriple(List<double> cycleLengths) {
    final legal = cycleLengths
        .where((double c) => c.isFinite && c >= minCycleDays && c <= maxCycleDays)
        .toList(growable: false);
    final n = legal.length;
    if (n == 0) {
      const half = priorStd * intervalStdMult;
      return (priorMean - half, priorMean, priorMean + half);
    }
    if (n == 1) {
      final y = legal.first;
      const half = priorStd * intervalStdMult;
      return (
        math.max(minCycleDays, y - half),
        y,
        math.min(maxCycleDays, y + half),
      );
    }

    // Robust weights
    final med = PyMath.median(legal);
    final devs = legal.map((double c) => (c - med).abs()).toList(growable: false);
    final mad = PyMath.median(devs);
    final scale = math.max(robustMadScale * mad, robustMinScale);
    final rw = legal.map((double c) {
      final z = (c - med).abs() / scale;
      final excess = math.max(0.0, z - robustSoftZ);
      return math.max(1.0 / (1.0 + excess * excess), robustMinWeight);
    }).toList(growable: false);

    double effN(List<double> w) {
      var sw = 0.0;
      var sw2 = 0.0;
      for (final v in w) {
        sw += v;
        sw2 += v * v;
      }
      return sw2 > 0.0 ? sw * sw / sw2 : 0.0;
    }

    final nEff = effN(rw);
    final start = n > windowN ? n - windowN : 0;
    final recent = legal.sublist(start);
    final recentW = rw.sublist(start);

    // Weighted mean
    var wSum = 0.0;
    var wTot = 0.0;
    for (var i = 0; i < recent.length; i++) {
      final w = math.pow(weightDecay, recent.length - 1 - i).toDouble() * recentW[i];
      wTot += w;
      wSum += recent[i] * w;
    }
    final wMean = wTot > 0.0 ? wSum / wTot : priorMean;

    // Replay EMA
    var ema = priorMean;
    for (var i = 0; i < n; i++) {
      ema = emaAlpha * legal[i] + (1.0 - emaAlpha) * ema;
    }
    final fused = (1.0 - emaFusionWeight) * wMean + emaFusionWeight * ema;

    // Weighted std
    var rwSum = 0.0;
    var rxSum = 0.0;
    for (var i = 0; i < recent.length; i++) {
      rwSum += recentW[i];
      rxSum += recent[i] * recentW[i];
    }
    final rMean = rwSum > 0.0 ? rxSum / rwSum : priorMean;
    var varSum = 0.0;
    for (var i = 0; i < recent.length; i++) {
      final d = recent[i] - rMean;
      varSum += recentW[i] * d * d;
    }
    var variance = rwSum > 0.0 ? varSum / rwSum : 0.0;
    if (nEff > 1.0) variance *= nEff / (nEff - 1.0);
    final std = math.max(math.sqrt(variance), minStd);

    // Posterior shrinkage for n >= 3
    double pred = fused;
    const shrinkSpan = adaptiveShrinkIrregularStd - adaptiveShrinkRegularStd;
    final shrinkIrreg = ((std - adaptiveShrinkRegularStd) / shrinkSpan).clamp(0.0, 1.0);
    if (n >= 3) {
      final postW = List<double>.generate(
        n,
        (int i) => rw[i] * math.pow(weightDecay, n - 1 - i).toDouble(),
        growable: false,
      );
      var sw = 0.0;
      var sx = 0.0;
      for (var i = 0; i < n; i++) {
        sw += postW[i];
        sx += postW[i] * legal[i];
      }
      final xBar = sw > 0.0 ? sx / sw : priorMean;
      final postNeff = effN(postW);
      var obsVar = minStd * minStd;
      if (postNeff > 1.0 && sw > 0.0) {
        var vs = 0.0;
        for (var i = 0; i < n; i++) {
          final d = legal[i] - xBar;
          vs += postW[i] * d * d;
        }
        final v = (vs / sw) * (postNeff / (postNeff - 1.0));
        final sig = math.max(math.sqrt(v), minStd);
        obsVar = sig * sig;
      }
      const priorVar = priorStd * priorStd;
      final muPost =
          (priorMean / priorVar + postNeff * xBar / obsVar) /
              (1.0 / priorVar + postNeff / obsVar);
      final pw = nEff > 0.0 ? 1.0 / (1.0 + nEff / priorDecayK) : 1.0;
      pred = muPost + shrinkIrreg * pw * (priorMean - muPost);
    }

    final multEff = intervalStdMult + intervalIrregularExtra * shrinkIrreg;
    final half = (n > 1 && nEff >= 1.0)
        ? std * multEff * math.sqrt(1.0 + 1.0 / nEff)
        : std * intervalStdMult;

    final clampedPred = pred.isFinite
        ? pred.clamp(minCycleDays, maxCycleDays)
        : priorMean;
    final safeHalf = half.isFinite && half > 0.0 ? half : priorStd * intervalStdMult;
    final clampedLo = math.min(
      clampedPred,
      math.max(minCycleDays, clampedPred - safeHalf),
    );
    final clampedHi = math.max(
      clampedPred,
      math.min(maxCycleDays, clampedPred + safeHalf),
    );
    return (clampedLo, clampedPred, clampedHi);
  }
}
