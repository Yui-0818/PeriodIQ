// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/py_math.dart';

/// Coefficients for a 2nd-order IIR biquad section.
final class BiquadCoeffs {
  final double b0;
  final double b1;
  final double b2;
  final double a1;
  final double a2;

  const BiquadCoeffs({
    required this.b0,
    required this.b1,
    required this.b2,
    required this.a1,
    required this.a2,
  });
}

/// Immutable output of processing one rear-camera + flash PPG trace.
final class PpgProcessResult {
  final double? bpm;
  final double sqi;
  final bool accepted;
  final String? rejectReason;
  final double periodicityScore;
  final double snrDb;
  final double snrScore;
  final double clipFraction;
  final double stabilityScore;
  final int nSamples;
  final double fsHz;

  const PpgProcessResult({
    required this.bpm,
    required this.sqi,
    required this.accepted,
    required this.rejectReason,
    required this.periodicityScore,
    required this.snrDb,
    required this.snrScore,
    required this.clipFraction,
    required this.stabilityScore,
    required this.nSamples,
    required this.fsHz,
  });

  @override
  String toString() =>
      'PpgProcessResult(bpm: $bpm, sqi: $sqi, accepted: $accepted, '
      'rejectReason: $rejectReason)';
}

/// Zero-dependency pure-Dart 1:1 port of Python `adaptive_v2/ppg_signal_processor.py`.
///
/// Processes 30 fps / 15-30s red-channel luminance traces through:
/// 1. Clipping/saturation & flatline validation
/// 2. DC & linear trend removal (OLS linear + 1.0 s centered moving-mean)
/// 3. Zero-phase 2nd-order Butterworth bandpass filter (`0.65-3.0 Hz`, 39-180 BPM)
/// 4. Normalized autocorrelation peak detection + parabolic sub-sample interpolation
/// 5. Multi-factor Signal Quality Index (`sqi in [0.0, 1.0]`)
/// 6. Strict Fail-Closed gate: accept ONLY if `sqi >= 0.75` and `40.0 <= bpm <= 110.0`
abstract final class PpgSignalProcessor {
  static const double defaultFsHz = 30.0;
  static const double bpLowHz = 0.65;
  static const double bpHighHz = 3.00;
  static const double sqiAcceptThreshold = 0.75;
  static const double minAcceptedBpm = 40.0;
  static const double maxAcceptedBpm = 110.0;
  static const double searchMinBpm = 40.0;
  static const double searchMaxBpm = 180.0;
  static const double minDurationSec = 5.0;
  static const double minSignalStd = 1e-4;
  static const double minLiveFsHz = 10.0;

  static double _clip01(double value) {
    if (!value.isFinite) return 0.0;
    if (value <= 0.0) return 0.0;
    if (value >= 1.0) return 1.0;
    return value;
  }

  static BiquadCoeffs _butterworthLowpass2(double fcHz, double fsHz) {
    final k = math.tan(math.pi * fcHz / fsHz);
    final q = 1.0 / math.sqrt(2.0);
    final k2 = k * k;
    final norm = 1.0 / (1.0 + k / q + k2);
    final b0 = k2 * norm;
    return BiquadCoeffs(
      b0: b0,
      b1: 2.0 * b0,
      b2: b0,
      a1: 2.0 * (k2 - 1.0) * norm,
      a2: (1.0 - k / q + k2) * norm,
    );
  }

  static BiquadCoeffs _butterworthHighpass2(double fcHz, double fsHz) {
    final k = math.tan(math.pi * fcHz / fsHz);
    final q = 1.0 / math.sqrt(2.0);
    final k2 = k * k;
    final norm = 1.0 / (1.0 + k / q + k2);
    return BiquadCoeffs(
      b0: norm,
      b1: -2.0 * norm,
      b2: norm,
      a1: 2.0 * (k2 - 1.0) * norm,
      a2: (1.0 - k / q + k2) * norm,
    );
  }

  static List<double> _applyBiquad(List<double> x, BiquadCoeffs c) {
    final n = x.length;
    final out = List<double>.filled(n, 0.0);
    var x1 = 0.0;
    var x2 = 0.0;
    var y1 = 0.0;
    var y2 = 0.0;
    for (var i = 0; i < n; i++) {
      final x0 = x[i];
      final y0 = c.b0 * x0 + c.b1 * x1 + c.b2 * x2 - c.a1 * y1 - c.a2 * y2;
      out[i] = y0;
      x2 = x1;
      x1 = x0;
      y2 = y1;
      y1 = y0;
    }
    return out;
  }

  static List<double> _filtfiltBiquad(
    List<double> x,
    BiquadCoeffs c,
    int padLen,
  ) {
    final n = x.length;
    final p = math.min(padLen, n - 1);
    if (p <= 0) {
      final fwd = _applyBiquad(x, c);
      final rev = _applyBiquad(fwd.reversed.toList(growable: false), c);
      return rev.reversed.toList(growable: false);
    }

    final leftEdge = x.first;
    final rightEdge = x.last;
    final padded = List<double>.filled(n + 2 * p, 0.0);
    for (var i = 0; i < p; i++) {
      padded[i] = 2.0 * leftEdge - x[p - i];
    }
    for (var i = 0; i < n; i++) {
      padded[p + i] = x[i];
    }
    for (var i = 0; i < p; i++) {
      padded[p + n + i] = 2.0 * rightEdge - x[n - 2 - i];
    }

    final fwd = _applyBiquad(padded, c);
    final bwd = _applyBiquad(fwd.reversed.toList(growable: false), c);
    final out = List<double>.filled(n, 0.0);
    final total = bwd.length;
    for (var i = 0; i < n; i++) {
      out[i] = bwd[total - 1 - (p + i)];
    }
    return out;
  }

  /// Removes linear trend and slow DC drift (1.0 s centered moving average).
  static List<double> detrendDcAndLinear(
    List<double> samples, {
    double fsHz = defaultFsHz,
  }) {
    final n = samples.length;
    if (n < 2) {
      return List<double>.filled(n, 0.0);
    }

    final meanX = 0.5 * (n - 1);
    var sumY = 0.0;
    for (var i = 0; i < n; i++) {
      sumY += samples[i];
    }
    final meanY = sumY / n;
    var num = 0.0;
    var den = 0.0;
    for (var i = 0; i < n; i++) {
      final dx = i - meanX;
      num += dx * (samples[i] - meanY);
      den += dx * dx;
    }
    final slope = den > 0.0 ? num / den : 0.0;
    final intercept = meanY - slope * meanX;
    final lin = List<double>.filled(n, 0.0);
    for (var i = 0; i < n; i++) {
      lin[i] = samples[i] - (intercept + slope * i);
    }

    var win = math.max(3, PyMath.roundHalfEven(fsHz));
    if (win.isEven) win += 1;
    final half = win ~/ 2;
    final prefix = List<double>.filled(n + 1, 0.0);
    for (var i = 0; i < n; i++) {
      prefix[i + 1] = prefix[i] + lin[i];
    }

    final out = List<double>.filled(n, 0.0);
    for (var i = 0; i < n; i++) {
      final lo = math.max(0, i - half);
      final hi = math.min(n, i + half + 1);
      final localMean = (prefix[hi] - prefix[lo]) / (hi - lo);
      out[i] = lin[i] - localMean;
    }
    return out;
  }

