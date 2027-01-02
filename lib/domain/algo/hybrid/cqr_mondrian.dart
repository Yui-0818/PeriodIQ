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
  /// Maximum permitted absolute CQR shift magnitude (`ALGO-005`).
  ///
  /// Retains small negative empirical shifts (e.g. bundled `calibrator_v2.json`
  /// under `V4-D05` Option A) while rejecting pathological extreme shifts.
  static const double maxAbsQuantileShift = 5.0;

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
  }) : buckets = List<CalibrationBucket>.unmodifiable(buckets) {
    if (this.buckets.isEmpty) {
      throw ArgumentError.value(
        this.buckets.length,
        'buckets',
        'CalibrationCqr requires at least one bucket',
      );
    }
    var prevCenter = double.negativeInfinity;
    for (var i = 0; i < this.buckets.length; i++) {
      final b = this.buckets[i];
      if (!b.center.isFinite ||
          !b.cScale.isFinite ||
          b.cScale <= 0.0 ||
          !b.qLo.isFinite ||
          !b.qHi.isFinite) {
        throw ArgumentError.value(
          i,
          'buckets[$i]',
          'Invalid or non-finite calibration bucket',
        );
      }
      if (b.qLo.abs() > maxAbsQuantileShift ||
          b.qHi.abs() > maxAbsQuantileShift) {
        throw ArgumentError.value(
          i,
          'buckets[$i]',
          'Calibration bucket qLo/qHi magnitude must be <= $maxAbsQuantileShift',
        );
      }
      if (b.center <= prevCenter) {
        throw ArgumentError.value(
          b.center,
          'buckets[$i].center',
          'Bucket centers must be strictly increasing',
        );
      }
      prevCenter = b.center;
    }
    if (!lambdaVar.isFinite || lambdaVar < 0.0 || lambdaVar > 1.0) {
      throw ArgumentError.value(lambdaVar, 'lambdaVar', 'Must be in [0, 1]');
    }
    if (!sigmaFloorRatio.isFinite ||
        sigmaFloorRatio < 0.0 ||
        sigmaFloorRatio > 2.0) {
      throw ArgumentError.value(
        sigmaFloorRatio,
        'sigmaFloorRatio',
        'Must be finite in [0, 2]',
      );
    }
    if (!clampSigmaMult.isFinite || clampSigmaMult <= 0.0) {
      throw ArgumentError.value(
        clampSigmaMult,
        'clampSigmaMult',
        'Must be finite and > 0',
      );
    }
    if (!nLow.isFinite || nLow < 0.0 || !nHigh.isFinite || nHigh < nLow) {
      throw ArgumentError('Invalid gating bounds nLow=$nLow, nHigh=$nHigh');
    }
    if (!zAlpha.isFinite || zAlpha <= 0.0) {
      throw ArgumentError.value(zAlpha, 'zAlpha', 'Must be finite and > 0');
    }
    if (!gatingMode.isFinite || !reserved.isFinite) {
      throw ArgumentError('gatingMode and reserved must be finite');
    }
    if (!qLoCold.isFinite || !qHiCold.isFinite) {
      throw ArgumentError('qLoCold and qHiCold must be finite');
    }
    if (qLoCold.abs() > maxAbsQuantileShift ||
        qHiCold.abs() > maxAbsQuantileShift) {
      throw ArgumentError(
        'qLoCold and qHiCold magnitude must be <= $maxAbsQuantileShift',
      );
    }
  }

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
