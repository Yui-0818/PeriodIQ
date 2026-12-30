// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/prediction.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/domain/reminder/reminder_planner.dart';

void main() {
  Prediction makePrediction(CalendarDate predicted) {
    return Prediction(
      id: 1,
      predictedDate: predicted,
      predictedStartLower: predicted.plusDays(-1),
      predictedStartUpper: predicted.plusDays(1),
      confidence: 0.85,
      modelVersion: 'v4-stat',
      modelParamsJson: '{}',
    );
  }

  group('ReminderPlanner (pure Dart 5-leg neutral scheduling)', () {
    test('returns empty list when master toggle is disabled', () {
      final List<NeutralReminderSlot> slots = ReminderPlanner.plan(
        settings: const ReminderSettings(enabled: false, dailyFillEnabled: true),
        nowLocal: DateTime(2026, 4, 10, 8, 0),
        today: CalendarDate(2026, 4, 10),
        cycles: <Cycle>[
          Cycle(
            id: 1,
            periodStart: CalendarDate(2026, 3, 15),
            periodEnd: CalendarDate(2026, 3, 19),
          ),
        ],
        currentPrediction: makePrediction(CalendarDate(2026, 4, 15)),
        hasTodayDailyEntry: false,
      );
      expect(slots, isEmpty);
    });

    test('schedules all 5 legs ascending when enabled and prediction is future',
        () {
      final List<NeutralReminderSlot> slots = ReminderPlanner.plan(
        settings: const ReminderSettings(
          enabled: true,
          advanceEnabled: true,
          advanceDays: 2,
          onDayEnabled: true,
          overdueEnabled: true,
          dailyFillEnabled: true,
          cycleNotifyHour: 9,
          dailyFillHour: 21,
        ),
        nowLocal: DateTime(2026, 4, 10, 8, 0),
        today: CalendarDate(2026, 4, 10),
        cycles: <Cycle>[
          Cycle(
            id: 1,
            periodStart: CalendarDate(2026, 3, 15),
            periodEnd: CalendarDate(2026, 3, 19),
          ),
        ],
        currentPrediction: makePrediction(CalendarDate(2026, 4, 15)),
        hasTodayDailyEntry: false,
      );

      expect(slots.length, equals(5));
      expect(
        slots.map((NeutralReminderSlot s) => s.kind).toList(),
        equals(<ReminderKind>[
          ReminderKind.dailyFill,
          ReminderKind.upcoming,
          ReminderKind.onDay,
          ReminderKind.overdue1,
          ReminderKind.overdue3,
        ]),
      );
      expect(
        slots[0].triggerEpochMillis,
        equals(DateTime(2026, 4, 10, 21, 0).millisecondsSinceEpoch),
      );
      expect(
        slots[1].triggerEpochMillis,
        equals(DateTime(2026, 4, 13, 9, 0).millisecondsSinceEpoch),
      );
      expect(
        slots[2].triggerEpochMillis,
        equals(DateTime(2026, 4, 15, 9, 0).millisecondsSinceEpoch),
      );
      expect(
        slots[3].triggerEpochMillis,
        equals(DateTime(2026, 4, 16, 9, 0).millisecondsSinceEpoch),
      );
      expect(
        slots[4].triggerEpochMillis,
        equals(DateTime(2026, 4, 18, 9, 0).millisecondsSinceEpoch),
      );
    });

    test('suppresses cycle legs when ongoing cycle already started', () {
      final List<NeutralReminderSlot> slots = ReminderPlanner.plan(
        settings: const ReminderSettings(
          enabled: true,
          dailyFillEnabled: true,
        ),
        nowLocal: DateTime(2026, 4, 14, 8, 0),
        today: CalendarDate(2026, 4, 14),
        cycles: <Cycle>[
          Cycle(
            id: 2,
            periodStart: CalendarDate(2026, 4, 14),
            periodEnd: null,
          ),
        ],
        currentPrediction: makePrediction(CalendarDate(2026, 4, 15)),
        hasTodayDailyEntry: false,
      );

      expect(slots.length, equals(1));
      expect(slots.single.kind, equals(ReminderKind.dailyFill));
    });

    test('shifts dailyFill to tomorrow when today already has an entry or hour passed',
        () {
      final List<NeutralReminderSlot> afterEntry = ReminderPlanner.plan(
        settings: const ReminderSettings(
          enabled: true,
          advanceEnabled: false,
          onDayEnabled: false,
          overdueEnabled: false,
          dailyFillEnabled: true,
          dailyFillHour: 21,
        ),
        nowLocal: DateTime(2026, 4, 10, 12, 0),
        today: CalendarDate(2026, 4, 10),
        cycles: const <Cycle>[],
        currentPrediction: null,
        hasTodayDailyEntry: true,
      );
      expect(afterEntry.length, equals(1));
      expect(
        afterEntry.single.triggerEpochMillis,
        equals(DateTime(2026, 4, 11, 21, 0).millisecondsSinceEpoch),
      );

      final List<NeutralReminderSlot> afterHour = ReminderPlanner.plan(
        settings: const ReminderSettings(
          enabled: true,
          advanceEnabled: false,
          onDayEnabled: false,
          overdueEnabled: false,
          dailyFillEnabled: true,
          dailyFillHour: 21,
        ),
        nowLocal: DateTime(2026, 4, 10, 21, 0),
        today: CalendarDate(2026, 4, 10),
        cycles: const <Cycle>[],
        currentPrediction: null,
        hasTodayDailyEntry: false,
      );
      expect(afterHour.length, equals(1));
      expect(
        afterHour.single.triggerEpochMillis,
        equals(DateTime(2026, 4, 11, 21, 0).millisecondsSinceEpoch),
      );
    });

    test('neutral notification copy and wire payloads contain zero sensitive terms',
        () {
      final RegExp sensitivePattern = RegExp(
        r'经期|生理期|月经|大姨妈|排卵|安全期|易孕期|period\b|menstrua|ovulat|fertile|período|menstruación|ovulación',
        caseSensitive: false,
      );

      for (final String locale in const <String>['zh-CN', 'en', 'es']) {
        for (final ReminderKind kind in ReminderKind.values) {
          final NeutralReminderCopy copy =
              NeutralReminderCopy.forLocale(locale, kind);
          expect(copy.title, equals('PeriodIQ'));
          expect(copy.body.trim(), isNotEmpty);
          expect(
            sensitivePattern.hasMatch(copy.body),
            isFalse,
            reason: 'Sensitive term leaked in ($locale, $kind): ${copy.body}',
          );

          final NeutralReminderCopy neutral =
              NeutralReminderCopy.forLocale(locale, kind, neutralTitle: true);
          expect(neutral.title.toLowerCase(), isNot(contains('period')));
          expect(neutral.title.trim(), isNotEmpty);

          final Map<String, Object?> wire = NeutralReminderSlot(
            kind: kind,
            triggerEpochMillis: 1700000000000,
          ).toWireMap();
          expect(
            sensitivePattern.hasMatch(wire.toString()),
            isFalse,
            reason: 'Sensitive term leaked in wire map: $wire',
          );
        }
      }
    });

    test('handles stale today across midnight without silently dropping dailyFill (BKR-017)',
        () {
      final List<NeutralReminderSlot> slots = ReminderPlanner.plan(
        settings: const ReminderSettings(
          enabled: true,
          advanceEnabled: false,
          onDayEnabled: false,
          overdueEnabled: false,
          dailyFillEnabled: true,
          dailyFillHour: 21,
        ),
        nowLocal: DateTime(2026, 4, 11, 8, 0),
        today: CalendarDate(2026, 4, 10), // Stale yesterday
        cycles: const <Cycle>[],
        currentPrediction: null,
        hasTodayDailyEntry: true, // Yesterday's entry must not suppress today
      );
      expect(slots.length, equals(1));
      expect(
        slots.single.triggerEpochMillis,
        equals(DateTime(2026, 4, 11, 21, 0).millisecondsSinceEpoch),
      );
    });
  });
}