  /// Applies zero-phase 2nd-order Butterworth bandpass (`0.65-3.0 Hz`).
  static List<double> bandpassFilterPpg(
    List<double> samples, {
    double fsHz = defaultFsHz,
    double lowHz = bpLowHz,
    double highHz = bpHighHz,
  }) {
    final nyq = 0.5 * fsHz;
    final hi = math.min(highHz, nyq * 0.90);
    final lo = math.min(lowHz, hi * 0.5);
    final hp = _butterworthHighpass2(lo, fsHz);
    final lp = _butterworthLowpass2(hi, fsHz);
    final pad = math.min(
      PyMath.roundHalfEven(fsHz * 1.5),
      math.max(0, samples.length - 1),
    );
    final tmp = _filtfiltBiquad(samples, hp, pad);
    return _filtfiltBiquad(tmp, lp, pad);
  }

  static double _normalizedAutocorrAtLag(List<double> x, int lag) {
    final n = x.length;
    final m = n - lag;
    if (m <= 2) return 0.0;
    var sXy = 0.0;
    var sXx = 0.0;
    var sYy = 0.0;
    for (var i = 0; i < m; i++) {
      final a = x[i];
      final b = x[i + lag];
      sXy += a * b;
      sXx += a * a;
      sYy += b * b;
    }
    final denom = math.sqrt(sXx * sYy);
    if (!denom.isFinite || !sXy.isFinite || denom <= 1e-18) return 0.0;
    return sXy / denom;
  }

  static double _goertzelPower(List<double> x, double freqHz, double fsHz) {
    final n = x.length;
    if (n < 4) return 0.0;
    final omega = 2.0 * math.pi * freqHz / fsHz;
    final coeff = 2.0 * math.cos(omega);
    var sPrev = 0.0;
    var sPrev2 = 0.0;
    var winNorm = 0.0;
    final invNm1 = 1.0 / (n - 1);
    for (var i = 0; i < n; i++) {
      final w = 0.5 * (1.0 - math.cos(2.0 * math.pi * i * invNm1));
      winNorm += w * w;
      final s = x[i] * w + coeff * sPrev - sPrev2;
      sPrev2 = sPrev;
      sPrev = s;
    }
    final power = sPrev2 * sPrev2 + sPrev * sPrev - coeff * sPrev * sPrev2;
    return math.max(0.0, power) / math.max(winNorm, 1e-12);
  }

  static double _estimateSnrDb(
    List<double> detrended,
    double fsHz,
    double? peakHz,
  ) {
    final nyq = 0.5 * fsHz;
    double sigPow;
    if (peakHz != null && bpLowHz <= peakHz && peakHz <= bpHighHz) {
      final sigFreqs = <double>[];
      const offsets = <double>[-0.20, -0.10, 0.0, 0.10, 0.20];
      for (final df in offsets) {
        final f1 = peakHz + df;
        if (bpLowHz <= f1 && f1 <= math.min(bpHighHz, nyq * 0.90)) {
          sigFreqs.add(f1);
        }
        final f2 = 2.0 * peakHz + df;
        if (bpLowHz <= f2 && f2 <= math.min(4.5, nyq * 0.90)) {
          sigFreqs.add(f2);
        }
      }
      var sum = 0.0;
      for (final f in sigFreqs) {
        sum += _goertzelPower(detrended, f, fsHz);
      }
      sigPow = sum / math.max(1, sigFreqs.length);
    } else {
      final count =
          ((math.min(bpHighHz, nyq * 0.90) - bpLowHz) / 0.15).floor() + 1;
      sigPow = 0.0;
      for (var k = 0; k < count; k++) {
        final p = _goertzelPower(detrended, bpLowHz + 0.15 * k, fsHz);
        if (p > sigPow) sigPow = p;
      }
    }

    final noiseFreqs = <double>[];
    var f = 0.20;
    while (f <= 0.55) {
      noiseFreqs.add(f);
      f += 0.10;
    }
    f = 3.40;
    final hiLim = math.min(9.0, nyq * 0.90);
    while (f <= hiLim) {
      noiseFreqs.add(f);
      f += 0.35;
    }
    if (peakHz != null) {
      f = bpLowHz;
      final inHi = math.min(bpHighHz, nyq * 0.90);
      while (f <= inHi) {
        if ((f - peakHz).abs() > 0.35 && (f - 2.0 * peakHz).abs() > 0.35) {
          noiseFreqs.add(f);
        }
        f += 0.20;
      }
    }

    if (noiseFreqs.isEmpty) return 0.0;
    var nSum = 0.0;
    for (final fn in noiseFreqs) {
      nSum += _goertzelPower(detrended, fn, fsHz);
    }
    final noisePow = nSum / noiseFreqs.length;
    if (noisePow <= 1e-18) {
      return sigPow > 1e-18 ? 30.0 : -20.0;
    }
    if (sigPow <= 1e-18) return -20.0;
    final snr = 10.0 * (math.log(sigPow / noisePow) / math.ln10);
    return snr < -20.0 ? -20.0 : (snr > 30.0 ? 30.0 : snr);
  }

  static double _computeClipFraction(
    List<double> samples, {
    double? clipLow,
    double? clipHigh,
    bool assume8BitScale = false,
  }) {
    final n = samples.length;
    if (n == 0) return 1.0;
    final first = samples[0];
    if (!first.isFinite) return double.nan;
    var sMin = first;
    var sMax = first;
    for (var i = 1; i < n; i++) {
      final v = samples[i];
      if (!v.isFinite) return double.nan;
      if (v < sMin) sMin = v;
      if (v > sMax) sMax = v;
    }
    double lo;
    double hi;
    if (clipLow == null || clipHigh == null) {
      if (assume8BitScale) {
        lo = clipLow ?? 0.25;
        hi = clipHigh ?? 254.0;
      } else if (sMax > 1.5 || sMin < -0.1) {
        lo = clipLow ?? 1.0;
        hi = clipHigh ?? 254.0;
      } else {
        lo = clipLow ?? 0.004;
        hi = clipHigh ?? 0.996;
      }
    } else {
      lo = clipLow;
      hi = clipHigh;
    }
    var clipped = 0;
    for (var i = 0; i < n; i++) {
      if (samples[i] <= lo || samples[i] >= hi) {
        clipped++;
      }
    }
    return clipped / n;
  }

