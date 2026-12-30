// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/special_math.dart';

/// Result of day-by-day conditional survival update at elapsed cycle day `t`.
final class DayConditionResult {
  final List<double> quantiles;
  final List<double> taus;
  final double p1;
  final double pMissed;
  final List<double> cPost;

  const DayConditionResult({
    required this.quantiles,
    required this.taus,
    required this.p1,
    required this.pMissed,
    required this.cPost,
  });
}

/// Exact 1:1 port of Python `adaptive_v2/skiptrack_fw.py`.
abstract final class SkipTrackFw {
  static const double skipAlphaInit = 2.0;
  static const double skipBetaInit = 20.0;
  static const double skipRateMin = 0.02;
  static const double skipRateMax = 0.25;
  static const double skipDecay = 0.96;
  static const int maxSkipComponents = 3;

  /// Fenton-Wilkinson moment-matched `(mC, sigmaC)` for sum of `c` i.i.d. LogNormal.
  static ({double mC, double sigmaC}) fwComponentParams(
    int c,
    double m,
    double sigma,
  ) {
    if (c < 1) {
      throw ArgumentError.value(c, 'c', 'must be >= 1');
    }
    if (c == 1) {
      return (mC: m, sigmaC: sigma);
    }
    final s2 = sigma * sigma;
    final expS2Minus1 = SpecialMath.expm1(s2);
    final sigmaC2 = SpecialMath.log1p(expS2Minus1 / c);
    final sigmaC = math.sqrt(sigmaC2);
    final mC = m + math.log(c) + 0.5 * (s2 - sigmaC2);
    return (mC: mC, sigmaC: sigmaC);
  }

  /// Truncated geometric prior vector over `c in {1..maxC}` from Beta posterior.
  static List<double> skipPriorProbs(
    double skipAlpha,
    double skipBeta, {
    bool activeMidCycleLog = false,
    int maxC = maxSkipComponents,
  }) {
    final denom = skipAlpha + skipBeta;
    final rawRate = denom > 0.0
        ? skipAlpha / denom
        : skipAlphaInit / (skipAlphaInit + skipBetaInit);
    var pSkip = rawRate < skipRateMin
        ? skipRateMin
        : (rawRate > skipRateMax ? skipRateMax : rawRate);
    if (activeMidCycleLog) {
      pSkip = math.max(skipRateMin, 0.5 * pSkip);
    }
    final weights = List<double>.filled(maxC, 0.0);
    var total = 0.0;
    var powP = 1.0;
    for (var c = 1; c <= maxC; c++) {
      final w = (1.0 - pSkip) * powP;
      weights[c - 1] = w;
      total += w;
      powP *= pSkip;
    }
    for (var i = 0; i < maxC; i++) {
      weights[i] /= total;
    }
    return weights;
  }

  /// Discounted Beta conjugate update for individual skip rate posterior.
  static ({double alpha, double beta}) updateSkipBeta(
    double skipAlpha,
    double skipBeta,
    double p1, {
    double decay = skipDecay,
  }) =>
      (
        alpha: decay * skipAlpha + (1.0 - p1),
        beta: decay * skipBeta + p1,
      );

  /// Soft attribution `p1 = P(c=1 | yObs)` for a completed cycle `exp(xObs)`.
  static ({double p1, List<double> probs}) completedCycleP1(
    double xObs,
    double muLog,
    double sigmaLog,
    List<double> piVec,
  ) {
    final logPosts = List<double>.filled(piVec.length, double.negativeInfinity);
    for (var idx = 0; idx < piVec.length; idx++) {
      final piC = piVec[idx];
      if (piC <= 0.0) continue;
      final params = fwComponentParams(idx + 1, muLog, sigmaLog);
      final z = (xObs - params.mC) / params.sigmaC;
      logPosts[idx] =
          math.log(piC) - math.log(params.sigmaC) - 0.5 * z * z;
    }
    final lse = SpecialMath.logsumexp(logPosts);
    final probs = List<double>.generate(
      logPosts.length,
      (int i) => logPosts[i].isFinite ? math.exp(logPosts[i] - lse) : 0.0,
      growable: false,
    );
    return (p1: probs[0], probs: probs);
  }

  static double _condCdfGivenGtT(
    double y,
    List<double> logSAtT,
    List<double> cPost,
    List<({double mC, double sigmaC})> fwParams,
  ) {
    final logY = math.log(y);
    var surv = 0.0;
    for (var k = 0; k < cPost.length; k++) {
      final pk = cPost[k];
      if (pk <= 0.0) continue;
      final params = fwParams[k];
      final zY = (logY - params.mC) / params.sigmaC;
      final logSY = SpecialMath.logNormalSf(zY);
      final logRatio = math.min(0.0, logSY - logSAtT[k]);
      if (logRatio > -745.0) {
        surv += pk * math.exp(logRatio);
      }
    }
    final cdf = 1.0 - surv;
    return cdf < 0.0 ? 0.0 : (cdf > 1.0 ? 1.0 : cdf);
  }

