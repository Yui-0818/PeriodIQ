// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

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
}
