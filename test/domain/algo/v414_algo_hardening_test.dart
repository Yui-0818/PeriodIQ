// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_v2_engine.dart';
import 'package:periodiq/domain/algo/hybrid/cqr_mondrian.dart';
import 'package:periodiq/domain/algo/hybrid/piqb_v1_reader.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/v2/periodiq_v2_engine.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/entities/weight_log.dart';

Map<String, Object?> _validCalibratorMap() => <String, Object?>{
      'buckets': <Map<String, Object?>>[
        <String, Object?>{
          'center': 2.5,
          'c_scale': 0.6,
          'q_lo': -0.08,
          'q_hi': -0.05,
        },
        <String, Object?>{
          'center': 4.5,
          'c_scale': 0.55,
          'q_lo': -0.09,
          'q_hi': -0.16,
        },
      ],
      'globals': <String, Object?>{
        'lambda_var': 0.2,
        'sigma_floor_ratio': 0.55,
        'clamp_sigma_mult': 1.5,
        'n_low': 2.0,
        'n_high': 7.0,
        'z_alpha': 1.2815515655446006,
        'gating_mode': 1.0,
        'reserved': 0.0,
      },
      'coldstart_cqr': <String, Object?>{
        'enabled': false,
        'q_lo_cold': 0.0,
        'q_hi_cold': 0.0,
      },
    };

List<Cycle> _buildRegularCycles(int count, {CalendarDate? firstStart}) {
  final start0 = firstStart ?? CalendarDate(2025, 1, 1);
  final out = <Cycle>[];
  for (var i = 0; i < count; i++) {
    final s = start0.plusDays(i * 28);
    out.add(
      Cycle(
        id: i + 1,
        periodStart: s,
        periodEnd: s.plusDays(4),
        cycleLength: i == 0 ? null : 28.0,
        periodDays: 5,
      ),
    );
  }
  return out;
}

