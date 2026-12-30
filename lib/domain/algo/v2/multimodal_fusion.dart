// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/ppg_signal_processor.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/core/special_math.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_model_state.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_v2_engine.dart';
import 'package:periodiq/domain/algo/adaptive_v2/features_v1.dart';
import 'package:periodiq/domain/algo/adaptive_v2/log_nig_welford.dart';
import 'package:periodiq/domain/algo/v2/contracts_v2.dart';
import 'package:periodiq/domain/entities/weight_log.dart';

const double _kZ10 = 1.2815515655446004;
const double _kZ12 = 1.1749867920660904;
const double _kZ15 = 1.0364333894937898;
const double _kZ08 = 1.4050715603096329;

const Map<String, (double code, double priorSigmaW0, double selfReportTauSd)>
    _kRegularityMap = <String, (double, double, double)>{
  'regular': (0.0, 0.085, 0.085),
  'moderate': (1.0, 0.115, 0.105),
  'irregular': (2.0, 0.175, 0.130),
};

double _clip(double v, double lo, double hi) =>
    v < lo ? lo : (v > hi ? hi : v);

final class MucusObservation {
  final int cycleDay;
  final String grade;

  const MucusObservation({required this.cycleDay, required this.grade});
}

final class PpgRhrObservation {
  final int cycleDay;
  final double bpm;
  final double sqi;

  const PpgRhrObservation({
    required this.cycleDay,
    required this.bpm,
    required this.sqi,
  });
}

final class MucusPeakResult {
  final int? peakCd;
  final bool confirmed;
  final bool isAmbiguous;
  final int nObs;
  final double confidenceWeight;

  const MucusPeakResult({
    this.peakCd,
    required this.confirmed,
    required this.isAmbiguous,
    required this.nObs,
    required this.confidenceWeight,
  });
}

final class PpgRhrShiftResult {
  final bool shiftDetected;
  final int? shiftStartCd;
  final double lutealDeltaBpm; // double.nan when unavailable
  final double baselineBpm; // double.nan when unavailable
  final int nBaselineAccepted;
  final int nTotalAccepted;

  const PpgRhrShiftResult({
    required this.shiftDetected,
    this.shiftStartCd,
    required this.lutealDeltaBpm,
    required this.baselineBpm,
    required this.nBaselineAccepted,
    required this.nTotalAccepted,
  });
}

final class MultiModalPredictionResult {
  final AdaptivePredictionSnapshot snapshot;
  final String regime; // 'layer1_only' | 'layer1_plus_layer2' | 'mature_ml_eligible'
  final double dualRegimeGate;
  final double layer1Q50;
  final double layer1Sigma;
  final double weightDelta90dPct; // double.nan if unavailable
  final double tzShiftHours; // double.nan if unavailable
  final bool suggestDisruptorPrompt;
  final bool suppressSkipPrompt;
  final MucusPeakResult? mucusPeak;
  final PpgRhrShiftResult? ppgShift;
  final int activeModalityMask;
  final List<String> fusedAnchorSources;

  const MultiModalPredictionResult({
    required this.snapshot,
    required this.regime,
    required this.dualRegimeGate,
    required this.layer1Q50,
    required this.layer1Sigma,
    required this.weightDelta90dPct,
    required this.tzShiftHours,
    required this.suggestDisruptorPrompt,
    required this.suppressSkipPrompt,
    this.mucusPeak,
    this.ppgShift,
    required this.activeModalityMask,
    required this.fusedAnchorSources,
  });
}

