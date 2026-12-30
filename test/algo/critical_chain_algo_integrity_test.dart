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
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_model_state.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_v2_engine.dart';
import 'package:periodiq/domain/algo/adaptive_v2/cusum_hawkins.dart';
import 'package:periodiq/domain/algo/adaptive_v2/skiptrack_fw.dart';
import 'package:periodiq/domain/algo/hybrid/cqr_mondrian.dart';
import 'package:periodiq/domain/algo/hybrid/hybrid_edge_ai_engine.dart';
import 'package:periodiq/domain/algo/hybrid/piqb_v1_reader.dart';
import 'package:periodiq/domain/algo/hybrid/stat_v1_emergency.dart';
import 'package:periodiq/domain/algo/hybrid/treeshap_cube.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/signal_value.dart';
import 'package:periodiq/domain/algo/statistical_prediction_engine.dart';
import 'package:periodiq/domain/algo/v2/contracts_v2.dart';
import 'package:periodiq/domain/algo/v2/multimodal_fusion.dart';
import 'package:periodiq/domain/algo/v2/periodiq_v2_engine.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/cycle_signal.dart';
import 'package:periodiq/domain/entities/weight_log.dart';

const String _kAssetsV2Dir = 'assets/models/v2.0.0';
const String _kReleaseV1Dir = 'test/fixtures/v1.0.0';

/// Builds a derived ascending cycle list from gap lengths (ending at [lastStart]).
List<Cycle> _buildCycles({
  required CalendarDate lastStart,
  required List<int> lengths,
  Map<int, int> disruptorsByIndex = const <int, int>{},
  int periodDays = 5,
}) {
  final starts = <CalendarDate>[lastStart];
  for (var i = lengths.length - 1; i >= 0; i--) {
    starts.add(starts.last.minusDays(lengths[i]));
  }
  final asc = starts.reversed.toList(growable: false);
  final raw = <Cycle>[];
  for (var i = 0; i < asc.length; i++) {
    final s = asc[i];
    raw.add(
      Cycle(
        id: i + 1,
        periodStart: s,
        periodEnd: s.plusDays(periodDays - 1),
        periodDays: periodDays,
        disruptorFlags: disruptorsByIndex[i] ?? kDisruptorNone,
      ),
    );
  }
  return CycleDerivedCalculator.deriveAll(raw);
}

/// Re-signs a synthetic manifest JSON for mutated PIQB [bytes] (Gate 3 bypass
/// so negative tests reach Gates 2/4/5 cleanly).
String _resignManifest(
  String baseManifestJson,
  Uint8List bytes, {
  void Function(Map<String, Object?> manifest)? mutate,
}) {
  final m = jsonDecode(baseManifestJson) as Map<String, Object?>;
  final artifacts = m['artifacts']! as Map<String, Object?>;
  artifacts['weights_size_bytes'] = bytes.length;
  artifacts['weights_sha256'] = Sha256Pure.digestHex(bytes);
  mutate?.call(m);
  return jsonEncode(m);
}

