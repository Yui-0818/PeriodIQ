// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/feature_requirement.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';
import 'package:periodiq/domain/algo/signal_value.dart';
import 'package:periodiq/domain/algo/statistical_prediction_engine.dart';
import 'package:periodiq/domain/entities/entities.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/domain/rules/import_model_params_validator.dart';

void main() {
  group('Domain entities', () {
    test('Cycle enforces open-period and date-order invariants', () {
      final start = CalendarDate(2026, 5, 1);
      final end = CalendarDate(2026, 5, 5);

      expect(
        () => Cycle(periodStart: start, periodEnd: null, periodDays: 0),
        throwsArgumentError,
      );
      expect(
        () => Cycle(periodStart: start, periodEnd: null, periodDays: 5),
        throwsArgumentError,
      );
      expect(
        () => Cycle(
          periodStart: start,
          periodEnd: CalendarDate(2026, 4, 30),
        ),
        throwsArgumentError,
      );

      final closed = Cycle(
        id: 1,
        periodStart: start,
        periodEnd: end,
        cycleLength: 28.0,
        periodDays: 5,
        isAnomalous: false,
        note: 'baseline',
      );
      final cleared = closed.copyWith(
        clearPeriodEnd: true,
        clearPeriodDays: true,
        clearCycleLength: true,
        clearNote: true,
      );
      expect(cleared.periodEnd, isNull);
      expect(cleared.periodDays, isNull);
      expect(cleared.cycleLength, isNull);
      expect(cleared.note, isNull);
    });

    test('DailyJournal enforces 1000 Unicode code-point limit helper', () {
      final today = CalendarDate(2026, 12, 11);
      final emoji1000 = List<String>.filled(1000, '\u{1F319}').join();
      final emoji1001 = '$emoji1000\u{1F319}';

      final ok = DailyJournal(recordDate: today, note: emoji1000);
      final over = DailyJournal(recordDate: today, note: emoji1001);

      expect(DailyJournal.maxCodePoints, 1000);
      expect(ok.codePointLength, 1000);
      expect(ok.isWithinLimit, isTrue);
      expect(over.codePointLength, 1001);
      expect(over.isWithinLimit, isFalse);
    });

    test('VaultProfile, Prediction, DailyRecord, OvulationEstimate value semantics', () {
      final profile = VaultProfile(
        nickname: 'Yui',
        birthday: CalendarDate(2000, 1, 15),
        weightKg: 52.5,
      );
      expect(profile.copyWith(clearBirthday: true).birthday, isNull);

      final prediction = Prediction(
        predictedDate: CalendarDate(2026, 6, 1),
        predictedStartLower: CalendarDate(2026, 5, 29),
        predictedStartUpper: CalendarDate(2026, 6, 4),
        confidence: 0.82,
        modelVersion: 'bayesian_v1',
        modelParamsJson: '{}',
      );
      expect(
        prediction.copyWith(actualDate: CalendarDate(2026, 6, 2), errorDays: 1).errorDays,
        1,
      );

      final daily = DailyRecord(
        recordDate: CalendarDate(2026, 5, 1),
        painPresent: true,
        painLevel: 3,
        flowLevel: 2,
        moodLevel: 6,
        moodTags: const <String>['calm', 'fatigue'],
        createdAtUtc: '2026-05-01 12:00:00',
        updatedAtUtc: '2026-05-01 12:05:00',
      );
      final painCleared = daily.copyWith(
        painPresent: false,
        clearPainLevel: true,
      );
      expect(painCleared.painPresent, isFalse);
      expect(painCleared.painLevel, isNull);
      expect(daily.moodTags, const <String>['calm', 'fatigue']);

      expect(
        () => DailyRecord(
          recordDate: CalendarDate(2026, 5, 1),
          painPresent: false,
          painLevel: 1,
          flowLevel: 2,
          moodLevel: 5,
        ),
        throwsArgumentError,
      );
      expect(
        () => DailyRecord(
          recordDate: CalendarDate(2026, 5, 1),
          painPresent: true,
          painLevel: null,
          flowLevel: 2,
          moodLevel: 5,
        ),
        throwsArgumentError,
      );
      expect(
        () => DailyRecord(
          recordDate: CalendarDate(2026, 5, 1),
          painPresent: true,
          painLevel: 0,
          flowLevel: 2,
          moodLevel: 5,
        ),
        throwsArgumentError,
      );
      expect(
        () => DailyRecord(
          recordDate: CalendarDate(2026, 5, 1),
          painPresent: false,
          flowLevel: 11,
          moodLevel: 5,
        ),
        throwsArgumentError,
      );
      expect(
        () => DailyRecord(
          recordDate: CalendarDate(2026, 5, 1),
          painPresent: false,
          flowLevel: 2,
          moodLevel: 0,
        ),
        throwsArgumentError,
      );

      final estimate = OvulationEstimate(
        available: true,
        ovulationWindow: OvulationWindow(
          ovulationDay: CalendarDate(2026, 5, 15),
          windowStart: CalendarDate(2026, 5, 10),
          windowEnd: CalendarDate(2026, 5, 16),
          sigmaDays: 2.1,
          confidence: 0.85,
        ),
        sigmaDays: 2.1,
        phaseSpans: <CyclePhaseSpan>[
          CyclePhaseSpan(
            phase: CyclePhase.follicular,
            basis: PeriodEndBasis.actual,
            range: DateRange(
              start: CalendarDate(2026, 5, 6),
              end: CalendarDate(2026, 5, 9),
            ),
          ),
          CyclePhaseSpan(
            phase: CyclePhase.luteal,
            range: DateRange(
              start: CalendarDate(2026, 5, 17),
              end: CalendarDate(2026, 5, 28),
            ),
          ),
        ],
      );
      expect(estimate.available, isTrue);
      expect(estimate.phaseSpans.length, 2);
      expect(estimate.phaseSpans.last.basis, isNull);
    });
  });

  group('AI-Ready Prediction Contract', () {
    test('FeatureRequirement built-ins and open signal/custom keys work in Sets', () {
      const bbt = FeatureRequirement.signal('bbt');
      final bbtRuntime = FeatureRequirement.signal('BBT'.toLowerCase());
      const custom = FeatureRequirement.custom('hrv_night');

      final set = <FeatureRequirement>{
        FeatureRequirement.cycles,
        FeatureRequirement.dailyRecords,
        FeatureRequirement.profile,
        FeatureRequirement.statisticalState,
        bbt,
        custom,
      };
      final addedDuplicate = set.add(bbtRuntime);

      expect(addedDuplicate, isFalse);
      expect(set.length, 6);
      expect(set.contains(const FeatureRequirement.signal('bbt')), isTrue);
      expect(set.contains(const FeatureRequirement.custom('hrv_night')), isTrue);
      expect(bbt.key, 'signal:bbt');
    });

    test('SignalValue sealed hierarchy supports exhaustive switch and TimedSignal', () {
      final signals = <TimedSignal>[
        TimedSignal(
          date: CalendarDate(2026, 5, 10),
          value: const NumericSignal(36.7, unit: 'C'),
          timestampUtcMillis: 1778371200000,
          source: 'manual',
        ),
        TimedSignal(
          date: CalendarDate(2026, 5, 10),
          value: const CategorySignal('rested'),
        ),
        TimedSignal(
          date: CalendarDate(2026, 5, 10),
          value: const FlagSignal(true),
        ),
      ];

      final labels = signals.map((TimedSignal s) {
        return switch (s.value) {
          NumericSignal(:final double value, :final String? unit) =>
            '$value$unit',
          CategorySignal(:final String label) => label,
          FlagSignal(:final bool value) => value ? 'yes' : 'no',
        };
      }).toList();

      expect(labels, <String>['36.7C', 'rested', 'yes']);
    });

    test('PredictionContext minimal construction allows all optional fields null', () {
      final ref = CalendarDate(2026, 6, 1);
      final ctx = PredictionContext(referenceDate: ref);

      expect(ctx.referenceDate, ref);
      expect(ctx.cycles, isNull);
      expect(ctx.dailyRecords, isNull);
      expect(ctx.profile, isNull);
      expect(ctx.statisticalState, isNull);
      expect(ctx.extraSignals, isNull);
      expect(ctx.hasFutureLeakage, isFalse);
      expect(ctx.asOfReferenceDate().hasFutureLeakage, isFalse);
    });

    test('PredictionContext retains backward-looking cycleLength while truncating future dates and periodEnd', () {
      final ref = CalendarDate(2026, 5, 15);

      // 1. Cycle completely in the future -> dropped
      final futureCycle = Cycle(
        id: 4,
        periodStart: CalendarDate(2026, 6, 1),
        periodEnd: CalendarDate(2026, 6, 5),
        periodDays: 5,
      );

      // 2. Cycle started on/before ref, but periodEnd > ref -> end & periodDays cleared
      final ongoingLeakCycle = Cycle(
        id: 3,
        periodStart: CalendarDate(2026, 5, 12),
        periodEnd: CalendarDate(2026, 5, 17),
        periodDays: 6,
      );

      // 3. Cycle started on/before ref with backward-looking cycleLength
      // (periodStart - prevPeriodStart), even though periodStart + 30 > ref -> retained (AL1-001)
      final backwardLengthCycle = Cycle(
        id: 2,
        periodStart: CalendarDate(2026, 4, 20),
        periodEnd: CalendarDate(2026, 4, 24),
        periodDays: 5,
        cycleLength: 30.0,
        isAnomalous: true,
      );

      // 4. Earlier cycle with backward-looking cycleLength -> preserved
      final boundaryCycle = Cycle(
        id: 1,
        periodStart: CalendarDate(2026, 4, 17),
        periodEnd: CalendarDate(2026, 4, 21),
        periodDays: 5,
        cycleLength: 28.0,
        isAnomalous: false,
      );

      final ctx = PredictionContext(
        referenceDate: ref,
        cycles: <Cycle>[
          boundaryCycle,
          backwardLengthCycle,
          ongoingLeakCycle,
          futureCycle,
        ],
        dailyRecords: <DailyRecord>[
          DailyRecord(
            recordDate: CalendarDate(2026, 5, 15),
            painPresent: false,
            flowLevel: 2,
            moodLevel: 5,
          ),
          DailyRecord(
            recordDate: CalendarDate(2026, 5, 16),
            painPresent: false,
            flowLevel: 1,
            moodLevel: 5,
          ),
        ],
        extraSignals: <String, List<TimedSignal>>{
          'bbt_celsius': <TimedSignal>[
            TimedSignal(
              date: CalendarDate(2026, 5, 15),
              value: const NumericSignal(36.5),
            ),
            TimedSignal(
              date: CalendarDate(2026, 5, 16),
              value: const NumericSignal(36.8),
            ),
          ],
          'future_only': <TimedSignal>[
            TimedSignal(
              date: CalendarDate(2026, 5, 20),
              value: const FlagSignal(true),
            ),
          ],
        },
      );

      expect(ctx.hasFutureLeakage, isTrue);

      final safe = ctx.asOfReferenceDate();
      expect(safe.hasFutureLeakage, isFalse);
      expect(safe.cycles!.length, 3);
      expect(safe.cycles![0], boundaryCycle);

      expect(safe.cycles![1].id, 2);
      expect(safe.cycles![1].cycleLength, 30.0);
      expect(safe.cycles![1].isAnomalous, isTrue);
      expect(safe.cycles![1].periodEnd, CalendarDate(2026, 4, 24));
      expect(safe.cycles![1].periodDays, 5);

      expect(safe.cycles![2].id, 3);
      expect(safe.cycles![2].periodStart, CalendarDate(2026, 5, 12));
      expect(safe.cycles![2].periodEnd, isNull);
      expect(safe.cycles![2].periodDays, isNull);

      expect(safe.dailyRecords!.length, 1);
      expect(safe.dailyRecords!.single.recordDate, CalendarDate(2026, 5, 15));

      expect(safe.extraSignals!.containsKey('bbt_celsius'), isTrue);
      expect(safe.extraSignals!['bbt_celsius']!.length, 1);
      expect(safe.extraSignals!.containsKey('future_only'), isFalse);
    });

    test('PredictionContext detects isolated future dailyRecord or extraSignal', () {
      final ref = CalendarDate(2026, 5, 15);
      final recordLeak = PredictionContext(
        referenceDate: ref,
        dailyRecords: <DailyRecord>[
          DailyRecord(
            recordDate: CalendarDate(2026, 5, 16),
            painPresent: false,
            flowLevel: 3,
            moodLevel: 5,
          ),
        ],
      );
      expect(recordLeak.hasFutureLeakage, isTrue);
      expect(recordLeak.asOfReferenceDate().hasFutureLeakage, isFalse);
      expect(recordLeak.asOfReferenceDate().dailyRecords, isEmpty);

      final signalLeak = PredictionContext(
        referenceDate: ref,
        extraSignals: <String, List<TimedSignal>>{
          'bbt': <TimedSignal>[
            TimedSignal(
              date: CalendarDate(2026, 5, 16),
              value: const NumericSignal(36.9),
            ),
          ],
        },
      );
      expect(signalLeak.hasFutureLeakage, isTrue);
      expect(signalLeak.asOfReferenceDate().hasFutureLeakage, isFalse);
      expect(signalLeak.asOfReferenceDate().extraSignals, isEmpty);

      final backwardOnly = PredictionContext(
        referenceDate: ref,
        cycles: <Cycle>[
          Cycle(
            id: 1,
            periodStart: CalendarDate(2026, 5, 10),
            cycleLength: 28.0,
            isAnomalous: false,
          ),
        ],
      );
      expect(backwardOnly.hasFutureLeakage, isFalse);
      expect(backwardOnly.asOfReferenceDate().cycles!.single.cycleLength, 28.0);
    });

    test('CyclePredictionEngine interface compiles with custom engine', () {
      final CyclePredictionEngine engine = _DummyEngine();
      final empty = engine.predict(
        PredictionContext(referenceDate: CalendarDate(2026, 5, 1)),
      );
      expect(empty, isNull);
    });

    test('v4.1 entity extensions: disruptorFlags, VaultProfile priors, WeightLog, CycleSignal, DevicePrefs', () {
      final c = Cycle(periodStart: CalendarDate(2026, 5, 1), disruptorFlags: 5);
      expect(c.disruptorFlags, 5);
      expect(c.copyWith(disruptorFlags: 0).disruptorFlags, 0);
      expect(
        () => Cycle(periodStart: CalendarDate(2026, 5, 1), disruptorFlags: -1),
        throwsArgumentError,
      );

      final derived = CycleDerivedCalculator.deriveAll(<Cycle>[
        Cycle(periodStart: CalendarDate(2026, 4, 1), disruptorFlags: 2),
        c,
      ]);
      expect(derived[0].disruptorFlags, 2);
      expect(derived[1].disruptorFlags, 5);

      const vp = VaultProfile(
        nickname: 'Luna',
        typicalCycleDays: 29.0,
        selfRegularity: 'regular',
      );
      expect(vp.typicalCycleDays, 29.0);
      expect(vp.selfRegularity, 'regular');
      expect(
        vp.copyWith(clearTypicalCycleDays: true, clearSelfRegularity: true)
            .typicalCycleDays,
        isNull,
      );
      expect(
        () => VaultProfile.validatePrior(typicalCycleDays: 10.0),
        throwsArgumentError,
      );
      expect(
        () => VaultProfile.validatePrior(selfRegularity: 'chaos'),
        throwsArgumentError,
      );

      final wl = WeightLog(
        recordedDate: CalendarDate(2026, 5, 1),
        weightKg: 55.5,
      );
      expect(wl.weightKg, 55.5);
      expect(
        () => WeightLog(recordedDate: CalendarDate(2026, 5, 1), weightKg: 20.0),
        throwsArgumentError,
      );

      final sigOk = CycleSignal(
        recordedDate: CalendarDate(2026, 5, 2),
        signalType: CycleSignal.typePpgRhr,
        valueNum: 62.0,
        sqi: 0.85,
        accepted: true,
      );
      expect(sigOk.accepted, isTrue);
      expect(
        () => CycleSignal(
          recordedDate: CalendarDate(2026, 5, 2),
          signalType: CycleSignal.typePpgRhr,
          valueNum: 62.0,
          sqi: 0.60,
          accepted: true,
        ),
        throwsArgumentError,
      );
      expect(
        () => CycleSignal(
          recordedDate: CalendarDate(2026, 5, 2),
          signalType: CycleSignal.typePpgRhr,
          valueNum: 120.0,
          sqi: 0.90,
          accepted: true,
        ),
        throwsArgumentError,
      );
      final sigRej = CycleSignal(
        recordedDate: CalendarDate(2026, 5, 2),
        signalType: CycleSignal.typePpgRhr,
        valueNum: 62.0,
        sqi: 0.60,
        accepted: false,
      );
      expect(sigRej.accepted, isFalse);

      const dp = DevicePrefs();
      expect(dp.cervicalMucusEnabled, isFalse);
      expect(dp.ppgEnabled, isFalse);
      expect(dp.lastTzOffsetMin, isNull);
      expect(dp.dismissedTzPromptCycleStart, isNull);
      final dp2 = dp.copyWith(
        cervicalMucusEnabled: true,
        lastTzOffsetMin: 480,
        dismissedTzPromptCycleStart: 'tz:abcd1234',
      );
      expect(dp2.cervicalMucusEnabled, isTrue);
      expect(dp2.lastTzOffsetMin, 480);
      expect(dp2.copyWith(clearLastTzOffsetMin: true).lastTzOffsetMin, isNull);

      expect(
        ImportModelParamsValidator.validateModelVersion(
          const <String, Object?>{'model_version': 'v2_layer12_cqr'},
          CalendarDate(2026, 5, 1),
        ),
        'v2_layer12_cqr',
      );
      expect(
        ImportModelParamsValidator.validateModelVersion(
          const <String, Object?>{'model_version': 'hybrid_mq_v2_signal_aware'},
          CalendarDate(2026, 5, 1),
        ),
        'hybrid_mq_v2_signal_aware',
      );

      final ctx = PredictionContext(
        referenceDate: CalendarDate(2026, 5, 15),
        weightLogs: <WeightLog>[
          WeightLog(recordedDate: CalendarDate(2026, 5, 15), weightKg: 55.0),
          WeightLog(recordedDate: CalendarDate(2026, 5, 16), weightKg: 56.0),
        ],
        cycleSignals: <CycleSignal>[
          CycleSignal(
            recordedDate: CalendarDate(2026, 5, 15),
            signalType: CycleSignal.typeCervicalMucus,
            valueText: 'eggwhite',
          ),
          CycleSignal(
            recordedDate: CalendarDate(2026, 5, 16),
            signalType: CycleSignal.typeCervicalMucus,
            valueText: 'dry',
          ),
        ],
      );
      expect(ctx.hasFutureLeakage, isTrue);
      final safe = ctx.asOfReferenceDate();
      expect(safe.hasFutureLeakage, isFalse);
      expect(safe.weightLogs!.length, 1);
      expect(safe.cycleSignals!.length, 1);
    });
  });
}

final class _DummyEngine implements CyclePredictionEngine {
  @override
  String get engineId => 'dummy_v0';

  @override
  Set<FeatureRequirement> get requiredFeatures => <FeatureRequirement>{
        FeatureRequirement.cycles,
      };

  @override
  PredictionResult? predict(PredictionContext context) => null;

  @override
  PredictionTrace? explain(PredictionContext context) => null;
}
