// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/ppg_signal_processor.dart';

void main() {
  group('Gate 3A — PPG DSP adversarial rejection & resampling', () {
    test('PPG-003: rejects all 11 high-BPM (184..224 BPM) sub-harmonic alias traps', () {
      const double fs = 30.0;
      const int n = 540; // 18s
      const highBpms = <double>[
        184.0,
        190.0,
        194.0,
        196.0,
        198.0,
        200.0,
        202.0,
        206.0,
        212.0,
        218.0,
        224.0,
      ];

      for (final double trueBpm in highBpms) {
        final samples = List<double>.generate(n, (int i) {
          return 150.0 + 3.0 * math.sin(2.0 * math.pi * (trueBpm / 60.0) * i / fs);
        });
        final res = PpgSignalProcessor.processLiveCapture(samples, fsHz: fs);
        expect(
          res.accepted,
          isFalse,
          reason:
              '$trueBpm BPM bypassed gate as bpm=${res.bpm}, sqi=${res.sqi}, reason=${res.rejectReason}',
        );
        expect(
          res.rejectReason,
          anyOf('bpm_out_of_range', 'low_sqi'),
          reason: '$trueBpm BPM unexpected reason=${res.rejectReason}',
        );
      }
    });

    test('PPG-003: rejects high-BPM Red even when clean Green channel is supplied', () {
      const double fs = 30.0;
      const int n = 540;
      final redHigh = List<double>.generate(
        n,
        (int i) => 150.0 + 3.0 * math.sin(2.0 * math.pi * (196.0 / 60.0) * i / fs),
      );
      final greenCalm = List<double>.generate(
        n,
        (int i) => 132.0 + 2.6 * math.sin(2.0 * math.pi * (72.0 / 60.0) * i / fs),
      );
      final res = PpgSignalProcessor.processLiveCapture(
        redHigh,
        greenSamples: greenCalm,
        fsHz: fs,
      );
      expect(res.accepted, isFalse);
      expect(res.rejectReason, equals('bpm_out_of_range'));
    });

    test('PPG-007: rejects 10% clipped-at-255 periodic spikes on raw unsmoothed samples', () {
      const double fs = 30.0;
      const int n = 540; // 18s at 60 BPM (30 frames/cycle)
      final clipped = List<double>.generate(n, (int i) {
        final ph = i % 30;
        if (ph >= 10 && ph <= 12) return 255.0; // 10% hard-clipped
        return 230.0 + 5.0 * math.sin(2.0 * math.pi * (60.0 / 60.0) * i / fs);
      });

      final traceRes = PpgSignalProcessor.processTrace(clipped, fsHz: fs);
      expect(traceRes.accepted, isFalse);
      expect(traceRes.rejectReason, equals('saturated_clipping'));

      final liveRes = PpgSignalProcessor.processLiveCapture(clipped, fsHz: fs);
      expect(liveRes.accepted, isFalse);
      expect(liveRes.rejectReason, equals('saturated_clipping'));
      expect(liveRes.clipFraction, greaterThan(0.05));
    });

    test('PPG-007: rejects near-saturated 250+-3 trace and high saturatedRatios metadata', () {
      const double fs = 30.0;
      const int n = 540;
      final nearSat = List<double>.generate(
        n,
        (int i) => 250.0 + 3.0 * math.sin(2.0 * math.pi * (60.0 / 60.0) * i / fs),
      );
      final nearSatRes = PpgSignalProcessor.processLiveCapture(nearSat, fsHz: fs);
      expect(nearSatRes.accepted, isFalse);
      expect(nearSatRes.rejectReason, equals('saturated_clipping'));

      final normalMean = List<double>.generate(
        n,
        (int i) => 180.0 + 3.0 * math.sin(2.0 * math.pi * (68.0 / 60.0) * i / fs),
      );
      final highSatRatios = List<double>.filled(n, 0.35);
      final satRes = PpgSignalProcessor.processLiveCapture(
        normalMean,
        fsHz: fs,
        saturatedRatios: highSatRatios,
      );
      expect(satRes.accepted, isFalse);
      expect(satRes.rejectReason, equals('saturated_clipping'));

      // Low specular saturation (< 0.05) continues to pass.
      final lowSatRatios = List<double>.filled(n, 0.01);
      final cleanRes = PpgSignalProcessor.processLiveCapture(
        normalMean,
        fsHz: fs,
        saturatedRatios: lowSatRatios,
      );
      expect(cleanRes.accepted, isTrue);
    });

    test('PPG-008: rejects 6s clean burst inside 12s chaos (no single-burst fallback)', () {
      const double fs = 30.0;
      const int n = 540; // 18s
      final rng = math.Random(99);
      final samples = List<double>.generate(n, (int i) {
        if (i >= 180 && i < 360) {
          return 182.0 + 3.2 * math.sin(2.0 * math.pi * (72.0 / 60.0) * i / fs);
        }
        return 182.0 + (rng.nextDouble() - 0.5) * 40.0;
      });
      final traceRes = PpgSignalProcessor.processTrace(samples, fsHz: fs);
      expect(traceRes.accepted, isFalse);

      final liveRes = PpgSignalProcessor.processLiveCapture(samples, fsHz: fs);
      expect(
        liveRes.accepted,
        isFalse,
        reason: '6s burst in chaos bypassed gate: bpm=${liveRes.bpm}, sqi=${liveRes.sqi}',
      );
    });

    test('PPG-008: rejects overlapping sub-0.75 noisy traces without +0.08 SQI inflation', () {
      const double fs = 30.0;
      const int n = 540;
      for (final ({double amp, double noise, int seed}) tc in const [
        (amp: 1.5, noise: 7.0, seed: 5),
        (amp: 1.0, noise: 5.0, seed: 4),
        (amp: 1.0, noise: 3.0, seed: 0),
      ]) {
        final rng = math.Random(tc.seed);
        final samples = List<double>.generate(n, (int i) {
          return 180.0 +
              tc.amp * math.sin(2.0 * math.pi * (72.0 / 60.0) * i / fs) +
              (rng.nextDouble() - 0.5) * tc.noise;
        });
        final full = PpgSignalProcessor.processTrace(samples, fsHz: fs);
        final live = PpgSignalProcessor.processLiveCapture(samples, fsHz: fs);
        if (!full.accepted) {
          expect(
            live.accepted,
            isFalse,
            reason:
                'Sub-threshold trace inflated (amp=${tc.amp}, noise=${tc.noise}, seed=${tc.seed}): full=${full.sqi}, live=${live.sqi}',
          );
        }
      }
    });

    test('PPG-009: uniform timestamp resampling recovers true BPM under jittered frames', () {
      const int n = 540; // ~18s around 30fps with ±8ms frame jitter
      final rng = math.Random(2026);
      final timestampsMs = <int>[];
      var tMs = 1000;
      for (var i = 0; i < n; i++) {
        timestampsMs.add(tMs);
        final jitter = (rng.nextInt(17) - 8); // -8..+8 ms
        tMs += math.max(18, 33 + jitter);
      }
      final samples = List<double>.generate(n, (int i) {
        final tSec = (timestampsMs[i] - timestampsMs[0]) / 1000.0;
        return 180.0 + 3.0 * math.sin(2.0 * math.pi * (74.0 / 60.0) * tSec);
      });

      final res = PpgSignalProcessor.processLiveCapture(
        samples,
        fsHz: 30.0,
        timestampsMs: timestampsMs,
      );
      expect(res.accepted, isTrue, reason: 'reason=${res.rejectReason}, sqi=${res.sqi}');
      expect(res.bpm, isNotNull);
      expect((res.bpm! - 74.0).abs(), lessThanOrEqualTo(1.5));

      // Non-monotonic timestamps fail closed.
      final badTs = List<int>.of(timestampsMs);
      badTs[50] = badTs[49];
      final badRes = PpgSignalProcessor.processLiveCapture(
        samples,
        timestampsMs: badTs,
      );
      expect(badRes.accepted, isFalse);
      expect(badRes.rejectReason, equals('invalid_timestamps'));
    });

    test('PPG-009: dual-channel Red/Green disagreement rejects flicker/artifact mismatch', () {
      const double fs = 29.5;
      final n = (fs * 18).round();
      // Red sees aliased 60Hz flicker (~60.1 BPM at 29.5fps), Green sees unrelated 88 BPM.
      final redFlicker = List<double>.generate(
        n,
        (int i) => 150.0 + 10.0 * math.sin(2.0 * math.pi * 60.0 * i / fs),
      );
      final greenOther = List<double>.generate(
        n,
        (int i) => 132.0 + 3.0 * math.sin(2.0 * math.pi * (88.0 / 60.0) * i / fs),
      );

      final res = PpgSignalProcessor.processLiveCapture(
        redFlicker,
        greenSamples: greenOther,
        fsHz: fs,
      );
      expect(res.accepted, isFalse);
      expect(res.rejectReason, equals('channel_mismatch'));
    });

    test('PPG-009: rejects green fallback when Red fails non-clipping SQI with conflicting BPM', () {
      const double fs = 30.0;
      const int n = 540;
      final rng = math.Random(17);
      final redConflicting = List<double>.generate(
        n,
        (int i) =>
            180.0 +
            2.2 * math.sin(2.0 * math.pi * (92.0 / 60.0) * i / fs) +
            (rng.nextDouble() - 0.5) * 22.0,
      );
      final greenDifferent = List<double>.generate(
        n,
        (int i) => 132.0 + 2.8 * math.sin(2.0 * math.pi * (62.0 / 60.0) * i / fs),
      );
      final redOnly = PpgSignalProcessor.processLiveCapture(redConflicting, fsHz: fs);
      expect(redOnly.accepted, isFalse);
      expect(redOnly.rejectReason, equals('low_sqi'));
      expect(redOnly.periodicityScore, greaterThanOrEqualTo(0.45));

      final combined = PpgSignalProcessor.processLiveCapture(
        redConflicting,
        greenSamples: greenDifferent,
        fsHz: fs,
      );
      expect(combined.accepted, isFalse);
      expect(combined.rejectReason, equals('channel_mismatch'));
    });

    test('PPG-010: fails closed on 1e155 overflow and NaN/Infinity thresholds', () {
      const double fs = 30.0;
      const int n = 300;
      final huge = List<double>.generate(
        n,
        (int i) => 1e155 * math.sin(2.0 * math.pi * 1.0 * i / fs),
      );
      final hugeTrace = PpgSignalProcessor.processTrace(huge, fsHz: fs);
      expect(hugeTrace.accepted, isFalse);
      expect(hugeTrace.sqi.isFinite, isTrue);
      expect(hugeTrace.rejectReason, equals('non_finite'));

      final hugeLive = PpgSignalProcessor.processLiveCapture(huge, fsHz: fs);
      expect(hugeLive.accepted, isFalse);
      expect(hugeLive.sqi.isFinite, isTrue);

      final clean = List<double>.generate(
        n,
        (int i) => 180.0 + 3.0 * math.sin(2.0 * math.pi * 1.0 * i / fs),
      );
      expect(
        PpgSignalProcessor.processTrace(clean, fsHz: fs, sqiThreshold: double.nan).accepted,
        isFalse,
      );
      expect(
        PpgSignalProcessor.processTrace(clean, fsHz: fs, minBpm: double.nan).accepted,
        isFalse,
      );
      expect(
        PpgSignalProcessor.processTrace(clean, fsHz: fs, maxBpm: double.nan).accepted,
        isFalse,
      );
      expect(
        PpgSignalProcessor.processLiveCapture(clean, fsHz: fs, sqiThreshold: double.nan).accepted,
        isFalse,
      );
      expect(
        PpgSignalProcessor.processLiveCapture(clean, fsHz: fs, minBpm: double.nan).accepted,
        isFalse,
      );
      expect(
        PpgSignalProcessor.processLiveCapture(clean, fsHz: fs, maxBpm: double.infinity).accepted,
        isFalse,
      );
    });
  });
}
