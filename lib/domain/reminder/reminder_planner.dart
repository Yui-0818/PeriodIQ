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

    final CalendarDate nowLocalDate =
        CalendarDate(nowLocal.year, nowLocal.month, nowLocal.day);
    // Avoid silently dropping `dailyFill` when `today` lags behind `nowLocal`
    // across a midnight rollover (`BKR-017`).
    final CalendarDate effectiveToday =
        nowLocalDate > today ? nowLocalDate : today;
    final bool effectiveHasTodayEntry =
        effectiveToday == today ? hasTodayDailyEntry : false;

    final List<NeutralReminderSlot> slots = <NeutralReminderSlot>[];
    final int cycleHour = settings.clampedCycleNotifyHour;
    final int dailyHour = settings.clampedDailyFillHour;

    if (currentPrediction != null &&
        !_isCycleArrivedOrActive(
          today: effectiveToday,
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
          _resolveLocalWallClock(effectiveToday, dailyHour);
      final CalendarDate dailyDate =
          (effectiveHasTodayEntry || !todayCandidate.isAfter(nowLocal))
              ? effectiveToday.plusDays(1)
              : effectiveToday;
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

  /// Resolves a local wall-clock instant deterministically across DST gaps and
  /// folds (`BKR-017`). If `DateTime(y, m, d, hour)` falls inside a DST
  /// spring-forward gap and shifts away from [hour], steps forward to the
  /// first valid instant at or after the gap (never backward into `hour - 1`).
  static DateTime _resolveLocalWallClock(CalendarDate date, int hour) {
    final DateTime candidate = DateTime(date.year, date.month, date.day, hour);
    if (candidate.year == date.year &&
        candidate.month == date.month &&
        candidate.day == date.day &&
        candidate.hour == hour) {
      return candidate;
    }
    // Spring-forward gap: advance past the skipped hour deterministically.
    final DateTime nextHour =
        DateTime(date.year, date.month, date.day, hour + 1);
    if (nextHour.isAfter(candidate)) {
      return nextHour;
    }
    return candidate;
  }

  static bool _isCycleArrivedOrActive({
    required CalendarDate today,
    required List<Cycle> cycles,
    required Prediction prediction,
  }) {
    final CalendarDate arrivalThreshold =
        prediction.predictedDate.plusDays(-_arrivalSuppressionLeadDays);
    for (final Cycle cycle in cycles) {
      final bool isLatest =
          !cycles.any((Cycle other) => other.periodStart > cycle.periodStart);
      // Only the chronologically latest open/ongoing period suppresses
      // upcoming/overdue reminders; historical non-latest open rows occupy
      // only their periodStart (`V4-I03`).
      if (isLatest && cycle.periodStart <= today && cycle.periodEnd == null) {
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
    final DateTime trigger = _resolveLocalWallClock(date, hour);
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
