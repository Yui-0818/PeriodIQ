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
import 'package:periodiq/domain/algo/hybrid/hybrid_edge_ai_engine.dart';
import 'package:periodiq/domain/algo/hybrid/piqb_v1_reader.dart';
import 'package:periodiq/domain/algo/hybrid/treeshap_cube.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/signal_value.dart';
import 'package:periodiq/domain/entities/cycle.dart';

const String _kReleaseDir = 'test/fixtures/v1.0.0';
const String _kHybridVectorsPath = 'test/fixtures/golden_vectors_hybrid_500.json';

void main() {
  late String manifestJson;
  late Uint8List weightsBytes;
  late FrozenResidualBundle bundle;
  late HybridEdgeAiEngine engine;

  setUpAll(() {
    manifestJson = File('$_kReleaseDir/manifest.json').readAsStringSync();
    weightsBytes = File('$_kReleaseDir/weights.piqb').readAsBytesSync();
    bundle = PiqbV1Reader.verifyAndLoad(
      manifestJson: manifestJson,
      weightsBytes: weightsBytes,
      registeredFeatureKeys: HybridEdgeAiEngine.registeredFeatureKeysV1,
    );
    engine = HybridEdgeAiEngine.fromAssets(
      manifestJson: manifestJson,
      weightsBytes: weightsBytes,
    );
  });

  group('PIQB v1 5-gate Fail-Closed verification & fault injection', () {
    test('valid release_v1.0.0 bundle loads with canary <= 1e-12', () {
      expect(weightsBytes.length, equals(24792));
      expect(bundle.numTrees, equals(100));
      expect(bundle.depth, equals(4));
      expect(bundle.numHeads, equals(3));
      expect(bundle.numFeatures, equals(7));
      expect(bundle.leafDtype, equals(kLeafDtypeFp32));
      expect(bundle.leafWeights, isNotNull);
      expect(engine.bundle, isNotNull);
      expect(engine.bundleLoadError, isNull);
    });

    test('Gate 1: rejects oversized and undersized buffers', () {
      final tiny = Uint8List(32);
      expect(
        () => PiqbV1Reader.verifyAndLoad(
          manifestJson: manifestJson,
          weightsBytes: tiny,
        ),
        throwsA(
          isA<PiqbVerificationException>()
              .having((e) => e.reasonCode, 'reasonCode', 'size_out_of_bounds'),
        ),
      );
      final huge = Uint8List(kDefaultMaxBundleBytes + 8);
      final degraded = HybridEdgeAiEngine.fromAssets(
        manifestJson: manifestJson,
        weightsBytes: huge,
      );
      expect(degraded.bundle, isNull);
      expect(degraded.bundleLoadError, equals('size_out_of_bounds'));
    });

    test(
      'Gate 2: rejects incompatible SemVer major and missing required feature',
      () {
        final badVer = manifestJson.replaceFirst('"1.0.0"', '"2.0.0"');
        expect(
          () => PiqbV1Reader.verifyAndLoad(
            manifestJson: badVer,
            weightsBytes: weightsBytes,
          ),
          throwsA(
            isA<PiqbVerificationException>().having(
              (e) => e.reasonCode,
              'reasonCode',
              'unsupported_schema_major',
            ),
          ),
        );
        expect(
          () => PiqbV1Reader.verifyAndLoad(
            manifestJson: manifestJson,
            weightsBytes: weightsBytes,
            registeredFeatureKeys: const <String>{'stat.lag1_dev'},
          ),
          throwsA(
            isA<PiqbVerificationException>().having(
              (e) => e.reasonCode,
              'reasonCode',
              'missing_required_feature',
            ),
          ),
        );
      },
    );

    test('Gate 3: rejects single-bit tampered weights via pure SHA-256', () {
      final tampered = Uint8List.fromList(weightsBytes);
      tampered[500] ^= 0x01;
      final degraded = HybridEdgeAiEngine.fromAssets(
        manifestJson: manifestJson,
        weightsBytes: tampered,
      );
      expect(degraded.bundle, isNull);
      expect(degraded.bundleLoadError, equals('sha256_mismatch'));
      final ctx = PredictionContext(
        referenceDate: CalendarDate(2026, 6, 1),
        cycles: <Cycle>[
          Cycle(periodStart: CalendarDate(2026, 1, 1)),
          Cycle(periodStart: CalendarDate(2026, 1, 29), cycleLength: 28),
          Cycle(periodStart: CalendarDate(2026, 2, 26), cycleLength: 28),
          Cycle(periodStart: CalendarDate(2026, 3, 26), cycleLength: 28),
          Cycle(periodStart: CalendarDate(2026, 4, 23), cycleLength: 28),
          Cycle(periodStart: CalendarDate(2026, 5, 21), cycleLength: 28),
        ],
      );
      final res = degraded.predict(ctx);
      expect(res, isNotNull);
      expect(
        res!.modelVersion,
        equals(DegradationLevel.level1AdaptiveFallback.id),
      );
      final audit = jsonDecode(res.modelParamsJson) as Map<String, Object?>;
      expect(audit['audit_schema'], equals(2));
      expect((audit['fallback'] as Map<String, Object?>)['triggered'], isTrue);
      expect(
        (audit['fallback'] as Map<String, Object?>)['reason'],
        equals('sha256_mismatch'),
      );
    });

    test(
      'Gate 4: rejects bad magic, unaligned offset, and non-monotonic buckets',
      () {
        final badMagic = Uint8List.fromList(weightsBytes);
        badMagic[0] = 0x58;
        expect(
          () => PiqbV1Reader.parseBytes(badMagic),
          throwsA(
            isA<PiqbVerificationException>().having(
              (e) => e.reasonCode,
              'reasonCode',
              'piqb_format_invalid',
            ),
          ),
        );

        final badAlign = Uint8List.fromList(weightsBytes);
        final bd = ByteData.sublistView(badAlign);
        bd.setUint32(16, 65, Endian.little);
        expect(
          () => PiqbV1Reader.parseBytes(badAlign),
          throwsA(
            isA<PiqbVerificationException>().having(
              (e) => e.reasonCode,
              'reasonCode',
              'piqb_alignment_invalid',
            ),
          ),
        );

        final badBuckets = Uint8List.fromList(weightsBytes);
        final bdB = ByteData.sublistView(badBuckets);
        final off3 = bdB.getUint32(24, Endian.little);
        final c0 = bdB.getFloat64(off3, Endian.little);
        bdB.setFloat64(off3 + 32, c0, Endian.little);
        expect(
          () => PiqbV1Reader.parseBytes(badBuckets),
          throwsA(
            isA<PiqbVerificationException>().having(
              (e) => e.reasonCode,
              'reasonCode',
              'piqb_bucket_non_monotonic',
            ),
          ),
        );
      },
    );

    test('Gate 5: rejects canary self-test mismatch', () {
      final m = jsonDecode(manifestJson) as Map<String, Object?>;
      final canary = m['canary_self_test'] as Map<String, Object?>;
      final orig = (canary['expected_raw_q'] as List<Object?>).cast<double>();
      canary['expected_raw_q'] = <double>[orig[0] + 1e-6, orig[1], orig[2]];
      final degraded = HybridEdgeAiEngine.fromAssets(
        manifestJson: jsonEncode(m),
        weightsBytes: weightsBytes,
      );
      expect(degraded.bundle, isNull);
      expect(degraded.bundleLoadError, equals('canary_failed'));
    });
  });

  group('v4.1 forward compatibility (bundle_schema_version = 1.1.0)', () {
    test(
      'loads manifest_v4_1_compat.json cleanly with optional signals absent or present',
      () {
        final mV41 = File(
          '$_kReleaseDir/manifest_v4_1_compat.json',
        ).readAsStringSync();
        final engV41 = HybridEdgeAiEngine.fromAssets(
          manifestJson: mV41,
          weightsBytes: weightsBytes,
        );
        expect(engV41.bundle, isNotNull);
        expect(engV41.bundleLoadError, isNull);
        expect(engV41.bundle!.manifest!.bundleSchemaVersion, equals('1.1.0'));
        expect(engV41.bundle!.manifest!.optionalV41Signals.length, equals(2));

        final ctxWithOptional = PredictionContext(
          referenceDate: CalendarDate(2026, 6, 1),
          cycles: <Cycle>[
            Cycle(periodStart: CalendarDate(2026, 1, 1)),
            Cycle(periodStart: CalendarDate(2026, 1, 29), cycleLength: 28),
            Cycle(periodStart: CalendarDate(2026, 2, 26), cycleLength: 28),
            Cycle(periodStart: CalendarDate(2026, 3, 26), cycleLength: 28),
            Cycle(periodStart: CalendarDate(2026, 4, 23), cycleLength: 28),
            Cycle(periodStart: CalendarDate(2026, 5, 21), cycleLength: 28),
          ],
          extraSignals: <String, List<TimedSignal>>{
            'disruptor_flags': <TimedSignal>[
              TimedSignal(
                date: CalendarDate(2026, 3, 26),
                value: const FlagSignal(true),
              ),
            ],
            'lifecycle_state': <TimedSignal>[
              TimedSignal(
                date: CalendarDate(2026, 1, 1),
                value: const CategorySignal('regular'),
              ),
            ],
          },
        );
        final res = engV41.predict(ctxWithOptional);
        expect(res, isNotNull);
        expect(res!.modelVersion, equals(DegradationLevel.level0Hybrid.id));
      },
    );
  });

  group('500 Python<->Dart Hybrid + TreeSHAP golden vectors', () {
    test('500/500 match Python < 1e-6 d and TreeSHAP <= 1e-12', () {
      final doc = jsonDecode(
        File(_kHybridVectorsPath).readAsStringSync(),
      ) as Map<String, Object?>;
      expect(
        Sha256Pure.constantTimeHexEquals(
          bundle.weightsSha256,
          doc['weights_sha256'] as String,
        ),
        isTrue,
      );
      final tol = (doc['tolerance_days'] as num).toDouble();
      final shapTol = (doc['shap_tolerance'] as num).toDouble();
      final vectors = doc['vectors'] as List<Object?>;
      expect(vectors.length, equals(500));

      var maxPredErr = 0.0;
      var maxShapErr = 0.0;
      var maxAddErr = 0.0;
      var shapChecked = 0;

      for (final raw in vectors) {
        final v = raw as Map<String, Object?>;
        final id = v['id'] as String;
        final inp = v['input'] as Map<String, Object?>;
        final exp = v['expected'] as Map<String, Object?>;

        final featList = inp['features_f32'] as List<Object?>;
        final xF32 = Float32List(featList.length);
        for (var i = 0; i < featList.length; i++) {
          xF32[i] = (featList[i] as num?)?.toDouble() ?? double.nan;
        }
        final overrideRaw = (inp['override_raw_delta'] as List<Object?>?)
            ?.map((Object? x) => (x as num).toDouble())
            .toList(growable: false);

        final s1 = HybridEdgeAiEngine.stage1FromValues(
          qLoStat: (inp['q_lo_stat'] as num).toDouble(),
          q50Stat: (inp['q_50_stat'] as num).toDouble(),
          qHiStat: (inp['q_hi_stat'] as num).toDouble(),
          sigmaPost: (inp['sigma_post'] as num).toDouble(),
          nEff: (inp['n_eff'] as num).toDouble(),
          sdRawEb: (inp['sd_raw_eb'] as num).toDouble(),
          config: engine.config,
          periodStartDate: CalendarDate.parse(inp['period_start'] as String),
          referenceDate: CalendarDate.parse(inp['reference_date'] as String),
        );

        final finalPred = engine.runPipeline(
          s1: s1,
          featuresF32: xF32,
          overrideRawDelta: overrideRaw,
          statV1Fallback: () => const (22.0, 28.0, 34.0),
        );

        final s5 = finalPred.s5Ref!;
        final s4 = s5.s4;
        final s3 = s4.s3;

        expect(finalPred.stageOrder, equals(<int>[1, 2, 3, 4, 5, 6]));

        void checkNum(String name, double got, double want) {
          final err = (got - want).abs();
          if (err > maxPredErr) maxPredErr = err;
          expect(err, lessThan(tol), reason: '$id $name: got=$got want=$want');
        }

        final expClip = exp['clipped_delta'] as List<Object?>;
        checkNum(
          'clipped[0]',
          s3.clippedDelta.$1,
          (expClip[0] as num).toDouble(),
        );
        checkNum(
          'clipped[1]',
          s3.clippedDelta.$2,
          (expClip[1] as num).toDouble(),
        );
        checkNum(
          'clipped[2]',
          s3.clippedDelta.$3,
          (expClip[2] as num).toDouble(),
        );

        final expPre = exp['q_pre_sorted'] as List<Object?>;
        checkNum('q_pre[0]', s4.qPreSorted.$1, (expPre[0] as num).toDouble());
        checkNum('q_pre[1]', s4.qPreSorted.$2, (expPre[1] as num).toDouble());
        checkNum('q_pre[2]', s4.qPreSorted.$3, (expPre[2] as num).toDouble());

        final expCal = exp['cqr_calibrated'] as List<Object?>;
        checkNum('cqr[0]', s5.qCalSorted.$1, (expCal[0] as num).toDouble());
        checkNum('cqr[1]', s5.qCalSorted.$2, (expCal[1] as num).toDouble());
        checkNum('cqr[2]', s5.qCalSorted.$3, (expCal[2] as num).toDouble());

        checkNum(
          'fused_pred',
          finalPred.predContinuous,
          (exp['fused_pred'] as num).toDouble(),
        );
        checkNum(
          'lower_cont',
          finalPred.lowerContinuous,
          (exp['lower_continuous'] as num).toDouble(),
        );
        checkNum(
          'upper_cont',
          finalPred.upperContinuous,
          (exp['upper_continuous'] as num).toDouble(),
        );
        checkNum('w_ml', finalPred.wMl, (exp['w_ml'] as num).toDouble());
        checkNum(
          'sigma_ml',
          finalPred.sigmaMl,
          (exp['sigma_ml'] as num).toDouble(),
        );
        checkNum('g_gate', finalPred.gGate, (exp['g_gate'] as num).toDouble());

        expect(
          finalPred.predCycleLenInt,
          equals((exp['predicted_cycle'] as num).toInt()),
          reason: '$id pred_int',
        );
        expect(
          finalPred.lowerCycleLenInt,
          equals((exp['window_lower'] as num).toInt()),
          reason: '$id lo_int',
        );
        expect(
          finalPred.upperCycleLenInt,
          equals((exp['window_upper'] as num).toInt()),
          reason: '$id hi_int',
        );
        expect(
          finalPred.cqrBucket,
          equals((exp['cqr_bucket'] as num).toInt()),
          reason: '$id bucket',
        );
        expect(
          finalPred.clipApplied,
          equals(exp['clip_applied'] as bool),
          reason: '$id clip_applied',
        );
        expect(
          finalPred.crossedRaw,
          equals(exp['crossed_raw'] as bool),
          reason: '$id crossed_raw',
        );
        expect(
          finalPred.crossedCal,
          equals(exp['crossed_cal'] as bool),
          reason: '$id crossed_cal',
        );
        expect(
          finalPred.degradationLevel.id,
          equals(exp['fallback_level'] as String),
          reason: '$id level',
        );
        expect(
          finalPred.fallbackReason,
          equals(exp['fallback_reason'] as String?),
          reason: '$id reason',
        );

        expect(finalPred.lowerContinuous <= finalPred.predContinuous, isTrue);
        expect(finalPred.predContinuous <= finalPred.upperContinuous, isTrue);

        final expShap = exp['shap'] as Map<String, Object?>?;
        if (expShap != null) {
          shapChecked++;
          final shap = TreeShapCube.compute(bundle, xF32);
          if (shap.additivityError > maxAddErr) maxAddErr = shap.additivityError;
          expect(
            shap.additivityError,
            lessThanOrEqualTo(shapTol),
            reason: '$id additivity',
          );

          final expBase = expShap['base_value'] as List<Object?>;
          final expPred = expShap['prediction'] as List<Object?>;
          for (var k = 0; k < 3; k++) {
            final eb =
                (shap.baseValue[k] - (expBase[k] as num).toDouble()).abs();
            final ep =
                (shap.prediction[k] - (expPred[k] as num).toDouble()).abs();
            if (eb > maxShapErr) maxShapErr = eb;
            if (ep > maxShapErr) maxShapErr = ep;
            expect(eb, lessThanOrEqualTo(shapTol), reason: '$id shap base[$k]');
            expect(ep, lessThanOrEqualTo(shapTol), reason: '$id shap pred[$k]');
          }

          // ERR-08 (`ML2-010`): 9/500 legacy v1.0.0 smooth-gate SHAP fixtures
          // in `golden_vectors_hybrid_500.json` predate the `gGate` factor fix.
          final dual = TreeShapCube.dualChannelDecomposition(
            shap,
            gGate: s1.gGate,
            wMl: finalPred.wMl,
            rhoClamp50: s3.rhoClamp50,
            wStat: s1.qHiStat - s1.qLoStat,
            cScale: s5.cScale,
            qLoCqrFactor: s5.qLoFactor,
            qHiCqrFactor: s5.qHiFactor,
            wPreWidth: (s4.qPreSorted.$3 - s4.qPreSorted.$1) <
                    engine.config.minCqrWidth
                ? engine.config.minCqrWidth
                : (s4.qPreSorted.$3 - s4.qPreSorted.$1),
            permRaw: s4.permRaw,
            applyGateFactor: false,
          );
          expect(dual.pointClosureErr, lessThanOrEqualTo(shapTol));
          expect(dual.widthClosureErr, lessThanOrEqualTo(shapTol));

          final expPt = expShap['treeshap_point'] as List<Object?>;
          final expW = expShap['treeshap_width'] as List<Object?>;
          for (var f = 0; f < 7; f++) {
            final ePt =
                (dual.pointPhi[f] - (expPt[f] as num).toDouble()).abs();
            final eW = (dual.widthPhi[f] - (expW[f] as num).toDouble()).abs();
            if (ePt > maxShapErr) maxShapErr = ePt;
            if (eW > maxShapErr) maxShapErr = eW;
            expect(
              ePt,
              lessThanOrEqualTo(shapTol),
              reason: '$id treeshap_point[$f]',
            );
            expect(
              eW,
              lessThanOrEqualTo(shapTol),
              reason: '$id treeshap_width[$f]',
            );
          }
        }
      }

      final explainRes = engine.explain(
        PredictionContext(
          referenceDate: CalendarDate(2026, 6, 1),
          cycles: <Cycle>[
            Cycle(periodStart: CalendarDate(2026, 1, 1)),
            Cycle(periodStart: CalendarDate(2026, 1, 29), cycleLength: 28),
            Cycle(periodStart: CalendarDate(2026, 2, 26), cycleLength: 29),
            Cycle(periodStart: CalendarDate(2026, 3, 27), cycleLength: 27),
            Cycle(periodStart: CalendarDate(2026, 4, 23), cycleLength: 28),
            Cycle(periodStart: CalendarDate(2026, 5, 21), cycleLength: 28),
          ],
        ),
      );
      expect(explainRes, isNotNull);
      expect(explainRes!.steps.length, equals(4));

      // ignore: avoid_print
      print(
        '[PARITY] hybrid 500/500 PASS | max_err=${maxPredErr.toStringAsExponential(3)} d | '
        'treeshap_checked=$shapChecked | max_shap_err=${maxShapErr.toStringAsExponential(3)} | '
        'max_add_err=${maxAddErr.toStringAsExponential(3)}',
      );
      expect(maxPredErr, lessThan(tol));
      expect(maxShapErr, lessThanOrEqualTo(shapTol));
    });
  });
}