  static double _computeStabilityScore(List<double> filtered, double fsHz) {
    final n = filtered.length;
    final win = math.max(6, PyMath.roundHalfEven(fsHz * 1.5));
    final nWin = n ~/ win;
    if (nWin < 2) return 0.5;
    final rmsVals = List<double>.filled(nWin, 0.0);
    var sumRms = 0.0;
    for (var k = 0; k < nWin; k++) {
      var ss = 0.0;
      final start = k * win;
      for (var i = start; i < start + win; i++) {
        ss += filtered[i] * filtered[i];
      }
      final rms = math.sqrt(ss / win);
      rmsVals[k] = rms;
      sumRms += rms;
    }
    final meanRms = sumRms / nWin;
    if (meanRms <= 1e-12) return 0.0;
    var varRms = 0.0;
    for (var k = 0; k < nWin; k++) {
      final d = rmsVals[k] - meanRms;
      varRms += d * d;
    }
    varRms /= nWin;
    final cv = math.sqrt(varRms) / meanRms;

    var maxAbs = 0.0;
    var totalSs = 0.0;
    for (var i = 0; i < n; i++) {
      final v = filtered[i];
      final av = v.abs();
      if (av > maxAbs) maxAbs = av;
      totalSs += v * v;
    }
    final overallRms = math.sqrt(totalSs / n);
    final crest = maxAbs / math.max(overallRms, 1e-12);
    final cvScore = _clip01(1.0 - math.max(0.0, cv - 0.12) / 0.55);
    final crestScore = _clip01(1.0 - math.max(0.0, crest - 2.6) / 2.2);
    return math.min(cvScore, 0.5 * cvScore + 0.5 * crestScore);
  }

  /// Processes a raw rear-camera + flash red-channel PPG trace with Fail-Closed SQI gate.
  static PpgProcessResult processTrace(
    List<double> samples, {
    double fsHz = defaultFsHz,
    double sqiThreshold = sqiAcceptThreshold,
    double minBpm = minAcceptedBpm,
    double maxBpm = maxAcceptedBpm,
    double? clipLow,
    double? clipHigh,
  }) =>
      _processTraceCore(
        samples,
        fsHz: fsHz,
        sqiThreshold: sqiThreshold,
        minBpm: minBpm,
        maxBpm: maxBpm,
        clipLow: clipLow,
        clipHigh: clipHigh,
      );

  static PpgProcessResult _rejectResult({
    required String reason,
    required int nSamples,
    required double fsHz,
    double clipFraction = 0.0,
    double? bpm,
    double sqi = 0.0,
    double periodicityScore = 0.0,
    double snrDb = -20.0,
    double snrScore = 0.0,
    double stabilityScore = 0.0,
  }) =>
      PpgProcessResult(
        bpm: bpm,
        sqi: sqi.isFinite ? sqi : 0.0,
        accepted: false,
        rejectReason: reason,
        periodicityScore: periodicityScore.isFinite ? periodicityScore : 0.0,
        snrDb: snrDb.isFinite ? snrDb : -20.0,
        snrScore: snrScore.isFinite ? snrScore : 0.0,
        clipFraction: clipFraction.isFinite ? clipFraction : 1.0,
        stabilityScore: stabilityScore.isFinite ? stabilityScore : 0.0,
        nSamples: nSamples,
        fsHz: fsHz,
      );

