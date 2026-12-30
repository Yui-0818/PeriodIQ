// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/algo/algo.dart';
import 'package:periodiq/domain/entities/entities.dart';

void main() {
  group('StatisticalPredictionEngine (Patch #2 & Patch #1)', () {
    const engine = StatisticalPredictionEngine();

    test('Patch #2: returns null when cycles are null, empty, or all future', () {
      final ref = CalendarDate(2026, 5, 1);

      expect(engine.engineId, 'statistical_bayesian_v1');
      expect(
        engine.requiredFeatures,
        containsAll(<FeatureRequirement>[
          FeatureRequirement.cycles,
          FeatureRequirement.statisticalState,
        ]),
      );

      final nullCtx = PredictionContext(referenceDate: ref);
      expect(engine.predict(nullCtx), isNull);
      expect(engine.explain(nullCtx), isNull);

      final emptyCtx = PredictionContext(
        referenceDate: ref,
        cycles: const <Cycle>[],
      );
      expect(engine.predict(emptyCtx), isNull);
      expect(engine.explain(emptyCtx), isNull);

      final allFutureCtx = PredictionContext(
        referenceDate: ref,
        cycles: <Cycle>[
          Cycle(periodStart: CalendarDate(2026, 5, 2)),
        ],
      );
      expect(engine.predict(allFutureCtx), isNull);
      expect(engine.explain(allFutureCtx), isNull);
    });

    test('Patch #2: computes valid result when statisticalState is null', () {
      final s0 = CalendarDate(2026, 1, 1);
      final s1 = s0.plusDays(28);
      final s2 = s1.plusDays(29);
      final s3 = s2.plusDays(28);

      final ctx = PredictionContext(
        referenceDate: s3,
        cycles: <Cycle>[
          Cycle(
            id: 1,
            periodStart: s0,
            periodEnd: s0.plusDays(4),
            periodDays: 5,
          ),
          Cycle(
            id: 2,
            periodStart: s1,
            periodEnd: s1.plusDays(4),
            periodDays: 5,
          ),
          Cycle(
            id: 3,
            periodStart: s2,
            periodEnd: s2.plusDays(4),
            periodDays: 5,
          ),
          Cycle(
            id: 4,
            periodStart: s3,
          ),
        ],
      );

      final result = engine.predict(ctx);
      expect(result, isNotNull);
      expect(result!.modelVersion, AlgoConfig.modelVersionBayesian);
      expect(result.predictedDate > s3, isTrue);
      expect(result.windowLower <= result.predictedDate, isTrue);
      expect(result.windowUpper >= result.predictedDate, isTrue);
      expect(result.confidence, inInclusiveRange(0.3, 0.95));
      expect(result.ovulationWindow, isNotNull);
      expect(result.ovulationEstimate, isNotNull);
      expect(result.ovulationEstimate!.predictedPeriodDays, 5);
      expect(result.trace, isNotNull);
      expect(result.trace!.n, 3);

      final decodedParams =
          jsonDecode(result.modelParamsJson) as Map<String, Object?>;
      expect(decodedParams['n_records'], 3);
      expect(decodedParams['bayes_applied'], isTrue);
    });

    test('Patch #1 E2E: future cycles & leaked lengths do not alter prediction, while backward DB intervals are preserved', () {
      final s0 = CalendarDate(2026, 1, 1);
      final s1 = s0.plusDays(28);
      final s2 = s1.plusDays(30); // referenceDate == s2
      final s3Future = s2.plusDays(40);

      final cleanCtx = PredictionContext(
        referenceDate: s2,
        cycles: <Cycle>[
          Cycle(id: 1, periodStart: s0, periodEnd: s0.plusDays(4), periodDays: 5),
          Cycle(id: 2, periodStart: s1, periodEnd: s1.plusDays(3), periodDays: 4),
          Cycle(id: 3, periodStart: s2),
        ],
      );

      // Leaked context: s2 has periodEnd after s2 AND a completely future cycle s3Future.
      // Backward-looking cycleLength on s2 (<= referenceDate) is retained by
      // asOfReferenceDate() (AL1-001) and deterministically recomputed to 30.0
      // by CycleDerivedCalculator.deriveAll.
      final leakedCtx = PredictionContext(
        referenceDate: s2,
        cycles: <Cycle>[
          Cycle(
            id: 1,
            periodStart: s0,
            periodEnd: s0.plusDays(4),
            periodDays: 5,
            cycleLength: 28.0,
          ),
          Cycle(
            id: 2,
            periodStart: s1,
            periodEnd: s1.plusDays(3),
            periodDays: 4,
            cycleLength: 30.0,
          ),
          Cycle(
            id: 3,
            periodStart: s2,
            periodEnd: s2.plusDays(4), // leaks past s2!
            periodDays: 5,
            cycleLength: 30.0,
          ),
          Cycle(
            id: 4,
            periodStart: s3Future,
            periodEnd: s3Future.plusDays(4),
            periodDays: 5,
            cycleLength: 40.0,
          ),
        ],
      );

      expect(leakedCtx.hasFutureLeakage, isTrue);

      final backwardOnlyCtx = PredictionContext(
        referenceDate: s2,
        cycles: <Cycle>[
          Cycle(
            id: 1,
            periodStart: s0,
            periodEnd: s0.plusDays(4),
            periodDays: 5,
            cycleLength: null,
          ),
          Cycle(
            id: 2,
            periodStart: s1,
            periodEnd: s1.plusDays(3),
            periodDays: 4,
            cycleLength: 28.0,
          ),
          Cycle(
            id: 3,
            periodStart: s2,
            cycleLength: 30.0, // realized at s2 even though s2 + 30 > s2
          ),
        ],
      );
      expect(backwardOnlyCtx.hasFutureLeakage, isFalse);
      expect(
        backwardOnlyCtx.asOfReferenceDate().cycles!.last.cycleLength,
        30.0,
      );

      final cleanPred = engine.predict(cleanCtx)!;
      final leakedPred = engine.predict(leakedCtx)!;

      expect(leakedPred, cleanPred);
      // Both [28.0, 30.0] intervals between s0->s1->s2 are retained!
      expect(cleanPred.trace!.n, 2);
      expect(
        cleanPred.ovulationEstimate!.predictedPeriodDays,
        4,
      ); // median([5.0, 4.0]) == 4.5 -> roundHalfEven(4.5) == 4
    });
  });

  group('Strategy decoupling with custom CyclePredictionEngine', () {
    test('consumer interacts via CyclePredictionEngine without referencing StatisticalPredictionEngine', () {
      final CyclePredictionEngine bbtEngine = _BbtMockEngine();
      expect(
        bbtEngine.requiredFeatures,
        contains(const FeatureRequirement.signal('bbt_celsius')),
      );

      final ref = CalendarDate(2026, 6, 15);
      final noSignal = bbtEngine.predict(PredictionContext(referenceDate: ref));
      expect(noSignal, isNull);

      final withSignal = bbtEngine.predict(
        PredictionContext(
          referenceDate: ref,
          extraSignals: <String, List<TimedSignal>>{
            'bbt_celsius': <TimedSignal>[
              TimedSignal(
                date: CalendarDate(2026, 6, 15),
                value: const NumericSignal(36.75, unit: 'C'),
              ),
            ],
          },
        ),
      );
      expect(withSignal, isNotNull);
      expect(withSignal!.modelVersion, 'mock_bbt_v1');
      expect(withSignal.predictedDate, CalendarDate(2026, 6, 29));
      expect(withSignal.metadata['bbt_used'], isTrue);
    });
  });

  group('V4-I03 invariants: CycleDerivedCalculator & CycleStatsCalculator', () {
    test('enforces 6/7/90/91 legality bounds, deviation > 14 vs == 14, and open periodDays == null', () {
      final d0 = CalendarDate(2026, 1, 1);
      final d1 = d0.plusDays(6); // hard invalid (< 7) -> null, anomalous
      final d2 = d1.plusDays(7); // legal lower bound (7) -> 7.0
      final d3 = d2.plusDays(90); // legal upper bound (90) -> 90.0 (first 2 legal: [7, 90], median=48.5)
      final d4 = d3.plusDays(91); // hard invalid (> 90) -> null, anomalous

      final derived = CycleDerivedCalculator.deriveAll(<Cycle>[
        Cycle(id: 1, periodStart: d0, periodEnd: d0.plusDays(4)),
        Cycle(id: 2, periodStart: d1, periodEnd: d1.plusDays(3)),
        Cycle(id: 3, periodStart: d2, periodEnd: d2.plusDays(4)),
        Cycle(id: 4, periodStart: d3, periodEnd: d3.plusDays(5)),
        Cycle(id: 5, periodStart: d4), // open cycle!
      ]);

      expect(derived[0].periodDays, 5);
      expect(derived[0].cycleLength, isNull);
      expect(derived[0].isAnomalous, isFalse);

      expect(derived[1].cycleLength, isNull);
      expect(derived[1].isAnomalous, isTrue);

      expect(derived[2].cycleLength, 7.0);
      expect(derived[2].isAnomalous, isFalse);

      expect(derived[3].cycleLength, 90.0);
      expect(derived[3].isAnomalous, isFalse); // prevLegal has only 1 element [7.0] (< 2)
      expect(derived[4].periodDays, isNull);
      expect(derived[4].cycleLength, isNull);
      expect(derived[4].isAnomalous, isTrue);
    });

    test('deviation == 14 is normal while deviation > 14 marks anomalous keeping legal length', () {
      final c0 = CalendarDate(2026, 1, 1);
      final c1 = c0.plusDays(28);
      final c2 = c1.plusDays(28); // median of [28, 28] is 28
      final c3 = c2.plusDays(42); // 42 - 28 == 14 (NOT > 14 -> normal)
      final c4 = c3.plusDays(43); // median of [28, 28, 42] is 28; |43 - 28| == 15 > 14 -> anomalous!

      final derived = CycleDerivedCalculator.deriveAll(<Cycle>[
        Cycle(periodStart: c0),
        Cycle(periodStart: c1),
        Cycle(periodStart: c2),
        Cycle(periodStart: c3),
        Cycle(periodStart: c4),
      ]);

      expect(derived[3].cycleLength, 42.0);
      expect(derived[3].isAnomalous, isFalse);

      expect(derived[4].cycleLength, 43.0);
      expect(derived[4].isAnomalous, isTrue);
    });

    test('CycleStatsCalculator computes averages excluding open cycles and recovers from anomalyAlert', () {
      expect(
        CycleStatsCalculator.summarize(const <Cycle>[]).status,
        CycleTrackingStatus.empty,
      );

      final base = CalendarDate(2026, 1, 1);
      List<Cycle> makeCycles(List<bool> anomalyFlags, {bool lastOpen = false}) {
        return List<Cycle>.generate(anomalyFlags.length, (int i) {
          final start = base.plusDays(i * 28);
          final isOpen = lastOpen && i == anomalyFlags.length - 1;
          return Cycle(
            id: i + 1,
            periodStart: start,
            periodEnd: isOpen ? null : start.plusDays(4),
            periodDays: isOpen ? null : 5,
            cycleLength: i == 0 ? null : 28.0,
            isAnomalous: anomalyFlags[i],
          );
        });
      }

      // 2 records -> cold
      expect(
        CycleStatsCalculator.summarize(makeCycles(<bool>[false, false])).status,
        CycleTrackingStatus.cold,
      );
      // 3 records -> warming
      expect(
        CycleStatsCalculator.summarize(makeCycles(<bool>[false, false, false])).status,
        CycleTrackingStatus.warming,
      );
      // 6 records -> stable
      expect(
        CycleStatsCalculator.summarize(List<bool>.filled(6, false).let(makeCycles)).status,
        CycleTrackingStatus.stable,
      );
      // 11 records -> mature
      expect(
        CycleStatsCalculator.summarize(List<bool>.filled(11, false).let(makeCycles)).status,
        CycleTrackingStatus.mature,
      );

      // Recent 3 anomalous -> anomalyAlert
      final alertCycles = makeCycles(
        <bool>[false, false, true, true, true],
        lastOpen: true,
      );
      final alertSummary = CycleStatsCalculator.summarize(alertCycles);
      expect(alertSummary.status, CycleTrackingStatus.anomalyAlert);
      expect(alertSummary.recentAnomalousCount, 3);
      expect(alertSummary.avgPeriodDays, 5.0); // open cycle never counted as 0

      // Adding one normal cycle drops recent 3 anomalous count from 3 to 2 -> recovers to stable (6 records)
      final recoveredCycles = makeCycles(
        <bool>[false, false, true, true, true, false],
      );
      final recoveredSummary = CycleStatsCalculator.summarize(recoveredCycles);
      expect(recoveredSummary.status, CycleTrackingStatus.stable);
      expect(recoveredSummary.recentAnomalousCount, 2);
      expect(recoveredSummary.anomalousCount, 3);
    });
  });

  group('AlgoConfig & AlgoEval sanity', () {
    test('AlgoConfig lookups return exact constants and reject unknown keys', () {
      expect(AlgoConfig.number('PRIOR_MEAN'), 28.0);
      expect(AlgoConfig.intValue('OVULATION_PRE_DAYS'), 5);
      expect(AlgoConfig.intValue('OVULATION_POST_DAYS'), 1);
      expect(AlgoConfig.text('MODEL_VERSION_BAYESIAN'), 'bayesian_v1');
      expect(() => AlgoConfig.text('API_PREFIX'), throwsArgumentError);
    });

    test('AlgoEval handles empty evaluated set cleanly', () {
      final report = AlgoEval.evaluatePredictions(<PredictionEvaluationInput>[
        PredictionEvaluationInput(
          predictedDate: CalendarDate(2026, 5, 1),
          predictedStartLower: CalendarDate(2026, 4, 28),
          predictedStartUpper: CalendarDate(2026, 5, 4),
        ),
      ]);
      expect(report.hasEvaluated, isFalse);
      expect(report.toJsonMap(), <String, Object?>{
        'error': 'no_evaluated_predictions',
      });
    });
  });

  group('AlgoEval.buildWalkForwardBacktest', () {
    const engine = StatisticalPredictionEngine();

    List<Cycle> buildCyclesFromStarts(List<CalendarDate> starts) =>
        List<Cycle>.generate(
          starts.length,
          (int i) => Cycle(
            id: i + 1,
            periodStart: starts[i],
            periodEnd: starts[i].plusDays(4),
            periodDays: 5,
          ),
        );

    test('7 complete cycles (8 starts) + 1 persisted row covering last start yields 6 unique samples (1 persisted + 5 replay)', () {
      final base = CalendarDate(2026, 1, 1);
      final starts = List<CalendarDate>.generate(
        8,
        (int i) => base.plusDays(i * 28),
      );
      final cycles = buildCyclesFromStarts(starts);
      final lastStart = starts.last;
      final persisted = <PredictionEvaluationInput>[
        PredictionEvaluationInput(
          id: 99,
          predictedDate: lastStart.minusDays(2), // actual is 2 days later -> +2
          predictedStartLower: lastStart.minusDays(4),
          predictedStartUpper: lastStart,
          actualDate: lastStart,
        ),
      ];

      final samples = AlgoEval.buildWalkForwardBacktest(
        cyclesAsc: cycles,
        persistedPredictions: persisted,
        engine: engine,
      );

      expect(samples.length, 6);
      expect(samples.where((BacktestSample s) => s.source == 'persisted').length, 1);
      expect(samples.where((BacktestSample s) => s.source == 'replay').length, 5);
      expect(samples.map((BacktestSample s) => s.actualDate).toSet().length, 6);
      expect(samples.last.actualDate, lastStart);
      expect(samples.last.source, 'persisted');
      expect(samples.last.signedErrorDays, 2);

      // AlgoEval.evaluatePredictions remains untouched on the persisted row.
      final report = AlgoEval.evaluatePredictions(persisted);
      expect(report.evaluated, 1);
      expect(report.bias, 2.0);
      expect(report.bias, samples.last.signedErrorDays.toDouble());
    });

    test('0 persisted rows (e.g. CSV import) replays all 6 valid transitions', () {
      final base = CalendarDate(2026, 1, 1);
      final starts = List<CalendarDate>.generate(
        8,
        (int i) => base.plusDays(i * 28),
      );
      // Pass reversed order to verify non-mutating sorting.
      final unsorted = starts.reversed.toList();
      final cycles = buildCyclesFromStarts(unsorted);
      final firstIdBefore = cycles.first.id;

      final samples = AlgoEval.buildWalkForwardBacktest(
        cyclesAsc: cycles,
        persistedPredictions: const <PredictionEvaluationInput>[],
        engine: engine,
      );

      expect(cycles.first.id, firstIdBefore);
      expect(samples.length, 6);
      expect(samples.every((BacktestSample s) => s.source == 'replay'), isTrue);
      for (var i = 1; i < samples.length; i++) {
        expect(samples[i].actualDate >= samples[i - 1].actualDate, isTrue);
      }
      expect(samples.first.toJsonMap().keys, containsAll(<String>[
        'predictedDate',
        'actualDate',
        'signedErrorDays',
        'source',
      ]));
    });

    test('skips anomalous gaps (>90d or <7d) and prefixes without legal intervals', () {
      final c0 = CalendarDate(2025, 1, 1);
      final c1 = c0.plusDays(28); // legal 28
      final c2 = c1.plusDays(28); // legal 28 (replayed)
      final c3 = c2.plusDays(120); // >90d -> skipped
      final c4 = c3.plusDays(5); // <7d -> skipped
      final c5 = c4.plusDays(29); // legal 29 (replayed)

      final samples = AlgoEval.buildWalkForwardBacktest(
        cyclesAsc: buildCyclesFromStarts(<CalendarDate>[c0, c1, c2, c3, c4, c5]),
        persistedPredictions: const <PredictionEvaluationInput>[],
        engine: engine,
      );
      expect(samples.map((BacktestSample s) => s.actualDate).toList(), <CalendarDate>[c2, c5]);

      // Leading anomalous gap -> no legal interval in prefix [p0, p1] -> p2 skipped too
      final p0 = CalendarDate(2025, 1, 1);
      final p1 = p0.plusDays(100); // >90d
      final p2 = p1.plusDays(28); // prefix has 0 legal lengths -> skipped
      final p3 = p2.plusDays(28); // prefix has 1 legal length [28] -> replayed
      final leadAnom = AlgoEval.buildWalkForwardBacktest(
        cyclesAsc: buildCyclesFromStarts(<CalendarDate>[p0, p1, p2, p3]),
        persistedPredictions: const <PredictionEvaluationInput>[],
        engine: engine,
      );
      expect(leadAnom.map((BacktestSample s) => s.actualDate).toList(), <CalendarDate>[p3]);
    });

    test('signedErrorDays follows actual - predicted and matches AlgoEval.bias sign', () {
      final s0 = CalendarDate(2026, 1, 1);
      final s1 = s0.plusDays(28);
      final s2 = s1.plusDays(25); // actual earlier than ~28d prediction -> negative
      final s3 = s2.plusDays(33); // actual later than ~27d prediction -> positive

      final replay = AlgoEval.buildWalkForwardBacktest(
        cyclesAsc: buildCyclesFromStarts(<CalendarDate>[s0, s1, s2, s3]),
        persistedPredictions: const <PredictionEvaluationInput>[],
        engine: engine,
      );
      expect(replay.length, 2);
      expect(replay[0].actualDate, s2);
      expect(replay[0].signedErrorDays, lessThan(0));
      expect(replay[1].actualDate, s3);
      expect(replay[1].signedErrorDays, greaterThan(0));

      final earlierPred = PredictionEvaluationInput(
        predictedDate: CalendarDate(2026, 5, 10),
        predictedStartLower: CalendarDate(2026, 5, 7),
        predictedStartUpper: CalendarDate(2026, 5, 13),
        actualDate: CalendarDate(2026, 5, 7), // -3
      );
      final laterPred = PredictionEvaluationInput(
        predictedDate: CalendarDate(2026, 6, 10),
        predictedStartLower: CalendarDate(2026, 6, 7),
        predictedStartUpper: CalendarDate(2026, 6, 13),
        actualDate: CalendarDate(2026, 6, 15), // +5
      );
      final persistedSamples = AlgoEval.buildWalkForwardBacktest(
        cyclesAsc: const <Cycle>[],
        persistedPredictions: <PredictionEvaluationInput>[earlierPred, laterPred],
        engine: engine,
      );
      final report = AlgoEval.evaluatePredictions(
        <PredictionEvaluationInput>[earlierPred, laterPred],
      );
      expect(persistedSamples[0].signedErrorDays, -3);
      expect(persistedSamples[1].signedErrorDays, 5);
      final avgSigned = (persistedSamples[0].signedErrorDays +
              persistedSamples[1].signedErrorDays) /
          2.0;
      expect(avgSigned, report.bias);
    });
  });
}

extension<T> on T {
  R let<R>(R Function(T) fn) => fn(this);
}

final class _BbtMockEngine implements CyclePredictionEngine {
  @override
  String get engineId => 'mock_bbt_v1';

  @override
  Set<FeatureRequirement> get requiredFeatures => <FeatureRequirement>{
        const FeatureRequirement.signal('bbt_celsius'),
      };

  @override
  PredictionResult? predict(PredictionContext context) {
    final safe = context.asOfReferenceDate();
    final bbt = safe.extraSignals?['bbt_celsius'];
    if (bbt == null || bbt.isEmpty) {
      return null;
    }
    return PredictionResult(
      predictedDate: safe.referenceDate.plusDays(14),
      windowLower: safe.referenceDate.plusDays(12),
      windowUpper: safe.referenceDate.plusDays(16),
      confidence: 0.9,
      modelVersion: 'mock_bbt_v1',
      modelParamsJson: '{}',
      metadata: const <String, Object?>{'bbt_used': true},
    );
  }

  @override
  PredictionTrace? explain(PredictionContext context) => null;
}