void main() {
  group('ALGO-004: parseCalibratorV2Json & manifest UTF-8 bounds throw PiqbVerificationException', () {
    test('missing or wrong-type bucket/global/coldstart fields throw PiqbVerificationException (not _TypeError)', () {
      final malformedPayloads = <String>[
        '{"buckets":[{"center":2.0}],"globals":{}}',
        '{"buckets":[{"center":"x","c_scale":1,"q_lo":0,"q_hi":0}],"globals":{"lambda_var":0.2,"sigma_floor_ratio":0.55,"clamp_sigma_mult":1.5,"n_low":2.0,"n_high":7.0,"z_alpha":1.28,"gating_mode":1.0,"reserved":0.0}}',
        '{"buckets":[{"center":2.0,"c_scale":null,"q_lo":0,"q_hi":0}],"globals":{"lambda_var":0.2,"sigma_floor_ratio":0.55,"clamp_sigma_mult":1.5,"n_low":2.0,"n_high":7.0,"z_alpha":1.28,"gating_mode":1.0,"reserved":0.0}}',
        '{"buckets":[{"center":2.0,"c_scale":1,"q_lo":0,"q_hi":0}],"globals":{"lambda_var":"0.2","sigma_floor_ratio":0.55,"clamp_sigma_mult":1.5,"n_low":2.0,"n_high":7.0,"z_alpha":1.28,"gating_mode":1.0,"reserved":0.0}}',
        '{"buckets":[{"center":2.0,"c_scale":1,"q_lo":0,"q_hi":0}],"globals":{"lambda_var":0.2,"sigma_floor_ratio":0.55}}',
        '{"buckets":[{"center":2.0,"c_scale":1,"q_lo":0,"q_hi":0}],"globals":{"lambda_var":0.2,"sigma_floor_ratio":0.55,"clamp_sigma_mult":1.5,"n_low":2.0,"n_high":7.0,"z_alpha":1.28,"gating_mode":1.0,"reserved":0.0},"coldstart_cqr":"bad"}',
        '{"buckets":[{"center":2.0,"c_scale":1,"q_lo":0,"q_hi":0}],"globals":{"lambda_var":0.2,"sigma_floor_ratio":0.55,"clamp_sigma_mult":1.5,"n_low":2.0,"n_high":7.0,"z_alpha":1.28,"gating_mode":1.0,"reserved":0.0},"coldstart_cqr":{"enabled":"true","q_lo_cold":0.0,"q_hi_cold":0.0}}',
        '{"buckets":[{"center":2.0,"c_scale":1,"q_lo":0,"q_hi":0}],"globals":{"lambda_var":0.2,"sigma_floor_ratio":0.55,"clamp_sigma_mult":1.5,"n_low":2.0,"n_high":7.0,"z_alpha":1.28,"gating_mode":1.0,"reserved":0.0},"coldstart_cqr":{"enabled":false,"q_lo_cold":"0","q_hi_cold":0.0}}',
      ];

      for (final payload in malformedPayloads) {
        expect(
          () => parseCalibratorV2Json(payload),
          throwsA(
            isA<PiqbVerificationException>().having(
              (PiqbVerificationException e) => e.reasonCode,
              'reasonCode',
              'calibrator_schema_invalid',
            ),
          ),
          reason: 'Payload should throw calibrator_schema_invalid: $payload',
        );
      }
    });

    test('UTF-8 multibyte payloads exceeding byte cap are rejected even when UTF-16 length is below cap', () {
      // Each 3-byte CJK character has UTF-16 length 1 and UTF-8 length 3.
      const int chars = (kDefaultMaxManifestBytes ~/ 3) + 16;
      final String multibyteJson = '{"pad":"${'汉' * chars}"}';
      expect(multibyteJson.length, lessThan(kDefaultMaxManifestBytes));
      expect(utf8.encode(multibyteJson).length, greaterThan(kDefaultMaxManifestBytes));

      expect(
        () => parseCalibratorV2Json(multibyteJson),
        throwsA(
          isA<PiqbVerificationException>().having(
            (PiqbVerificationException e) => e.reasonCode,
            'reasonCode',
            'calibrator_size_out_of_bounds',
          ),
        ),
      );

      expect(
        () => PiqbV1Reader.verifyAndLoadSchema(
          manifestJson: multibyteJson,
          weightsBytes: Uint8List(kPiqbHeaderSize),
          allowedSchemaMajors: const <int>{1, 2},
        ),
        throwsA(
          isA<PiqbVerificationException>().having(
            (PiqbVerificationException e) => e.reasonCode,
            'reasonCode',
            'manifest_size_out_of_bounds',
          ),
        ),
      );
    });
  });

  group('ALGO-005: CQR sanity bounds (+/- 5.0) preserving V4-D05 Option A', () {
    test('rejects extreme q_lo/q_hi/q_lo_cold/q_hi_cold in parseCalibratorV2Json and CalibrationCqr', () {
      for (final ({double qLo, double qHi}) bad in const [
        (qLo: -100.0, qHi: -100.0),
        (qLo: -5.01, qHi: 0.0),
        (qLo: 0.0, qHi: 5.01),
        (qLo: 100.0, qHi: 0.0),
      ]) {
        final doc = _validCalibratorMap();
        ((doc['buckets']! as List<Object?>)[0]! as Map<String, Object?>)['q_lo'] =
            bad.qLo;
        ((doc['buckets']! as List<Object?>)[0]! as Map<String, Object?>)['q_hi'] =
            bad.qHi;

        expect(
          () => parseCalibratorV2Json(jsonEncode(doc)),
          throwsA(
            isA<PiqbVerificationException>().having(
              (PiqbVerificationException e) => e.reasonCode,
              'reasonCode',
              'piqb_format_invalid',
            ),
          ),
        );

        expect(
          () => CalibrationCqr(
            buckets: <CalibrationBucket>[
              CalibrationBucket(
                center: 2.5,
                cScale: 0.6,
                qLo: bad.qLo,
                qHi: bad.qHi,
              ),
            ],
          ),
          throwsArgumentError,
        );
      }

      // Extreme coldstart shifts also rejected.
      final badCold = _validCalibratorMap();
      (badCold['coldstart_cqr']! as Map<String, Object?>)['q_lo_cold'] = -6.0;
      expect(
        () => parseCalibratorV2Json(jsonEncode(badCold)),
        throwsA(
          isA<PiqbVerificationException>().having(
            (PiqbVerificationException e) => e.reasonCode,
            'reasonCode',
            'piqb_format_invalid',
          ),
        ),
      );
      expect(
        () => CalibrationCqr(
          buckets: const <CalibrationBucket>[
            CalibrationBucket(center: 2.5, cScale: 0.6, qLo: 0.0, qHi: 0.0),
          ],
          qHiCold: 5.5,
        ),
        throwsArgumentError,
      );

      // Exact boundary +/-5.0 is accepted.
      final boundary = CalibrationCqr(
        buckets: const <CalibrationBucket>[
          CalibrationBucket(center: 2.5, cScale: 0.6, qLo: -5.0, qHi: 5.0),
        ],
        qLoCold: -5.0,
        qHiCold: 5.0,
      );
      expect(() => PiqbV1Reader.validateCalibrationCqr(boundary), returnsNormally);
    });

    test('bundled calibrator_v2.json loads cleanly and preserves V4-D05 Option A honest L0-B telemetry', () {
      final raw = File('assets/models/v2.0.0/calibrator_v2.json').readAsStringSync();
      final engine = PeriodiqV2Engine.fromCalibratorJson(raw);
      final cycles = _buildRegularCycles(10);
      final refDate = cycles.last.periodStart.plusDays(10);
      final res = engine.predict(
        PredictionContext(
          referenceDate: refDate,
          cycles: cycles,
          weightLogs: <WeightLog>[
            WeightLog(recordedDate: refDate.plusDays(-60), weightKg: 54.0),
            WeightLog(recordedDate: refDate.plusDays(-1), weightKg: 54.2),
          ],
        ),
      );

      expect(res, isNotNull);
      expect(res!.modelVersion, equals(PeriodiqV2Engine.defaultChampionModelId));
      final diag = res.metadata['trace_diagnostics']! as Map<String, Object?>;
      expect(diag['fallbackLevel'], equals('L0-B'));
      expect(diag['hermiteGate'], equals(0.0));
      final confInterval = diag['conformalInterval']! as Map<String, Object?>;
      expect(confInterval['tier'], equals('uncalibrated'));
    });
  });

  group('ALGO-006: Individual DB prior & row sanitization prevents silent L3 bayesian_v1 collapse', () {
    test('VaultProfile and PeriodiqV2Engine sanitize out-of-range priors individually', () {
      expect(VaultProfile.sanitizeTypicalCycleDays(null), isNull);
      expect(VaultProfile.sanitizeTypicalCycleDays(15.0), isNull);
      expect(VaultProfile.sanitizeTypicalCycleDays(61.0), isNull);
      expect(VaultProfile.sanitizeTypicalCycleDays(double.nan), isNull);
      expect(VaultProfile.sanitizeTypicalCycleDays(double.infinity), isNull);
      expect(VaultProfile.sanitizeTypicalCycleDays(18.0), equals(18.0));
      expect(VaultProfile.sanitizeTypicalCycleDays(60.0), equals(60.0));

      expect(VaultProfile.sanitizeSelfRegularity(null), isNull);
      expect(VaultProfile.sanitizeSelfRegularity('bogus'), isNull);
      expect(VaultProfile.sanitizeSelfRegularity(''), isNull);
      expect(VaultProfile.sanitizeSelfRegularity('regular'), equals('regular'));
      expect(VaultProfile.sanitizeSelfRegularity('moderate'), equals('moderate'));
      expect(VaultProfile.sanitizeSelfRegularity('irregular'), equals('irregular'));

      expect(
        PeriodiqV2Engine.sanitizeOnboardingPrior(
          typicalCycleDays: 15.0,
          selfRegularity: null,
        ),
        isNull,
      );
      expect(
        PeriodiqV2Engine.sanitizeOnboardingPrior(
          typicalCycleDays: double.nan,
          selfRegularity: 'unknown_tier',
        ),
        isNull,
      );
      final partial = PeriodiqV2Engine.sanitizeOnboardingPrior(
        typicalCycleDays: 15.0,
        selfRegularity: 'regular',
      );
      expect(partial, isNotNull);
      expect(partial!.typicalCycleDays, isNull);
      expect(partial.selfRegularity, equals('regular'));
    });

    test('non-finite cycleLength on a cycle row is normalized and re-derived without collapsing PeriodiqV2Engine', () {
      final raw = File('assets/models/v2.0.0/calibrator_v2.json').readAsStringSync();
      final engine = PeriodiqV2Engine.fromCalibratorJson(raw);
      final cycles = _buildRegularCycles(6);
      cycles[3] = cycles[3].copyWith(cycleLength: double.nan);

      final res = engine.predict(
        PredictionContext(
          referenceDate: cycles.last.periodStart.plusDays(5),
          cycles: cycles,
          profile: const VaultProfile(nickname: 'Luna'),
        ),
      );
      expect(res, isNotNull);
      expect(res!.modelVersion, equals(PeriodiqV2Engine.defaultChampionModelId));
      final diag = res.metadata['trace_diagnostics']! as Map<String, Object?>;
      expect(diag['sampleCount'], equals(5));
    });
  });

  group('ALGO-007: AdaptiveV2Engine clamps extreme CalendarDate arithmetic', () {
    test('predict() clamps 9999-12-20 without throwing RangeError', () {
      const engine = AdaptiveV2Engine();
      final start = CalendarDate(9999, 12, 20);
      final res = engine.predict(
        PredictionContext(
          referenceDate: start,
          cycles: <Cycle>[Cycle(id: 1, periodStart: start)],
        ),
      );
      expect(res, isNotNull);
      final maxDate = CalendarDate(CalendarDate.maxYear, 12, 31);
      expect(res!.predictedDate, equals(maxDate));
      expect(res.windowLower <= res.predictedDate, isTrue);
      expect(res.predictedDate <= res.windowUpper, isTrue);
      expect(res.windowUpper, equals(maxDate));
    });

    test('predict() succeeds cleanly at lower CalendarDate bound 0001-01-15', () {
      const engine = AdaptiveV2Engine();
      final start = CalendarDate(1, 1, 15);
      final res = engine.predict(
        PredictionContext(
          referenceDate: start,
          cycles: <Cycle>[Cycle(id: 1, periodStart: start)],
        ),
      );
      expect(res, isNotNull);
      final minDate = CalendarDate(CalendarDate.minYear, 1, 1);
      expect(res!.windowLower >= minDate, isTrue);
      expect(res.windowLower <= res.predictedDate, isTrue);
      expect(res.predictedDate <= res.windowUpper, isTrue);
    });
  });
}