  static PpgProcessResult _processTraceCore(
    List<double> samples, {
    double fsHz = defaultFsHz,
    double sqiThreshold = sqiAcceptThreshold,
    double minBpm = minAcceptedBpm,
    double maxBpm = maxAcceptedBpm,
    double? clipLow,
    double? clipHigh,
    double? rawClipFractionOverride,
  }) {
    final n = samples.length;
    if (fsHz <= 0.0 ||
        !fsHz.isFinite ||
        n < math.max(16, PyMath.roundHalfEven(fsHz * minDurationSec))) {
      return _rejectResult(
        reason: 'too_short',
        nSamples: n,
        fsHz: fsHz,
        clipFraction: n == 0 ? 1.0 : 0.0,
      );
    }

    if (!sqiThreshold.isFinite ||
        !minBpm.isFinite ||
        !maxBpm.isFinite ||
        minBpm > maxBpm ||
        (rawClipFractionOverride != null && !rawClipFractionOverride.isFinite)) {
      return _rejectResult(
        reason: 'non_finite',
        nSamples: n,
        fsHz: fsHz,
      );
    }

    var sumRaw = 0.0;
    for (var i = 0; i < n; i++) {
      final v = samples[i];
      if (!v.isFinite) {
        return _rejectResult(
          reason: 'non_finite',
          nSamples: n,
          fsHz: fsHz,
        );
      }
      sumRaw += v;
    }
    final meanRaw = sumRaw / n;
    var varRaw = 0.0;
    for (var i = 0; i < n; i++) {
      final d = samples[i] - meanRaw;
      varRaw += d * d;
    }
    final stdRaw = math.sqrt(varRaw / n);
    if (!meanRaw.isFinite || !varRaw.isFinite || !stdRaw.isFinite) {
      return _rejectResult(
        reason: 'non_finite',
        nSamples: n,
        fsHz: fsHz,
      );
    }
    final clipFrac = rawClipFractionOverride ??
        _computeClipFraction(
          samples,
          clipLow: clipLow,
          clipHigh: clipHigh,
        );
    if (stdRaw < minSignalStd) {
      return _rejectResult(
        reason: 'flatline',
        nSamples: n,
        fsHz: fsHz,
        clipFraction: clipFrac,
      );
    }

    final detrended = detrendDcAndLinear(samples, fsHz: fsHz);
    final filtered = bandpassFilterPpg(
      detrended,
      fsHz: fsHz,
      lowHz: bpLowHz,
      highHz: bpHighHz,
    );
    for (var i = 0; i < n; i++) {
      if (!detrended[i].isFinite || !filtered[i].isFinite) {
        return _rejectResult(
          reason: 'non_finite',
          nSamples: n,
          fsHz: fsHz,
          clipFraction: clipFrac,
        );
      }
    }

    final lagMin = math.max(2, (60.0 * fsHz / searchMaxBpm).floor());
    final lagMax = math.min(n ~/ 2, (60.0 * fsHz / searchMinBpm).ceil());
    if (lagMax <= lagMin + 2) {
      return _rejectResult(
        reason: 'invalid_lag_range',
        nSamples: n,
        fsHz: fsHz,
        clipFraction: clipFrac,
      );
    }

    final corrsLen = (lagMax + 2) - (lagMin - 1);
    final corrs = List<double>.filled(corrsLen, 0.0);
    for (var offset = 0; offset < corrsLen; offset++) {
      corrs[offset] = _normalizedAutocorrAtLag(filtered, (lagMin - 1) + offset);
    }

    final peaks = <(int, double)>[];
    for (var offset = 1; offset < corrsLen - 1; offset++) {
      final lag = (lagMin - 1) + offset;
      if (lag < lagMin || lag > lagMax) continue;
      final cVal = corrs[offset];
      if (cVal > corrs[offset - 1] &&
          cVal >= corrs[offset + 1] &&
          cVal > 0.0) {
        peaks.add((lag, cVal));
      }
    }

    double? bpm;
    var bestCorr = 0.0;
    if (peaks.isNotEmpty) {
      var bestLag = peaks[0].$1;
      bestCorr = peaks[0].$2;
      for (var i = 1; i < peaks.length; i++) {
        if (peaks[i].$2 > bestCorr) {
          bestLag = peaks[i].$1;
          bestCorr = peaks[i].$2;
        }
      }
      // Fundamental-preference guard: pick half-lag peak if >= 0.85 * bestCorr.
      final sortedPeaks = List<(int, double)>.of(peaks)
        ..sort((a, b) => a.$1.compareTo(b.$1));
      for (final (lagCand, corrCand) in sortedPeaks) {
        final ratio = bestLag / lagCand;
        if (ratio >= 1.85 && ratio <= 2.15 && corrCand >= 0.85 * bestCorr) {
          bestLag = lagCand;
          bestCorr = corrCand;
          break;
        }
      }

      final idx = bestLag - (lagMin - 1);
      final yL = corrs[idx - 1];
      final y0 = corrs[idx];
      final yR = corrs[idx + 1];
      final denom = yL - 2.0 * y0 + yR;
      final rawDelta = denom.abs() > 1e-12 ? 0.5 * (yL - yR) / denom : 0.0;
      final delta = rawDelta < -0.5 ? -0.5 : (rawDelta > 0.5 ? 0.5 : rawDelta);
      final lagStar = bestLag + delta;
      bpm = lagStar > 0.0 ? 60.0 * fsHz / lagStar : null;
    }

    final peakHz = (bpm != null && bpm > 0.0) ? bpm / 60.0 : null;
    final snrDb = _estimateSnrDb(detrended, fsHz, peakHz);
    final periodicityScore = _clip01((bestCorr - 0.15) / 0.70);
    final snrScore = _clip01((snrDb - 0.0) / 14.0);
    final clipScore = _clip01(1.0 - clipFrac / 0.05);
    final stabilityScore = _computeStabilityScore(filtered, fsHz);

    var rawSqi = 0.45 * periodicityScore +
        0.25 * snrScore +
        0.15 * clipScore +
        0.15 * stabilityScore;
    if (clipFrac > 0.03) {
      rawSqi *= _clip01(1.0 - (clipFrac - 0.03) / 0.07);
    }
    if (stabilityScore < 0.45) {
      rawSqi *= stabilityScore / 0.45;
    }
    if (periodicityScore < 0.45) {
      rawSqi *= periodicityScore / 0.45;
    }
    final sqi = _clip01(rawSqi);
    final metricsFinite = sqi.isFinite &&
        rawSqi.isFinite &&
        clipFrac.isFinite &&
        periodicityScore.isFinite &&
        snrDb.isFinite &&
        snrScore.isFinite &&
        stabilityScore.isFinite &&
        sqiThreshold.isFinite &&
        minBpm.isFinite &&
        maxBpm.isFinite;

    String? rejectReason;
    if (!metricsFinite || (bpm != null && !bpm.isFinite)) {
      rejectReason = 'non_finite';
    } else if (bpm == null) {
      rejectReason = 'no_periodic_peak';
    } else if (clipFrac > 0.05) {
      rejectReason = 'saturated_clipping';
    } else if (sqi < sqiThreshold) {
      rejectReason = 'low_sqi';
    } else if (bpm < minBpm || bpm > maxBpm) {
      rejectReason = 'bpm_out_of_range';
    }

    return PpgProcessResult(
      bpm: (bpm != null && bpm.isFinite) ? bpm : null,
      sqi: sqi,
      accepted: rejectReason == null,
      rejectReason: rejectReason,
      periodicityScore: periodicityScore,
      snrDb: snrDb.isFinite ? snrDb : -20.0,
      snrScore: snrScore,
      clipFraction: clipFrac,
      stabilityScore: stabilityScore,
      nSamples: n,
      fsHz: fsHz,
    );
  }

