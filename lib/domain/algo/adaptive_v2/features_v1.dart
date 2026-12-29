// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/core/special_math.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_model_state.dart';

/// Canonical 7-dim causal feature contract keys (Blueprint §2.2 & Conflict #1).
const List<String> kFeatureKeysV1 = <String>[
  'stat.lag1_dev',
  'stat.sd_raw_eb',
  'stat.cld_med',
  'stat.n_eff',
  'stat.anom_rate',
  'profile.age_years',
  'profile.age_is_missing',
];

const Map<String, String> kDefaultFeatureFamilies = <String, String>{
  'stat.lag1_dev': 'recent_rhythm',
  'stat.sd_raw_eb': 'variability',
  'stat.cld_med': 'variability',
  'stat.n_eff': 'history_depth',
  'stat.anom_rate': 'variability',
  'profile.age_years': 'age_prior',
  'profile.age_is_missing': 'age_prior',
};

double _clip(double v, double lo, double hi) =>
    v < lo ? lo : (v > hi ? hi : v);

/// Exact 1:1 port of Python `extract_features_v1`.
///
/// Strictly uses only [pastLegalCycles] (`cycles[:t-1]`).
/// `stat.cld_med` is `median(|y_k - y_{k-1}|)` (variability family, Conflict #1).
Map<String, double> extractFeaturesV1(
  List<double> pastLegalCycles,
  AdaptiveModelState state, {
  double? ageYears,
}) {
  final n = pastLegalCycles.length;
  final muStat = math.exp(state.muN);

  // Slot 0: stat.lag1_dev
  final lag1Dev = n >= 1
      ? _clip(pastLegalCycles.last - muStat, -15.0, 20.0)
      : double.nan;

  // Slot 1: stat.sd_raw_eb — mildly Winsorized ([-20, +25] around median) SD with df=1.5 EB shrinkage
  final priorSd = math.exp(state.mu0) *
      math.sqrt(
        math.max(
          0.0,
          SpecialMath.expm1(state.beta0 / math.max(state.alpha0 - 1.0, 0.5)),
        ),
      );
  double sdRawEb;
  if (n >= 2) {
    final med = PyMath.median(pastLegalCycles);
    var sumW = 0.0;
    final wins = List<double>.filled(n, 0.0);
    for (var i = 0; i < n; i++) {
      final w = _clip(pastLegalCycles[i], med - 20.0, med + 25.0);
      wins[i] = w;
      sumW += w;
    }
    final meanW = sumW / n;
    var ss = 0.0;
    for (var i = 0; i < n; i++) {
      final d = wins[i] - meanW;
      ss += d * d;
    }
    const dfPrior = 1.5;
    final dfData = n - 1;
    final varEb = (dfPrior * priorSd * priorSd + ss) / (dfPrior + dfData);
    sdRawEb = _clip(math.sqrt(varEb), 0.5, 25.0);
  } else {
    sdRawEb = double.nan;
  }

  // Slot 2: stat.cld_med — median(|y_k - y_{k-1}|) (Conflict #1)
  double cldMed;
  if (n >= 2) {
    final absDiffs = List<double>.generate(
      n - 1,
      (int i) => (pastLegalCycles[i + 1] - pastLegalCycles[i]).abs(),
      growable: false,
    );
    cldMed = _clip(PyMath.median(absDiffs), 0.0, 30.0);
  } else {
    cldMed = double.nan;
  }

  // Slot 3: stat.n_eff — Kish effective sample size W1^2 / W2
  final nEff = _clip(state.nKish, 0.0, 20.0);

  // Slot 4: stat.anom_rate — strictly causal anomaly fraction |y_k - med_past_k| > 14
  double anomRate;
  if (n >= 3) {
    var anom = 0;
    for (var i = 2; i < n; i++) {
      final pastMed = PyMath.median(pastLegalCycles.sublist(0, i));
      if ((pastLegalCycles[i] - pastMed).abs() > 14.0) {
        anom++;
      }
    }
    anomRate = _clip(anom / n, 0.0, 1.0);
  } else if (n >= 1) {
    anomRate = 0.0;
  } else {
    anomRate = double.nan;
  }

  // Slots 5 & 6: profile.age_years & profile.age_is_missing
  final ageValid = ageYears != null && ageYears.isFinite;
  final ageVal = ageValid ? _clip(ageYears, 12.0, 60.0) : double.nan;
  final ageMissing = ageValid ? 0.0 : 1.0;

  return <String, double>{
    'stat.lag1_dev': lag1Dev,
    'stat.sd_raw_eb': sdRawEb,
    'stat.cld_med': cldMed,
    'stat.n_eff': nEff,
    'stat.anom_rate': anomRate,
    'profile.age_years': ageVal,
    'profile.age_is_missing': ageMissing,
  };
}