/// Causal 90-day relative weight change `ΔW / W₀` (NEVER raw static weight!).
double computeWeightDelta90dPct(
  List<WeightLog>? weightLogs,
  CalendarDate referenceDate, {
  int windowDays = 90,
  int minSpanDays = 7,
}) {
  if (weightLogs == null || weightLogs.isEmpty) return double.nan;
  final minDate = CalendarDate(CalendarDate.minYear, 1, 1);
  final maxLookback = minDate.daysUntil(referenceDate);
  final safeWindowDays = windowDays > maxLookback ? maxLookback : windowDays;
  final loDate = referenceDate.minusDays(safeWindowDays);
  final valid = <(CalendarDate, double)>[];
  for (final w in weightLogs) {
    if (w.recordedDate >= loDate &&
        w.recordedDate <= referenceDate &&
        w.weightKg.isFinite &&
        w.weightKg >= 20.0 &&
        w.weightKg <= 300.0) {
      valid.add((w.recordedDate, w.weightKg));
    }
  }
  if (valid.length < 2) return double.nan;
  valid.sort((a, b) => a.$1.compareTo(b.$1));
  final (d0, w0) = valid.first;
  final (d1, w1) = valid.last;
  if (d0.daysUntil(d1) < minSpanDays || w0 <= 0.0) return double.nan;
  return _clip((w1 - w0) / w0, -0.30, 0.30);
}

/// Causal maximum absolute timezone offset jump (hours) within current cycle.
double computeTzShiftHours(
  List<TimezoneObservation>? tzObservations,
  CalendarDate cycleStart,
  CalendarDate referenceDate,
) {
  if (tzObservations == null || tzObservations.isEmpty) return double.nan;
  final causal = <(CalendarDate, double)>[];
  for (final tz in tzObservations) {
    final off = tz.utcOffsetHours;
    if (tz.observedDate <= referenceDate &&
        off.isFinite &&
        off >= -14.0 &&
        off <= 14.0) {
      causal.add((tz.observedDate, off));
    }
  }
  if (causal.isEmpty) return double.nan;
  causal.sort((a, b) => a.$1.compareTo(b.$1));
  double? lastPre;
  final inCycle = <double>[];
  for (final (d, off) in causal) {
    if (d <= cycleStart) lastPre = off;
    if (d >= cycleStart && d <= referenceDate) inCycle.add(off);
  }
  if (inCycle.isEmpty) return double.nan;
  final baseline = lastPre ?? inCycle.first;
  var maxJump = 0.0;
  for (final off in inCycle) {
    final j = (off - baseline).abs();
    if (j > maxJump) maxJump = j;
  }
  return _clip(maxJump, 0.0, 14.0);
}

/// Dual-regime gate separating Layer 1+2 (`n < 6`) from mature ML (`n >= 6`).
double computeDualRegimeGate(
  int nValid,
  double nEff, {
  String mode = 'hard_n6',
}) {
  if (mode == 'hard_n6') return nValid >= 6 ? 1.0 : 0.0;
  if (mode == 'smooth_n4_6') {
    return SpecialMath.hermiteSmoothstep(nEff, low: 4.0, high: 6.0);
  }
  throw ArgumentError('Unknown dual_regime gate mode: $mode');
}

/// Creates initial [AdaptiveModelState], blending optional S1 prior if provided.
///
/// Returns exact bit-for-bit `AdaptiveModelState.initial(age: age)` when
/// [onboarding] is `null` or empty.
AdaptiveModelState buildInitialStateWithS1({
  double? age,
  OnboardingPrior? onboarding,
  bool interpolatePrior = true,
}) {
  final base = AdaptiveModelState.initial(
    age: age,
    interpolatePrior: interpolatePrior,
  );
  if (onboarding == null) return base;
  final typRaw = onboarding.typicalCycleDays;
  final hasTyp = typRaw != null && typRaw.isFinite;
  final regKey = onboarding.selfRegularity?.trim().toLowerCase();
  final regEntry = regKey == null ? null : _kRegularityMap[regKey];
  final hasReg = regEntry != null;
  if (!hasTyp && !hasReg) return base;

  final prior = LogNigWelford.lookupAgePrior(
    age,
    interpolate: interpolatePrior,
  );
  var sigmaW0Eff = prior.sigmaW0;
  if (hasReg) {
    sigmaW0Eff = 0.55 * prior.sigmaW0 + 0.45 * regEntry.$2;
  }
  final beta0Eff = (LogNigWelford.alpha0 - 1.0) * (sigmaW0Eff * sigmaW0Eff);
  double kappa0Eff;
  double mu0Eff;
  if (hasTyp) {
    final typ = _clip(typRaw, 18.0, 60.0);
    final muSelf = math.log(typ);
    const kSelf = 1.0;
    kappa0Eff = prior.kappa0 + kSelf;
    mu0Eff = (prior.kappa0 * prior.mu0 + kSelf * muSelf) / kappa0Eff;
  } else {
    kappa0Eff = prior.kappa0;
    mu0Eff = prior.mu0;
  }

  return AdaptiveModelState(
    schemaVersion: base.schemaVersion,
    ageBucketUsed: base.ageBucketUsed,
    mu0: mu0Eff,
    kappa0: kappa0Eff,
    alpha0: base.alpha0,
    beta0: beta0Eff,
    xBar: mu0Eff,
    cpXbar: mu0Eff,
  );
}