  /// Conditional SkipTrack posterior and quantiles given survival `Y > tDay`.
  static DayConditionResult dayByDayUpdate(
    double tDay,
    double muLog,
    double sigmaLog,
    List<double> piVec, {
    List<double> taus = const <double>[0.15, 0.50, 0.85],
    int bisectionSteps = 48,
  }) {
    final logT = math.log(math.max(tDay, 1.0));
    final fwParams = <({double mC, double sigmaC})>[];
    final logSAtT = <double>[];
    final logJoints = <double>[];
    var anyPeakFrozen = false;

    for (var idx = 0; idx < piVec.length; idx++) {
      final params = fwComponentParams(idx + 1, muLog, sigmaLog);
      fwParams.add(params);
      final logS = SpecialMath.logNormalSf((logT - params.mC) / params.sigmaC);
      logSAtT.add(logS);
      if (idx > 0 && params.sigmaC < sigmaLog && params.mC > muLog) {
        final s02 = sigmaLog * sigmaLog;
        final sk2 = params.sigmaC * params.sigmaC;
        final xPeak = (params.mC * s02 - muLog * sk2) / (s02 - sk2);
        if (logT > xPeak) {
          anyPeakFrozen = true;
        }
      }
    }

    if (!anyPeakFrozen) {
      for (var idx = 0; idx < piVec.length; idx++) {
        final piC = piVec[idx];
        logJoints.add(
          piC <= 0.0 ? double.negativeInfinity : math.log(piC) + logSAtT[idx],
        );
      }
    } else {
      // Prevent Fenton-Wilkinson thin-tail rebound (c >= 2 has smaller sigmaC
      // than c = 1, so -z^2/2 decays faster past xPeak). Work in log-odds
      // relative to c = 1 frozen at each component's peak so p1 remains
      // monotonically non-increasing and safe against logS_0 -> -Infinity.
      final s02 = sigmaLog * sigmaLog;
      for (var idx = 0; idx < piVec.length; idx++) {
        final piC = piVec[idx];
        if (piC <= 0.0) {
          logJoints.add(double.negativeInfinity);
          continue;
        }
        if (idx == 0) {
          logJoints.add(math.log(piC));
          continue;
        }
        final params = fwParams[idx];
        var logTForJoint = logT;
        if (params.sigmaC < sigmaLog && params.mC > muLog) {
          final sk2 = params.sigmaC * params.sigmaC;
          final xPeak = (params.mC * s02 - muLog * sk2) / (s02 - sk2);
          if (logT > xPeak) {
            logTForJoint = xPeak;
          }
        }
        final logS0AtEff =
            SpecialMath.logNormalSf((logTForJoint - muLog) / sigmaLog);
        final logSkAtEff =
            SpecialMath.logNormalSf((logTForJoint - params.mC) / params.sigmaC);
        logJoints.add(math.log(piC) + (logSkAtEff - logS0AtEff));
      }
    }

    final lse = SpecialMath.logsumexp(logJoints);
    final cPost = List<double>.generate(
      logJoints.length,
      (int i) => logJoints[i].isFinite ? math.exp(logJoints[i] - lse) : 0.0,
      growable: false,
    );
    final p1 = cPost[0];
    final rawMissed = 1.0 - p1;
    final pMissed = rawMissed < 0.0 ? 0.0 : (rawMissed > 1.0 ? 1.0 : rawMissed);

    final loBase = tDay;
    var hiBase = math.max(loBase + 90.0, 180.0);
    var tauMax = taus[0];
    for (var i = 1; i < taus.length; i++) {
      if (taus[i] > tauMax) tauMax = taus[i];
    }
    while (_condCdfGivenGtT(hiBase, logSAtT, cPost, fwParams) < tauMax &&
        hiBase < 1000.0) {
      hiBase = loBase + 2.0 * (hiBase - loBase);
    }

    final solved = List<double>.filled(taus.length, 0.0);
    for (var i = 0; i < taus.length; i++) {
      final tau = taus[i];
      var lo = loBase;
      var hi = hiBase;
      for (var step = 0; step < bisectionSteps; step++) {
        final mid = 0.5 * (lo + hi);
        if (_condCdfGivenGtT(mid, logSAtT, cPost, fwParams) < tau) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      solved[i] = 0.5 * (lo + hi);
    }

    return DayConditionResult(
      quantiles: solved,
      taus: List<double>.of(taus, growable: false),
      p1: p1,
      pMissed: pMissed,
      cPost: cPost,
    );
  }
}
