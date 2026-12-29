// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

final class CalibrationBucket {
  final double center;
  final double cScale;
  final double qLo;
  final double qHi;

  const CalibrationBucket({
    required this.center,
    required this.cScale,
    required this.qLo,
    required this.qHi,
  });
}

/// Mondrian + two-sided scaled half-integer CQR-r calibration block.
///
/// Mirrors Python `contracts/piqb_v1.py::CalibrationCQR` & `models/cqr_mondrian.py`.
/// Slot 0 of the 8 global hyperparameters is `lambdaVar` (Conflict #7).
final class CalibrationCqr {
  final List<CalibrationBucket> buckets;
  final double lambdaVar;
  final double sigmaFloorRatio;
  final double clampSigmaMult;
  final double nLow;
  final double nHigh;
  final double zAlpha;
  final double gatingMode;
  final double reserved;
  // Optional dedicated cold-start slot (disabled by default in v1.0.0).
  final bool hasColdstartCqr;
  final double qLoCold;
  final double qHiCold;

  CalibrationCqr({
    required List<CalibrationBucket> buckets,
    this.lambdaVar = 0.20,
    this.sigmaFloorRatio = 0.55,
    this.clampSigmaMult = 1.5,
    this.nLow = 2.0,
    this.nHigh = 7.0,
    this.zAlpha = 1.2815515655446004,
    this.gatingMode = 1.0,
    this.reserved = 0.0,
    this.hasColdstartCqr = false,
    this.qLoCold = 0.0,
    this.qHiCold = 0.0,
  }) : buckets = List<CalibrationBucket>.unmodifiable(buckets);

  /// Piecewise linear interpolation over bucket median centers (outer-clamped).
  ({double qLo, double qHi, double cScale, int bucketIdx}) interpolate(
    double sdRawEb,
  ) {
    if (!sdRawEb.isFinite) {
      final mid = buckets.length ~/ 2;
      final b = buckets[mid];
      return (qLo: b.qLo, qHi: b.qHi, cScale: b.cScale, bucketIdx: mid);
    }
    if (sdRawEb <= buckets.first.center) {
      final b = buckets.first;
      return (qLo: b.qLo, qHi: b.qHi, cScale: b.cScale, bucketIdx: 0);
    }
    if (sdRawEb >= buckets.last.center) {
      final b = buckets.last;
      return (
        qLo: b.qLo,
        qHi: b.qHi,
        cScale: b.cScale,
        bucketIdx: buckets.length - 1,
      );
    }
    for (var i = 0; i < buckets.length - 1; i++) {
      final b0 = buckets[i];
      final b1 = buckets[i + 1];
      if (b0.center <= sdRawEb && sdRawEb <= b1.center) {
        final t = (sdRawEb - b0.center) / (b1.center - b0.center);
        final qLo = (1.0 - t) * b0.qLo + t * b1.qLo;
        final qHi = (1.0 - t) * b0.qHi + t * b1.qHi;
        final cSc = (1.0 - t) * b0.cScale + t * b1.cScale;
        final nearest = t <= 0.5 ? i : i + 1;
        return (qLo: qLo, qHi: qHi, cScale: cSc, bucketIdx: nearest);
      }
    }
    final b = buckets.last;
    return (
      qLo: b.qLo,
      qHi: b.qHi,
      cScale: b.cScale,
      bucketIdx: buckets.length - 1,
    );
  }

  /// Applies optional dedicated cold-start CQR-r shift.
  ({double qLo, double qHi}) applyColdstartAdjustment(
    double qLoStat,
    double qHiStat, {
    double minWidth = 1.0,
  }) {
    if (!hasColdstartCqr) {
      return (qLo: qLoStat, qHi: qHiStat);
    }
    final w = math.max(qHiStat - qLoStat, minWidth);
    return (qLo: qLoStat - qLoCold * w, qHi: qHiStat + qHiCold * w);
  }
}
