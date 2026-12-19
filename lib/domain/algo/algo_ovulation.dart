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
  static OvulationEstimate compute({
    required CalendarDate? predictedPeriodDate,
    required CalendarDate? currentPeriodStart,
    CalendarDate? currentPeriodEnd,
    required double cycleStd,
    int? predictedPeriodDays,
    double? confidence,
  }) {
    if (predictedPeriodDate == null || currentPeriodStart == null) {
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

    final ovulation = predictedPeriodDate.minusDays(AlgoConfig.lutealPhaseDays);
    var windowStart = ovulation.minusDays(AlgoConfig.ovulationPreDays);
    final windowEnd = ovulation.plusDays(AlgoConfig.ovulationPostDays);

    final phaseSpans = <CyclePhaseSpan>[];
    final predictedPeriodWindows = <DateRange>[];
    CalendarDate? currentPeriodPredictedEnd;
    CalendarDate? nextPeriodPredictedEnd;

    if (predictedPeriodDays != null && predictedPeriodDays >= 1) {
      if (currentPeriodEnd != null) {
        currentPeriodPredictedEnd = currentPeriodEnd;
      } else {
        final curEnd = currentPeriodStart.plusDays(predictedPeriodDays - 1);
        currentPeriodPredictedEnd = curEnd;
        predictedPeriodWindows.add(
          DateRange(start: currentPeriodStart, end: curEnd),
        );
      }
      final nxtEnd = predictedPeriodDate.plusDays(predictedPeriodDays - 1);
      nextPeriodPredictedEnd = nxtEnd;
      predictedPeriodWindows.add(
        DateRange(start: predictedPeriodDate, end: nxtEnd),
      );
    }

    final sigmaRounded = PyMath.roundTo(math.max(cycleStd, 0.0), 2);

    if (!(ovulation > currentPeriodStart)) {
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

    if (windowStart < currentPeriodStart) {
      windowStart = currentPeriodStart;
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
      final fs = follicularEndBasis.plusDays(1);
      final fe = windowStart.minusDays(1);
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

    final ls = windowEnd.plusDays(1);
    final le = predictedPeriodDate.minusDays(1);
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
}