void main() {
  late String manifestV2Json;
  late Uint8List weightsV2Bytes;
  late String calV2Json;
  late String calCbV2Json;
  late String manifestV1Json;
  late Uint8List weightsV1Bytes;
  late PeriodiqV2Engine champion;
  late PeriodiqV2Engine matureMl;

  setUpAll(() {
    manifestV2Json = File('$_kAssetsV2Dir/manifest_v2.json').readAsStringSync();
    weightsV2Bytes = File('$_kAssetsV2Dir/weights_v2.piqb').readAsBytesSync();
    calV2Json = File('$_kAssetsV2Dir/calibrator_v2.json').readAsStringSync();
    calCbV2Json =
        File('$_kAssetsV2Dir/calibrator_catboost_v2.json').readAsStringSync();
    manifestV1Json = File('$_kReleaseV1Dir/manifest.json').readAsStringSync();
    weightsV1Bytes = File('$_kReleaseV1Dir/weights.piqb').readAsBytesSync();
    champion = PeriodiqV2Engine.fromCalibratorJson(calV2Json);
    matureMl = PeriodiqV2Engine.withMatureMlAssets(
      manifestJson: manifestV2Json,
      weightsBytes: weightsV2Bytes,
      fallbackCalibrator: parseCalibratorV2Json(calCbV2Json),
      config: const V2DualRegimeConfig(signalAwareOnly: true),
    );
  });

  group('Gate 3B — Causality, CUSUM & Disruptor Alignment', () {
    test('ML2-001 / SEAM2-004: backward cycleLength preserved at CD10 vs CD14 and CD30', () {
      final lastStart = CalendarDate(2026, 6, 20);
      final cycles = _buildCycles(
        lastStart: lastStart,
        lengths: List<int>.filled(6, 28),
      );
      final cd10Ref = lastStart.plusDays(9);
      final cd14Ref = lastStart.plusDays(13);
      final cd30Ref = lastStart.plusDays(29);

      final r10 = champion.predict(
        PredictionContext(referenceDate: cd10Ref, cycles: cycles),
      )!;
      final r14 = champion.predict(
        PredictionContext(referenceDate: cd14Ref, cycles: cycles),
      )!;
      final r30 = champion.predict(
        PredictionContext(referenceDate: cd30Ref, cycles: cycles),
      )!;
      final d10 = r10.metadata['trace_diagnostics']! as Map<String, Object?>;
      final d14 = r14.metadata['trace_diagnostics']! as Map<String, Object?>;
      final d30 = r30.metadata['trace_diagnostics']! as Map<String, Object?>;

      expect(d10['sampleCount'], equals(6));
      expect(d14['sampleCount'], equals(6));
      expect(d30['sampleCount'], equals(6));
      expect(r10.predictedDate, equals(r14.predictedDate));
      // CD30 keeps all 6 completed cycles in the posterior (SkipTrack only
      // conditions the forward arrival date past CD30).
      expect(
        (d10['posterior']! as Map<String, Object?>)['muDays'],
        equals((d30['posterior']! as Map<String, Object?>)['muDays']),
      );

      final mmCtx = MultiModalPredictionContext(
        referenceDate: cd10Ref,
        cycles: cycles.map(CycleV2.fromV1).toList(),
      );
      expect(mmCtx.hasFutureLeakage, isFalse);
      expect(mmCtx.asOfReferenceDate().cycles.last.cycleLength, equals(28.0));

      // Single completed interval (nc=1, 40d) must survive at CD11.
      final nc1Cycles = _buildCycles(
        lastStart: lastStart,
        lengths: const <int>[40],
      );
      final nc1Res = champion.predict(
        PredictionContext(referenceDate: lastStart.plusDays(10), cycles: nc1Cycles),
      )!;
      final nc1Diag =
          nc1Res.metadata['trace_diagnostics']! as Map<String, Object?>;
      expect(nc1Diag['sampleCount'], equals(1));
    });

    test('SEAM2-002: cycle[i-1] disruptor flags mask interval ending at start[i]', () {
      // 8x28d followed by 1x35d delayed by travel jetlag recorded on cycle[7].
      final lastStart = CalendarDate(2025, 10, 1);
      final lengths = <int>[28, 28, 28, 28, 28, 28, 28, 28, 35];
      final cyclesWithJetlagOn7 = _buildCycles(
        lastStart: lastStart,
        lengths: lengths,
        disruptorsByIndex: const <int, int>{8: kDisruptorTravelJetlag},
      );
      // Verify index 8 is the cycle BEFORE last (total 10 cycles: indices 0..9).
      expect(cyclesWithJetlagOn7.length, equals(10));
      expect(cyclesWithJetlagOn7[9].cycleLength, equals(35.0));
      expect(cyclesWithJetlagOn7[8].cycleLength, equals(28.0));

      final res = champion.predict(
        PredictionContext(
          referenceDate: lastStart.plusDays(5),
          cycles: cyclesWithJetlagOn7,
        ),
      )!;
      final diag = res.metadata['trace_diagnostics']! as Map<String, Object?>;
      final post = diag['posterior']! as Map<String, Object?>;
      final sigs = diag['signals']! as Map<String, Object?>;
      // The clean 28d interval at index 8 must be kept (sampleCount == 8),
      // while the delayed 35d interval at index 9 is masked (mu stays ~28.09d).
      expect(diag['sampleCount'], equals(8));
      expect((post['muDays']! as num).toDouble(), lessThan(28.4));
      expect(sigs['disruptorMaskedCount'], equals(1));
      expect(res.metadata['suppress_skip_prompt'], isFalse);

      // Flagging the active cycle suppresses skip prompts and counts as active mask.
      final activeFlagged = _buildCycles(
        lastStart: lastStart,
        lengths: const <int>[28],
        disruptorsByIndex: const <int, int>{1: kDisruptorIllness},
      );
      final activeRes = champion.predict(
        PredictionContext(
          referenceDate: lastStart.plusDays(40),
          cycles: activeFlagged,
        ),
      )!;
      expect(activeRes.metadata['suppress_skip_prompt'], isTrue);
      final activeSigs =
          (activeRes.metadata['trace_diagnostics']! as Map<String, Object?>)['signals']!
              as Map<String, Object?>;
      expect(activeSigs['disruptorMaskedCount'], equals(1));
    });

    test('SEAM2-003: deriveAll isAnomalous does not deadlock Hawkins CUSUM on +/- shifts', () {
      final lastStart = CalendarDate(2026, 12, 1);
      final shortShift = _buildCycles(
        lastStart: lastStart,
        lengths: <int>[...List<int>.filled(8, 28), ...List<int>.filled(8, 12)],
      );
      final longShift8 = _buildCycles(
        lastStart: lastStart,
        lengths: <int>[...List<int>.filled(8, 28), ...List<int>.filled(8, 45)],
      );
      final longShift16 = _buildCycles(
        lastStart: lastStart,
        lengths: <int>[...List<int>.filled(8, 28), ...List<int>.filled(16, 45)],
      );

      // Confirm legacy stat-v1 heuristic really flagged those legal shifted cycles.
      expect(shortShift.where((Cycle c) => c.isAnomalous).isNotEmpty, isTrue);
      expect(longShift8.where((Cycle c) => c.isAnomalous).isNotEmpty, isTrue);
      expect(longShift16.where((Cycle c) => c.isAnomalous).isNotEmpty, isTrue);

      // Even at 8x45d, all 16 completed cycles must be ingested (never frozen at 8).
      final long8Diag = (champion.predict(
        PredictionContext(referenceDate: lastStart.plusDays(5), cycles: longShift8),
      )!.metadata['trace_diagnostics']! as Map<String, Object?>);
      expect(long8Diag['sampleCount'], equals(16));

      for (final (label, cycles) in <(String, List<Cycle>)>[
        ('8x28->8x12', shortShift),
        ('8x28->16x45', longShift16),
      ]) {
        final ctx = PredictionContext(
          referenceDate: lastStart.plusDays(5),
          cycles: cycles,
        );
        final res = champion.predict(ctx)!;
        final diag = res.metadata['trace_diagnostics']! as Map<String, Object?>;
        final cp = diag['changepoint']! as Map<String, Object?>;
        expect(
          cp['resetCount']! as int,
          greaterThanOrEqualTo(1),
          reason: '$label must trigger Hawkins CUSUM reset in PeriodiqV2Engine',
        );

        final built = const AdaptiveV2Engine().buildStateFromContext(ctx)!;
        expect(
          built.state.cpResetCount,
          greaterThanOrEqualTo(1),
          reason: '$label must trigger Hawkins CUSUM reset in AdaptiveV2Engine',
        );
      }
    });
  });

  group('Gate 3B — Option A Telemetry, Fallback & Feature-Backed Gating', () {
    test('ML2-002 / SEAM2-001 / ML2-014: Option A honest uncalibrated telemetry', () {
      final lastStart = CalendarDate(2026, 12, 1);
      final cycles = _buildCycles(
        lastStart: lastStart,
        lengths: List<int>.filled(10, 28),
      );
      final ctx = PredictionContext(
        referenceDate: lastStart.plusDays(8),
        cycles: cycles,
      );
      final bare = PeriodiqV2Engine().predict(ctx)!;
      final prod = champion.predict(ctx)!;
      final audit = jsonDecode(prod.modelParamsJson) as Map<String, Object?>;
      final diag = prod.metadata['trace_diagnostics']! as Map<String, Object?>;
      final ci = diag['conformalInterval']! as Map<String, Object?>;

      expect(audit['cqr_bucket'], equals(-1));
      expect(diag['fallbackLevel'], equals('L0-B'));
      expect(ci['tier'], equals('uncalibrated'));
      expect(diag['hermiteGate'], equals(0.0));
      expect(prod.windowLower, equals(bare.windowLower));
      expect(prod.predictedDate, equals(bare.predictedDate));
      expect(prod.windowUpper, equals(bare.windowUpper));
      expect(prod.trace!.steps.last.description, contains('Uncalibrated'));
    });

    test('ML2-003: corrupt PIQB on mature user triggers audit.fallback', () {
      final tampered = Uint8List.fromList(weightsV2Bytes);
      tampered[800] ^= 0x01;
      final degraded = PeriodiqV2Engine.withMatureMlAssets(
        manifestJson: manifestV2Json,
        weightsBytes: tampered,
        fallbackCalibrator: parseCalibratorV2Json(calCbV2Json),
      );
      final lastStart = CalendarDate(2026, 12, 1);
      final cycles = _buildCycles(
        lastStart: lastStart,
        lengths: List<int>.filled(8, 28),
      );
      final res = degraded.predict(
        PredictionContext(
          referenceDate: lastStart.plusDays(8),
          cycles: cycles,
          weightLogs: <WeightLog>[
            WeightLog(recordedDate: lastStart.minusDays(40), weightKg: 60.0),
            WeightLog(recordedDate: lastStart.plusDays(2), weightKg: 58.0),
          ],
        ),
      )!;
      final audit = jsonDecode(res.modelParamsJson) as Map<String, Object?>;
      final fb = audit['fallback']! as Map<String, Object?>;
      final diag = res.metadata['trace_diagnostics']! as Map<String, Object?>;
      expect(fb['triggered'], isTrue);
      expect(fb['reason'], equals('sha256_mismatch'));
      expect(diag['fallbackLevel'], equals('L1'));
      expect(diag['regime'], equals('fallback'));
    });

    test('ML2-004: lone PPG sample with NaN luteal delta does not unlock CatBoost', () {
      final lastStart = CalendarDate(2026, 12, 1);
      final cycles = _buildCycles(
        lastStart: lastStart,
        lengths: List<int>.filled(8, 28),
      );
      final res = matureMl.predict(
        PredictionContext(
          referenceDate: lastStart.plusDays(5),
          cycles: cycles,
          cycleSignals: <CycleSignal>[
            CycleSignal(
              recordedDate: lastStart.plusDays(3),
              signalType: CycleSignal.typePpgRhr,
              valueNum: 62.0,
              sqi: 0.92,
              accepted: true,
            ),
          ],
        ),
      )!;
      final audit = jsonDecode(res.modelParamsJson) as Map<String, Object?>;
      expect(audit['feature_modality_mask'], equals(0));
      expect(audit['g'], equals(0.0));
      expect(res.modelVersion, isNot(equals(PeriodiqV2Engine.matureMlModelId)));
    });
  });

  group('Gate 3B — PIQB Security, Anti-DoS, TOCTOU & Calibrator Validation', () {
    test('ML2-005 / ML2-015: rejects invalid K, treeType, D>8, SemVer, tolerance, schema & clipSigmaMult', () {
      // K=4 and K=2 rejected
      for (final badK in const <int>[2, 4]) {
        final b = Uint8List.fromList(weightsV2Bytes);
        ByteData.sublistView(b).setUint8(11, badK);
        expect(
          () => PiqbV1Reader.parseBytes(b),
          throwsA(isA<PiqbVerificationException>()),
          reason: 'Must reject K=$badK',
        );
      }

      // treeType = 1 (XGBoost) rejected
      final badTree = Uint8List.fromList(weightsV2Bytes);
      ByteData.sublistView(badTree).setUint8(13, kTreeTypeXgboostMultiOutput);
      expect(
        () => PiqbV1Reader.parseBytes(badTree),
        throwsA(isA<PiqbVerificationException>()),
      );

      // D=9 and D=12 anti-DoS rejected
      for (final badD in const <int>[9, 12]) {
        final b = Uint8List.fromList(weightsV2Bytes);
        ByteData.sublistView(b).setUint8(10, badD);
        expect(
          () => PiqbV1Reader.parseBytes(b),
          throwsA(isA<PiqbVerificationException>()),
          reason: 'Must reject D=$badD',
        );
      }

      // Non-strict SemVer rejected
      for (final badVer in const <String>['2.x.y', '01.0.0', '2.0.0-beta']) {
        final m = _resignManifest(manifestV2Json, weightsV2Bytes, mutate: (map) {
          map['bundle_schema_version'] = badVer;
        });
        expect(
          () => PeriodiqV2Engine.verifyAndLoadV2(
            manifestJson: m,
            weightsBytes: weightsV2Bytes,
          ),
          throwsA(isA<PiqbVerificationException>()),
          reason: 'Must reject SemVer "$badVer"',
        );
      }

      // Excessive / negative canary tolerance rejected
      for (final badTol in const <double>[1e-5, -1e-9, 1e308]) {
        final m = _resignManifest(manifestV2Json, weightsV2Bytes, mutate: (map) {
          (map['canary_self_test']! as Map<String, Object?>)['tolerance'] =
              badTol;
        });
        expect(
          () => PeriodiqV2Engine.verifyAndLoadV2(
            manifestJson: m,
            weightsBytes: weightsV2Bytes,
          ),
          throwsA(isA<PiqbVerificationException>()),
          reason: 'Must reject tolerance=$badTol',
        );
      }

      // 1e-8 canary drift rejected
      final driftManifest = _resignManifest(
        manifestV2Json,
        weightsV2Bytes,
        mutate: (map) {
          final c = map['canary_self_test']! as Map<String, Object?>;
          final q = (c['expected_raw_q']! as List<Object?>).cast<double>();
          c['expected_raw_q'] = <double>[q[0] + 1e-8, q[1], q[2]];
        },
      );
      expect(
        () => PeriodiqV2Engine.verifyAndLoadV2(
          manifestJson: driftManifest,
          weightsBytes: weightsV2Bytes,
        ),
        throwsA(isA<PiqbVerificationException>()),
      );

      // Swapped feature_schema keys rejected
      final swappedManifest = _resignManifest(
        manifestV2Json,
        weightsV2Bytes,
        mutate: (map) {
          final fs = (map['feature_schema']! as List<Object?>)
              .map((e) => Map<String, Object?>.from(e! as Map<Object?, Object?>))
              .toList();
          final tmp = fs[0]['key'];
          fs[0]['key'] = fs[1]['key'];
          fs[1]['key'] = tmp;
          map['feature_schema'] = fs;
        },
      );
      expect(
        () => PeriodiqV2Engine.verifyAndLoadV2(
          manifestJson: swappedManifest,
          weightsBytes: weightsV2Bytes,
        ),
        throwsA(isA<PiqbVerificationException>()),
      );

      // Mismatched nan_treatment rejected
      final badNanManifest = _resignManifest(
        manifestV2Json,
        weightsV2Bytes,
        mutate: (map) {
          final fs = map['feature_schema']! as List<Object?>;
          (fs[0]! as Map<String, Object?>)['nan_treatment'] = 'AsTrue';
        },
      );
      expect(
        () => PeriodiqV2Engine.verifyAndLoadV2(
          manifestJson: badNanManifest,
          weightsBytes: weightsV2Bytes,
        ),
        throwsA(isA<PiqbVerificationException>()),
      );

      // Negative clampSigmaMult rejected in both PIQB and CalibrationCqr
      final badClip = Uint8List.fromList(weightsV2Bytes);
      final bdClip = ByteData.sublistView(badClip);
      final off3 = bdClip.getUint32(24, Endian.little);
      final bCount = bdClip.getUint8(15);
      bdClip.setFloat64(off3 + bCount * 32 + 16, -1.0, Endian.little);
      expect(
        () => PiqbV1Reader.parseBytes(badClip),
        throwsA(isA<PiqbVerificationException>()),
      );
      expect(
        () => CalibrationCqr(
          buckets: const <CalibrationBucket>[
            CalibrationBucket(center: 2.0, cScale: 0.6, qLo: 0.0, qHi: 0.0),
          ],
          clampSigmaMult: -1.0,
        ),
        throwsArgumentError,
      );
    });

    test('ML2-006: defensive copy eliminates post-verify caller-buffer TOCTOU', () {
      final callerBuf = Uint8List.fromList(weightsV1Bytes);
      final loaded = PiqbV1Reader.verifyAndLoad(
        manifestJson: manifestV1Json,
        weightsBytes: callerBuf,
      );
      final x = Float32List.fromList(<double>[
        -1.5,
        2.8,
        2.0,
        6.0,
        0.05,
        29.0,
        0.0,
      ]);
      final before = Float64List(3);
      loaded.evalRaw(x, before);
      final thr0Before = loaded.splitThresholds[0];
      final sf0Before = loaded.splitFeatures[0];

      // Poison caller buffer in-place across thresholds and split features.
      final bd = ByteData.sublistView(callerBuf);
      final off4 = bd.getUint32(28, Endian.little);
      final off7 = bd.getUint32(40, Endian.little);
      bd.setFloat32(off4, 999.0, Endian.little);
      callerBuf[off7] = 99;

      final after = Float64List(3);
      loaded.evalRaw(x, after);
      expect(loaded.splitThresholds[0], equals(thr0Before));
      expect(loaded.splitFeatures[0], equals(sf0Before));
      expect(after, equals(before));
    });

    test('ML2-007: parseCalibratorV2Json rejects empty buckets and invalid globals', () {
      final emptyBuckets = jsonDecode(calV2Json) as Map<String, Object?>;
      emptyBuckets['buckets'] = const <Object?>[];
      expect(
        () => parseCalibratorV2Json(jsonEncode(emptyBuckets)),
        throwsA(isA<PiqbVerificationException>()),
      );

      final badScale = jsonDecode(calV2Json) as Map<String, Object?>;
      final b0 = (badScale['buckets']! as List<Object?>).first!
          as Map<String, Object?>;
      b0['c_scale'] = 0.0;
      expect(
        () => parseCalibratorV2Json(jsonEncode(badScale)),
        throwsA(isA<PiqbVerificationException>()),
      );

      final badClip = jsonDecode(calV2Json) as Map<String, Object?>;
      (badClip['globals']! as Map<String, Object?>)['clamp_sigma_mult'] = -2.0;
      expect(
        () => parseCalibratorV2Json(jsonEncode(badClip)),
        throwsA(isA<PiqbVerificationException>()),
      );
    });
  });

  group('Gate 3B — Ovulation, Fallbacks, SHAP, Tail Monotonicity & Boundaries', () {
    test('ML2-008: mucus anchor preserved & clampPastBleed active in PeriodiqV2Engine.predict', () {
      final start = CalendarDate(2026, 8, 17);
      final cycles = _buildCycles(
        lastStart: start,
        lengths: const <int>[29, 29, 29],
      );
      final res = champion.predict(
        PredictionContext(
          referenceDate: CalendarDate(2026, 9, 2),
          cycles: cycles,
          cycleSignals: <CycleSignal>[
            CycleSignal(
              recordedDate: CalendarDate(2026, 8, 30),
              signalType: CycleSignal.typeCervicalMucus,
              valueText: 'eggwhite',
            ),
            CycleSignal(
              recordedDate: CalendarDate(2026, 9, 1),
              signalType: CycleSignal.typeCervicalMucus,
              valueText: 'dry',
            ),
          ],
        ),
      )!;
      expect(res.ovulationEstimate, isNotNull);
      expect(res.ovulationEstimate!.basis, contains('cervical_mucus'));
      expect(
        res.ovulationEstimate!.ovulationWindow!.ovulationDay,
        equals(CalendarDate(2026, 8, 30)),
      );

      // Short 17d cycle with 7d bleed: windowStart must not overlap bleeding.
      final shortStart = CalendarDate(2026, 10, 1);
      final shortCycles = _buildCycles(
        lastStart: shortStart,
        lengths: const <int>[17, 17, 17, 17],
        periodDays: 7,
      );
      final shortRes = champion.predict(
        PredictionContext(
          referenceDate: shortStart.plusDays(6),
          cycles: shortCycles,
        ),
      )!;
      final shortWin = shortRes.ovulationEstimate?.ovulationWindow;
      if (shortWin != null) {
        expect(
          shortWin.windowStart > shortStart.plusDays(6),
          isTrue,
          reason: 'Ovulation window must not overlap 7-day bleeding period',
        );
      }
    });

    test('ML2-009: emergencyFallback sigma<=0 guard, t=1200 width clamp & L2 bounds', () {
      final s1Bad = HybridEdgeAiEngine.stage1FromValues(
        qLoStat: 22.0,
        q50Stat: 28.0,
        qHiStat: 34.0,
        sigmaPost: -1.0,
        nEff: 6.0,
        sdRawEb: 2.0,
        periodStartDate: CalendarDate(2026, 1, 1),
        referenceDate: CalendarDate(2026, 1, 10),
      );
      final s2 = HybridEdgeAiEngine.stage2ForwardAndOod(s1Bad, null);
      final s3 = HybridEdgeAiEngine.stage3PreCqrClip(s2);
      final s4 = HybridEdgeAiEngine.stage4SortPreCqr(s3);
      final s5 = HybridEdgeAiEngine.stage5ApplyCqrAndSort(s4, null);
      final outBad = HybridEdgeAiEngine.stage6FuseAndFinalize(s5);
      expect(outBad.sigmaMl, equals(7.0));
      final conf = (1.0 - outBad.sigmaMl / 14.0).clamp(0.30, 0.95);
      expect(conf, lessThan(0.95));

      final ps = CalendarDate(2023, 1, 1);
      final s1Late = HybridEdgeAiEngine.stage1FromValues(
        qLoStat: double.nan,
        q50Stat: 28.0,
        qHiStat: 34.0,
        sigmaPost: 3.0,
        nEff: 6.0,
        sdRawEb: 2.0,
        periodStartDate: ps,
        referenceDate: ps.plusDays(1200),
      );
      final outLate = HybridEdgeAiEngine.stage6FuseAndFinalize(
        HybridEdgeAiEngine.stage5ApplyCqrAndSort(
          HybridEdgeAiEngine.stage4SortPreCqr(
            HybridEdgeAiEngine.stage3PreCqrClip(
              HybridEdgeAiEngine.stage2ForwardAndOod(s1Late, null),
            ),
          ),
          null,
        ),
      );
      expect(outLate.upperCycleLenInt - outLate.lowerCycleLenInt, lessThanOrEqualTo(30));
      expect(outLate.predContinuous, equals(outLate.predCycleLenInt.toDouble()));

      // enforcePhysiologicalLevel2 must catch loInt < 7.
      const s1Sub7 = Stage1BaseOutput(
        qLoStat: 4.0,
        q50Stat: 18.0,
        qHiStat: 30.0,
        sigmaPost: 3.0,
        nEff: 6.0,
        gGate: 0.5,
        sdRawEb: 2.0,
        isColdstart: false,
        baseValid: true,
      );
      final sub7Out = HybridEdgeAiEngine.stage6FuseAndFinalize(
        HybridEdgeAiEngine.stage5ApplyCqrAndSort(
          HybridEdgeAiEngine.stage4SortPreCqr(
            HybridEdgeAiEngine.stage3PreCqrClip(
              HybridEdgeAiEngine.stage2ForwardAndOod(s1Sub7, const <double>[0, 0, 0]),
            ),
          ),
          null,
        ),
      );
      expect(
        sub7Out.degradationLevel,
        equals(DegradationLevel.level2StatV1Emergency),
      );

      final statTri = StatV1Emergency.predictTriple(const <double>[7, 7, 7, 7, 90, 90]);
      expect(statTri.$1, greaterThanOrEqualTo(StatV1Emergency.minCycleDays));
      expect(statTri.$3, lessThanOrEqualTo(StatV1Emergency.maxCycleDays));
    });

    test('ML2-010: TreeShapCube applies gGate by default on point channel', () {
      final loadedV1 = PiqbV1Reader.verifyAndLoad(
        manifestJson: manifestV1Json,
        weightsBytes: weightsV1Bytes,
      );
      final x = Float32List.fromList(<double>[
        -1.5,
        2.8,
        2.0,
        6.0,
        0.05,
        29.0,
        0.0,
      ]);
      final shap = TreeShapCube.compute(loadedV1, x);
      final gated = TreeShapCube.dualChannelDecomposition(
        shap,
        gGate: 0.5,
        wMl: 0.4,
        rhoClamp50: 1.0,
        wStat: 8.0,
        cScale: 1.0,
        qLoCqrFactor: 0.0,
        qHiCqrFactor: 0.0,
        wPreWidth: 8.0,
      );
      final legacy = TreeShapCube.dualChannelDecomposition(
        shap,
        gGate: 0.5,
        wMl: 0.4,
        rhoClamp50: 1.0,
        wStat: 8.0,
        cScale: 1.0,
        qLoCqrFactor: 0.0,
        qHiCqrFactor: 0.0,
        wPreWidth: 8.0,
        applyGateFactor: false,
      );
      expect(gated.pointTotal, closeTo(0.5 * legacy.pointTotal, 1e-12));
      expect(gated.pointClosureErr, lessThanOrEqualTo(1e-12));
    });

    test('ML2-011: SkipTrackFw p1 stays monotonically non-increasing through t=1000', () {
      const muLog = 3.3499; // ~28.5d
      const sigmaLog = 0.0806;
      const piVec = <double>[0.90, 0.085, 0.015];
      var prevP1 = 1.0;
      for (final t in const <double>[31, 35, 56, 120, 200, 300, 380, 500, 1000]) {
        final r = SkipTrackFw.dayByDayUpdate(t, muLog, sigmaLog, piVec);
        expect(r.p1.isFinite, isTrue);
        expect(r.pMissed.isFinite, isTrue);
        expect(r.p1, lessThanOrEqualTo(prevP1 + 1e-12), reason: 'p1 rebounded at t=$t');
        for (final q in r.quantiles) {
          expect(q.isFinite, isTrue);
          expect(q, greaterThanOrEqualTo(t - 1e-9));
        }
        if (t >= 120) {
          expect(r.pMissed, greaterThanOrEqualTo(0.999999));
        }
        prevP1 = r.p1;
      }
    });

    test('ML2-012: quantile ordering & survival floor on anchor and L1 widening', () {
      const av2 = AdaptiveV2Engine();
      final st = av2.replayLengths(const <double>[28, 28, 28, 28, 28]);
      final anchored = av2.predictAsOfDay(
        st,
        currentCycleDay: 30,
        anchor: const OvulationAnchor(
          ovulationDayOffset: 14.0,
          errorSd: 1.5,
          sourceTag: 'cervical_mucus',
        ),
      );
      expect(anchored.q10, greaterThanOrEqualTo(30.5));
      expect(anchored.q10 <= anchored.q12, isTrue);
      expect(anchored.q12 <= anchored.q15, isTrue);
      expect(anchored.q15 <= anchored.q50, isTrue);
      expect(anchored.q50 <= anchored.q85, isTrue);
      expect(anchored.q85 <= anchored.q90, isTrue);
      expect(anchored.q90 <= anchored.q92, isTrue);

      final widened = const MultiModalFusion().predict(
        st,
        currentCycleDay: 35,
        weightDelta90dPct: -0.10,
        tzShiftHours: 8.0,
      );
      final s = widened.snapshot;
      expect(s.q10, greaterThanOrEqualTo(35.5));
      expect(s.q10 <= s.q12, isTrue);
      expect(s.q12 <= s.q15, isTrue);
      expect(s.q15 <= s.q50, isTrue);
      expect(s.q50 <= s.q85, isTrue);
      expect(s.q85 <= s.q90, isTrue);
      expect(s.q90 <= s.q92, isTrue);
    });

    test('ML2-013: NaN guards, AdaptiveModelState bounds & extraSignals parity', () {
      final base = AdaptiveModelState.initial();
      final nanLut = AdaptiveV2Engine.updateLutealNig(base, double.nan, 1.0);
      expect(nanLut.mu, equals(base.lutealMu));
      expect(nanLut.beta, equals(base.lutealBeta));
      final infW = AdaptiveV2Engine.updateLutealNig(base, 12.0, double.infinity);
      expect(infW.mu, equals(base.lutealMu));

      final badK0 = base.toJsonMap()..['k0'] = 0.0;
      expect(() => AdaptiveModelState.fromJson(jsonEncode(badK0)), throwsArgumentError);
      final badCs = base.toJsonMap()..['cs'] = 99;
      expect(() => AdaptiveModelState.fromJson(jsonEncode(badCs)), throwsArgumentError);
      expect(() => AdaptiveModelState.fromJson('[]'), throwsFormatException);

      final cusumNan = CusumHawkins.step(
        x: double.nan,
        p1: 1.0,
        cpN: 6,
        cpXbar: 3.3,
        cpM2: 0.1,
        cpSPos: 0.0,
        cpSNeg: 0.0,
        cpSVar: 0.0,
        cpCooldown: 0,
        cpResetCount: 0,
        cpState: 0,
        recentLogCycles: const <double>[3.3],
      );
      expect(cusumNan.triggered, isFalse);
      expect(cusumNan.cpXbar.isFinite, isTrue);

      // extraSignals['disruptor_flags'] parity between AdaptiveV2 & PeriodiqV2.
      final lastStart = CalendarDate(2026, 12, 1);
      final cycles = _buildCycles(
        lastStart: lastStart,
        lengths: List<int>.filled(9, 28),
      );
      final ctx = PredictionContext(
        referenceDate: lastStart.plusDays(4),
        cycles: cycles,
        extraSignals: <String, List<TimedSignal>>{
          'disruptor_flags': <TimedSignal>[
            TimedSignal(
              date: cycles[4].periodStart,
              value: const FlagSignal(true),
            ),
          ],
        },
      );
      final av2State = const AdaptiveV2Engine().buildStateFromContext(ctx)!;
      final v2Res = champion.predict(ctx)!;
      final v2Diag = v2Res.metadata['trace_diagnostics']! as Map<String, Object?>;
      expect(v2Diag['sampleCount'], equals(av2State.state.validCount));
      expect(av2State.state.validCount, equals(8));
    });

    test('ML2-016: manifest_v2 family parity, dormant status & extreme CalendarDate safety', () {
      final manifestMap = jsonDecode(manifestV2Json) as Map<String, Object?>;
      final fs = manifestMap['feature_schema']! as List<Object?>;
      expect(fs.length, equals(kFeatureKeysV2.length));
      for (var i = 0; i < fs.length; i++) {
        final entry = fs[i]! as Map<String, Object?>;
        final key = entry['key']! as String;
        expect(key, equals(kFeatureKeysV2[i]));
        expect(
          entry['family'],
          equals(kFeatureFamiliesV2[key]),
          reason: 'manifest_v2 family drift on $key',
        );
      }
      final artifacts = manifestMap['artifacts']! as Map<String, Object?>;
      expect(artifacts['weights_runtime_status'], isA<String>());

      // Extreme valid CalendarDate bounds must never throw through PeriodiqV2Engine.
      final minRef = CalendarDate(1, 1, 15);
      final maxRef = CalendarDate(9999, 12, 20);
      expect(
        champion.predict(
          PredictionContext(
            referenceDate: minRef,
            cycles: <Cycle>[Cycle(periodStart: minRef)],
          ),
        ),
        isNotNull,
      );
      expect(
        champion.predict(
          PredictionContext(
            referenceDate: maxRef,
            cycles: <Cycle>[Cycle(periodStart: maxRef)],
          ),
        ),
        isNotNull,
      );
    });
  });

  group('Gate 3B — Golden Vector Anti-Skip Count Guard', () {
    test('all 1,671 golden vectors are present (71 + 500 + 500 + 500 + 100)', () {
      int countList(String path, String key) {
        final doc = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
        return (doc[key]! as List<Object?>).length;
      }

      final statV1 = countList('test/fixtures/golden_algo_vectors.json', 'replay_ema') +
          countList('test/fixtures/golden_algo_vectors.json', 'predict_core') +
          countList('test/fixtures/golden_algo_vectors.json', 'predict_next_period') +
          countList('test/fixtures/golden_algo_vectors.json', 'on_new_cycle_added') +
          countList('test/fixtures/golden_algo_vectors.json', 'evaluate_predictions') +
          countList('test/fixtures/golden_algo_vectors.json', 'compute_fertility_window') +
          countList('test/fixtures/golden_algo_vectors.json', 'prediction_trace');
      final av2 = countList('test/fixtures/golden_vectors_adaptive_v2_500.json', 'vectors');
      final hyb = countList('test/fixtures/golden_vectors_hybrid_500.json', 'vectors');
      final v2m = countList('test/fixtures/golden_vectors_v2_multimodal_500.json', 'vectors');
      final ppg = countList('test/fixtures/golden_vectors_ppg_100.json', 'vectors');

      expect(statV1, equals(71));
      expect(av2, equals(500));
      expect(hyb, equals(500));
      expect(v2m, equals(500));
      expect(ppg, equals(100));
      expect(statV1 + av2 + hyb + v2m + ppg, equals(1671));
    });
  });
}