String? _normalizeMucusGrade(String grade) {
  final g = grade
      .trim()
      .toLowerCase()
      .replaceAll('_', '')
      .replaceAll('-', '')
      .replaceAll(' ', '');
  if (g == 'dry' || g == 'none') return 'dry';
  if (g == 'sticky' || g == 'creamy' || g == 'tacky' || g == 'lotion') {
    return 'sticky';
  }
  if (g == 'eggwhite' ||
      g == 'ew' ||
      g == 'stretchy' ||
      g == 'clear' ||
      g == 'peak') {
    return 'eggwhite';
  }
  return null;
}

/// Strict Peak Day detector for opt-in 3-tier cervical mucus (`#5`).
abstract final class CervicalMucusDetector {
  static MucusPeakResult detect(
    List<MucusObservation>? observations,
    int currentCycleDay, {
    int minCd = 7,
    int maxCd = 45,
    int maxGapDays = 2,
  }) {
    if (observations == null || observations.isEmpty) {
      return const MucusPeakResult(
        confirmed: false,
        isAmbiguous: false,
        nObs: 0,
        confidenceWeight: 0.0,
      );
    }

    final byDay = <int, String>{};
    for (final obs in observations) {
      if (obs.cycleDay <= currentCycleDay &&
          obs.cycleDay >= minCd &&
          obs.cycleDay <= maxCd) {
        final norm = _normalizeMucusGrade(obs.grade);
        if (norm != null) {
          byDay[obs.cycleDay] = norm;
        }
      }
    }

    if (byDay.length < 2) {
      return MucusPeakResult(
        confirmed: false,
        isAmbiguous: false,
        nObs: byDay.length,
        confidenceWeight: 0.0,
      );
    }

    final days = byDay.keys.toList()..sort();
    final clusters = <(int startCd, int endCd, bool confirmedAfter)>[];
    var i = 0;
    while (i < days.length) {
      final d = days[i];
      if (byDay[d] != 'eggwhite') {
        i++;
        continue;
      }
      final startCd = d;
      var endCd = d;
      var j = i + 1;
      while (j < days.length &&
          byDay[days[j]] == 'eggwhite' &&
          (days[j] - endCd) <= maxGapDays) {
        endCd = days[j];
        j++;
      }
      var confirmedAfter = false;
      if (j < days.length) {
        final nextD = days[j];
        final nextG = byDay[nextD];
        if ((nextG == 'dry' || nextG == 'sticky') &&
            (nextD - endCd) <= maxGapDays) {
          confirmedAfter = true;
        }
      }
      clusters.add((startCd, endCd, confirmedAfter));
      i = j;
    }

    final confirmed = clusters.where((c) => c.$3).toList(growable: false);
    if (confirmed.isEmpty) {
      return MucusPeakResult(
        confirmed: false,
        isAmbiguous: false,
        nObs: byDay.length,
        confidenceWeight: 0.0,
      );
    }

    // Multi-peak ambiguity check (PCOS / untrained noise): distinct peaks >= 4d apart.
    if (confirmed.length >= 2) {
      final distinct = <(int, int, bool)>[confirmed.first];
      for (var k = 1; k < confirmed.length; k++) {
        if (confirmed[k].$1 - distinct.last.$2 >= 4) {
          distinct.add(confirmed[k]);
        }
      }
      if (distinct.length >= 2) {
        return MucusPeakResult(
          confirmed: false,
          isAmbiguous: true,
          nObs: byDay.length,
          confidenceWeight: 0.0,
        );
      }
    }

    return MucusPeakResult(
      peakCd: confirmed.first.$2,
      confirmed: true,
      isAmbiguous: false,
      nObs: byDay.length,
      confidenceWeight: 1.0,
    );
  }
}

