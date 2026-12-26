// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/special_math.dart';

/// Age-stratified Log-NIG prior hyperparameters.
final class LogNigPrior {
  final String bucketLabel;
  final double medianDays;
  final double mu0;
  final double sigmaW0;
  final double tauB0;
  final double kappa0;
  final double alpha0;
  final double beta0;

  const LogNigPrior({
    required this.bucketLabel,
    required this.medianDays,
    required this.mu0,
    required this.sigmaW0,
    required this.tauB0,
    required this.kappa0,
    required this.alpha0,
    required this.beta0,
  });
}

/// Closed-form Log-NIG posterior parameters and derived scales.
final class LogNigPosterior {
  final double kappaN;
  final double muN;
  final double alphaN;
  final double betaN;
  final double nuN;
  final double sScale;
  final double sPred;
  final double nKish;
  final double q50Days;
  final double sigmaPost;

  const LogNigPosterior({
    required this.kappaN,
    required this.muN,
    required this.alphaN,
    required this.betaN,
    required this.nuN,
    required this.sScale,
    required this.sPred,
    required this.nKish,
    required this.q50Days,
    required this.sigmaPost,
  });
}

/// Exact 1:1 port of Python `adaptive_v2/log_nig_welford.py`.
abstract final class LogNigWelford {
  static const double alpha0 = 2.5;
  static const double gamma = 0.88;
  static const double huberKMean = 1.345;
  static const double huberKVar = 2.0;
  static const double cVarFisher = 1.0409;
  static const double sPredFloor = 0.055;
  static const double minCycleDays = 7.0;
  static const double maxCycleDays = 90.0;
  static const double sigmaPostMin = 1.5;
  static const double sigmaPostMax = 18.0;

  static LogNigPrior _makePrior(
    String bucketLabel,
    double m0,
    double sigmaW0,
    double tauB0,
  ) {
    final mu0 = math.log(m0);
    final kappa0 = (sigmaW0 * sigmaW0) / (tauB0 * tauB0);
    final beta0 = (alpha0 - 1.0) * (sigmaW0 * sigmaW0);
    return LogNigPrior(
      bucketLabel: bucketLabel,
      medianDays: m0,
      mu0: mu0,
      sigmaW0: sigmaW0,
      tauB0: tauB0,
      kappa0: kappa0,
      alpha0: alpha0,
      beta0: beta0,
    );
  }

  static final LogNigPrior priorNull = _makePrior('null', 29.0, 0.110, 0.155);

  static final List<(double, LogNigPrior)> agePriorTable = <(double, LogNigPrior)>[
    (17.5, _makePrior('<20', 30.2, 0.155, 0.175)),
    (22.0, _makePrior('20-24', 30.2, 0.130, 0.165)),
    (27.0, _makePrior('25-29', 29.7, 0.115, 0.155)),
    (32.0, _makePrior('30-34', 29.0, 0.105, 0.145)),
    (37.0, _makePrior('35-39', 28.2, 0.095, 0.135)),
    (42.0, _makePrior('40-44', 27.6, 0.105, 0.145)),
    (47.0, _makePrior('45-49', 27.8, 0.145, 0.175)),
    (52.5, _makePrior('>=50', 29.5, 0.210, 0.220)),
  ];

  /// Looks up the age-stratified Log-NIG prior, optionally interpolating linearly.
  static LogNigPrior lookupAgePrior(double? age, {bool interpolate = true}) {
    if (age == null || !age.isFinite) {
      return priorNull;
    }
    if (!interpolate) {
      if (age < 20.0) return agePriorTable[0].$2;
      if (age < 25.0) return agePriorTable[1].$2;
      if (age < 30.0) return agePriorTable[2].$2;
      if (age < 35.0) return agePriorTable[3].$2;
      if (age < 40.0) return agePriorTable[4].$2;
      if (age < 45.0) return agePriorTable[5].$2;
      if (age < 50.0) return agePriorTable[6].$2;
      return agePriorTable[7].$2;
    }
    if (age <= agePriorTable.first.$1) return agePriorTable.first.$2;
    if (age >= agePriorTable.last.$1) return agePriorTable.last.$2;
    for (var i = 0; i < agePriorTable.length - 1; i++) {
      final (a0, p0) = agePriorTable[i];
      final (a1, p1) = agePriorTable[i + 1];
      if (a0 <= age && age <= a1) {
        final t = (age - a0) / (a1 - a0);
        final m0 = p0.medianDays + t * (p1.medianDays - p0.medianDays);
        final sw0 = p0.sigmaW0 + t * (p1.sigmaW0 - p0.sigmaW0);
        final tb0 = p0.tauB0 + t * (p1.tauB0 - p0.tauB0);
        return _makePrior(
          'interp(${p0.bucketLabel},${p1.bucketLabel})',
          m0,
          sw0,
          tb0,
        );
      }
    }
    return priorNull;
  }

