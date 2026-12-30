// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/special_math.dart';

enum ChangepointState {
  calm(0),
  watch(1),
  softReset(2);

  final int code;
  const ChangepointState(this.code);

  static ChangepointState fromCode(int code) => switch (code) {
        0 => ChangepointState.calm,
        1 => ChangepointState.watch,
        2 => ChangepointState.softReset,
        _ => throw ArgumentError.value(code, 'code', 'Invalid ChangepointState'),
      };
}

final class ChangepointResult {
  final int cpN;
  final double cpXbar;
  final double cpM2;
  final double cpSPos;
  final double cpSNeg;
  final double cpSVar;
  final int cpCooldown;
  final int cpResetCount;
  final ChangepointState cpState;
  final bool triggered;
  final double uScore;

  const ChangepointResult({
    required this.cpN,
    required this.cpXbar,
    required this.cpM2,
    required this.cpSPos,
    required this.cpSNeg,
    required this.cpSVar,
    required this.cpCooldown,
    required this.cpResetCount,
    required this.cpState,
    required this.triggered,
    this.uScore = 0.0,
  });
}

/// Exact 1:1 port of Python `adaptive_v2/cusum_hawkins.py`.
abstract final class CusumHawkins {
  static const double p1Gate = 0.30;
  static const int warmupMin = 5;
  static const int baselineCap = 24;
  static const double sCpFloor = 0.045;
  static const double uClamp = 2.8;
  static const double cusumK = 0.75;
  static const double meanThreshold = 4.90;
  static const double varThreshold = 4.65;
  static const double watchThreshold = 2.2;
  static const double varCenter = 0.82218;
  static const double varScale = 0.34914;
  static const double rhoReset = 0.20;
  static const int cooldownCycles = 3;

  /// Executes one O(1) Hawkins (1987) dual-channel CUSUM step.
  static ChangepointResult step({
    required double x,
    required double p1,
    required int cpN,
    required double cpXbar,
    required double cpM2,
    required double cpSPos,
    required double cpSNeg,
    required double cpSVar,
    required int cpCooldown,
    required int cpResetCount,
    required int cpState,
    required List<double> recentLogCycles,
  }) {
    final stateEnum = ChangepointState.fromCode(cpState);

    if (!x.isFinite || !p1.isFinite || p1 < p1Gate) {
      return ChangepointResult(
        cpN: cpN,
        cpXbar: cpXbar,
        cpM2: cpM2,
        cpSPos: cpSPos,
        cpSNeg: cpSNeg,
        cpSVar: cpSVar,
        cpCooldown: cpCooldown,
        cpResetCount: cpResetCount,
        cpState: stateEnum,
        triggered: false,
      );
    }

    var n = cpN;
    var xbar = cpXbar;
    var m2 = cpM2;
    var sPos = cpSPos;
    var sNeg = cpSNeg;
    var sVar = cpSVar;
    var cooldown = cpCooldown;
    var resetCount = cpResetCount;

    if (n >= warmupMin && cooldown == 0) {
      final sCp = math.max(math.sqrt(math.max(0.0, m2) / (n - 1)), sCpFloor);
      final tStat = (x - xbar) / (sCp * math.sqrt(1.0 + 1.0 / n));
      final uScore = SpecialMath.tToNormalScore(tStat, (n - 1).toDouble());
      if (!tStat.isFinite || !uScore.isFinite) {
        return ChangepointResult(
          cpN: n,
          cpXbar: xbar,
          cpM2: m2,
          cpSPos: sPos,
          cpSNeg: sNeg,
          cpSVar: sVar,
          cpCooldown: cooldown,
          cpResetCount: resetCount,
          cpState: stateEnum,
          triggered: false,
        );
      }
      final uW = uScore < -uClamp ? -uClamp : (uScore > uClamp ? uClamp : uScore);

      sPos = math.max(0.0, sPos + uW - cusumK);
      sNeg = math.max(0.0, sNeg - uW - cusumK);
      final vScore = (math.sqrt(uW.abs()) - varCenter) / varScale;
      sVar = math.max(0.0, sVar + vScore - cusumK);

      if (sPos > meanThreshold ||
          sNeg > meanThreshold ||
          sVar > varThreshold) {
        resetCount += 1;
        sPos = 0.0;
        sNeg = 0.0;
        sVar = 0.0;
        cooldown = cooldownCycles;
        final tailStart =
            recentLogCycles.length > 2 ? recentLogCycles.length - 2 : 0;
        final seed = <double>[
          ...recentLogCycles.sublist(tailStart),
          x,
        ];
        n = seed.length;
        var sum = 0.0;
        for (final v in seed) {
          sum += v;
        }
        xbar = sum / n;
        var ss = 0.0;
        for (final v in seed) {
          final d = v - xbar;
          ss += d * d;
        }
        m2 = ss;
        return ChangepointResult(
          cpN: n,
          cpXbar: xbar,
          cpM2: m2,
          cpSPos: sPos,
          cpSNeg: sNeg,
          cpSVar: sVar,
          cpCooldown: cooldown,
          cpResetCount: resetCount,
          cpState: ChangepointState.softReset,
          triggered: true,
          uScore: uScore,
        );
      }

      final inWatch =
          math.max(sPos, sNeg) >= watchThreshold || sVar >= watchThreshold;
      final nextState = inWatch ? ChangepointState.watch : ChangepointState.calm;
      if (!inWatch && uScore.abs() <= uClamp) {
        if (n < baselineCap) {
          n += 1;
          final d = x - xbar;
          xbar += d / n;
          m2 += d * (x - xbar);
        } else {
          const lam = 1.0 / baselineCap;
          final d = x - xbar;
          xbar += lam * d;
          m2 = (1.0 - lam) * m2 +
              lam * (baselineCap - 1.0) * d * (x - xbar);
        }
      }

      return ChangepointResult(
        cpN: n,
        cpXbar: xbar,
        cpM2: m2,
        cpSPos: sPos,
        cpSNeg: sNeg,
        cpSVar: sVar,
        cpCooldown: cooldown,
        cpResetCount: resetCount,
        cpState: nextState,
        triggered: false,
        uScore: uScore,
      );
    }

    // Warmup or cooldown
    if (cooldown > 0) {
      cooldown -= 1;
    }
    n += 1;
    if (n == 1) {
      xbar = x;
      m2 = 0.0;
    } else {
      final d = x - xbar;
      xbar += d / n;
      m2 += d * (x - xbar);
    }

    // `softReset` is emitted only on the trigger cycle to match the Python
    // adaptive_v2 reference and 500 frozen golden vectors; `cooldown > 0`
    // suppresses re-triggering for `cooldownCycles` while reporting `calm`.
    return ChangepointResult(
      cpN: n,
      cpXbar: xbar,
      cpM2: m2,
      cpSPos: sPos,
      cpSNeg: sNeg,
      cpSVar: sVar,
      cpCooldown: cooldown,
      cpResetCount: resetCount,
      cpState: ChangepointState.calm,
      triggered: false,
    );
  }
}