  /// Resampled uniform-grid bundle produced from raw frame timestamps (`PPG-009`).
  static ({
    List<double> red,
    List<double>? green,
    List<double>? saturated,
    double fsHz,
    String? errorReason,
  }) _resampleUniform({
    required List<double> redSamples,
    required List<double>? greenSamples,
    required List<double>? saturatedRatios,
    required List<int> timestampsMs,
    required double fallbackFsHz,
  }) {
    final n = redSamples.length;
    if (timestampsMs.length != n || n < 2) {
      return (
        red: redSamples,
        green: greenSamples,
        saturated: saturatedRatios,
        fsHz: fallbackFsHz,
        errorReason: 'invalid_timestamps',
      );
    }

    final dts = List<double>.filled(n - 1, 0.0);
    for (var i = 1; i < n; i++) {
      final dt = (timestampsMs[i] - timestampsMs[i - 1]).toDouble();
      if (!dt.isFinite || dt <= 0.0) {
        return (
          red: redSamples,
          green: greenSamples,
          saturated: saturatedRatios,
          fsHz: fallbackFsHz,
          errorReason: 'invalid_timestamps',
        );
      }
      if (dt > 1000.0) {
        return (
          red: redSamples,
          green: greenSamples,
          saturated: saturatedRatios,
          fsHz: fallbackFsHz,
          errorReason: 'timestamp_gap',
        );
      }
      dts[i - 1] = dt;
    }

    final medianDtMs = _median(dts);
    if (!medianDtMs.isFinite || medianDtMs <= 0.0) {
      return (
        red: redSamples,
        green: greenSamples,
        saturated: saturatedRatios,
        fsHz: fallbackFsHz,
        errorReason: 'invalid_timestamps',
      );
    }

    final rawFsHz = 1000.0 / medianDtMs;
    if (!rawFsHz.isFinite || rawFsHz < minLiveFsHz) {
      return (
        red: redSamples,
        green: greenSamples,
        saturated: saturatedRatios,
        fsHz: rawFsHz.isFinite ? rawFsHz : fallbackFsHz,
        errorReason: 'low_sampling_rate',
      );
    }

    final t0 = timestampsMs.first.toDouble();
    final tEnd = timestampsMs.last.toDouble();
    final totalDurationMs = tEnd - t0;
    if (!totalDurationMs.isFinite || totalDurationMs <= 0.0) {
      return (
        red: redSamples,
        green: greenSamples,
        saturated: saturatedRatios,
        fsHz: rawFsHz,
        errorReason: 'invalid_timestamps',
      );
    }

    final avgFsHz = 1000.0 * (n - 1) / totalDurationMs;
    if (!avgFsHz.isFinite || avgFsHz < minLiveFsHz) {
      return (
        red: redSamples,
        green: greenSamples,
        saturated: saturatedRatios,
        fsHz: avgFsHz.isFinite ? avgFsHz : rawFsHz,
        errorReason: 'low_sampling_rate',
      );
    }

    final targetFsHz = math.min(60.0, rawFsHz);
    final stepMs = 1000.0 / targetFsHz;

    final m = (totalDurationMs / stepMs).floor() + 1;
    if (m < 2) {
      return (
        red: redSamples,
        green: greenSamples,
        saturated: saturatedRatios,
        fsHz: targetFsHz,
        errorReason: 'too_short',
      );
    }

    final redOut = List<double>.filled(m, 0.0);
    final hasGreen = greenSamples != null && greenSamples.length == n;
    final greenOut = hasGreen ? List<double>.filled(m, 0.0) : null;
    final hasSat = saturatedRatios != null && saturatedRatios.length == n;
    final satOut = hasSat ? List<double>.filled(m, 0.0) : null;

    var srcIdx = 0;
    for (var k = 0; k < m; k++) {
      final tk = t0 + k * stepMs;
      while (srcIdx < n - 2 && timestampsMs[srcIdx + 1] < tk) {
        srcIdx++;
      }
      final ta = timestampsMs[srcIdx].toDouble();
      final tb = timestampsMs[srcIdx + 1].toDouble();
      final span = tb - ta;
      final alpha = span > 0.0 ? _clip01((tk - ta) / span) : 0.0;
      redOut[k] = redSamples[srcIdx] + alpha * (redSamples[srcIdx + 1] - redSamples[srcIdx]);
      if (greenOut != null && greenSamples != null) {
        greenOut[k] = greenSamples[srcIdx] +
            alpha * (greenSamples[srcIdx + 1] - greenSamples[srcIdx]);
      }
      if (satOut != null && saturatedRatios != null) {
        final sa = saturatedRatios[srcIdx];
        final sb = saturatedRatios[srcIdx + 1];
        if (!sa.isFinite || !sb.isFinite) {
          satOut[k] = double.nan;
        } else {
          // Preserve worst-case saturation across interpolated endpoints.
          satOut[k] = math.max(sa, sb);
        }
      }
    }

    return (
      red: redOut,
      green: greenOut,
      saturated: satOut,
      fsHz: targetFsHz,
      errorReason: null,
    );
  }

  /// Combines unsmoothed raw sample clipping with per-frame camera saturation ratios.
  static double _computeEffectiveRawClipFraction(
    List<double> rawSamples, {
    List<double>? saturatedRatios,
    double? clipLow,
    double? clipHigh,
    bool assume8BitScale = false,
  }) {
    final rawClip = _computeClipFraction(
      rawSamples,
      clipLow: clipLow,
      clipHigh: clipHigh,
      assume8BitScale: assume8BitScale,
    );
    if (!rawClip.isFinite) {
      return double.nan;
    }
    if (saturatedRatios == null || saturatedRatios.isEmpty) {
      return rawClip;
    }
    if (saturatedRatios.length != rawSamples.length) {
      return double.nan;
    }
    var sum = 0.0;
    var highFrames = 0;
    for (var i = 0; i < saturatedRatios.length; i++) {
      final r = saturatedRatios[i];
      if (!r.isFinite || r < 0.0) {
        return double.nan;
      }
      sum += r;
      if (r >= 0.05) {
        highFrames++;
      }
    }
    final satMean = sum / saturatedRatios.length;
    final satHighFrac = highFrames / saturatedRatios.length;
    return math.max(rawClip, math.max(satMean, satHighFrac));
  }