/// Fail-closed follicular-baseline & sustained luteal RHR shift detector (`#6`).
abstract final class PpgRhrDetector {
  static PpgRhrShiftResult detect(
    List<PpgRhrObservation>? observations,
    int currentCycleDay, {
    double sqiThreshold = PpgSignalProcessor.sqiAcceptThreshold,
    int minBaselineObs = 5,
    int baselineCdMax = 12,
    int minShiftCd = 10,
    double minShiftBpm = 1.8,
    int minConsecDays = 3,
    int maxConsecGap = 2,
  }) {
    if (observations == null || observations.isEmpty) {
      return const PpgRhrShiftResult(
        shiftDetected: false,
        lutealDeltaBpm: double.nan,
        baselineBpm: double.nan,
        nBaselineAccepted: 0,
        nTotalAccepted: 0,
      );
    }

    final acceptedByDay = <int, double>{};
    for (final obs in observations) {
      if (obs.cycleDay <= currentCycleDay &&
          obs.cycleDay >= 1 &&
          obs.sqi.isFinite &&
          obs.sqi >= sqiThreshold &&
          obs.bpm.isFinite &&
          obs.bpm >= PpgSignalProcessor.minAcceptedBpm &&
          obs.bpm <= PpgSignalProcessor.maxAcceptedBpm) {
        acceptedByDay[obs.cycleDay] = obs.bpm;
      }
    }

    final nTotal = acceptedByDay.length;
    final baselineVals = <double>[];
    for (final entry in acceptedByDay.entries) {
      if (entry.key <= baselineCdMax) baselineVals.add(entry.value);
    }
    final nBase = baselineVals.length;
    if (nBase < minBaselineObs) {
      return PpgRhrShiftResult(
        shiftDetected: false,
        lutealDeltaBpm: double.nan,
        baselineBpm: double.nan,
        nBaselineAccepted: nBase,
        nTotalAccepted: nTotal,
      );
    }

    final baselineBpm = PyMath.median(baselineVals);
    final lutealDays = acceptedByDay.keys
        .where((int cd) => cd >= minShiftCd)
        .toList()
      ..sort();

    var run = <(int, double)>[];
    for (final cd in lutealDays) {
      final bpm = acceptedByDay[cd]!;
      if (bpm - baselineBpm >= minShiftBpm) {
        if (run.isEmpty || (cd - run.last.$1) <= maxConsecGap) {
          run.add((cd, bpm));
        } else {
          run = <(int, double)>[(cd, bpm)];
        }
        if (run.length >= minConsecDays) {
          final shiftStartCd = run.first.$1;
          final elevatedBpms = <double>[];
          for (final entry in acceptedByDay.entries) {
            if (entry.key >= shiftStartCd) elevatedBpms.add(entry.value);
          }
          final delta = PyMath.median(elevatedBpms) - baselineBpm;
          return PpgRhrShiftResult(
            shiftDetected: true,
            shiftStartCd: shiftStartCd,
            lutealDeltaBpm: _clip(delta, -5.0, 12.0),
            baselineBpm: baselineBpm,
            nBaselineAccepted: nBase,
            nTotalAccepted: nTotal,
          );
        }
      } else {
        run = <(int, double)>[];
      }
    }

    final postVals = <double>[];
    for (final entry in acceptedByDay.entries) {
      if (entry.key >= 13) postVals.add(entry.value);
    }
    final deltaDiag = postVals.isNotEmpty
        ? _clip(PyMath.median(postVals) - baselineBpm, -5.0, 12.0)
        : double.nan;
    return PpgRhrShiftResult(
      shiftDetected: false,
      lutealDeltaBpm: deltaDiag,
      baselineBpm: baselineBpm,
      nBaselineAccepted: nBase,
      nTotalAccepted: nTotal,
    );
  }
}

