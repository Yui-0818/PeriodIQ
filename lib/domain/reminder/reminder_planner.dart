// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/prediction.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';

/// Pure-Dart offline reminder slot planner producing up to 5 privacy-neutral
/// future wall-clock trigger timestamps (`V4-D13`).
///
/// Guarantees:
/// - Returns empty immediately when `settings.enabled == false`;
/// - Suppresses prediction-derived legs (`upcoming`, `onDay`, `overdue1`,
///   `overdue3`) once an ongoing or arrived cycle covers the active prediction;
/// - Shifts `dailyFill` to tomorrow when today already has a daily record or
///   journal entry, or when today's configured hour has already elapsed;
/// - Emits strictly future timestamps sorted ascending by epoch milliseconds.
abstract final class ReminderPlanner {
  static const int _arrivalSuppressionLeadDays = 3;

  static List<NeutralReminderSlot> plan({
    required ReminderSettings settings,
    required DateTime nowLocal,
    required CalendarDate today,
    required List<Cycle> cycles,
    required Prediction? currentPrediction,
    required bool hasTodayDailyEntry,
  }) {
    if (!settings.enabled) {
      return const <NeutralReminderSlot>[];
    }

    final List<NeutralReminderSlot> slots = <NeutralReminderSlot>[];
    final int cycleHour = settings.clampedCycleNotifyHour;
    final int dailyHour = settings.clampedDailyFillHour;

    if (currentPrediction != null &&
        !_isCycleArrivedOrActive(
          today: today,
          cycles: cycles,
          prediction: currentPrediction,
        )) {
      final CalendarDate target = currentPrediction.predictedDate;

      if (settings.advanceEnabled) {
        final CalendarDate advanceDate =
            target.plusDays(-settings.clampedAdvanceDays);
        _addIfFuture(
          slots: slots,
          kind: ReminderKind.upcoming,
          date: advanceDate,
          hour: cycleHour,
          nowLocal: nowLocal,
        );
      }

      if (settings.onDayEnabled) {
        _addIfFuture(
          slots: slots,
          kind: ReminderKind.onDay,
          date: target,
          hour: cycleHour,
          nowLocal: nowLocal,
        );
      }

      if (settings.overdueEnabled) {
        _addIfFuture(
          slots: slots,
          kind: ReminderKind.overdue1,
          date: target.plusDays(1),
          hour: cycleHour,
          nowLocal: nowLocal,
        );
        _addIfFuture(
          slots: slots,
          kind: ReminderKind.overdue3,
          date: target.plusDays(3),
          hour: cycleHour,
          nowLocal: nowLocal,
        );
      }
    }

    if (settings.dailyFillEnabled) {
      final DateTime todayCandidate =
          DateTime(today.year, today.month, today.day, dailyHour, 0, 0);
      final CalendarDate dailyDate =
          (hasTodayDailyEntry || !todayCandidate.isAfter(nowLocal))
              ? today.plusDays(1)
              : today;
      _addIfFuture(
        slots: slots,
        kind: ReminderKind.dailyFill,
        date: dailyDate,
        hour: dailyHour,
        nowLocal: nowLocal,
      );
    }

    slots.sort(
      (NeutralReminderSlot a, NeutralReminderSlot b) =>
          a.triggerEpochMillis.compareTo(b.triggerEpochMillis),
    );
    return List<NeutralReminderSlot>.unmodifiable(slots);
  }

  static bool _isCycleArrivedOrActive({
    required CalendarDate today,
    required List<Cycle> cycles,
    required Prediction prediction,
  }) {
    final CalendarDate arrivalThreshold =
        prediction.predictedDate.plusDays(-_arrivalSuppressionLeadDays);
    for (final Cycle cycle in cycles) {
      // Currently open/ongoing period suppresses upcoming/overdue reminders.
      if (cycle.periodStart <= today && cycle.periodEnd == null) {
        return true;
      }
      // Today falls inside an already logged period window.
      if (cycle.periodStart <= today &&
          cycle.periodEnd != null &&
          today <= cycle.periodEnd!) {
        return true;
      }
      // A cycle already started on or near the predicted date.
      if (cycle.periodStart >= arrivalThreshold && cycle.periodStart <= today) {
        return true;
      }
    }
    return false;
  }

  static void _addIfFuture({
    required List<NeutralReminderSlot> slots,
    required ReminderKind kind,
    required CalendarDate date,
    required int hour,
    required DateTime nowLocal,
  }) {
    final DateTime trigger = DateTime(date.year, date.month, date.day, hour);
    if (trigger.isAfter(nowLocal)) {
      slots.add(
        NeutralReminderSlot(
          kind: kind,
          triggerEpochMillis: trigger.millisecondsSinceEpoch,
        ),
      );
    }
  }
}