  /// Processes a real-device PPG capture with:
  /// 1. Optional uniform-grid resampling from real frame timestamps (`PPG-009`)
  /// 2. Unsmoothed raw clipping + Camera2 `saturatedRatios` enforcement (`PPG-007`)
  /// 3. Disjoint non-overlapping sub-window consensus without SQI inflation (`PPG-008`)
  /// 4. Nyquist-bound sub-harmonic & out-of-band fundamental rejection (`PPG-003`)
  /// 5. Dual-channel Red/Green BPM consistency verification (`PPG-009`)
  /// 6. Strict Fail-Closed handling for `NaN`/`Infinity` (`PPG-010`)
  ///
  /// Keeps [processTrace] 100% untouched for golden-vector parity while strictly
  /// enforcing `sqi >= sqiThreshold` and `minBpm <= bpm <= maxBpm`.
  static PpgProcessResult processLiveCapture(
    List<double> redSamples, {
    List<double>? greenSamples,
    double fsHz = defaultFsHz,
    double sqiThreshold = sqiAcceptThreshold,
    double minBpm = minAcceptedBpm,
    double maxBpm = maxAcceptedBpm,
    List<int>? timestampsMs,
    List<double>? saturatedRatios,
    bool assume8BitScale = false,
  }) {
    if (!fsHz.isFinite ||
        fsHz <= 0.0 ||
        !sqiThreshold.isFinite ||
        !minBpm.isFinite ||
        !maxBpm.isFinite ||
        minBpm > maxBpm) {
      return _rejectResult(
        reason: (!fsHz.isFinite || fsHz <= 0.0) ? 'too_short' : 'non_finite',
        nSamples: redSamples.length,
        fsHz: fsHz,
      );
    }

    if (greenSamples != null && greenSamples.length != redSamples.length) {
      return _rejectResult(
        reason: 'invalid_channel_length',
        nSamples: redSamples.length,
        fsHz: fsHz,
      );
    }
    if (saturatedRatios != null && saturatedRatios.length != redSamples.length) {
      return _rejectResult(
        reason: 'invalid_saturation_length',
        nSamples: redSamples.length,
        fsHz: fsHz,
      );
    }

    var effectiveRed = redSamples;
    var effectiveGreen = greenSamples;
    var effectiveSat = saturatedRatios;
    var effectiveFsHz = fsHz;

    if (timestampsMs != null) {
      final resampled = _resampleUniform(
        redSamples: redSamples,
        greenSamples: greenSamples,
        saturatedRatios: saturatedRatios,
        timestampsMs: timestampsMs,
        fallbackFsHz: fsHz,
      );
      if (resampled.errorReason != null) {
        return _rejectResult(
          reason: resampled.errorReason!,
          nSamples: redSamples.length,
          fsHz: resampled.fsHz,
        );
      }
      effectiveRed = resampled.red;
      effectiveGreen = resampled.green;
      effectiveSat = resampled.saturated;
      effectiveFsHz = resampled.fsHz;
    } else if (fsHz < minLiveFsHz) {
      // ALGO-002: Enforce >= 10.0 Hz Nyquist floor for live captures (leaves
      // processTrace() untouched for golden vectors).
      return _rejectResult(
        reason: 'low_sampling_rate',
        nSamples: redSamples.length,
        fsHz: fsHz,
      );
    }

    // ALGO-003: Infer shared 8-bit sensor scale across Red + Green (or honor
    // caller's explicit assume8BitScale) so dark 8-bit Green is not falsely
    // classified as normalized [0..1] saturated clipping.
    final bool effectiveAssume8Bit = assume8BitScale ||
        _looksLike8BitScale(effectiveRed) ||
        (effectiveGreen != null && _looksLike8BitScale(effectiveGreen));

    final redResult = _processSingleLiveChannel(
      effectiveRed,
      fsHz: effectiveFsHz,
      sqiThreshold: sqiThreshold,
      minBpm: minBpm,
      maxBpm: maxBpm,
      saturatedRatios: effectiveSat,
      assume8BitScale: effectiveAssume8Bit,
    );

    if (effectiveGreen != null && effectiveGreen.length == effectiveRed.length) {
      // ALGO-001: Short-circuit non_finite / too_short / low_sampling_rate
      // BEFORE clip-bound inspection or Green fallback.
      if (redResult.rejectReason == 'non_finite' ||
          redResult.rejectReason == 'too_short' ||
          redResult.rejectReason == 'low_sampling_rate') {
        return redResult;
      }

      final (double? rLow, double? rHigh) = _resolveClipBounds(
        effectiveRed,
        assume8BitScale: effectiveAssume8Bit,
      );
      final redClip = _computeEffectiveRawClipFraction(
        effectiveRed,
        saturatedRatios: effectiveSat,
        clipLow: rLow,
        clipHigh: rHigh,
        assume8BitScale: effectiveAssume8Bit,
      );
      if (!redClip.isFinite) {
        return _rejectResult(
          reason: 'non_finite',
          nSamples: effectiveRed.length,
          fsHz: effectiveFsHz,
        );
      }
      // ALGO-010: Align hard-block clip threshold with the 0.05 saturation gate
      // so 0.02 < redClip <= 0.05 on bpm_out_of_range cannot accept Green.
      final bool redHardBlocked =
          redResult.rejectReason == 'bpm_out_of_range' ||
              redResult.rejectReason == 'flatline';
      if (redHardBlocked && redClip <= 0.05) {
        return redResult;
      }

      final greenResult = _processSingleLiveChannel(
        effectiveGreen,
        fsHz: effectiveFsHz,
        sqiThreshold: sqiThreshold,
        minBpm: minBpm,
        maxBpm: maxBpm,
        saturatedRatios: effectiveSat,
        assume8BitScale: effectiveAssume8Bit,
      );
      if (greenResult.rejectReason == 'non_finite') {
        return greenResult;
      }

      // Red accepted: cross-check Green for ambient flicker / harmonic disagreement.
      if (redResult.accepted && redResult.bpm != null) {
        final bool greenStrong = greenResult.accepted ||
            (greenResult.bpm != null &&
                greenResult.periodicityScore >= 0.55 &&
                greenResult.snrDb >= 3.5);
        if (greenStrong && greenResult.bpm != null) {
          if ((redResult.bpm! - greenResult.bpm!).abs() > 6.0) {
            return _rejectResult(
              reason: 'channel_mismatch',
              bpm: redResult.bpm,
              sqi: math.min(redResult.sqi, greenResult.sqi),
              periodicityScore: redResult.periodicityScore,
              snrDb: redResult.snrDb,
              snrScore: redResult.snrScore,
              clipFraction: redResult.clipFraction,
              stabilityScore: redResult.stabilityScore,
              nSamples: redResult.nSamples,
              fsHz: effectiveFsHz,
            );
          }
        }
        return redResult;
      }

      // Red clipped under bright torch: allow clean Green channel fallback.
      if (redClip > 0.05 || redResult.rejectReason == 'saturated_clipping') {
        if (greenResult.accepted) {
          return greenResult;
        }
        return _pickBetterLiveResult(redResult, greenResult);
      }

      // Red failed SQI without clipping: require Green to agree with any strong
      // Red candidate BPM before accepting fallback.
      if (greenResult.accepted && greenResult.bpm != null) {
        if (redResult.bpm != null &&
            redResult.periodicityScore >= 0.45 &&
            (greenResult.bpm! - redResult.bpm!).abs() > 6.0) {
          return _rejectResult(
            reason: 'channel_mismatch',
            bpm: redResult.bpm,
            sqi: math.min(redResult.sqi, greenResult.sqi),
            periodicityScore: redResult.periodicityScore,
            snrDb: redResult.snrDb,
            snrScore: redResult.snrScore,
            clipFraction: redResult.clipFraction,
            stabilityScore: redResult.stabilityScore,
            nSamples: redResult.nSamples,
            fsHz: effectiveFsHz,
          );
        }
        return greenResult;
      }
    }
    return redResult;
  }

  static PpgProcessResult _pickBetterLiveResult(
    PpgProcessResult a,
    PpgProcessResult b,
  ) {
    if (a.accepted != b.accepted) {
      return a.accepted ? a : b;
    }
    if (b.sqi > a.sqi) {
      return b;
    }
    if (a.sqi > b.sqi) {
      return a;
    }
    if (a.bpm == null && b.bpm != null) {
      return b;
    }
    return a;
  }

  static double _median(List<double> sortedOrRaw) {
    final n = sortedOrRaw.length;
    if (n == 0) return 0.0;
    final copy = List<double>.of(sortedOrRaw)..sort();
    final mid = n ~/ 2;
    if (n.isOdd) return copy[mid];
    return 0.5 * (copy[mid - 1] + copy[mid]);
  }