/// Layer 1 + Layer 2 Bayesian Multi-Modal Fusion (1:1 port of Python `DualRegimePredictor`).
final class MultiModalFusion {
  final AdaptiveV2Engine baseEngine;

  const MultiModalFusion({this.baseEngine = const AdaptiveV2Engine()});

  AdaptiveIngestResult ingestCycle(
    AdaptiveModelState state,
    double yDays, {
    bool isAnomalous = false,
    int disruptorFlags = kDisruptorNone,
    String? cycleStartIso,
    double? observedLutealDays,
    double anchorWeight = 0.0,
  }) =>
      baseEngine.ingestCycle(
        state,
        yDays,
        isAnomalous: isAnomalous || disruptorFlags != 0,
        cycleStartIso: cycleStartIso,
        observedLutealDays: observedLutealDays,
        anchorWeight: anchorWeight,
      );

  MultiModalPredictionResult predict(
    AdaptiveModelState state, {
    int currentCycleDay = 1,
    int expectedBleedDays = 5,
    int currentDisruptorFlags = kDisruptorNone,
    double? weightDelta90dPct,
    double? tzShiftHours,
    List<MucusObservation>? mucusObservations,
    List<PpgRhrObservation>? ppgObservations,
    bool hasOnboarding = false,
    bool userPinnedSingleCycle = false,
    bool hasActiveMidCycleLog = false,
    String regimeGateMode = 'hard_n6',
    double mucusSigmaDays = 1.6,
    double ppgSigmaDays = 2.8,
    OvulationAnchor? extraAnchor,
  }) {
    final baseSnap = baseEngine.predictAsOfDay(
      state,
      currentCycleDay: currentCycleDay,
      expectedBleedDays: expectedBleedDays,
      userPinnedSingleCycle: userPinnedSingleCycle,
      hasActiveMidCycleLog: hasActiveMidCycleLog,
      anchor: extraAnchor,
    );

    final wDelta = (weightDelta90dPct != null && weightDelta90dPct.isFinite)
        ? weightDelta90dPct
        : double.nan;
    final tzJump = (tzShiftHours != null && tzShiftHours.isFinite)
        ? tzShiftHours
        : double.nan;

    final mucusRes = (mucusObservations != null && mucusObservations.isNotEmpty)
        ? CervicalMucusDetector.detect(mucusObservations, currentCycleDay)
        : null;
    final ppgRes = (ppgObservations != null && ppgObservations.isNotEmpty)
        ? PpgRhrDetector.detect(ppgObservations, currentCycleDay)
        : null;

    var mask = 0;
    if (hasOnboarding) mask |= kModalityBitS1Onboarding;
    if (currentDisruptorFlags != 0) mask |= kModalityBitDisruptor;
    if (wDelta.isFinite) mask |= kModalityBitWeightDelta;
    if (tzJump.isFinite && tzJump > 0.0) mask |= kModalityBitTimezone;
    if (mucusRes != null && mucusRes.confirmed) mask |= kModalityBitMucus;
    if (ppgRes != null && ppgRes.nTotalAccepted > 0) mask |= kModalityBitPpgRhr;

    final gate = computeDualRegimeGate(
      state.validCount,
      state.nEff,
      mode: regimeGateMode,
    );
    final suggestDisruptor = tzJump.isFinite && tzJump >= 4.0;
    final suppressSkip = currentDisruptorFlags != 0;

    final layer1ShiftActive = (wDelta.isFinite && wDelta.abs() >= 0.05) ||
        (tzJump.isFinite && tzJump >= 4.0);
    final layer2Active = (mucusRes != null && mucusRes.confirmed) ||
        (ppgRes != null && ppgRes.shiftDetected);

    if (!layer1ShiftActive && !layer2Active && !suppressSkip) {
      return MultiModalPredictionResult(
        snapshot: baseSnap,
        regime: gate >= 1.0 ? 'mature_ml_eligible' : 'layer1_only',
        dualRegimeGate: gate,
        layer1Q50: baseSnap.q50,
        layer1Sigma: baseSnap.sigmaPost,
        weightDelta90dPct: wDelta,
        tzShiftHours: tzJump,
        suggestDisruptorPrompt: suggestDisruptor,
        suppressSkipPrompt: suppressSkip,
        mucusPeak: mucusRes,
        ppgShift: ppgRes,
        activeModalityMask: mask,
        fusedAnchorSources: const <String>[],
      );
    }

    // Layer 1 metabolic (#3) & timezone (#4) gentle uncertainty adjustments.
    var muL1 = baseSnap.q50;
    final sigmaL1 = baseSnap.sigmaPost;
    var scaleMult = 1.0;
    if (wDelta.isFinite && wDelta.abs() >= 0.05) {
      scaleMult *= 1.0 + math.min(0.25, 1.5 * (wDelta.abs() - 0.05));
    }
    if (tzJump.isFinite && tzJump >= 4.0) {
      muL1 += math.min(2.5, 0.25 * (tzJump - 3.0));
      scaleMult *= 1.0 + math.min(0.20, 0.025 * (tzJump - 3.0));
    }
    final sigmaL1Eff = _clip(
      sigmaL1 * scaleMult,
      LogNigWelford.sigmaPostMin,
      LogNigWelford.sigmaPostMax,
    );

    var q10 = muL1 - scaleMult * (baseSnap.q50 - baseSnap.q10);
    var q12 = muL1 - scaleMult * (baseSnap.q50 - baseSnap.q12);
    var q15 = muL1 - scaleMult * (baseSnap.q50 - baseSnap.q15);
    var q50 = muL1;
    var q85 = muL1 + scaleMult * (baseSnap.q85 - baseSnap.q50);
    var q90 = muL1 + scaleMult * (baseSnap.q90 - baseSnap.q50);
    var q92 = muL1 + scaleMult * (baseSnap.q92 - baseSnap.q50);

    final anchorSources = <String>[];
    var ovResult = baseSnap.ovulationWindow;
    var isAnchored = baseSnap.isAnchored;
    var anchorTag = baseSnap.anchorSource;
    var finalSigma = sigmaL1Eff;

    if (layer2Active) {
      var precTotal = 1.0 / math.max(sigmaL1Eff * sigmaL1Eff, 1.0);
      var numTotal = precTotal * muL1;
      final lutealMu = state.lutealMu;
      final lutealSd = state.lutealExpectedSd;
      final relT = _clip((sigmaL1Eff - 2.5) / 2.5, 0.0, 1.0);

      if (mucusRes != null && mucusRes.confirmed && mucusRes.peakCd != null) {
        final muM = mucusRes.peakCd! + lutealMu;
        final sdM =
            math.sqrt(lutealSd * lutealSd + mucusSigmaDays * mucusSigmaDays);
        final wRelM = 0.45 + 0.35 * relT;
        final precM = wRelM / math.max(sdM * sdM, 1.0);
        precTotal += precM;
        numTotal += precM * muM;
        anchorSources.add('cervical_mucus');
      }

      if (ppgRes != null &&
          ppgRes.shiftDetected &&
          ppgRes.shiftStartCd != null) {
        final muP = (ppgRes.shiftStartCd! - 1.5) + lutealMu;
        final sdP =
            math.sqrt(lutealSd * lutealSd + ppgSigmaDays * ppgSigmaDays);
        final wRelP = 0.25 + 0.30 * relT;
        final precP = wRelP / math.max(sdP * sdP, 1.0);
        precTotal += precP;
        numTotal += precP * muP;
        anchorSources.add('ppg_rhr');
      }

      final muFused = numTotal / precTotal;
      final sdFused = _clip(
        math.sqrt(1.0 / precTotal),
        1.2,
        LogNigWelford.sigmaPostMax,
      );
      final minDay = currentCycleDay >= 15 ? currentCycleDay + 0.5 : 7.0;
      final minLo = currentCycleDay >= 15 ? minDay : 7.0;
      q50 = math.max(minDay, muFused);
      q10 = math.min(q50, math.max(minLo, q50 - _kZ10 * sdFused));
      q12 = math.min(q50, math.max(minLo, q50 - _kZ12 * sdFused));
      q15 = math.min(q50, math.max(minLo, q50 - _kZ15 * sdFused));
      q85 = math.max(q50, q50 + _kZ15 * sdFused);
      q90 = math.max(q85, q50 + _kZ10 * sdFused);
      q92 = math.max(q90, q50 + _kZ08 * sdFused);
      finalSigma = sdFused;
      isAnchored = true;
      anchorTag = anchorSources.join('+');

      double ovCd;
      double ovSd;
      if (mucusRes != null && mucusRes.confirmed && mucusRes.peakCd != null) {
        ovCd = mucusRes.peakCd!.toDouble();
        ovSd = mucusSigmaDays;
      } else {
        ovCd = ppgRes!.shiftStartCd! - 1.5;
        ovSd = ppgSigmaDays;
      }
      ovResult = OvulationWindowResult(
        tier: OvulationConfidenceTier.anchored,
        ovulationDayOffset: ovCd,
        windowStartOffset: math.max(1.0, ovCd - 2.0),
        windowEndOffset: ovCd + 1.0,
        sigmaO: ovSd,
        confidence: anchorSources.contains('cervical_mucus') ? 0.80 : 0.65,
        wide80Lo: q50 - _kZ10 * sdFused,
        wide80Hi: q50 + _kZ10 * sdFused,
      );
    }

    // ML2-012: Enforce survival lower bound and monotonic quantile ordering
    // after Layer-1 widening even when Layer-2 anchors are inactive.
    final minDay = currentCycleDay >= 15 ? currentCycleDay + 0.5 : 7.0;
    q50 = math.max(minDay, q50);
    q10 = math.min(q50, math.max(minDay, q10));
    q12 = math.min(q50, math.max(minDay, q12));
    q15 = math.min(q50, math.max(minDay, q15));
    q85 = math.max(q50, q85);
    q90 = math.max(q85, q90);
    q92 = math.max(q90, q92);

    final snap = AdaptivePredictionSnapshot(
      q10: q10,
      q50: q50,
      q90: q90,
      q12: q12,
      q92: q92,
      q15: q15,
      q85: q85,
      sigmaPost: finalSigma,
      sPredLog: baseSnap.sPredLog,
      nEff: baseSnap.nEff,
      mlGateG: baseSnap.mlGateG,
      pSingleCycle: baseSnap.pSingleCycle,
      pMissedCycle: baseSnap.pMissedCycle,
      shouldPromptSkipCheck:
          suppressSkip ? false : baseSnap.shouldPromptSkipCheck,
      ovulationWindow: ovResult,
      isAnchored: isAnchored,
      anchorSource: anchorTag,
    );

    final regime = gate >= 1.0
        ? 'mature_ml_eligible'
        : (layer2Active ? 'layer1_plus_layer2' : 'layer1_only');

    return MultiModalPredictionResult(
      snapshot: snap,
      regime: regime,
      dualRegimeGate: gate,
      layer1Q50: muL1,
      layer1Sigma: sigmaL1Eff,
      weightDelta90dPct: wDelta,
      tzShiftHours: tzJump,
      suggestDisruptorPrompt: suggestDisruptor,
      suppressSkipPrompt: suppressSkip,
      mucusPeak: mucusRes,
      ppgShift: ppgRes,
      activeModalityMask: mask,
      fusedAnchorSources: List<String>.unmodifiable(anchorSources),
    );
  }
}

