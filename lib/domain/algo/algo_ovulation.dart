// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:periodiq/domain/entities/ovulation_window.dart';

/// Pure-Dart 1:1 port of the calendar-rule ovulation window estimator.
abstract final class AlgoOvulation {
  static final CalendarDate _minDate = CalendarDate(CalendarDate.minYear, 1, 1);
  static final CalendarDate _maxDate =
      CalendarDate(CalendarDate.maxYear, 12, 31);

  /// Computes the calendar-rule ovulation estimate.
  ///
  /// When [clampPastBleed] is `false` (default), preserves the frozen `stat-v1`
  /// golden-vector behavior for clamped 17-day short cycles. When `true`,
  /// clamps/suppresses ovulation and luteal windows strictly past bleed end
  /// (`currentPeriodEnd ?? currentPeriodPredictedEnd`) so short cycles never
  /// overlap bleeding days.
  static OvulationEstimate compute({
    required CalendarDate? predictedPeriodDate,
    required CalendarDate? currentPeriodStart,
    CalendarDate? currentPeriodEnd,
    required double cycleStd,
    int? predictedPeriodDays,
    double? confidence,
    bool clampPastBleed = false,
  }) {
    if (predictedPeriodDate == null ||
        currentPeriodStart == null ||
        predictedPeriodDate < currentPeriodStart) {
      return OvulationEstimate(
        available: false,
        ovulationWindow: null,
        sigmaDays: 0.0,
        phaseSpans: const <CyclePhaseSpan>[],
        predictedPeriodDays: predictedPeriodDays,
        currentPeriodPredictedEnd: null,
        nextPeriodPredictedEnd: null,
        predictedPeriodWindows: const <DateRange>[],
        basis: 'calendar_rule',
      );
    }

    final ovulation =
        _shiftClamped(predictedPeriodDate, -AlgoConfig.lutealPhaseDays);
    var windowStart = _shiftClamped(ovulation, -AlgoConfig.ovulationPreDays);
    final windowEnd = _shiftClamped(ovulation, AlgoConfig.ovulationPostDays);

    final phaseSpans = <CyclePhaseSpan>[];
    final predictedPeriodWindows = <DateRange>[];
    CalendarDate? currentPeriodPredictedEnd;
    CalendarDate? nextPeriodPredictedEnd;

    if (predictedPeriodDays != null && predictedPeriodDays >= 1) {
      if (currentPeriodEnd != null) {
        currentPeriodPredictedEnd = currentPeriodEnd;
      } else {
        final curEnd =
            _shiftClamped(currentPeriodStart, predictedPeriodDays - 1);
        currentPeriodPredictedEnd = curEnd;
        predictedPeriodWindows.add(
          DateRange(start: currentPeriodStart, end: curEnd),
        );
      }
      final nxtEnd =
          _shiftClamped(predictedPeriodDate, predictedPeriodDays - 1);
      nextPeriodPredictedEnd = nxtEnd;
      predictedPeriodWindows.add(
        DateRange(start: predictedPeriodDate, end: nxtEnd),
      );
    }

    final sigmaRounded = cycleStd.isFinite
        ? PyMath.roundTo(math.max(cycleStd, 0.0), 2)
        : 0.0;
    final bleedEnd = currentPeriodEnd ?? currentPeriodPredictedEnd;

    final suppressedByStart = !(ovulation > currentPeriodStart);
    final suppressedByBleed = clampPastBleed &&
        bleedEnd != null &&
        (bleedEnd >= predictedPeriodDate || !(ovulation > bleedEnd));
    if (suppressedByStart || suppressedByBleed) {
      return OvulationEstimate(
        available: true,
        ovulationWindow: null,
        sigmaDays: sigmaRounded,
        phaseSpans: const <CyclePhaseSpan>[],
        predictedPeriodDays: predictedPeriodDays,
        currentPeriodPredictedEnd: currentPeriodPredictedEnd,
        nextPeriodPredictedEnd: nextPeriodPredictedEnd,
        predictedPeriodWindows:
            List<DateRange>.unmodifiable(predictedPeriodWindows),
        basis: 'calendar_rule',
      );
    }

    final minAllowedStart = clampPastBleed && bleedEnd != null
        ? _shiftClamped(bleedEnd, 1)
        : currentPeriodStart;
    if (windowStart < minAllowedStart) {
      windowStart = minAllowedStart;
    }

    CalendarDate? follicularEndBasis;
    PeriodEndBasis? follicularBasis;
    if (currentPeriodEnd != null) {
      follicularEndBasis = currentPeriodEnd;
      follicularBasis = PeriodEndBasis.actual;
    } else if (currentPeriodPredictedEnd != null) {
      follicularEndBasis = currentPeriodPredictedEnd;
      follicularBasis = PeriodEndBasis.predicted;
    }

    if (follicularEndBasis != null) {
      final fs = _shiftClamped(follicularEndBasis, 1);
      final fe = _shiftClamped(windowStart, -1);
      if (!(fs > fe)) {
        phaseSpans.add(
          CyclePhaseSpan(
            phase: CyclePhase.follicular,
            basis: follicularBasis,
            range: DateRange(start: fs, end: fe),
          ),
        );
      }
    }

    var ls = _shiftClamped(windowEnd, 1);
    if (clampPastBleed && bleedEnd != null && !(ls > bleedEnd)) {
      ls = _shiftClamped(bleedEnd, 1);
    }
    final le = _shiftClamped(predictedPeriodDate, -1);
    if (!(ls > le)) {
      phaseSpans.add(
        CyclePhaseSpan(
          phase: CyclePhase.luteal,
          basis: null,
          range: DateRange(start: ls, end: le),
        ),
      );
    }

    return OvulationEstimate(
      available: true,
      ovulationWindow: OvulationWindow(
        ovulationDay: ovulation,
        windowStart: windowStart,
        windowEnd: windowEnd,
        sigmaDays: sigmaRounded,
        confidence: confidence,
      ),
      sigmaDays: sigmaRounded,
      phaseSpans: List<CyclePhaseSpan>.unmodifiable(phaseSpans),
      predictedPeriodDays: predictedPeriodDays,
      currentPeriodPredictedEnd: currentPeriodPredictedEnd,
      nextPeriodPredictedEnd: nextPeriodPredictedEnd,
      predictedPeriodWindows:
          List<DateRange>.unmodifiable(predictedPeriodWindows),
      basis: 'calendar_rule',
    );
  }

  static CalendarDate _shiftClamped(CalendarDate date, int days) {
    if (days == 0) {
      return date;
    }
    if (days > 0) {
      final maxForward = date.daysUntil(_maxDate);
      return days >= maxForward ? _maxDate : date.plusDays(days);
    }
    final maxBackward = _minDate.daysUntil(date);
    return days < -maxBackward ? _minDate : date.plusDays(days);
  }
}