  static List<double> _hampelFilter(
    List<double> samples, {
    int radius = 5,
    double nSigma = 3.5,
  }) {
    final n = samples.length;
    if (n < 5) return List<double>.of(samples);
    final out = List<double>.of(samples);
    final winBuf = <double>[];
    final devBuf = <double>[];

    for (var i = 0; i < n; i++) {
      final lo = math.max(0, i - radius);
      final hi = math.min(n - 1, i + radius);
      winBuf.clear();
      for (var j = lo; j <= hi; j++) {
        winBuf.add(samples[j]);
      }
      final med = _median(winBuf);
      devBuf.clear();
      for (var j = 0; j < winBuf.length; j++) {
        devBuf.add((winBuf[j] - med).abs());
      }
      final mad = _median(devBuf);
      final scale = 1.4826 * mad;
      if (scale > 1e-9 && (samples[i] - med).abs() > nSigma * scale) {
        out[i] = med;
      }
    }
    return out;
  }

  static List<double> _smooth3TapZeroPhase(List<double> samples) {
    final n = samples.length;
    if (n < 3) return List<double>.of(samples);
    final out = List<double>.filled(n, 0.0);
    out[0] = 0.5 * samples[0] + 0.5 * samples[1];
    for (var i = 1; i < n - 1; i++) {
      out[i] = 0.25 * samples[i - 1] + 0.5 * samples[i] + 0.25 * samples[i + 1];
    }
    out[n - 1] = 0.5 * samples[n - 2] + 0.5 * samples[n - 1];
    return out;
  }

  static bool _looksLike8BitScale(List<double> samples) {
    var has8Bit = false;
    for (var i = 0; i < samples.length; i++) {
      final v = samples[i];
      if (!v.isFinite) return false;
      if (v > 1.5 || v < -0.1) has8Bit = true;
    }
    return has8Bit;
  }

  static (double?, double?) _resolveClipBounds(
    List<double> samples, {
    bool assume8BitScale = false,
  }) {
    if (samples.isEmpty) return (null, null);
    final first = samples[0];
    if (!first.isFinite) return (null, null);
    var sMin = first;
    var sMax = first;
    for (var i = 1; i < samples.length; i++) {
      final v = samples[i];
      if (!v.isFinite) return (null, null);
      if (v < sMin) sMin = v;
      if (v > sMax) sMax = v;
    }
    if (assume8BitScale || sMax > 1.5 || sMin < -0.1) {
      // Align upper saturation bound with Camera2 per-pixel threshold (250.0)
      // and lower black-clipping bound (0.25/255) so dark 8-bit Green (~0.7..1.3)
      // does not falsely trigger saturated_clipping (`ALGO-003`).
      return (0.25, 250.0);
    }
    return (null, null);
  }

  static PpgProcessResult? _checkHighFrequencyFundamental(
    PpgProcessResult candidate,
    List<double> signalSlice, {
    required double fsHz,
    required double maxBpm,
  }) {
    if (!candidate.accepted || candidate.bpm == null || !candidate.bpm!.isFinite) {
      return null;
    }
    final f0 = candidate.bpm! / 60.0;
    final detrendedSlice = detrendDcAndLinear(signalSlice, fsHz: fsHz);
    final p0 = _goertzelPower(detrendedSlice, f0, fsHz);
    if (!p0.isFinite) {
      return _rejectResult(
        reason: 'non_finite',
        nSamples: candidate.nSamples,
        fsHz: fsHz,
        clipFraction: candidate.clipFraction,
      );
    }

    // Check harmonics across the full Nyquist-safe spectrum (not capped at bpHighHz).
    final nyqLim = 0.5 * fsHz * 0.90;
    for (final int mult in const <int>[2, 3, 4, 5, 6]) {
      final fHarm = mult * f0;
      if (fHarm <= nyqLim) {
        final pHarm = _goertzelPower(detrendedSlice, fHarm, fsHz);
        if (pHarm > 2.5 * p0 && mult * candidate.bpm! > maxBpm) {
          return _rejectResult(
            reason: 'bpm_out_of_range',
            bpm: mult * candidate.bpm!,
            sqi: candidate.sqi,
            periodicityScore: candidate.periodicityScore,
            snrDb: candidate.snrDb,
            snrScore: candidate.snrScore,
            clipFraction: candidate.clipFraction,
            stabilityScore: candidate.stabilityScore,
            nSamples: candidate.nSamples,
            fsHz: candidate.fsHz,
          );
        }
      }
    }

    // Broadband fundamental scan above maxBpm/60 to catch non-integer sub-harmonic
    // aliasing while permitting physiological harmonics (typically < 1.5 * p0).
    final scanStart = (maxBpm / 60.0) + 0.10;
    var bestOutHz = 0.0;
    var bestOutPow = 0.0;
    for (var f = scanStart; f <= nyqLim; f += 0.05) {
      final pF = _goertzelPower(detrendedSlice, f, fsHz);
      if (pF > bestOutPow) {
        bestOutPow = pF;
        bestOutHz = f;
      }
    }
    if (bestOutPow > 2.5 * p0 && bestOutHz * 60.0 > maxBpm) {
      return _rejectResult(
        reason: 'bpm_out_of_range',
        bpm: bestOutHz * 60.0,
        sqi: candidate.sqi,
        periodicityScore: candidate.periodicityScore,
        snrDb: candidate.snrDb,
        snrScore: candidate.snrScore,
        clipFraction: candidate.clipFraction,
        stabilityScore: candidate.stabilityScore,
        nSamples: candidate.nSamples,
        fsHz: candidate.fsHz,
      );
    }

    return null;
  }