/// 14-dim causal feature contract matching `feature_schema_v2.yaml` slots `0..13`.
///
/// Slots `0..6` are guaranteed bit-for-bit identical to [extractFeaturesV1].
Map<String, double> extractFeaturesV2(
  List<double> pastLegalCycles,
  AdaptiveModelState state, {
  double? ageYears,
  OnboardingPrior? onboarding,
  List<int>? pastDisruptorFlags,
  double? weightDelta90dPct,
  double? tzShiftHours,
  double? mucusPeakCd,
  double? ppgRhrLutealDelta,
}) {
  final feats = extractFeaturesV1(
    pastLegalCycles,
    state,
    ageYears: ageYears,
  );

  // Slot 7: profile.self_regularity_code
  var regCode = double.nan;
  var hasOnboarding = false;
  if (onboarding != null) {
    if (onboarding.typicalCycleDays != null &&
        onboarding.typicalCycleDays!.isFinite) {
      hasOnboarding = true;
    }
    final rk = onboarding.selfRegularity?.trim().toLowerCase();
    final entry = rk == null ? null : _kRegularityMap[rk];
    if (entry != null) {
      regCode = entry.$1;
      hasOnboarding = true;
    }
  }

  // Slot 8: cycle.recent_disruptor_rate (fraction of last 6 completed cycles with flag != 0)
  double disruptorRate;
  bool hasDisruptor;
  if (pastDisruptorFlags != null && pastDisruptorFlags.isNotEmpty) {
    final start = pastDisruptorFlags.length > 6
        ? pastDisruptorFlags.length - 6
        : 0;
    final recent = pastDisruptorFlags.sublist(start);
    var flagged = 0;
    for (final f in recent) {
      if (f != 0) flagged++;
    }
    disruptorRate = _clip(flagged / recent.length, 0.0, 1.0);
    hasDisruptor = flagged > 0;
  } else if (pastLegalCycles.isNotEmpty) {
    disruptorRate = 0.0;
    hasDisruptor = false;
  } else {
    disruptorRate = double.nan;
    hasDisruptor = false;
  }

  // Slot 9: weight.delta_90d_pct
  final wPct = (weightDelta90dPct != null && weightDelta90dPct.isFinite)
      ? _clip(weightDelta90dPct, -0.30, 0.30)
      : double.nan;

  // Slot 10: phone.tz_shift_hours
  final tzVal = (tzShiftHours != null && tzShiftHours.isFinite)
      ? _clip(tzShiftHours, 0.0, 14.0)
      : double.nan;

  // Slot 11: signal.mucus_peak_cd
  final mucVal = (mucusPeakCd != null && mucusPeakCd.isFinite)
      ? _clip(mucusPeakCd, 7.0, 45.0)
      : double.nan;

  // Slot 12: signal.ppg_rhr_luteal_delta
  final ppgVal = (ppgRhrLutealDelta != null && ppgRhrLutealDelta.isFinite)
      ? _clip(ppgRhrLutealDelta, -5.0, 12.0)
      : double.nan;

  // Slot 13: signal.active_modality_mask
  var mask = 0;
  if (hasOnboarding) mask |= kModalityBitS1Onboarding;
  if (hasDisruptor) mask |= kModalityBitDisruptor;
  if (wPct.isFinite) mask |= kModalityBitWeightDelta;
  if (tzVal.isFinite && tzVal > 0.0) mask |= kModalityBitTimezone;
  if (mucVal.isFinite) mask |= kModalityBitMucus;
  if (ppgVal.isFinite) mask |= kModalityBitPpgRhr;

  feats['profile.self_regularity_code'] = regCode;
  feats['cycle.recent_disruptor_rate'] = disruptorRate;
  feats['weight.delta_90d_pct'] = wPct;
  feats['phone.tz_shift_hours'] = tzVal;
  feats['signal.mucus_peak_cd'] = mucVal;
  feats['signal.ppg_rhr_luteal_delta'] = ppgVal;
  feats['signal.active_modality_mask'] = mask.toDouble();
  return feats;
}
