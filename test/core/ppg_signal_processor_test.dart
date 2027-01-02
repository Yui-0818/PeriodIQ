// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/ppg_signal_processor.dart';

const String _kPpgVectorsPath = 'test/fixtures/golden_vectors_ppg_100.json';

void main() {
  test(
    '100/100 Python<->Dart PPG waveform parity (bpm, sqi <= 1e-6, exact accepted)',
    () {
      final file = File(_kPpgVectorsPath);
      expect(file.existsSync(), isTrue, reason: 'Missing $_kPpgVectorsPath');
      final doc = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      final vectors = doc['vectors'] as List<Object?>;
      expect(vectors.length, equals(100));

      var maxBpmErr = 0.0;
      var maxSqiErr = 0.0;
      var maxSnrErr = 0.0;
      var acceptedCount = 0;
      var rejectedCount = 0;

      for (final raw in vectors) {
        final v = raw as Map<String, Object?>;
        final id = v['id'] as String;
        final fsHz = (v['fs_hz'] as num).toDouble();
        final samples = (v['samples'] as List<Object?>)
            .map((Object? x) => (x as num).toDouble())
            .toList(growable: false);
        final exp = v['expected'] as Map<String, Object?>;

        final res = PpgSignalProcessor.processTrace(samples, fsHz: fsHz);

        final expAccepted = exp['accepted'] as bool;
        expect(
          res.accepted,
          equals(expAccepted),
          reason:
              '$id accepted mismatch (got=${res.rejectReason}, want=${exp['reject_reason']})',
        );
        expect(
          res.rejectReason,
          equals(exp['reject_reason'] as String?),
          reason: '$id reject_reason mismatch',
        );
        if (res.accepted) {
          acceptedCount++;
        } else {
          rejectedCount++;
        }

        final expBpm = (exp['bpm'] as num?)?.toDouble();
        if (expBpm == null) {
          expect(res.bpm, isNull, reason: '$id expected null bpm');
        } else {
          expect(res.bpm, isNotNull, reason: '$id expected non-null bpm');
          final eBpm = (res.bpm! - expBpm).abs();
          if (eBpm > maxBpmErr) maxBpmErr = eBpm;
          expect(eBpm, lessThanOrEqualTo(1e-6), reason: '$id bpm err=$eBpm');
        }

        final expSqi = (exp['sqi'] as num).toDouble();
        final eSqi = (res.sqi - expSqi).abs();
        if (eSqi > maxSqiErr) maxSqiErr = eSqi;
        expect(eSqi, lessThanOrEqualTo(1e-6), reason: '$id sqi err=$eSqi');

        final expSnr = (exp['snr_db'] as num).toDouble();
        final eSnr = (res.snrDb - expSnr).abs();
        if (eSnr > maxSnrErr) maxSnrErr = eSnr;
        expect(eSnr, lessThanOrEqualTo(1e-6), reason: '$id snr_db err=$eSnr');

        expect(
          (res.periodicityScore -
                  (exp['periodicity_score'] as num).toDouble())
              .abs(),
          lessThanOrEqualTo(1e-6),
          reason: '$id periodicity_score',
        );
        expect(
          (res.clipFraction - (exp['clip_fraction'] as num).toDouble()).abs(),
          lessThanOrEqualTo(1e-6),
          reason: '$id clip_fraction',
        );
        expect(
          (res.stabilityScore - (exp['stability_score'] as num).toDouble())
              .abs(),
          lessThanOrEqualTo(1e-6),
          reason: '$id stability_score',
        );
      }

      // ignore: avoid_print
      print(
        '[PARITY] PPG 100/100 PASS (accepted=$acceptedCount, rejected=$rejectedCount) | '
        'max_bpm_err=${maxBpmErr.toStringAsExponential(3)} | '
        'max_sqi_err=${maxSqiErr.toStringAsExponential(3)} | '
        'max_snr_err=${maxSnrErr.toStringAsExponential(3)}',
      );
    },
  );

  group('PpgSignalProcessor.processLiveCapture', () {
    test('accepts real-style noisy/HRV 68 BPM trace with impulse spikes', () {
      const double fs = 30.0;
      const int n = 540; // 18s
      final rng = math.Random(42);
      final samples = List<double>.generate(n, (int i) {
        final double t = i / fs;
        final double instFreqHz = (68.0 + 1.2 * math.sin(2.0 * math.pi * 0.18 * t)) / 60.0;
        final double pulse = 2.8 * math.sin(2.0 * math.pi * instFreqHz * t) +
            0.7 * math.sin(4.0 * math.pi * instFreqHz * t + 0.4);
        final double drift = 1.5 * math.sin(2.0 * math.pi * 0.10 * t);
        final double shotNoise = (rng.nextDouble() - 0.5) * 0.8;
        return 178.0 + pulse + drift + shotNoise;
      });
      // Inject isolated motion impulse spikes.
      samples[110] += 22.0;
      samples[295] -= 19.0;
      samples[412] += 16.0;

      final res = PpgSignalProcessor.processLiveCapture(samples, fsHz: fs);
      expect(res.accepted, isTrue, reason: 'rejectReason=${res.rejectReason}, sqi=${res.sqi}');
      expect(res.sqi, greaterThanOrEqualTo(0.75));
      expect(res.bpm, isNotNull);
      expect((res.bpm! - 68.0).abs(), lessThanOrEqualTo(2.5));
    });

    test('accepts trace with 3s severe motion glitch in middle via sliding-window consensus', () {
      const double fs = 30.0;
      const int n = 630; // 21s -> clean [0..9s] and [12..21s] segments
      final samples = List<double>.generate(n, (int i) {
        final double t = i / fs;
        const double freqHz = 72.0 / 60.0;
        return 182.0 + 3.2 * math.sin(2.0 * math.pi * freqHz * t);
      });
      // Inject 3s (90 samples) violent motion glitch in middle [270..360).
      final rng = math.Random(99);
      for (int i = 270; i < 360; i++) {
        samples[i] = 182.0 + (rng.nextDouble() - 0.5) * 70.0;
      }

      final rigid = PpgSignalProcessor.processTrace(samples, fsHz: fs);
      expect(rigid.accepted, isFalse);

      final res = PpgSignalProcessor.processLiveCapture(samples, fsHz: fs);
      expect(res.accepted, isTrue, reason: 'rejectReason=${res.rejectReason}, sqi=${res.sqi}');
      expect(res.sqi, greaterThanOrEqualTo(0.75));
      expect(res.bpm, isNotNull);
      expect((res.bpm! - 72.0).abs(), lessThanOrEqualTo(2.0));
    });

    test('accepts realistic 18s 72 BPM smartphone trace (small AC + dicrotic + respiratory wander + 4% HRV + CMOS noise + mid 2s motion burst)', () {
      const double fs = 30.0;
      const int n = 540; // 18s
      final rng = math.Random(12345);
      double phase = 0.0;
      final samples = List<double>.generate(n, (int i) {
        final double t = i / fs;
        // Box-Muller normal noise (std=0.25) and ±4% HRV jitter
        final double u1 = math.max(1e-9, rng.nextDouble());
        final double u2 = rng.nextDouble();
        final double z = math.sqrt(-2.0 * math.log(u1)) * math.cos(2.0 * math.pi * u2);
        final double bpmInst = 72.0 * (1.0 + 0.04 * math.sin(2.0 * math.pi * 0.17 * t));
        phase += 2.0 * math.pi * (bpmInst / 60.0) / fs;
        final double ac = 1.2 * math.sin(phase) + 0.35 * math.sin(2.0 * phase);
        final double resp = 2.0 * math.sin(2.0 * math.pi * 0.25 * t);
        final double cmosNoise = 0.25 * z;
        return 195.0 + ac + resp + cmosNoise;
      });
      // Inject 2.0s ±22.5 motion burst at t=8..10s ([240..300))
      for (int i = 240; i < 300; i++) {
        samples[i] += (rng.nextDouble() - 0.5) * 45.0;
      }

      final res = PpgSignalProcessor.processLiveCapture(samples, fsHz: fs);
      expect(res.accepted, isTrue, reason: 'rejectReason=${res.rejectReason}, sqi=${res.sqi}');
      expect(res.sqi, greaterThanOrEqualTo(0.75));
      expect(res.bpm, isNotNull);
      expect((res.bpm! - 72.0).abs(), lessThanOrEqualTo(3.0));
    });

    test('falls back to clean green channel when red clips under bright torch', () {
      const double fs = 30.0;
      const int n = 450; // 15s
      const double freqHz = 64.0 / 60.0;
      final redClipped = List<double>.generate(n, (int i) {
        final double t = i / fs;
        final double raw = 253.0 + 5.0 * math.sin(2.0 * math.pi * freqHz * t);
        return raw > 255.0 ? 255.0 : raw;
      });
      final greenClean = List<double>.generate(n, (int i) {
        final double t = i / fs;
        return 132.0 + 2.6 * math.sin(2.0 * math.pi * freqHz * t);
      });

      final redOnly = PpgSignalProcessor.processLiveCapture(redClipped, fsHz: fs);
      expect(redOnly.accepted, isFalse);

      final fallback = PpgSignalProcessor.processLiveCapture(
        redClipped,
        greenSamples: greenClean,
        fsHz: fs,
      );
      expect(fallback.accepted, isTrue, reason: 'rejectReason=${fallback.rejectReason}, sqi=${fallback.sqi}');
      expect(fallback.sqi, greaterThanOrEqualTo(0.75));
      expect(fallback.bpm, isNotNull);
      expect((fallback.bpm! - 64.0).abs(), lessThanOrEqualTo(1.5));
    });

    test('strictly rejects flatlines, pure random noise, and out-of-range BPM', () {
      const double fs = 30.0;
      const int n = 540; // 18s

      // 1. Flatline
      final flat = List<double>.filled(n, 180.0);
      final flatRes = PpgSignalProcessor.processLiveCapture(flat, fsHz: fs);
      expect(flatRes.accepted, isFalse);
      expect(flatRes.rejectReason, 'flatline');

      // 2. Pure random noise
      final rng = math.Random(7);
      final noise = List<double>.generate(n, (_) => 180.0 + (rng.nextDouble() - 0.5) * 16.0);
      final noiseRes = PpgSignalProcessor.processLiveCapture(noise, fsHz: fs);
      expect(noiseRes.accepted, isFalse);
      expect(noiseRes.sqi, lessThan(0.75));

      // 3. Out-of-range high BPM (120, 135, 150 BPM > 110)
      for (final double outBpm in const <double>[120.0, 135.0, 150.0]) {
        final highBpm = List<double>.generate(n, (int i) {
          final double t = i / fs;
          return 180.0 + 4.0 * math.sin(2.0 * math.pi * (outBpm / 60.0) * t);
        });
        final highRes = PpgSignalProcessor.processLiveCapture(highBpm, fsHz: fs);
        expect(highRes.accepted, isFalse, reason: '$outBpm BPM must be rejected');
      }

      // 4. Out-of-range low BPM (32 BPM < 40)
      final lowBpm = List<double>.generate(n, (int i) {
        final double t = i / fs;
        return 180.0 + 4.0 * math.sin(2.0 * math.pi * (32.0 / 60.0) * t);
      });
      final lowRes = PpgSignalProcessor.processLiveCapture(lowBpm, fsHz: fs);
      expect(lowRes.accepted, isFalse);

      // 5. Continuous chaotic motion throughout
      final motion = List<double>.generate(n, (int i) {
        final double t = i / fs;
        return 180.0 +
            20.0 * math.sin(2.0 * math.pi * 0.45 * t) +
            (rng.nextDouble() - 0.5) * 30.0;
      });
      final motionRes = PpgSignalProcessor.processLiveCapture(motion, fsHz: fs);
      expect(motionRes.accepted, isFalse);
    });
  });

  group('v4.1.4 PPG DSP hardening (ALGO-001, ALGO-002, ALGO-003, ALGO-010)', () {
    test('ALGO-001: red[0]=NaN or Inf paired with clean Green fails closed with non_finite', () {
      const double fs = 30.0;
      const int n = 540;
      final cleanGreen = List<double>.generate(
        n,
        (int i) => 132.0 + 2.6 * math.sin(2.0 * math.pi * (72.0 / 60.0) * i / fs),
      );

      for (final double badVal in const <double>[
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        for (final int badIdx in const <int>[0, 50, n - 1]) {
          final badRed = List<double>.generate(
            n,
            (int i) => 180.0 + 3.0 * math.sin(2.0 * math.pi * (72.0 / 60.0) * i / fs),
          );
          badRed[badIdx] = badVal;

          final res = PpgSignalProcessor.processLiveCapture(
            badRed,
            greenSamples: cleanGreen,
            fsHz: fs,
          );
          expect(
            res.accepted,
            isFalse,
            reason: 'red[$badIdx]=$badVal must never accept Green fallback',
          );
          expect(res.rejectReason, equals('non_finite'));
          expect(res.bpm, isNull);
          expect(res.sqi, equals(0.0));
        }
      }

      // Also fail closed when Green contains NaN at index 0 alongside clean Red.
      final cleanRed = List<double>.generate(
        n,
        (int i) => 180.0 + 3.0 * math.sin(2.0 * math.pi * (72.0 / 60.0) * i / fs),
      );
      final badGreen = List<double>.of(cleanGreen)..[0] = double.nan;
      final greenNanRes = PpgSignalProcessor.processLiveCapture(
        cleanRed,
        greenSamples: badGreen,
        fsHz: fs,
      );
      expect(greenNanRes.accepted, isFalse);
      expect(greenNanRes.rejectReason, equals('non_finite'));
    });

    test('ALGO-002: rejects < 10.0 Hz live sampling rate and 5 FPS timestamp aliasing', () {
      // 1. Direct fsHz = 5.0 Hz with 240 BPM (4.0 Hz -> aliases to 1.0 Hz = 60 BPM)
      const double lowFs = 5.0;
      const int nLow = 90; // 18s at 5 Hz
      final aliasedWave = List<double>.generate(
        nLow,
        (int i) => 180.0 + 3.0 * math.sin(2.0 * math.pi * (240.0 / 60.0) * i / lowFs),
      );
      final directRes = PpgSignalProcessor.processLiveCapture(
        aliasedWave,
        fsHz: lowFs,
      );
      expect(directRes.accepted, isFalse);
      expect(directRes.rejectReason, equals('low_sampling_rate'));

      // 2. Stalled camera timestamps at 200 ms spacing (5 FPS)
      final slowTs = List<int>.generate(nLow, (int i) => 1000 + i * 200);
      final tsRes = PpgSignalProcessor.processLiveCapture(
        aliasedWave,
        timestampsMs: slowTs,
        fsHz: 30.0,
      );
      expect(tsRes.accepted, isFalse);
      expect(tsRes.rejectReason, equals('low_sampling_rate'));

      // 3. Heavy frame drops dragging average sampling rate below 10.0 Hz even if median dt is 33 ms
      final mixedTs = <int>[1000];
      for (var i = 1; i < 120; i++) {
        final dt = i < 70 ? 33 : 450; // 70 fast frames + 50 stalled frames (~5 Hz avg)
        mixedTs.add(mixedTs.last + dt);
      }
      final mixedWave = List<double>.generate(
        mixedTs.length,
        (int i) {
          final tSec = (mixedTs[i] - mixedTs[0]) / 1000.0;
          return 180.0 + 3.0 * math.sin(2.0 * math.pi * (72.0 / 60.0) * tSec);
        },
      );
      final mixedRes = PpgSignalProcessor.processLiveCapture(
        mixedWave,
        timestampsMs: mixedTs,
        fsHz: 30.0,
      );
      expect(mixedRes.accepted, isFalse);
      expect(mixedRes.rejectReason, equals('low_sampling_rate'));

      // 4. Boundary positive check: exact 10.0 Hz clean 72 BPM trace is accepted.
      const double boundaryFs = 10.0;
      const int nBoundary = 180; // 18s at 10 Hz
      final clean10Hz = List<double>.generate(
        nBoundary,
        (int i) => 180.0 + 3.0 * math.sin(2.0 * math.pi * (72.0 / 60.0) * i / boundaryFs),
      );
      final boundaryRes = PpgSignalProcessor.processLiveCapture(
        clean10Hz,
        fsHz: boundaryFs,
      );
      expect(boundaryRes.accepted, isTrue, reason: 'reason=${boundaryRes.rejectReason}');
      expect(boundaryRes.bpm, isNotNull);
      expect((boundaryRes.bpm! - 72.0).abs(), lessThanOrEqualTo(1.5));
    });

    test('ALGO-003: dark 8-bit Green channel does not falsely trigger saturated_clipping', () {
      const double fs = 30.0;
      const int n = 540; // 18s
      const double freqHz = 68.0 / 60.0;
      final darkGreen8Bit = List<double>.generate(
        n,
        (int i) => 1.0 + 0.3 * math.sin(2.0 * math.pi * freqHz * i / fs),
      );

      // 1. Explicit assume8BitScale: true on dark 8-bit Green alone.
      final greenOnly = PpgSignalProcessor.processLiveCapture(
        darkGreen8Bit,
        fsHz: fs,
        assume8BitScale: true,
      );
      expect(
        greenOnly.accepted,
        isTrue,
        reason: 'reason=${greenOnly.rejectReason}, clip=${greenOnly.clipFraction}',
      );
      expect(greenOnly.clipFraction, equals(0.0));
      expect((greenOnly.bpm! - 68.0).abs(), lessThanOrEqualTo(1.5));

      // 2. Shared Red+Green 8-bit scale inference without explicit assume8BitScale.
      final redClipped = List<double>.generate(n, (int i) {
        final raw = 253.0 + 5.0 * math.sin(2.0 * math.pi * freqHz * i / fs);
        return raw > 255.0 ? 255.0 : raw;
      });
      final dualRes = PpgSignalProcessor.processLiveCapture(
        redClipped,
        greenSamples: darkGreen8Bit,
        fsHz: fs,
      );
      expect(
        dualRes.accepted,
        isTrue,
        reason: 'reason=${dualRes.rejectReason}, clip=${dualRes.clipFraction}',
      );
      expect(dualRes.clipFraction, equals(0.0));
      expect((dualRes.bpm! - 68.0).abs(), lessThanOrEqualTo(1.5));

      // 3. True zero-pegged black clipping still fails closed under assume8BitScale: true.
      final blackClipped = List<double>.generate(n, (int i) {
        final v = 0.3 * math.sin(2.0 * math.pi * freqHz * i / fs);
        return v <= 0.0 ? 0.0 : 0.8 + v;
      });
      final blackRes = PpgSignalProcessor.processLiveCapture(
        blackClipped,
        fsHz: fs,
        assume8BitScale: true,
      );
      expect(blackRes.accepted, isFalse);
      expect(blackRes.rejectReason, equals('saturated_clipping'));
    });

    test('ALGO-010: consensusResult.nSamples matches total input length and 0.03 redClip does not bypass bpm_out_of_range', () {
      const double fs = 30.0;

      // 1. Consensus path reports full input nSamples (not sum of 2 sub-windows).
      const int nConsensus = 630; // 21s
      final glitchTrace = List<double>.generate(
        nConsensus,
        (int i) => 182.0 + 3.2 * math.sin(2.0 * math.pi * (72.0 / 60.0) * i / fs),
      );
      final rng = math.Random(99);
      for (var i = 270; i < 360; i++) {
        glitchTrace[i] = 182.0 + (rng.nextDouble() - 0.5) * 70.0;
      }
      final consensusRes = PpgSignalProcessor.processLiveCapture(
        glitchTrace,
        fsHz: fs,
      );
      expect(consensusRes.accepted, isTrue);
      expect(consensusRes.nSamples, equals(nConsensus));

      // 2. Red at 125 BPM (bpm_out_of_range) with redClip == 0.03 (0.02 < 0.03 <= 0.05)
      // must NOT bypass bpm_out_of_range to accept a clean 72 BPM Green channel.
      const int n = 540;
      final redOutOfRange = List<double>.generate(
        n,
        (int i) => 180.0 + 3.5 * math.sin(2.0 * math.pi * (125.0 / 60.0) * i / fs),
      );
      final sat003 = List<double>.filled(n, 0.03);
      final cleanGreen72 = List<double>.generate(
        n,
        (int i) => 132.0 + 2.8 * math.sin(2.0 * math.pi * (72.0 / 60.0) * i / fs),
      );

      final redAlone = PpgSignalProcessor.processLiveCapture(
        redOutOfRange,
        saturatedRatios: sat003,
        fsHz: fs,
      );
      expect(redAlone.accepted, isFalse);
      expect(redAlone.rejectReason, equals('bpm_out_of_range'));
      expect(redAlone.clipFraction, closeTo(0.03, 1e-9));

      final dual = PpgSignalProcessor.processLiveCapture(
        redOutOfRange,
        greenSamples: cleanGreen72,
        saturatedRatios: sat003,
        fsHz: fs,
      );
      expect(dual.accepted, isFalse);
      expect(dual.rejectReason, equals('bpm_out_of_range'));
    });
  });
}