  static PpgProcessResult _processSingleLiveChannel(
    List<double> samples, {
    required double fsHz,
    required double sqiThreshold,
    required double minBpm,
    required double maxBpm,
    List<double>? saturatedRatios,
    bool assume8BitScale = false,
  }) {
    final n = samples.length;
    if (!fsHz.isFinite ||
        fsHz <= 0.0 ||
        !sqiThreshold.isFinite ||
        !minBpm.isFinite ||
        !maxBpm.isFinite ||
        minBpm > maxBpm ||
        n < math.max(16, PyMath.roundHalfEven(fsHz * minDurationSec))) {
      return _processTraceCore(
        samples,
        fsHz: fsHz,
        sqiThreshold: sqiThreshold,
        minBpm: minBpm,
        maxBpm: maxBpm,
      );
    }
    if (fsHz < minLiveFsHz) {
      return _rejectResult(
        reason: 'low_sampling_rate',
        nSamples: n,
        fsHz: fsHz,
      );
    }

    var sumRaw = 0.0;
    for (var i = 0; i < n; i++) {
      final v = samples[i];
      if (!v.isFinite) {
        return _processTraceCore(
          samples,
          fsHz: fsHz,
          sqiThreshold: sqiThreshold,
          minBpm: minBpm,
          maxBpm: maxBpm,
        );
      }
      sumRaw += v;
    }
    final meanRaw = sumRaw / n;
    var varRaw = 0.0;
    for (var i = 0; i < n; i++) {
      final d = samples[i] - meanRaw;
      varRaw += d * d;
    }
    final stdRaw = math.sqrt(varRaw / n);
    if (!meanRaw.isFinite || !varRaw.isFinite || !stdRaw.isFinite) {
      return _rejectResult(
        reason: 'non_finite',
        nSamples: n,
        fsHz: fsHz,
      );
    }

    final (double? clipLow, double? clipHigh) = _resolveClipBounds(
      samples,
      assume8BitScale: assume8BitScale,
    );
    final rawClipFrac = _computeEffectiveRawClipFraction(
      samples,
      saturatedRatios: saturatedRatios,
      clipLow: clipLow,
      clipHigh: clipHigh,
      assume8BitScale: assume8BitScale,
    );
    if (!rawClipFrac.isFinite) {
      return _rejectResult(
        reason: 'non_finite',
        nSamples: n,
        fsHz: fsHz,
      );
    }
    if (stdRaw < minSignalStd) {
      return _rejectResult(
        reason: 'flatline',
        nSamples: n,
        fsHz: fsHz,
        clipFraction: rawClipFrac,
      );
    }
    if (rawClipFrac > 0.05) {
      return _rejectResult(
        reason: 'saturated_clipping',
        nSamples: n,
        fsHz: fsHz,
        clipFraction: rawClipFrac,
      );
    }

    // Compute clipping strictly on unsmoothed raw samples (PPG-007), while
    // running Hampel + 3-tap smoothing only to suppress isolated motion spikes.
    var cleaned = _hampelFilter(samples);
    if (fsHz >= 24.0) {
      cleaned = _smooth3TapZeroPhase(cleaned);
    }

    final fullResult = _processTraceCore(
      cleaned,
      fsHz: fsHz,
      sqiThreshold: sqiThreshold,
      minBpm: minBpm,
      maxBpm: maxBpm,
      clipLow: clipLow,
      clipHigh: clipHigh,
      rawClipFractionOverride: rawClipFrac,
    );

    if (fullResult.accepted) {
      final rej = _checkHighFrequencyFundamental(
        fullResult,
        cleaned,
        fsHz: fsHz,
        maxBpm: maxBpm,
      );
      if (rej != null) return rej;
    }

    if (n < PyMath.roundHalfEven(fsHz * 12.0)) {
      return fullResult;
    }

    // Disjoint non-overlapping sub-window consensus (PPG-008):
    // - No +0.08 SQI inflation
    // - No single-window bestAnyWindow fallback
    // - Each window must independently pass all fail-closed gates on raw clipping
    //   and high-frequency fundamental checks.
    final windowSpecs = <(double, double)>[(6.0, 1.0)];
    if (n >= PyMath.roundHalfEven(fsHz * 17.0)) {
      windowSpecs.add((8.5, 1.5));
    }

    final acceptedWindows = <({int start, int end, PpgProcessResult res})>[];
    for (final (double winSec, double strideSec) in windowSpecs) {
      final winLen = math.min(n, PyMath.roundHalfEven(fsHz * winSec));
      if (winLen * 2 > n) continue; // Cannot form two disjoint windows of winLen.
      final stride = math.max(1, PyMath.roundHalfEven(fsHz * strideSec));
      final starts = <int>[];
      var s = 0;
      while (s + winLen <= n) {
        starts.add(s);
        s += stride;
      }
      final lastStart = n - winLen;
      if (starts.isEmpty || starts.last != lastStart) {
        starts.add(lastStart);
      }

      for (final start in starts) {
        final end = start + winLen;
        final rawSlice = samples.sublist(start, end);
        final satSlice = saturatedRatios?.sublist(start, end);
        final winRawClip = _computeEffectiveRawClipFraction(
          rawSlice,
          saturatedRatios: satSlice,
          clipLow: clipLow,
          clipHigh: clipHigh,
          assume8BitScale: assume8BitScale,
        );
        if (!winRawClip.isFinite || winRawClip > 0.05) {
          continue;
        }
        final cleanSlice = cleaned.sublist(start, end);
        final res = _processTraceCore(
          cleanSlice,
          fsHz: fsHz,
          sqiThreshold: sqiThreshold,
          minBpm: minBpm,
          maxBpm: maxBpm,
          clipLow: clipLow,
          clipHigh: clipHigh,
          rawClipFractionOverride: winRawClip,
        );
        if (!res.accepted || res.bpm == null) {
          continue;
        }
        final hfReject = _checkHighFrequencyFundamental(
          res,
          cleanSlice,
          fsHz: fsHz,
          maxBpm: maxBpm,
        );
        if (hfReject != null) {
          continue;
        }
        acceptedWindows.add((start: start, end: end, res: res));
      }
    }

    PpgProcessResult? consensusResult;
    double bestConsensusScore = -1.0;
    for (var i = 0; i < acceptedWindows.length; i++) {
      final a = acceptedWindows[i];
      for (var j = i + 1; j < acceptedWindows.length; j++) {
        final b = acceptedWindows[j];
        final bool disjoint = b.start >= a.end || a.start >= b.end;
        if (!disjoint) continue;
        final double diffBpm = (a.res.bpm! - b.res.bpm!).abs();
        if (diffBpm > 4.5) continue;
        // Never inflate SQI beyond the weaker agreeing window.
        final double pairSqi = math.min(a.res.sqi, b.res.sqi);
        if (pairSqi < sqiThreshold) continue;
        if (pairSqi > bestConsensusScore) {
          bestConsensusScore = pairSqi;
          final avgBpm = 0.5 * (a.res.bpm! + b.res.bpm!);
          consensusResult = PpgProcessResult(
            bpm: avgBpm,
            sqi: pairSqi,
            accepted: avgBpm >= minBpm && avgBpm <= maxBpm,
            rejectReason: (avgBpm >= minBpm && avgBpm <= maxBpm)
                ? null
                : 'bpm_out_of_range',
            periodicityScore:
                math.min(a.res.periodicityScore, b.res.periodicityScore),
            snrDb: math.min(a.res.snrDb, b.res.snrDb),
            snrScore: math.min(a.res.snrScore, b.res.snrScore),
            clipFraction: math.max(a.res.clipFraction, b.res.clipFraction),
            stabilityScore:
                math.min(a.res.stabilityScore, b.res.stabilityScore),
            nSamples: n,
            fsHz: fsHz,
          );
        }
      }
    }

    if (consensusResult != null) {
      return _pickBetterLiveResult(fullResult, consensusResult);
    }
    return fullResult;
  }
}
