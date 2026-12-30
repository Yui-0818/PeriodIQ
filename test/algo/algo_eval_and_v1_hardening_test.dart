// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/algo/algo.dart';
import 'package:periodiq/domain/entities/entities.dart';

void main() {
  group('AL1-001: Backward-looking cycleLength retention', () {
    test('asOfReferenceDate retains realized cycleLength on active cycle', () {
      final s0 = CalendarDate(2026, 1, 1);
      final s1 = s0.plusDays(28);
      final s2 = s1.plusDays(28);
      final s3 = s2.plusDays(28);
      final ref = s3.plusDays(9); // CD10

      final derived = CycleDerivedCalculator.deriveAll(<Cycle>[
        Cycle(id: 1, periodStart: s0),
        Cycle(id: 2, periodStart: s1),
        Cycle(id: 3, periodStart: s2),
        Cycle(id: 4, periodStart: s3),
      ]);

      final ctx = PredictionContext(referenceDate: ref, cycles: derived);
      expect(ctx.hasFutureLeakage, isFalse);

      final safe = ctx.asOfReferenceDate();
      expect(safe.cycles!.map((Cycle c) => c.cycleLength).toList(), <double?>[
        null,
        28.0,
        28.0,
        28.0,
      ]);

      final pred = const StatisticalPredictionEngine().predict(ctx)!;
      expect(pred.trace!.n, 3);
    });
  });

  group('AL1-006 / AL1-007 / SEAM2-005: AlgoEval sanitization and gap filter', () {
    test('buildWalkForwardBacktest sanitizes prefix.asOfReferenceDate before engine call', () {
      final s0 = CalendarDate(2026, 1, 1);
      final s1 = s0.plusDays(28);
      final s2 = s1.plusDays(28);
      final cycles = <Cycle>[
        Cycle(id: 1, periodStart: s0, periodEnd: s0.plusDays(4), periodDays: 5),
        Cycle(id: 2, periodStart: s1, periodEnd: s1.plusDays(4), periodDays: 5),
        Cycle(id: 3, periodStart: s2, periodEnd: s2.plusDays(4), periodDays: 5),
      ];
      final spy = _SpyEngine();

      final samples = AlgoEval.buildWalkForwardBacktest(
        cyclesAsc: cycles,
        persistedPredictions: const <PredictionEvaluationInput>[],
        engine: spy,
      );

      expect(samples.length, 1);
      expect(samples.single.actualCycleGapDays, 28);
      expect(spy.sawFutureLeakage, isFalse);
      expect(spy.sawFutureEnd, isFalse);
      expect(spy.lastPrefixCycleCount, 2);
    });

    test('resolveActualCycleGapDays and abnormal gap filtering exclude <7 and >90d persisted rows', () {
      final c0 = CalendarDate(2024, 1, 1);
      final c1 = CalendarDate(2024, 1, 29); // 28d legal
      final c2 = CalendarDate(2024, 5, 1); // 93d abnormal > 90
      final c3 = CalendarDate(2024, 5, 5); // 4d abnormal < 7
      final c4 = CalendarDate(2024, 6, 2); // 28d legal
      final cycles = <Cycle>[
        Cycle(id: 1, periodStart: c0),
        Cycle(id: 2, periodStart: c1),
        Cycle(id: 3, periodStart: c2),
        Cycle(id: 4, periodStart: c3),
        Cycle(id: 5, periodStart: c4),
      ];

      final gapMap = AlgoEval.resolveActualCycleGapDays(cycles.reversed.toList());
      expect(gapMap.containsKey(c0), isFalse);
      expect(gapMap[c1], 28);
      expect(gapMap[c2], 93);
      expect(gapMap[c3], 4);
      expect(gapMap[c4], 28);

      final persisted = <PredictionEvaluationInput>[
        PredictionEvaluationInput(
          id: 1,
          predictedDate: c1.minusDays(1),
          predictedStartLower: c1.minusDays(3),
          predictedStartUpper: c1.plusDays(1),
          actualDate: c1,
        ),
        PredictionEvaluationInput(
          id: 2,
          predictedDate: c1.plusDays(28),
          predictedStartLower: c1.plusDays(25),
          predictedStartUpper: c1.plusDays(31),
          actualDate: c2, // 93d gap derived from cyclesAsc
        ),
        PredictionEvaluationInput(
          id: 3,
          predictedDate: c3.minusDays(2),
          predictedStartLower: c3.minusDays(5),
          predictedStartUpper: c3.plusDays(1),
          actualDate: c3, // 4d gap derived from cyclesAsc
        ),
      ];

      final bt = AlgoEval.buildWalkForwardBacktest(
        cyclesAsc: cycles,
        persistedPredictions: persisted,
        engine: const StatisticalPredictionEngine(),
      );
      expect(
        bt.where((BacktestSample s) => s.actualDate == c2 || s.actualDate == c3),
        isEmpty,
      );
      final persistedKept =
          bt.where((BacktestSample s) => s.source == 'persisted').single;
      expect(persistedKept.actualDate, c1);
      expect(persistedKept.actualCycleGapDays, 28);
      expect(persistedKept.toJsonMap()['actualCycleGapDays'], 28);

      // evaluatePredictions filters using explicit actualCycleGapDays
      final evalInputs = persisted
          .map(
            (PredictionEvaluationInput p) => PredictionEvaluationInput(
              id: p.id,
              predictedDate: p.predictedDate,
              predictedStartLower: p.predictedStartLower,
              predictedStartUpper: p.predictedStartUpper,
              actualDate: p.actualDate,
              createdAt: p.createdAt,
              actualCycleGapDays: gapMap[p.actualDate],
            ),
          )
          .toList();
      final report = AlgoEval.evaluatePredictions(evalInputs);
      expect(report.totalPredictions, 3);
      expect(report.evaluated, 1);
      expect(report.mae, 1.0);
      expect(report.bias, 1.0);

      // When every evaluated row is abnormal, report returns no_evaluated_predictions
      final allAbnormal = AlgoEval.evaluatePredictions(
        evalInputs.where((PredictionEvaluationInput p) => p.id != 1).toList(),
      );
      expect(allAbnormal.hasEvaluated, isFalse);
      expect(allAbnormal.error, 'no_evaluated_predictions');

      // Duplicate periodStart resolves to 0 (<7d abnormal)
      final dupGaps = AlgoEval.resolveActualCycleGapDays(<Cycle>[
        Cycle(id: 1, periodStart: c0),
        Cycle(id: 2, periodStart: c0),
      ]);
      expect(dupGaps[c0], 0);
      expect(AlgoEval.isAbnormalCycleGap(dupGaps[c0]), isTrue);
    });

    test('BacktestSample equality and hashCode include actualCycleGapDays', () {
      final a = BacktestSample(
        predictedDate: CalendarDate(2026, 5, 1),
        actualDate: CalendarDate(2026, 5, 2),
        signedErrorDays: 1,
        source: 'persisted',
        actualCycleGapDays: 28,
      );
      final b = BacktestSample(
        predictedDate: CalendarDate(2026, 5, 1),
        actualDate: CalendarDate(2026, 5, 2),
        signedErrorDays: 1,
        source: 'persisted',
        actualCycleGapDays: 28,
      );
      final c = BacktestSample(
        predictedDate: CalendarDate(2026, 5, 1),
        actualDate: CalendarDate(2026, 5, 2),
        signedErrorDays: 1,
        source: 'persisted',
        actualCycleGapDays: 29,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a == c, isFalse);
    });
  });

  group('AL1-010: AlgoOvulation clampPastBleed and inverted dates', () {
    test('clampPastBleed=false preserves frozen 17d behavior while true prevents bleed overlap', () {
      final start = CalendarDate(2026, 3, 1);
      final pred17 = CalendarDate(2026, 3, 18);

      final legacy = AlgoOvulation.compute(
        predictedPeriodDate: pred17,
        currentPeriodStart: start,
        cycleStd: -1.5,
        predictedPeriodDays: 5,
      );
      expect(legacy.available, isTrue);
      expect(legacy.ovulationWindow!.windowStart, CalendarDate(2026, 3, 1));
      expect(legacy.ovulationWindow!.windowEnd, CalendarDate(2026, 3, 5));

      final clamped17 = AlgoOvulation.compute(
        predictedPeriodDate: pred17,
        currentPeriodStart: start,
        cycleStd: -1.5,
        predictedPeriodDays: 5,
        clampPastBleed: true,
      );
      expect(clamped17.available, isTrue);
      expect(clamped17.ovulationWindow, isNull);
      expect(clamped17.phaseSpans, isEmpty);

      // 15d cycle + 7d bleed
      final clamped15 = AlgoOvulation.compute(
        predictedPeriodDate: CalendarDate(2024, 1, 16),
        currentPeriodStart: CalendarDate(2024, 1, 1),
        currentPeriodEnd: CalendarDate(2024, 1, 7),
        cycleStd: 2.0,
        predictedPeriodDays: 7,
        clampPastBleed: true,
      );
      expect(clamped15.available, isTrue);
      expect(clamped15.ovulationWindow, isNull);
      expect(clamped15.phaseSpans, isEmpty);

      // 18d cycle + 5d bleed (ovulation == bleedEnd)
      final clamped18 = AlgoOvulation.compute(
        predictedPeriodDate: CalendarDate(2026, 3, 19),
        currentPeriodStart: start,
        currentPeriodEnd: CalendarDate(2026, 3, 5),
        cycleStd: 2.0,
        predictedPeriodDays: 5,
        clampPastBleed: true,
      );
      expect(clamped18.ovulationWindow, isNull);
      expect(clamped18.phaseSpans, isEmpty);

      // 19d cycle + 5d bleed (ovulation == bleedEnd + 1) -> clamped past bleed, invariant intact
      final clamped19 = AlgoOvulation.compute(
        predictedPeriodDate: CalendarDate(2026, 3, 20),
        currentPeriodStart: start,
        currentPeriodEnd: CalendarDate(2026, 3, 5),
        cycleStd: 2.0,
        predictedPeriodDays: 5,
        clampPastBleed: true,
      );
      expect(clamped19.ovulationWindow, isNotNull);
      expect(clamped19.ovulationWindow!.windowStart, CalendarDate(2026, 3, 6));
      expect(clamped19.ovulationWindow!.ovulationDay, CalendarDate(2026, 3, 6));
      expect(clamped19.ovulationWindow!.windowEnd, CalendarDate(2026, 3, 7));
      expect(clamped19.phaseSpans.single.phase, CyclePhase.luteal);
      expect(clamped19.phaseSpans.single.range.start, CalendarDate(2026, 3, 8));
    });

    test('predictedPeriodDate < currentPeriodStart always returns available: false', () {
      for (final clamp in <bool>[false, true]) {
        final est = AlgoOvulation.compute(
          predictedPeriodDate: CalendarDate(2023, 12, 20),
          currentPeriodStart: CalendarDate(2024, 1, 1),
          cycleStd: 2.0,
          predictedPeriodDays: 5,
          clampPastBleed: clamp,
        );
        expect(est.available, isFalse);
        expect(est.ovulationWindow, isNull);
        expect(est.phaseSpans, isEmpty);
        expect(est.predictedPeriodWindows, isEmpty);
      }
    });
  });

  group('AL1-013: Extreme CalendarDate bounds', () {
    test('0001-01-15 and 9999-12-20 never throw RangeError', () {
      const engine = StatisticalPredictionEngine();

      final lowPred = AlgoStats.predictNextPeriod(
        lastPeriodStart: CalendarDate(1, 1, 1),
        cycleLengths: const <double>[7.0],
      );
      expect(lowPred.predictedDate, CalendarDate(1, 1, 8));
      expect(lowPred.predictedStartLower, CalendarDate(1, 1, 1));

      final highPred = AlgoStats.predictNextPeriod(
        lastPeriodStart: CalendarDate(9999, 12, 20),
        cycleLengths: const <double>[28.0, 29.0, 28.0],
      );
      expect(highPred.predictedDate, CalendarDate(9999, 12, 31));
      expect(highPred.predictedStartUpper, CalendarDate(9999, 12, 31));

      final lowOv = AlgoOvulation.compute(
        predictedPeriodDate: CalendarDate(1, 1, 15),
        currentPeriodStart: CalendarDate(1, 1, 1),
        cycleStd: double.nan,
        predictedPeriodDays: 5,
        clampPastBleed: true,
      );
      expect(lowOv.available, isTrue);
      expect(lowOv.sigmaDays, 0.0);

      final highOv = AlgoOvulation.compute(
        predictedPeriodDate: CalendarDate(9999, 12, 31),
        currentPeriodStart: CalendarDate(9999, 12, 20),
        cycleStd: 2.0,
        predictedPeriodDays: 5,
        clampPastBleed: true,
      );
      expect(highOv.nextPeriodPredictedEnd, CalendarDate(9999, 12, 31));

      final lowResult = engine.predict(
        PredictionContext(
          referenceDate: CalendarDate(1, 1, 15),
          cycles: <Cycle>[
            Cycle(id: 1, periodStart: CalendarDate(1, 1, 15)),
          ],
        ),
      );
      expect(lowResult, isNotNull);

      final highResult = engine.predict(
        PredictionContext(
          referenceDate: CalendarDate(9999, 12, 20),
          cycles: <Cycle>[
            Cycle(id: 1, periodStart: CalendarDate(9999, 12, 20)),
          ],
        ),
      );
      expect(highResult, isNotNull);
      expect(highResult!.predictedDate, CalendarDate(9999, 12, 31));
    });
  });

  group('AL1-008: AlgoBayesian.onNewCycleAdded minimal safe guards', () {
    test('filters illegal/non-finite history, sanitizes non-finite params, and anchors backdated negative intervals safely', () {
      const dirtyParams = CurrentModelParams(
        cycleLengths: <double>[28.0, 29.0, 999.0, double.nan, 2.0],
        meanCycle: double.nan,
        stdCycle: double.infinity,
        nRecords: 2,
        emaCycle: double.negativeInfinity,
        priorMean: double.nan,
        priorStd: double.nan,
        priorWeight: double.infinity,
      );

      final res = AlgoBayesian.onNewCycleAdded(
        newStart: CalendarDate(2024, 6, 10),
        prevStart: CalendarDate(2024, 5, 13), // 28d legal
        currentParams: dirtyParams,
      );
      expect(res.isHardInvalid, isFalse);
      expect(res.modelParams.nRecords, 3);
      expect(res.modelParams.droppedIllegal, 0);
      expect(res.modelParams.emaCycle.isFinite, isTrue);
      expect(res.modelParams.emaCycle, closeTo(28.21, 1e-6));

      // Backdated negative interval keeps anchor at prevStart and sanitizes NaN params
      final backdated = AlgoBayesian.onNewCycleAdded(
        newStart: CalendarDate(2024, 5, 1),
        prevStart: CalendarDate(2024, 5, 10), // -9d
        currentParams: dirtyParams,
      );
      expect(backdated.isHardInvalid, isTrue);
      expect(backdated.isAnomalous, isTrue);
      expect(backdated.cycleLength, -9);
      expect(backdated.modelParams.meanCycle, AlgoConfig.priorMean);
      expect(backdated.modelParams.stdCycle, AlgoConfig.priorStd);
      expect(backdated.modelParams.emaCycle, AlgoConfig.priorMean);
      expect(backdated.modelParams.priorWeight, 1.0);
      expect(backdated.prediction.predictedDate! > CalendarDate(2024, 5, 10), isTrue);
    });
  });

  group('AL1-009: PredictionResult == / hashCode consistency', () {
    test('equal instances with reordered nested maps/lists share hashCode and work in Set/Map', () {
      final a = PredictionResult(
        predictedDate: CalendarDate(2026, 6, 1),
        windowLower: CalendarDate(2026, 5, 29),
        windowUpper: CalendarDate(2026, 6, 4),
        confidence: 0.85,
        modelVersion: AlgoConfig.modelVersionBayesian,
        modelParamsJson: '{}',
        metadata: <String, Object?>{
          'first': <String, Object?>{
            'x': 1,
            'y': <int>[2, 3],
          },
          'second': 'ok',
        },
      );
      final b = PredictionResult(
        predictedDate: CalendarDate(2026, 6, 1),
        windowLower: CalendarDate(2026, 5, 29),
        windowUpper: CalendarDate(2026, 6, 4),
        confidence: 0.85,
        modelVersion: AlgoConfig.modelVersionBayesian,
        modelParamsJson: '{}',
        metadata: <String, Object?>{
          'second': 'ok',
          'first': <String, Object?>{
            'y': <int>[2, 3],
            'x': 1,
          },
        },
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      final set = <PredictionResult>{a};
      expect(set.contains(b), isTrue);
      final map = <PredictionResult, String>{a: 'hit'};
      expect(map[b], 'hit');
    });
  });

  group('AL1-012: Non-finite prevEma guard', () {
    test('NaN and Inf prevEma do not throw in engine or AlgoStats', () {
      const engine = StatisticalPredictionEngine();
      final s0 = CalendarDate(2026, 1, 1);
      final s1 = s0.plusDays(28);
      final s2 = s1.plusDays(29);
      final cycles = <Cycle>[
        Cycle(id: 1, periodStart: s0),
        Cycle(id: 2, periodStart: s1),
        Cycle(id: 3, periodStart: s2),
      ];

      for (final badEma in <double>[
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        final res = engine.predict(
          PredictionContext(
            referenceDate: s2,
            cycles: cycles,
            statisticalState: StatisticalModelState(prevEma: badEma),
          ),
        );
        expect(res, isNotNull);
        expect(res!.confidence.isFinite, isTrue);

        final direct = AlgoStats.predictNextPeriod(
          lastPeriodStart: s2,
          cycleLengths: const <double>[28.0, 29.0],
          prevEma: badEma,
        );
        expect(direct.modelParams.emaCycle.isFinite, isTrue);
        expect(AlgoStats.emaUpdate(badEma, 28.0), 28.0);
      }
    });
  });

  group('AL1-015: EvaluationTrend exact rational comparison', () {
    test('exact 0.5 MAE delta (4/3 -> 5/6) classifies as improving and reverse as degrading', () {
      List<PredictionEvaluationInput> buildWithErrors(List<int> absErrors) {
        final base = CalendarDate(2026, 1, 1);
        return List<PredictionEvaluationInput>.generate(absErrors.length, (int i) {
          final pred = base.plusDays(i * 30);
          return PredictionEvaluationInput(
            id: i + 1,
            predictedDate: pred,
            predictedStartLower: pred.minusDays(5),
            predictedStartUpper: pred.plusDays(5),
            actualDate: pred.plusDays(absErrors[i]),
          );
        });
      }

      // Exact IEEE-754 binary64 trap: total=12, half=6, early=8/6=4/3,
      // late=5/6. In binary64, 5/6 > (4/3 - 0.5), so float comparison falsely
      // returned EvaluationTrend.stable; exact rational comparison returns improving.
      final improvingBinary64 = AlgoEval.evaluatePredictions(
        buildWithErrors(<int>[2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0]),
      );
      expect(improvingBinary64.trend, EvaluationTrend.improving);

      // Reverse: early=5/6, late=4/3 -> exact +0.5 delta -> degrading
      final degradingBinary64 = AlgoEval.evaluatePredictions(
        buildWithErrors(<int>[1, 1, 1, 1, 1, 0, 2, 2, 1, 1, 1, 1]),
      );
      expect(degradingBinary64.trend, EvaluationTrend.degrading);

      // Odd total=5 (early=2 sum=3 -> 1.5, late=3 sum=3 -> 1.0): exact -0.5 improving
      final improvingOdd = AlgoEval.evaluatePredictions(
        buildWithErrors(<int>[2, 1, 1, 1, 1]),
      );
      expect(improvingOdd.trend, EvaluationTrend.improving);

      // Odd total=5 (early=2 sum=1 -> 0.5, late=3 sum=3 -> 1.0): exact +0.5 degrading
      final degradingOdd = AlgoEval.evaluatePredictions(
        buildWithErrors(<int>[0, 1, 1, 1, 1]),
      );
      expect(degradingOdd.trend, EvaluationTrend.degrading);

      // Just under 0.5 delta (early=2/3, late=1/3 -> 1/3 < 1/2) -> stable
      final stableClose = AlgoEval.evaluatePredictions(
        buildWithErrors(<int>[1, 1, 0, 1, 0, 0]),
      );
      expect(stableClose.trend, EvaluationTrend.stable);
    });
  });

  group('AL1-016 & AL1-017: CycleStats zero periodDays, deterministic tie-break, n=2 golden contract & extraWeights guard', () {
    test('summarize ignores zero periodDays and deriveAll sorts duplicate periodStart deterministically', () {
      final d = CalendarDate(2026, 5, 1);
      final summary = CycleStatsCalculator.summarize(<Cycle>[
        Cycle(
          id: 1,
          periodStart: d,
          periodEnd: d.plusDays(4),
          periodDays: 0,
        ),
      ]);
      expect(summary.avgPeriodDays, isNull);

      final dupInput = List<Cycle>.generate(40, (int i) {
        final date = i < 20 ? CalendarDate(2026, 1, 1) : CalendarDate(2026, 2, 1);
        return Cycle(
          periodStart: date,
          periodEnd: date.plusDays((i % 5)),
          periodDays: (i % 5) + 1,
          note: 'n$i',
        );
      });
      final run1 = CycleDerivedCalculator.deriveAll(dupInput);
      final run2 = CycleDerivedCalculator.deriveAll(dupInput);
      expect(
        run1.map((Cycle c) => c.note).toList(),
        equals(run2.map((Cycle c) => c.note).toList()),
      );
      expect(run1.first.note, 'n0');
      expect(run1[19].note, 'n19');
    });

    test('n=2 preserves golden-locked cold_2 / bayesian_v1 / bayesApplied=false contract and extraWeights validates length', () {
      final core2 = AlgoStats.predictCore(const <double>[28.0, 29.0], null);
      expect(core2.n, 2);
      expect(core2.stage, 'cold_2');
      expect(core2.modelVersion, AlgoConfig.modelVersionBayesian);
      expect(core2.bayesApplied, isFalse);

      expect(
        () => AlgoStats.weightedMean(
          const <double>[28.0, 29.0, 30.0],
          3,
          extraWeights: const <double>[1.0],
        ),
        throwsArgumentError,
      );
      expect(
        () => AlgoStats.cycleStd(
          const <double>[28.0, 29.0, 30.0],
          3,
          extraWeights: const <double>[1.0],
        ),
        throwsArgumentError,
      );
    });
  });
}

final class _SpyEngine implements CyclePredictionEngine {
  bool sawFutureLeakage = false;
  bool sawFutureEnd = false;
  int lastPrefixCycleCount = 0;

  @override
  String get engineId => 'spy_v0';

  @override
  Set<FeatureRequirement> get requiredFeatures => <FeatureRequirement>{
        FeatureRequirement.cycles,
      };

  @override
  PredictionResult? predict(PredictionContext context) {
    if (context.hasFutureLeakage) {
      sawFutureLeakage = true;
    }
    for (final c in context.cycles ?? const <Cycle>[]) {
      if (c.periodEnd != null && c.periodEnd! > context.referenceDate) {
        sawFutureEnd = true;
      }
    }
    lastPrefixCycleCount = context.cycles?.length ?? 0;
    return PredictionResult(
      predictedDate: context.referenceDate.plusDays(28),
      windowLower: context.referenceDate.plusDays(25),
      windowUpper: context.referenceDate.plusDays(31),
      confidence: 0.8,
      modelVersion: 'spy_v0',
      modelParamsJson: '{}',
    );
  }

  @override
  PredictionTrace? explain(PredictionContext context) => null;
}
