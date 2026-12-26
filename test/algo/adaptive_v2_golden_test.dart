// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/special_math.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_model_state.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_v2_engine.dart';
import 'package:periodiq/domain/algo/adaptive_v2/cusum_hawkins.dart';
import 'package:periodiq/domain/algo/adaptive_v2/features_v1.dart';
import 'package:periodiq/domain/algo/adaptive_v2/skiptrack_fw.dart';

const String _kVectorsPath = 'test/fixtures/golden_vectors_adaptive_v2_500.json';

void main() {
  const engine = AdaptiveV2Engine();

  group('AdaptiveV2 G-V2-01..06 golden checks', () {
    test('G-V2-01 cold-start & isAnomalous immunity', () {
      final s0 = AdaptiveModelState.initial();
      expect(s0.schemaVersion, equals(2));
      final p0 = engine.predictAsOfDay(s0);
      expect(p0.q15, closeTo(24.46, 1e-2));
      expect(p0.q50, closeTo(29.00, 1e-2));
      expect(p0.q85, closeTo(34.38, 1e-2));
      expect(p0.mlGateG, equals(0.0));

      var s = s0;
      for (final y in <double>[31.0, 30.0, 32.0]) {
        s = engine.ingestCycle(s, y).state;
      }
      final p3 = engine.predictAsOfDay(s);
      expect(p3.q15, closeTo(27.99, 1e-2));
      expect(p3.q50, closeTo(30.70, 1e-2));
      expect(p3.q85, closeTo(33.68, 1e-2));
      expect(p3.nEff, closeTo(2.97, 2e-2));
      expect(p3.mlGateG, closeTo(0.098, 1e-2));

      final anom = engine.ingestCycle(s, 65.0, isAnomalous: true);
      expect(anom.ignored, isTrue);
      expect(anom.state.toJson(), equals(s.toJson()));
    });

    test('G-V2-02 regular user skip isolation', () {
      final sDisc = engine.replayLengths(
        <double>[28, 29, 28, 30, 27, 29, 28, 29],
        age: 28,
        interpolatePrior: false,
      );
      final before = engine.predictAsOfDay(sDisc);
      expect(before.q50, closeTo(28.61, 1e-2));
      final skipRes = engine.ingestCycle(sDisc, 57.0);
      expect(skipRes.p1Responsibility, lessThan(1e-6));
      expect(skipRes.meanWeightApplied, lessThan(1e-6));
      expect(skipRes.changepointTriggered, isFalse);
      final after = engine.predictAsOfDay(skipRes.state);
      expect(after.q50 - before.q50, closeTo(0.013, 1e-2));
    });

    test('G-V2-03 PCOS true long cycles retained', () {
      final seq = <double>[36, 44, 32, 48, 39, 52, 34, 46, 38, 54];
      var s = AdaptiveModelState.initial(age: 26, interpolatePrior: false);
      var minP1 = 1.0;
      for (final y in seq) {
        final r = engine.ingestCycle(s, y);
        if (r.p1Responsibility < minP1) minP1 = r.p1Responsibility;
        s = r.state;
      }
      expect(minP1, greaterThanOrEqualTo(0.991));
      expect(s.cpResetCount, equals(0));
      final p = engine.predictAsOfDay(s);
      expect(p.q50, closeTo(40.48, 1e-2));
      expect(p.q15, closeTo(33.04, 1e-2));
      expect(p.q85, closeTo(49.59, 1e-2));
      expect(p.sPredLog, closeTo(0.207, 2e-3));
    });

    test('G-V2-04 day-by-day overdue survival no underflow through t=120', () {
      final muLog = math.log(28.5);
      final sigmaLog = math.sqrt(
        SpecialMath.log1p(math.pow(2.3 / 28.5, 2).toDouble()),
      );
      const piVec = <double>[0.90, 0.085, 0.015];

      final r31 = SkipTrackFw.dayByDayUpdate(31.0, muLog, sigmaLog, piVec);
      final r35 = SkipTrackFw.dayByDayUpdate(35.0, muLog, sigmaLog, piVec);
      final r56 = SkipTrackFw.dayByDayUpdate(56.0, muLog, sigmaLog, piVec);
      final r120 = SkipTrackFw.dayByDayUpdate(120.0, muLog, sigmaLog, piVec);

      for (final r in <DayConditionResult>[r31, r35, r56, r120]) {
        expect(r.quantiles.every((double q) => q.isFinite), isTrue);
        expect(r.pMissed.isFinite, isTrue);
      }
      expect(r31.pMissed, closeTo(0.4283, 0.02));
      expect(r35.pMissed, closeTo(0.9537, 0.02));
      expect(r35.quantiles[1], closeTo(57.58, 0.5));
      expect(r56.pMissed, greaterThanOrEqualTo(0.999));
      expect(r120.pMissed, greaterThanOrEqualTo(0.999999));
    });

    test('G-V2-05 changepoint soft reset', () {
      final s = engine.replayLengths(
        <double>[28, 29, 27, 28, 28, 29, 28, 28],
        age: 31,
        interpolatePrior: false,
      );
      expect(s.cpResetCount, equals(0));
      final r9 = engine.ingestCycle(s, 38.0);
      expect(r9.state.cpState, equals(ChangepointState.calm.code));
      expect(r9.state.cpSPos, closeTo(2.05, 1e-2));
      final r10 = engine.ingestCycle(r9.state, 39.0);
      expect(r10.state.cpState, equals(ChangepointState.watch.code));
      expect(r10.state.cpSPos, closeTo(4.10, 1e-2));
      final r11 = engine.ingestCycle(r10.state, 37.0);
      expect(r11.changepointTriggered, isTrue);
      expect(r11.state.cpState, equals(ChangepointState.softReset.code));
      expect(r11.state.cpResetCount, equals(1));
      final p11 = engine.predictAsOfDay(r11.state);
      expect(p11.q50, closeTo(32.33, 1e-2));
      expect(p11.mlGateG, closeTo(0.14, 1e-2));
      final r12 = engine.ingestCycle(r11.state, 38.0);
      final r13 = engine.ingestCycle(r12.state, 38.0);
      final p13 = engine.predictAsOfDay(r13.state);
      expect(p13.q50, closeTo(34.87, 1e-2));
      expect(p13.mlGateG, closeTo(0.51, 1e-2));
    });

    test(
      'G-V2-06 luteal learning & O(1) vs full-replay byte equality (< 1 KB)',
      () {
        final seq = <ReplayCycleInput>[
          const ReplayCycleInput(
            28.0,
            observedLutealDays: 11.0,
            anchorWeight: 1.0,
          ),
          const ReplayCycleInput(
            29.0,
            observedLutealDays: 12.0,
            anchorWeight: 1.0,
          ),
          const ReplayCycleInput(
            28.5,
            observedLutealDays: 11.5,
            anchorWeight: 1.0,
          ),
          const ReplayCycleInput(28.0),
          const ReplayCycleInput(29.0),
          const ReplayCycleInput(28.0),
        ];
        var inc = AdaptiveModelState.initial(age: 30);
        for (final item in seq) {
          inc = engine.ingestCycle(
            inc,
            item.yDays,
            isAnomalous: item.isAnomalous,
            observedLutealDays: item.observedLutealDays,
            anchorWeight: item.anchorWeight,
          ).state;
        }
        final rep = engine.replayCycles(seq, age: 30);
        expect(inc.lutealAnchoredCount, equals(3));
        expect(inc.lutealMu, closeTo(11.63, 1e-2));
        expect(inc.lutealPredictiveSd, closeTo(2.03, 1e-2));
        final incJson = inc.toJson();
        final repJson = rep.toJson();
        expect(incJson, equals(repJson));
        expect(utf8.encode(incJson).length, lessThan(1024));
        expect(AdaptiveModelState.fromJson(incJson).toJson(), equals(incJson));
      },
    );
  });

  group('O(1) incremental vs full-replay (200 sequences)', () {
    test('byte-for-byte JSON equality and < 1 KB across 200 histories', () {
      final rng = math.Random(20261225);
      var maxBytes = 0;
      for (var i = 0; i < 200; i++) {
        final nCycles = 12 + rng.nextInt(49);
        final age = (i % 7 == 0) ? null : 16.0 + rng.nextDouble() * 38.0;
        final baseMu = 25.0 + rng.nextDouble() * 17.0;
        final seq = <ReplayCycleInput>[];
        var inc = AdaptiveModelState.initial(age: age);
        for (var k = 0; k < nCycles; k++) {
          final y =
              (baseMu + (rng.nextDouble() - 0.5) * 10.0).clamp(14.0, 85.0);
          final isAnom = rng.nextDouble() < 0.04;
          final lut =
              rng.nextDouble() < 0.15 ? 9.0 + rng.nextDouble() * 7.0 : null;
          final aw = lut != null ? 1.0 : 0.0;
          seq.add(
            ReplayCycleInput(
              y,
              isAnomalous: isAnom,
              observedLutealDays: lut,
              anchorWeight: aw,
            ),
          );
          inc = engine.ingestCycle(
            inc,
            y,
            isAnomalous: isAnom,
            observedLutealDays: lut,
            anchorWeight: aw,
          ).state;
        }
        final rep = engine.replayCycles(seq, age: age);
        final incJson = inc.toJson();
        expect(incJson, equals(rep.toJson()));
        expect(inc.recentLogCycles.length, lessThanOrEqualTo(12));
        final bLen = utf8.encode(incJson).length;
        if (bLen > maxBytes) maxBytes = bLen;
      }
      expect(maxBytes, lessThan(1024));
    });
  });

  group('500 Python<->Dart AdaptiveV2 golden vectors', () {
    test('all 500 vectors match Python within < 1e-6 days', () {
      final file = File(_kVectorsPath);
      expect(file.existsSync(), isTrue, reason: 'Missing $_kVectorsPath');
      final doc = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      final vectors = doc['vectors'] as List<Object?>;
      final tol = (doc['tolerance_days'] as num).toDouble();
      expect(vectors.length, equals(500));

      var maxErr = 0.0;
      var maxFeatErr = 0.0;
      var maxStateBytes = 0;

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
        final lutList = inp['luteal_obs'] as List<Object?>;
        final day = (inp['current_cycle_day'] as num).toInt();
        final anchorMap = inp['anchor'] as Map<String, Object?>?;
        final anchor = anchorMap == null
            ? null
            : OvulationAnchor(
                ovulationDayOffset:
                    (anchorMap['ovulation_day_offset'] as num).toDouble(),
                errorSd: (anchorMap['error_sd'] as num).toDouble(),
                sourceTag: anchorMap['source_tag'] as String,
              );

        var st = AdaptiveModelState.initial(age: age);
        final legalPast = <double>[];
        for (var i = 0; i < cycles.length; i++) {
          double? lutObs;
          var aw = 0.0;
          if (i < lutList.length) {
            final pair = lutList[i] as List<Object?>;
            lutObs = (pair[0] as num?)?.toDouble();
            aw = (pair[1] as num).toDouble();
          }
          final res = engine.ingestCycle(
            st,
            cycles[i],
            isAnomalous: isAnoms[i],
            observedLutealDays: lutObs,
            anchorWeight: aw,
          );
          st = res.state;
          if (!isAnoms[i] && cycles[i] >= 7.0 && cycles[i] <= 90.0) {
            legalPast.add(cycles[i]);
          }
        }

        final snap = engine.predictAsOfDay(
          st,
          currentCycleDay: day,
          anchor: anchor,
        );

        void checkField(String name, double got) {
          final want = (exp[name] as num).toDouble();
          final err = (got - want).abs();
          if (err > maxErr) maxErr = err;
          expect(
            err,
            lessThan(tol),
            reason: '$id ($name): got=$got want=$want err=$err',
          );
        }

        checkField('q10', snap.q10);
        checkField('q12', snap.q12);
        checkField('q15', snap.q15);
        checkField('q50', snap.q50);
        checkField('q85', snap.q85);
        checkField('q90', snap.q90);
        checkField('q92', snap.q92);
        checkField('sigma_post', snap.sigmaPost);
        checkField('s_pred_log', snap.sPredLog);
        checkField('n_eff', snap.nEff);
        checkField('ml_gate_g', snap.mlGateG);
        checkField('p_single_cycle', snap.pSingleCycle);
        checkField('p_missed_cycle', snap.pMissedCycle);
        checkField('luteal_mu', st.lutealMu);
        checkField('luteal_predictive_sd', st.lutealPredictiveSd);

        expect(
          snap.shouldPromptSkipCheck,
          equals(exp['should_prompt_skip_check'] as bool),
          reason: '$id should_prompt_skip_check',
        );
        expect(
          st.cpState,
          equals((exp['cp_state'] as num).toInt()),
          reason: '$id cp_state',
        );
        expect(
          st.cpResetCount,
          equals((exp['cp_reset_count'] as num).toInt()),
          reason: '$id cp_reset_count',
        );

        final jsonLen = utf8.encode(st.toJson()).length;
        if (jsonLen > maxStateBytes) maxStateBytes = jsonLen;
        expect(jsonLen, lessThan(1024), reason: '$id state JSON >= 1 KB');

        final expFeats = exp['features_v1'] as List<Object?>;
        final gotFeats = extractFeaturesV1(legalPast, st, ageYears: age);
        for (var fi = 0; fi < kFeatureKeysV1.length; fi++) {
          final k = kFeatureKeysV1[fi];
          final want = (expFeats[fi] as num?)?.toDouble();
          final got = gotFeats[k]!;
          if (want == null) {
            expect(
              got.isNaN,
              isTrue,
              reason: '$id feature $k expected NaN got $got',
            );
          } else {
            final err = (got - want).abs();
            if (err > maxFeatErr) maxFeatErr = err;
            expect(
              err,
              lessThan(tol),
              reason: '$id feature $k: got=$got want=$want',
            );
          }
        }
      }

      // ignore: avoid_print
      print(
        '[PARITY] adaptive_v2 500/500 PASS | max_err=${maxErr.toStringAsExponential(3)} d | '
        'max_feat_err=${maxFeatErr.toStringAsExponential(3)} | max_state_json=$maxStateBytes B',
      );
      expect(maxErr, lessThan(tol));
    });
  });
}
