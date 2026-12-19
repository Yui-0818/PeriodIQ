// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';

/// Inclusive calendar date span `[start, end]`.
final class DateRange {
  final CalendarDate start;
  final CalendarDate end;

  const DateRange({
    required this.start,
    required this.end,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DateRange && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'DateRange($start..$end)';
}

/// Non-bleeding cycle phase segments derived around an ovulation estimate.
enum CyclePhase {
  follicular,
  luteal,
}

/// Basis of the end date used to bound the follicular phase.
enum PeriodEndBasis {
  actual,
  predicted,
}

/// A labeled calendar span for a non-ovulation cycle phase.
final class CyclePhaseSpan {
  final CyclePhase phase;
  final PeriodEndBasis? basis;
  final DateRange range;

  const CyclePhaseSpan({
    required this.phase,
    this.basis,
    required this.range,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CyclePhaseSpan &&
          phase == other.phase &&
          basis == other.basis &&
          range == other.range;

  @override
  int get hashCode => Object.hash(phase, basis, range);

  @override
  String toString() =>
      'CyclePhaseSpan(phase: $phase, basis: $basis, range: $range)';
}

/// Statistical ovulation window estimate (calendar-rule span and uncertainty).
final class OvulationWindow {
  final CalendarDate ovulationDay;
  final CalendarDate windowStart;
  final CalendarDate windowEnd;
  final double sigmaDays;
  final double? confidence;

  const OvulationWindow({
    required this.ovulationDay,
    required this.windowStart,
    required this.windowEnd,
    required this.sigmaDays,
    this.confidence,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OvulationWindow &&
          ovulationDay == other.ovulationDay &&
          windowStart == other.windowStart &&
          windowEnd == other.windowEnd &&
          sigmaDays == other.sigmaDays &&
          confidence == other.confidence;

  @override
  int get hashCode => Object.hash(
        ovulationDay,
        windowStart,
        windowEnd,
        sigmaDays,
        confidence,
      );

  @override
  String toString() =>
      'OvulationWindow(ovulationDay: $ovulationDay, '
      'window: [$windowStart..$windowEnd], '
      'sigmaDays: $sigmaDays, confidence: $confidence)';
}

/// Complete calendar-rule ovulation and cycle phase estimate for UI/domain use.
final class OvulationEstimate {
  final bool available;
  final OvulationWindow? ovulationWindow;
  final double sigmaDays;
  final List<CyclePhaseSpan> phaseSpans;
  final int? predictedPeriodDays;
  final CalendarDate? currentPeriodPredictedEnd;
  final CalendarDate? nextPeriodPredictedEnd;
  final List<DateRange> predictedPeriodWindows;
  final String basis;

  const OvulationEstimate({
    required this.available,
    this.ovulationWindow,
    required this.sigmaDays,
    this.phaseSpans = const <CyclePhaseSpan>[],
    this.predictedPeriodDays,
    this.currentPeriodPredictedEnd,
    this.nextPeriodPredictedEnd,
    this.predictedPeriodWindows = const <DateRange>[],
    this.basis = 'calendar_rule',
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OvulationEstimate &&
          available == other.available &&
          ovulationWindow == other.ovulationWindow &&
          sigmaDays == other.sigmaDays &&
          _listEquals(phaseSpans, other.phaseSpans) &&
          predictedPeriodDays == other.predictedPeriodDays &&
          currentPeriodPredictedEnd == other.currentPeriodPredictedEnd &&
          nextPeriodPredictedEnd == other.nextPeriodPredictedEnd &&
          _listEquals(predictedPeriodWindows, other.predictedPeriodWindows) &&
          basis == other.basis;

  @override
  int get hashCode => Object.hash(
        available,
        ovulationWindow,
        sigmaDays,
        Object.hashAll(phaseSpans),
        predictedPeriodDays,
        currentPeriodPredictedEnd,
        nextPeriodPredictedEnd,
        Object.hashAll(predictedPeriodWindows),
        basis,
      );

  @override
  String toString() =>
      'OvulationEstimate(available: $available, '
      'ovulationWindow: $ovulationWindow, sigmaDays: $sigmaDays, '
      'phaseSpans: $phaseSpans, predictedPeriodDays: $predictedPeriodDays, '
      'basis: $basis)';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
