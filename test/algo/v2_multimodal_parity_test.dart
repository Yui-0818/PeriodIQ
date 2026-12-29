// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/sha256_pure.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_v2_engine.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/feature_requirement.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/v2/contracts_v2.dart';
import 'package:periodiq/domain/algo/v2/multimodal_fusion.dart';
import 'package:periodiq/domain/algo/v2/periodiq_v2_engine.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/cycle_signal.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/entities/weight_log.dart';

const String _kAssetsV2Dir = 'assets/models/v2.0.0';
const String _kV2VectorsPath = 'test/fixtures/golden_vectors_v2_multimodal_500.json';

void main() {
  late String manifestV2Json;
  late Uint8List weightsV2Bytes;
  late String calV2Json;
  late String calCbV2Json;
  late PeriodiqV2Engine engineL12Cqr;
  late PeriodiqV2Engine engineCbSa;

  setUpAll(() {
    manifestV2Json = File('$_kAssetsV2Dir/manifest_v2.json').readAsStringSync();
    weightsV2Bytes = File('$_kAssetsV2Dir/weights_v2.piqb').readAsBytesSync();
    calV2Json = File('$_kAssetsV2Dir/calibrator_v2.json').readAsStringSync();
    calCbV2Json =
        File('$_kAssetsV2Dir/calibrator_catboost_v2.json').readAsStringSync();

    engineL12Cqr = PeriodiqV2Engine.fromCalibratorJson(calV2Json);
    engineCbSa = PeriodiqV2Engine.withMatureMlAssets(
      manifestJson: manifestV2Json,
      weightsBytes: weightsV2Bytes,
      fallbackCalibrator: parseCalibratorV2Json(calCbV2Json),
      config: const V2DualRegimeConfig(signalAwareOnly: true),
    );
  });

  group('v2.0.0 Dual-Regime ergonomics, contracts & Fail-Closed gates', () {
    test(
      'zero-boilerplate single-call API matches AdaptiveV2Engine when optional signals omitted',
      () {
        const av2 = AdaptiveV2Engine();
        final v2Bare = PeriodiqV2Engine();
        final ref = CalendarDate(2026, 6, 1);
        final cyclesV1 = <Cycle>[
          Cycle(periodStart: CalendarDate(2026, 1, 1)),
          Cycle(periodStart: CalendarDate(2026, 1, 29), cycleLength: 28),
          Cycle(periodStart: CalendarDate(2026, 2, 26), cycleLength: 29),
          Cycle(periodStart: CalendarDate(2026, 3, 27), cycleLength: 27),
          Cycle(periodStart: CalendarDate(2026, 4, 23), cycleLength: 28),
          Cycle(periodStart: CalendarDate(2026, 5, 21), cycleLength: 28),
        ];
        final cyclesV2 = cyclesV1.map((Cycle c) => CycleV2.fromV1(c)).toList();

        final r1 = av2.predict(
          PredictionContext(referenceDate: ref, cycles: cyclesV1),
        );
        final r2 = v2Bare.predictMultiModal(
          MultiModalPredictionContext(referenceDate: ref, cycles: cyclesV2),
        );
        expect(r1, isNotNull);
        expect(r2, isNotNull);
        expect(r2!.predictedDate, equals(r1!.predictedDate));
        expect(r2.windowLower, equals(r1.windowLower));
        expect(r2.windowUpper, equals(r1.windowUpper));
        expect(r2.metadata['active_modality_mask'], equals(0));
      },
    );

    test(
      'CyclePredictionEngine strategy contract populates ovulation, trace, metadata & 5-level fallback',
      () {
        final CyclePredictionEngine strategy = engineL12Cqr;
        expect(strategy.engineId, equals('periodiq_v2_dual_regime'));
        expect(
          strategy.requiredFeatures,
          equals(<FeatureRequirement>{
            FeatureRequirement.cycles,
            FeatureRequirement.profile,
            FeatureRequirement.adaptiveState,
            FeatureRequirement.weightLogs,
            FeatureRequirement.cycleSignals,
          }),
        );

        final ref = CalendarDate(2026, 6, 3);
        expect(
          strategy.predict(PredictionContext(referenceDate: ref, cycles: const <Cycle>[])),
          isNull,
        );

        final ctx = PredictionContext(
          referenceDate: ref,
          profile: const VaultProfile(
            nickname: 'Luna',
            typicalCycleDays: 29.0,
            selfRegularity: 'regular',
          ),
          cycles: <Cycle>[
            Cycle(
              periodStart: CalendarDate(2026, 3, 25),
              periodEnd: CalendarDate(2026, 3, 29),
              periodDays: 5,
            ),
            Cycle(
              periodStart: CalendarDate(2026, 4, 23),
              periodEnd: CalendarDate(2026, 4, 27),
              periodDays: 5,
              cycleLength: 29.0,
            ),
            Cycle(
              periodStart: CalendarDate(2026, 5, 22),
              periodEnd: CalendarDate(2026, 5, 26),
              periodDays: 5,
              cycleLength: 29.0,
            ),
          ],
          weightLogs: <WeightLog>[
            WeightLog(recordedDate: CalendarDate(2026, 4, 1), weightKg: 54.0),
            WeightLog(recordedDate: CalendarDate(2026, 5, 30), weightKg: 58.0),
          ],
          cycleSignals: <CycleSignal>[
            CycleSignal(
              recordedDate: CalendarDate(2026, 5, 21),
              signalType: CycleSignal.typeTzOffsetMin,
              valueNum: 480.0,
            ),
            CycleSignal(
              recordedDate: CalendarDate(2026, 5, 25),
              signalType: CycleSignal.typeTzOffsetMin,
              valueNum: 0.0,
            ),
            CycleSignal(
              recordedDate: CalendarDate(2026, 6, 1),
              signalType: CycleSignal.typeCervicalMucus,
              valueText: 'eggwhite',
            ),
            CycleSignal(
              recordedDate: CalendarDate(2026, 6, 3),
              signalType: CycleSignal.typeCervicalMucus,
              valueText: 'dry',
            ),
            for (var d = 22; d <= 26; d++)
              CycleSignal(
                recordedDate: CalendarDate(2026, 5, d),
                signalType: CycleSignal.typePpgRhr,
                valueNum: 60.0,
                sqi: 0.90,
              ),
            CycleSignal(
              recordedDate: CalendarDate(2026, 6, 1),
              signalType: CycleSignal.typePpgRhr,
              valueNum: 64.0,
              sqi: 0.92,
            ),
            CycleSignal(
              recordedDate: CalendarDate(2026, 6, 2),
              signalType: CycleSignal.typePpgRhr,
              valueNum: 65.0,
              sqi: 0.91,
            ),
            CycleSignal(
              recordedDate: CalendarDate(2026, 6, 3),
              signalType: CycleSignal.typePpgRhr,
              valueNum: 64.5,
              sqi: 0.93,
            ),
          ],
        );

        final res = strategy.predict(ctx);
        expect(res, isNotNull);
        expect(res!.modelVersion, equals('v2_layer12_cqr'));
        expect(res.ovulationEstimate, isNotNull);
        expect(res.ovulationEstimate!.available, isTrue);
        expect(res.ovulationWindow, isNotNull);
        expect(res.trace, isNotNull);
        expect(res.metadata['active_modality_mask'], isNonZero);
        expect(res.metadata['suggest_disruptor_prompt'], isTrue);
        expect(res.metadata['weight_delta_90d_pct'], isNotNull);
        expect(res.metadata['mucus_peak_confirmed'], isTrue);
        expect(res.metadata['ppg_shift_detected'], isTrue);

        final trace = strategy.explain(ctx);
        expect(trace, isNotNull);
        expect(trace!.steps.length, equals(3));

        // Verify Level 2 stat-v1 emergency on invalid stage1 inputs
        final l2 = engineL12Cqr.predictFromStageInputs(
          qLoL12: double.nan,
          q50L12: 28.0,
          qHiL12: 32.0,
          sigmaL12: 3.0,
          nValid: 6,
          nEff: 6.0,
          sdRawEb: 2.0,
          featuresV2: Float32List(14),
          statV1Fallback: () => const (23.0, 28.0, 33.0),
        );
        expect(l2.degradationLevel.id, equals('stat-v1-emergency'));
      },
    );

    test('strict point-in-time truncation across all 6 new signal types', () {
      final ref = CalendarDate(2026, 6, 1);
      final future = CalendarDate(2026, 6, 5);
      final ctx = MultiModalPredictionContext(
        referenceDate: ref,
        cycles: <CycleV2>[
          CycleV2(
            periodStart: CalendarDate(2026, 5, 1),
            disruptorFlags: kDisruptorIllness,
          ),
          CycleV2(periodStart: future),
        ],
        weightLogs: <WeightLog>[
          WeightLog(recordedDate: CalendarDate(2026, 5, 10), weightKg: 58.0),
          WeightLog(recordedDate: future, weightKg: 62.0),
        ],
        timezoneObservations: <TimezoneObservation>[
          TimezoneObservation(
            observedDate: CalendarDate(2026, 5, 15),
            utcOffsetMinutes: 480,
          ),
          TimezoneObservation(observedDate: future, utcOffsetMinutes: -300),
        ],
        mucusLogs: <CervicalMucusLog>[
          CervicalMucusLog(
            recordedDate: CalendarDate(2026, 5, 14),
            tier: 'eggwhite',
          ),
          CervicalMucusLog(recordedDate: future, tier: 'dry'),
        ],
        ppgReadings: <PpgRhrReading>[
          PpgRhrReading(
            recordedDate: CalendarDate(2026, 5, 10),
            bpm: 62.0,
            sqi: 0.90,
          ),
          PpgRhrReading(recordedDate: future, bpm: 68.0, sqi: 0.92),
        ],
      );
      expect(ctx.hasFutureLeakage, isTrue);
      final safe = ctx.asOfReferenceDate();
      expect(safe.hasFutureLeakage, isFalse);
      expect(safe.cycles.length, equals(1));
      expect(safe.weightLogs.length, equals(1));
      expect(safe.timezoneObservations.length, equals(1));
      expect(safe.mucusLogs.length, equals(1));
      expect(safe.ppgReadings.length, equals(1));
    });

    test(
      'weights_v2.piqb (F=14, 47,808 B) passes all 5 Fail-Closed gates & rejects tamper',
      () {
        expect(weightsV2Bytes.length, equals(47808));
        expect(engineCbSa.bundle, isNotNull);
        expect(engineCbSa.bundle!.numFeatures, equals(14));
        expect(engineCbSa.bundle!.depth, equals(5));
        expect(engineCbSa.bundle!.numTrees, equals(100));
        expect(
          Sha256Pure.constantTimeHexEquals(
            engineCbSa.bundle!.weightsSha256,
            '965469bd3b0b9f519012753f34720197c75b5a99c7b2ea1c5f8493bc3b89f8a8',
          ),
          isTrue,
        );

        final tampered = Uint8List.fromList(weightsV2Bytes);
        tampered[800] ^= 0x01;
        final degraded = PeriodiqV2Engine.withMatureMlAssets(
          manifestJson: manifestV2Json,
          weightsBytes: tampered,
          fallbackCalibrator: parseCalibratorV2Json(calV2Json),
        );
        expect(degraded.bundle, isNull);
        expect(degraded.bundleLoadError, equals('sha256_mismatch'));
        final res = degraded.predictMultiModal(
          MultiModalPredictionContext(
            referenceDate: CalendarDate(2026, 6, 1),
            cycles: <CycleV2>[
              CycleV2(periodStart: CalendarDate(2026, 1, 1)),
              CycleV2(periodStart: CalendarDate(2026, 1, 29), cycleLength: 28),
              CycleV2(periodStart: CalendarDate(2026, 2, 26), cycleLength: 28),
              CycleV2(periodStart: CalendarDate(2026, 3, 26), cycleLength: 28),
            ],
          ),
        );
        expect(res, isNotNull);
        expect(res!.modelVersion, equals('adaptive-v2-fallback'));
      },
    );
  });

  group('500 Python<->Dart v2.0 multi-modal golden vectors', () {
    test(
      '500/500 match Python < 1e-6 d for BOTH v2_layer12_cqr and catboost_mq_v2_sa',
      () {
        final doc = jsonDecode(
          File(_kV2VectorsPath).readAsStringSync(),
        ) as Map<String, Object?>;
        final vectors = doc['vectors'] as List<Object?>;
        final tol = (doc['tolerance_days'] as num).toDouble();
        expect(vectors.length, equals(500));

        var maxL12Err = 0.0;
        var maxCqrErr = 0.0;
        var maxCbErr = 0.0;
        var maxFeatErr = 0.0;
        var cbActiveCount = 0;

        for (final raw in vectors) {
          final v = raw as Map<String, Object?>;
          final id = v['id'] as String;
          final inp = v['input'] as Map<String, Object?>;
          final exp = v['expected'] as Map<String, Object?>;

          final age = (inp['age'] as num?)?.toDouble();
          final cycles = (inp['cycles'] as List<Object?>)
              .map((Object? x) => (x as num).toDouble())
              .toList(growable: false);
          final isAnoms = (inp['is_anomalous'] as List<Object?>)
              .map((Object? x) => x as bool)
              .toList(growable: false);
          final dFlags = (inp['disruptor_flags'] as List<Object?>)
              .map((Object? x) => (x as num).toInt())
              .toList(growable: false);
          final curDFlags = (inp['current_disruptor_flags'] as num).toInt();
          final curCd = (inp['current_cycle_day'] as num).toInt();

          final obMap = inp['onboarding'] as Map<String, Object?>?;
          final onboarding = obMap == null
              ? null
              : OnboardingPrior(
                  typicalCycleDays:
                      (obMap['typical_cycle_days'] as num?)?.toDouble(),
                  selfRegularity: obMap['self_regularity'] as String?,
                );
          final wDelta = (inp['weight_delta_90d_pct'] as num?)?.toDouble();
          final tzJump = (inp['tz_shift_hours'] as num?)?.toDouble();

          final mucusObs = (inp['mucus_observations'] as List<Object?>)
              .map((Object? x) {
                final m = x as Map<String, Object?>;
                return MucusObservation(
                  cycleDay: (m['cycle_day'] as num).toInt(),
                  grade: m['grade'] as String,
                );
              })
              .toList(growable: false);
          final ppgObs = (inp['ppg_observations'] as List<Object?>)
              .map((Object? x) {
                final m = x as Map<String, Object?>;
                return PpgRhrObservation(
                  cycleDay: (m['cycle_day'] as num).toInt(),
                  bpm: (m['bpm'] as num).toDouble(),
                  sqi: (m['sqi'] as num).toDouble(),
                );
              })
              .toList(growable: false);

          var st = buildInitialStateWithS1(age: age, onboarding: onboarding);
          final legalPast = <double>[];
          for (var i = 0; i < cycles.length; i++) {
            final res = engineL12Cqr.fusion.ingestCycle(
              st,
              cycles[i],
              isAnomalous: isAnoms[i],
              disruptorFlags: dFlags[i],
            );
            st = res.state;
            if (!isAnoms[i] &&
                dFlags[i] == 0 &&
                cycles[i] >= 7.0 &&
                cycles[i] <= 90.0) {
              legalPast.add(cycles[i]);
            }
          }

          final l12 = engineL12Cqr.fusion.predict(
            st,
            currentCycleDay: curCd,
            currentDisruptorFlags: curDFlags,
            weightDelta90dPct: wDelta,
            tzShiftHours: tzJump,
            mucusObservations: mucusObs,
            ppgObservations: ppgObs,
            hasOnboarding: onboarding?.isPresent ?? false,
          );

          final expRaw = exp['layer12_raw'] as Map<String, Object?>;
          void checkL12(String name, double got) {
            final want = (expRaw[name] as num).toDouble();
            final err = (got - want).abs();
            if (err > maxL12Err) maxL12Err = err;
            expect(
              err,
              lessThan(tol),
              reason: '$id l12.$name: got=$got want=$want',
            );
          }

          checkL12('q12', l12.snapshot.q12);
          checkL12('q50', l12.snapshot.q50);
          checkL12('q92', l12.snapshot.q92);
          checkL12('sigma_post', l12.snapshot.sigmaPost);

          expect(
            st.validCount,
            equals((exp['n_valid'] as num).toInt()),
            reason: '$id n_valid',
          );
          expect(
            l12.activeModalityMask,
            equals((exp['active_modality_mask'] as num).toInt()),
            reason: '$id mask',
          );
          expect(
            l12.suggestDisruptorPrompt,
            equals(exp['suggest_disruptor_prompt'] as bool),
            reason: '$id suggest_disruptor',
          );
          expect(
            l12.suppressSkipPrompt,
            equals(exp['suppress_skip_prompt'] as bool),
            reason: '$id suppress_skip',
          );

          final pastDisruptorInput = dFlags.isEmpty ? null : dFlags;
          final featsMap = extractFeaturesV2(
            legalPast,
            st,
            ageYears: age,
            onboarding: onboarding,
            pastDisruptorFlags: pastDisruptorInput,
            weightDelta90dPct: wDelta,
            tzShiftHours: tzJump,
            mucusPeakCd: l12.mucusPeak?.confirmed == true
                ? l12.mucusPeak!.peakCd?.toDouble()
                : null,
            ppgRhrLutealDelta:
                (l12.ppgShift != null && l12.ppgShift!.lutealDeltaBpm.isFinite)
                    ? l12.ppgShift!.lutealDeltaBpm
                    : null,
          );
          final featVec = FeatureVectorV2.fromMap(featsMap);
          final expFeats = exp['features_v2_f32'] as List<Object?>;
          for (var fi = 0; fi < 14; fi++) {
            final want = (expFeats[fi] as num?)?.toDouble();
            final got = featVec.values[fi];
            if (want == null) {
              expect(
                got.isNaN,
                isTrue,
                reason: '$id feat[$fi] (${kFeatureKeysV2[fi]}) expected NaN got $got',
              );
            } else {
              final err = (got - want).abs();
              if (err > maxFeatErr) maxFeatErr = err;
              expect(
                err,
                lessThan(1e-5),
                reason: '$id feat[$fi] (${kFeatureKeysV2[fi]}) got=$got want=$want',
              );
            }
          }

          final expCqr = exp['v2_layer12_cqr'] as Map<String, Object?>;
          final predCqr = engineL12Cqr.predictFromStageInputs(
            qLoL12: l12.snapshot.q12,
            q50L12: l12.snapshot.q50,
            qHiL12: l12.snapshot.q92,
            sigmaL12: l12.snapshot.sigmaPost,
            nValid: st.validCount,
            nEff: l12.snapshot.nEff,
            sdRawEb: featsMap['stat.sd_raw_eb']!,
            featuresV2: featVec.values,
            activeModalityMask: l12.activeModalityMask,
          );
          for (final (k, g) in <(String, double)>[
            ('pred_continuous', predCqr.predContinuous),
            ('lower_continuous', predCqr.lowerContinuous),
            ('upper_continuous', predCqr.upperContinuous),
          ]) {
            final want = (expCqr[k] as num).toDouble();
            final err = (g - want).abs();
            if (err > maxCqrErr) maxCqrErr = err;
            expect(err, lessThan(tol), reason: '$id cqr.$k: got=$g want=$want');
          }
          expect(
            predCqr.predCycleLenInt,
            equals((expCqr['predicted_cycle'] as num).toInt()),
          );
          expect(
            predCqr.lowerCycleLenInt,
            equals((expCqr['window_lower'] as num).toInt()),
          );
          expect(
            predCqr.upperCycleLenInt,
            equals((expCqr['window_upper'] as num).toInt()),
          );
          expect(
            predCqr.degradationLevel.id,
            equals(expCqr['degradation_level'] as String),
          );

          final expCb = exp['catboost_mq_v2_sa'] as Map<String, Object?>;
          final predCb = engineCbSa.predictFromStageInputs(
            qLoL12: l12.snapshot.q12,
            q50L12: l12.snapshot.q50,
            qHiL12: l12.snapshot.q92,
            sigmaL12: l12.snapshot.sigmaPost,
            nValid: st.validCount,
            nEff: l12.snapshot.nEff,
            sdRawEb: featsMap['stat.sd_raw_eb']!,
            featuresV2: featVec.values,
            activeModalityMask: l12.activeModalityMask,
          );
          if (predCb.gGate > 0.0) cbActiveCount++;
          for (final (k, g) in <(String, double)>[
            ('pred_continuous', predCb.predContinuous),
            ('lower_continuous', predCb.lowerContinuous),
            ('upper_continuous', predCb.upperContinuous),
            ('w_ml', predCb.wMl),
            ('g_gate', predCb.gGate),
          ]) {
            final want = (expCb[k] as num).toDouble();
            final err = (g - want).abs();
            if (err > maxCbErr) maxCbErr = err;
            expect(err, lessThan(tol), reason: '$id cb.$k: got=$g want=$want');
          }
          expect(
            predCb.predCycleLenInt,
            equals((expCb['predicted_cycle'] as num).toInt()),
          );
          expect(
            predCb.lowerCycleLenInt,
            equals((expCb['window_lower'] as num).toInt()),
          );
          expect(
            predCb.upperCycleLenInt,
            equals((expCb['window_upper'] as num).toInt()),
          );
          expect(
            predCb.degradationLevel.id,
            equals(expCb['degradation_level'] as String),
          );
        }

        // ignore: avoid_print
        print(
          '[PARITY] v2_multimodal 500/500 PASS | max_l12_err=${maxL12Err.toStringAsExponential(3)} d | '
          'max_cqr_err=${maxCqrErr.toStringAsExponential(3)} d | '
          'max_cb_sa_err=${maxCbErr.toStringAsExponential(3)} d (active=$cbActiveCount) | '
          'max_feat_err=${maxFeatErr.toStringAsExponential(3)}',
        );
      },
    );
  });
}