  /// Computes Log-NIG posterior, strictly distinguishing `sScale` vs `sPred`.
  static LogNigPosterior computePosterior({
    required double mu0,
    required double kappa0,
    required double alpha0,
    required double beta0,
    required double w1,
    required double w2,
    required double xBar,
    required double m2,
  }) {
    final kappaN = kappa0 + w1;
    final muN = (kappa0 * mu0 + w1 * xBar) / kappaN;
    final alphaN = alpha0 + 0.5 * w1;
    final diff = xBar - mu0;
    final betaN = beta0 + 0.5 * m2 + (kappa0 * w1) / (2.0 * kappaN) * diff * diff;
    final nuN = 2.0 * alphaN;

    final sScale = math.sqrt(betaN * (kappaN + 1.0) / (alphaN * kappaN));
    final sPred = math.sqrt(
      betaN * (kappaN + 1.0) / (math.max(alphaN - 1.0, 0.5) * kappaN),
    );
    final nKish = w2 > 0.0 ? (w1 * w1 / w2) : 0.0;
    final q50Days = math.exp(muN);

    final rawSigma =
        q50Days * math.sqrt(math.max(0.0, SpecialMath.expm1(sPred * sPred)));
    final sigmaPost = rawSigma < sigmaPostMin
        ? sigmaPostMin
        : (rawSigma > sigmaPostMax ? sigmaPostMax : rawSigma);

    return LogNigPosterior(
      kappaN: kappaN,
      muN: muN,
      alphaN: alphaN,
      betaN: betaN,
      nuN: nuN,
      sScale: sScale,
      sPred: sPred,
      nKish: nKish,
      q50Days: q50Days,
      sigmaPost: sigmaPost,
    );
  }

  /// Posterior predictive quantiles `exp(muN + t_{tau, nuN} * sScale)`.
  static List<double> studentTQuantiles(
    double muN,
    double sScale,
    double nuN, {
    List<double> taus = const <double>[0.10, 0.50, 0.90],
  }) =>
      List<double>.generate(
        taus.length,
        (int i) =>
            math.exp(muN + SpecialMath.studentTQuantile(taus[i], nuN) * sScale),
        growable: false,
      );

  /// Dual-threshold Huber weights scaled by SkipTrack soft attribution `p1`.
  static ({double rM, double rV}) huberWeights(
    double x,
    double muN,
    double sPred,
    double p1, {
    double kMean = huberKMean,
    double kVar = huberKVar,
  }) {
    final denom = math.max(sPred, sPredFloor);
    final u = (x - muN).abs() / denom;
    final rM = p1 * (u <= kMean ? 1.0 : kMean / u);
    final rV = p1 * (u <= kVar ? 1.0 : kVar / u);
    return (rM: rM, rV: rV);
  }

  /// Cancellation-free exponentially discounted weighted Welford O(1) update.
  static ({double w1, double w2, double xBar, double m2}) welfordStep({
    required double w1,
    required double w2,
    required double xBar,
    required double m2,
    required double mu0,
    required double x,
    required double rM,
    required double rV,
    double gamma = gamma,
    double cVar = cVarFisher,
  }) {
    final w1Prev = gamma * w1;
    final w2Prev = (gamma * gamma) * w2;
    final m2Prev = gamma * m2;

    final w1New = w1Prev + rM;
    final w2New = w2Prev + rM * rM;

    double xBarNew;
    double m2New;
    if (w1Prev <= 1e-12) {
      xBarNew = rM > 0.0 ? x : mu0;
      m2New = 0.0;
    } else {
      final delta = x - xBar;
      xBarNew = xBar + (rM / w1New) * delta;
      m2New = math.max(0.0, m2Prev + (rV * cVar) * delta * (x - xBarNew));
    }

    return (w1: w1New, w2: w2New, xBar: xBarNew, m2: m2New);
  }
}
