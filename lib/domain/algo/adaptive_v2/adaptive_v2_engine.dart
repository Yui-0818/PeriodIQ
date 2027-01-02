// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:math' as math;

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/core/special_math.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_model_state.dart';
import 'package:periodiq/domain/algo/adaptive_v2/cusum_hawkins.dart';
import 'package:periodiq/domain/algo/adaptive_v2/log_nig_welford.dart';
import 'package:periodiq/domain/algo/adaptive_v2/skiptrack_fw.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/feature_requirement.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';
import 'package:periodiq/domain/algo/signal_value.dart';
import 'package:periodiq/domain/entities/cycle.dart';

enum OvulationConfidenceTier {
  anchored,
  moderateCalendar,
  lowConfidenceWide,
  suppressedIrregular,
}

final class OvulationAnchor {
  final double ovulationDayOffset;
  final double errorSd;
  final String sourceTag;
  final double anchorWeight;

  const OvulationAnchor({
    required this.ovulationDayOffset,
    required this.errorSd,
    required this.sourceTag,
    this.anchorWeight = 1.0,
  });
}

final class OvulationWindowResult {
  final OvulationConfidenceTier tier;
  final double? ovulationDayOffset;
  final double? windowStartOffset;
  final double? windowEndOffset;
  final double sigmaO;
  final double confidence;
  final double wide80Lo;
  final double wide80Hi;

  const OvulationWindowResult({
    required this.tier,
    this.ovulationDayOffset,
    this.windowStartOffset,
    this.windowEndOffset,
    required this.sigmaO,
    required this.confidence,
    required this.wide80Lo,
    required this.wide80Hi,
  });
}

final class AdaptiveIngestResult {
  final AdaptiveModelState state;
  final double p1Responsibility;
  final double meanWeightApplied;
  final double varWeightApplied;
  final bool changepointTriggered;
  final bool ignored;

  const AdaptiveIngestResult({
    required this.state,
    required this.p1Responsibility,
    required this.meanWeightApplied,
    required this.varWeightApplied,
    required this.changepointTriggered,
    this.ignored = false,
  });
}

final class AdaptivePredictionSnapshot {
  // Unified 80% target quantiles (Conflict #4)
  final double q10;
  final double q50;
  final double q90;
  // Asymmetric 80% default CQR-r head alignment (alpha_lo=0.12, alpha_hi=0.08)
  final double q12;
  final double q92;
  // Spec §5.2 70% reference quantiles for G-V2-01..05 golden checks
  final double q15;
  final double q85;
  final double sigmaPost;
  final double sPredLog;
  final double nEff;
  final double mlGateG;
  final double pSingleCycle;
  final double pMissedCycle;
  final bool shouldPromptSkipCheck;
  final OvulationWindowResult? ovulationWindow;
  final bool isAnchored;
  final String? anchorSource;

  const AdaptivePredictionSnapshot({
    required this.q10,
    required this.q50,
    required this.q90,
    required this.q12,
    required this.q92,
    required this.q15,
    required this.q85,
    required this.sigmaPost,
    required this.sPredLog,
    required this.nEff,
    required this.mlGateG,
    required this.pSingleCycle,
    required this.pMissedCycle,
    required this.shouldPromptSkipCheck,
    required this.ovulationWindow,
    this.isAnchored = false,
    this.anchorSource,
  });
}

final class ReplayCycleInput {
  final double yDays;
  final bool isAnomalous;
  final double? observedLutealDays;
  final double anchorWeight;
  final String? startIso;

  const ReplayCycleInput(
    this.yDays, {
    this.isAnomalous = false,
    this.observedLutealDays,
    this.anchorWeight = 0.0,
    this.startIso,
  });
}

/// Pure closed-form `statistical_adaptive_v2` online engine & [CyclePredictionEngine].
///
/// Exact 1:1 port of Python `adaptive_v2/engine.py`.
final class AdaptiveV2Engine implements CyclePredictionEngine {
  static const String staticEngineId = 'statistical_adaptive_v2';
  static const String staticModelVersion = 'adaptive-v2.0.0';

  static final Set<FeatureRequirement> _requiredFeatures =
      Set<FeatureRequirement>.unmodifiable(<FeatureRequirement>{
    FeatureRequirement.cycles,
    FeatureRequirement.profile,
    FeatureRequirement.adaptiveState,
  });

  const AdaptiveV2Engine();

  @override
  String get engineId => staticEngineId;

  @override
  Set<FeatureRequirement> get requiredFeatures => _requiredFeatures;

  /// Discounted conjugate NIG update for the hot-pluggable luteal-phase sub-state.
  static ({
    double mu,
    double kappa,
    double alpha,
    double beta,
    int count,
  }) updateLutealNig(
    AdaptiveModelState state,
    double observedLutealDays,
    double anchorWeight, {
    double decay = AdaptiveModelState.lutealDecay,
  }) {
    if (!observedLutealDays.isFinite ||
        !anchorWeight.isFinite ||
        observedLutealDays < AdaptiveModelState.lutealMinDays ||
        observedLutealDays > AdaptiveModelState.lutealMaxDays ||
        anchorWeight <= 0.0) {
      return (
        mu: state.lutealMu,
        kappa: state.lutealKappa,
        alpha: state.lutealAlpha,
        beta: state.lutealBeta,
        count: state.lutealAnchoredCount,
      );
    }
    final kPrev = AdaptiveModelState.lutealKappaInit +
        decay * (state.lutealKappa - AdaptiveModelState.lutealKappaInit);
    final aPrev = AdaptiveModelState.lutealAlphaInit +
        decay * (state.lutealAlpha - AdaptiveModelState.lutealAlphaInit);
    final bPrev = AdaptiveModelState.lutealBetaInit +
        decay * (state.lutealBeta - AdaptiveModelState.lutealBetaInit);
    final kNew = kPrev + anchorWeight;
    final diff = observedLutealDays - state.lutealMu;
    final muNew =
        (kPrev * state.lutealMu + anchorWeight * observedLutealDays) / kNew;
    final aNew = aPrev + 0.5 * anchorWeight;
    final bNew = bPrev + 0.5 * (kPrev * anchorWeight / kNew) * diff * diff;
    return (
      mu: muNew,
      kappa: kNew,
      alpha: aNew,
      beta: bNew,
      count: state.lutealAnchoredCount + 1,
    );
  }

  static OvulationWindowResult computeConservativeOvulationWindow({
    required double q50,
    required double q85,
    required double sigmaLog,
    required double nKish,
    required int currentCycleDay,
    required int expectedBleedDays,
    required int cpState,
  }) {
    final rawMuL = 12.4 + 0.04 * (q50 - 29.3);
    final muL = rawMuL < 11.0 ? 11.0 : (rawMuL > 13.2 ? 13.2 : rawMuL);
    final oHat = q50 - muL;
    final sigmaC =
        q50 * math.sqrt(math.max(0.0, SpecialMath.expm1(sigmaLog * sigmaLog)));
    const sigmaLUnobs = 2.4;
    const rhoCl = 0.30;
    final sigmaO = math.sqrt(
      math.max(
        1.0,
        sigmaC * sigmaC +
            sigmaLUnobs * sigmaLUnobs -
            2.0 * rhoCl * sigmaC * sigmaLUnobs,
      ),
    );
    const z10 = 1.2815515655446004;
    final wideLo = oHat - z10 * sigmaO;
    final wideHi = oHat + z10 * sigmaO;

    if (sigmaO > 5.5 ||
        cpState == ChangepointState.softReset.code ||
        currentCycleDay > q85) {
      return OvulationWindowResult(
        tier: OvulationConfidenceTier.suppressedIrregular,
        sigmaO: sigmaO,
        confidence: 0.0,
        wide80Lo: wideLo,
        wide80Hi: wideHi,
      );
    }

    final oRound = PyMath.roundHalfEven(oHat);
    var start = math.max(expectedBleedDays + 1, oRound - 3);
    var end = math.min(PyMath.roundHalfEven(q50) - 7, oRound + 3);
    if (end < start) {
      start = oRound;
      end = oRound;
    }
    final pCov = SpecialMath.normCdf((end + 0.5 - oHat) / sigmaO) -
        SpecialMath.normCdf((start - 0.5 - oHat) / sigmaO);
    final conf = pCov < 0.0 ? 0.0 : (pCov > 0.85 ? 0.85 : pCov);
    final tier = (sigmaO <= 3.5 && nKish >= 3.0)
        ? OvulationConfidenceTier.moderateCalendar
        : OvulationConfidenceTier.lowConfidenceWide;
    return OvulationWindowResult(
      tier: tier,
      ovulationDayOffset: oHat,
      windowStartOffset: start.toDouble(),
      windowEndOffset: end.toDouble(),
      sigmaO: sigmaO,
      confidence: conf,
      wide80Lo: wideLo,
      wide80Hi: wideHi,
    );
  }

  /// Single-step O(1) closed-form state update.
  AdaptiveIngestResult ingestCycle(
    AdaptiveModelState state,
    double yDays, {
    bool isAnomalous = false,
    String? cycleStartIso,
    double? observedLutealDays,
    double anchorWeight = 0.0,
    double gamma = LogNigWelford.gamma,
    double cVarFisher = LogNigWelford.cVarFisher,
  }) {
    if (isAnomalous ||
        !yDays.isFinite ||
        yDays < LogNigWelford.minCycleDays ||
        yDays > LogNigWelford.maxCycleDays) {
      return AdaptiveIngestResult(
        state: state,
        p1Responsibility: 0.0,
        meanWeightApplied: 0.0,
        varWeightApplied: 0.0,
        changepointTriggered: false,
        ignored: true,
      );
    }

    final x = math.log(yDays);
    final post = state.posterior;
    final sPred = math.max(post.sPred, LogNigWelford.sPredFloor);

    // Step 1: SkipTrack Fenton-Wilkinson soft attribution P(c=1 | yDays)
    final p1 = state.validCount >= 2
        ? SkipTrackFw.completedCycleP1(
            x,
            post.muN,
            sPred,
            state.skipPriorProbs(),
          ).p1
        : 1.0;

    var skipA = state.skipAlpha;
    var skipB = state.skipBeta;
    if (state.validCount >= 3) {
      final updated = SkipTrackFw.updateSkipBeta(skipA, skipB, p1);
      skipA = updated.alpha;
      skipB = updated.beta;
    }

    // Step 2: SkipTrack-decoupled Hawkins (1987) dual-channel CUSUM
    final cp = CusumHawkins.step(
      x: x,
      p1: p1,
      cpN: state.cpN,
      cpXbar: state.cpXbar,
      cpM2: state.cpM2,
      cpSPos: state.cpSPos,
      cpSNeg: state.cpSNeg,
      cpSVar: state.cpSVar,
      cpCooldown: state.cpCooldown,
      cpResetCount: state.cpResetCount,
      cpState: state.cpState,
      recentLogCycles: state.recentLogCycles,
    );

    var w1 = state.w1;
    var w2 = state.w2;
    var m2 = state.m2;
    double rM;
    double rV;
    if (cp.triggered) {
      w1 *= CusumHawkins.rhoReset;
      w2 *= CusumHawkins.rhoReset * CusumHawkins.rhoReset;
      m2 *= CusumHawkins.rhoReset;
      rM = 1.0;
      rV = 1.0;
    } else {
      final hw = LogNigWelford.huberWeights(x, post.muN, sPred, p1);
      rM = hw.rM;
      rV = hw.rV;
    }

    // Step 3: Cancellation-free discounted Welford update
    final wel = LogNigWelford.welfordStep(
      w1: w1,
      w2: w2,
      xBar: state.xBar,
      m2: m2,
      mu0: state.mu0,
      x: x,
      rM: rM,
      rV: rV,
      gamma: gamma,
      cVar: cVarFisher,
    );

    // Step 4: Optional luteal-phase NIG online learning
    final lut = (observedLutealDays != null && anchorWeight > 0.0)
        ? updateLutealNig(state, observedLutealDays, anchorWeight)
        : (
            mu: state.lutealMu,
            kappa: state.lutealKappa,
            alpha: state.lutealAlpha,
            beta: state.lutealBeta,
            count: state.lutealAnchoredCount,
          );

    // Ring buffer (<= 12, high-responsibility cycles only)
    var nextRecent = List<double>.of(state.recentLogCycles);
    if (p1 >= 0.50) {
      nextRecent.add(x);
      if (nextRecent.length > AdaptiveModelState.recentBufferMax) {
        nextRecent = nextRecent
            .sublist(nextRecent.length - AdaptiveModelState.recentBufferMax);
      }
    }

    final newState = state.copyWith(
      lastProcessedStartIso: cycleStartIso,
      w1: wel.w1,
      w2: wel.w2,
      xBar: wel.xBar,
      m2: wel.m2,
      validCount: state.validCount + 1,
      skipAlpha: skipA,
      skipBeta: skipB,
      cpN: cp.cpN,
      cpXbar: cp.cpXbar,
      cpM2: cp.cpM2,
      cpSPos: cp.cpSPos,
      cpSNeg: cp.cpSNeg,
      cpSVar: cp.cpSVar,
      cpCooldown: cp.cpCooldown,
      cpResetCount: cp.cpResetCount,
      cpState: cp.cpState.code,
      lutealMu: lut.mu,
      lutealKappa: lut.kappa,
      lutealAlpha: lut.alpha,
      lutealBeta: lut.beta,
      lutealAnchoredCount: lut.count,
      recentLogCycles: nextRecent,
    );

    return AdaptiveIngestResult(
      state: newState,
      p1Responsibility: p1,
      meanWeightApplied: rM,
      varWeightApplied: rV,
      changepointTriggered: cp.triggered,
    );
  }

  /// Deterministic full replay from initial prior.
  AdaptiveModelState replayCycles(
    List<ReplayCycleInput> cycles, {
    double? age,
    bool interpolatePrior = true,
  }) {
    var state = AdaptiveModelState.initial(
      age: age,
      interpolatePrior: interpolatePrior,
    );
    for (final item in cycles) {
      state = ingestCycle(
        state,
        item.yDays,
        isAnomalous: item.isAnomalous,
        cycleStartIso: item.startIso,
        observedLutealDays: item.observedLutealDays,
        anchorWeight: item.anchorWeight,
      ).state;
    }
    return state;
  }

  /// Convenience replay from plain numeric cycle lengths.
  AdaptiveModelState replayLengths(
    List<double> cycleLengths, {
    double? age,
    bool interpolatePrior = true,
  }) {
    var state = AdaptiveModelState.initial(
      age: age,
      interpolatePrior: interpolatePrior,
    );
    for (final y in cycleLengths) {
      state = ingestCycle(state, y).state;
    }
    return state;
  }

  /// Day-by-day conditional inference returning aligned 80% and 70% quantiles.
  AdaptivePredictionSnapshot predictAsOfDay(
    AdaptiveModelState state, {
    int currentCycleDay = 1,
    int expectedBleedDays = 5,
    bool userPinnedSingleCycle = false,
    bool hasActiveMidCycleLog = false,
    OvulationAnchor? anchor,
  }) {
    final post = state.posterior;
    final sPred = math.max(post.sPred, LogNigWelford.sPredFloor);
    final nEff = post.nKish;
    final g = SpecialMath.hermiteSmoothstep(nEff, low: 2.0, high: 7.0);

    if (anchor != null) {
      final lMu = state.lutealMu;
      final lSd = state.lutealPredictiveSd;
      final remSd = math.sqrt(anchor.errorSd * anchor.errorSd + lSd * lSd);
      final minLo = currentCycleDay + 0.5;
      final q50 = math.max(minLo, anchor.ovulationDayOffset + lMu);
      const z10 = 1.2815515655446004;
      const z12 = 1.1749867920660904;
      const z15 = 1.0364333894937898;
      const z08 = 1.4050715603096329;
      final q10 = math.min(q50, math.max(minLo, q50 - z10 * remSd));
      final q12 = math.min(q50, math.max(minLo, q50 - z12 * remSd));
      final q15 = math.min(q50, math.max(minLo, q50 - z15 * remSd));
      final q85 = math.max(q50, q50 + z15 * remSd);
      final q90 = math.max(q85, q50 + z10 * remSd);
      final q92 = math.max(q90, q50 + z08 * remSd);
      final ov = OvulationWindowResult(
        tier: OvulationConfidenceTier.anchored,
        ovulationDayOffset: anchor.ovulationDayOffset,
        windowStartOffset: anchor.ovulationDayOffset - 1.0,
        windowEndOffset: anchor.ovulationDayOffset + 1.0,
        sigmaO: anchor.errorSd,
        confidence: 0.85,
        wide80Lo: q50 - z10 * remSd,
        wide80Hi: q50 + z10 * remSd,
      );
      return AdaptivePredictionSnapshot(
        q10: q10,
        q50: q50,
        q90: q90,
        q12: q12,
        q92: q92,
        q15: q15,
        q85: q85,
        sigmaPost: post.sigmaPost,
        sPredLog: sPred,
        nEff: nEff,
        mlGateG: g,
        pSingleCycle: 1.0,
        pMissedCycle: 0.0,
        shouldPromptSkipCheck: false,
        ovulationWindow: ov,
        isAnchored: true,
        anchorSource: anchor.sourceTag,
      );
    }

    const taus = <double>[0.10, 0.12, 0.15, 0.50, 0.85, 0.90, 0.92];
    final baseQ = LogNigWelford.studentTQuantiles(
      post.muN,
      post.sScale,
      post.nuN,
      taus: taus,
    );
    final baseQ50 = baseQ[3];
    final baseQ85 = baseQ[4];

    double q10, q12, q15, q50, q85, q90, q92, p1, pMissed;
    if (currentCycleDay >= 15) {
      final piVec = userPinnedSingleCycle
          ? const <double>[1.0, 0.0, 0.0]
          : state.skipPriorProbs(activeMidCycleLog: hasActiveMidCycleLog);
      final cond = SkipTrackFw.dayByDayUpdate(
        currentCycleDay.toDouble(),
        post.muN,
        sPred,
        piVec,
        taus: taus,
      );
      q10 = cond.quantiles[0];
      q12 = cond.quantiles[1];
      q15 = cond.quantiles[2];
      q50 = cond.quantiles[3];
      q85 = cond.quantiles[4];
      q90 = cond.quantiles[5];
      q92 = cond.quantiles[6];
      p1 = cond.p1;
      pMissed = cond.pMissed;
    } else {
      q10 = baseQ[0];
      q12 = baseQ[1];
      q15 = baseQ[2];
      q50 = baseQ[3];
      q85 = baseQ[4];
      q90 = baseQ[5];
      q92 = baseQ[6];
      p1 = 1.0;
      pMissed = 0.0;
    }

    final ov = computeConservativeOvulationWindow(
      q50: baseQ50,
      q85: baseQ85,
      sigmaLog: sPred,
      nKish: nEff,
      currentCycleDay: currentCycleDay,
      expectedBleedDays: expectedBleedDays,
      cpState: state.cpState,
    );

    return AdaptivePredictionSnapshot(
      q10: q10,
      q50: q50,
      q90: q90,
      q12: q12,
      q92: q92,
      q15: q15,
      q85: q85,
      sigmaPost: post.sigmaPost,
      sPredLog: sPred,
      nEff: nEff,
      mlGateG: g,
      pSingleCycle: p1,
      pMissedCycle: pMissed,
      shouldPromptSkipCheck: !userPinnedSingleCycle &&
          currentCycleDay > baseQ85 &&
          pMissed >= 0.75,
      ovulationWindow: ov,
    );
  }

  /// Replays causal cycle history from [PredictionContext.asOfReferenceDate].
  ({
    AdaptiveModelState state,
    List<double> pastLegalCycles,
    Cycle latestCycle,
    int currentCycleDay,
  })? buildStateFromContext(PredictionContext context) {
    final safe = context.asOfReferenceDate();
    final safeCycles = safe.cycles;
    if (safeCycles == null || safeCycles.isEmpty) {
      return null;
    }
    final sorted = List<Cycle>.of(safeCycles)
      ..sort((Cycle a, Cycle b) {
        final cmp = a.periodStart.compareTo(b.periodStart);
        if (cmp != 0) return cmp;
        return (a.id ?? 0).compareTo(b.id ?? 0);
      });

    final age = safe.profile?.ageYearsAsOf(safe.referenceDate);
    var state = safe.adaptiveState ?? AdaptiveModelState.initial(age: age);
    final pastLegal = <double>[];

    final disruptorDates = extractDisruptorDates(safe.extraSignals);
    if (safe.adaptiveState == null) {
      for (var i = 0; i < sorted.length; i++) {
        final c = sorted[i];
        final len = c.cycleLength;
        if (len != null &&
            len.isFinite &&
            len >= LogNigWelford.minCycleDays &&
            len <= LogNigWelford.maxCycleDays) {
          // SEAM2-002: an event occurring during cycle i-1 perturbs the
          // backward-looking interval ending at start[i].
          // SEAM2-003: do not suppress legal [7..90] intervals solely due to
          // stat-v1's >14d median heuristic (`c.isAnomalous`) so CUSUM adapts.
          final prev = i > 0 ? sorted[i - 1] : null;
          final disrupted = prev != null &&
              (prev.disruptorFlags != 0 ||
                  disruptorDates.contains(prev.periodStart));
          state = ingestCycle(
            state,
            len,
            isAnomalous: disrupted,
            cycleStartIso: c.periodStart.toIso(),
          ).state;
          if (!disrupted) {
            pastLegal.add(len);
          }
        }
      }
    } else {
      for (var i = 0; i < sorted.length; i++) {
        final c = sorted[i];
        final len = c.cycleLength;
        if (len != null &&
            len.isFinite &&
            len >= LogNigWelford.minCycleDays &&
            len <= LogNigWelford.maxCycleDays) {
          final prev = i > 0 ? sorted[i - 1] : null;
          final disrupted = prev != null &&
              (prev.disruptorFlags != 0 ||
                  disruptorDates.contains(prev.periodStart));
          if (!disrupted) {
            pastLegal.add(len);
          }
        }
      }
    }

    final latest = sorted.last;
    final elapsed =
        math.max(1, latest.periodStart.daysUntil(safe.referenceDate) + 1);
    return (
      state: state,
      pastLegalCycles: pastLegal,
      latestCycle: latest,
      currentCycleDay: elapsed,
    );
  }

  /// Extracts cycle-start dates flagged via `extraSignals['disruptor_flags']`.
  static Set<CalendarDate> extractDisruptorDates(
    Map<String, List<TimedSignal>>? extraSignals,
  ) {
    if (extraSignals == null) return const <CalendarDate>{};
    final list = extraSignals['disruptor_flags'];
    if (list == null || list.isEmpty) return const <CalendarDate>{};
    final out = <CalendarDate>{};
    for (final sig in list) {
      final v = sig.value;
      if (v is FlagSignal && v.value) {
        out.add(sig.date);
      } else if (v is NumericSignal && v.value != 0.0) {
        out.add(sig.date);
      }
    }
    return out;
  }

  static CalendarDate _safePlusDays(CalendarDate base, int days) {
    final minDate = CalendarDate(CalendarDate.minYear, 1, 1);
    final maxDate = CalendarDate(CalendarDate.maxYear, 12, 31);
    final minDelta = base.daysUntil(minDate);
    final maxDelta = base.daysUntil(maxDate);
    final clamped =
        days < minDelta ? minDelta : (days > maxDelta ? maxDelta : days);
    return base.plusDays(clamped);
  }

  @override
  PredictionResult? predict(PredictionContext context) {
    final prepared = buildStateFromContext(context);
    if (prepared == null) return null;
    final snap = predictAsOfDay(
      prepared.state,
      currentCycleDay: prepared.currentCycleDay,
    );
    final predInt = PyMath.roundHalfEven(snap.q50);
    final loInt = PyMath.roundHalfEven(snap.q12);
    final hiInt = PyMath.roundHalfEven(snap.q92);
    final start = prepared.latestCycle.periodStart;
    final conf = (1.0 - snap.sigmaPost / 14.0).clamp(0.30, 0.95);
    final audit = <String, Object?>{
      'audit_schema': 2,
      'engine_id': staticEngineId,
      'effective_model': staticModelVersion,
      'base': <String, Object?>{
        'mu_stat': PyMath.roundTo(math.exp(prepared.state.muN), 4),
        'sigma_stat': PyMath.roundTo(snap.sigmaPost, 4),
        'n_eff': PyMath.roundTo(snap.nEff, 4),
        'cp_state': prepared.state.changepointStateEnum.name,
        'skip_p1': PyMath.roundTo(snap.pSingleCycle, 6),
      },
    };
    return PredictionResult(
      predictedDate: _safePlusDays(start, predInt),
      windowLower: _safePlusDays(start, math.min(loInt, predInt)),
      windowUpper: _safePlusDays(start, math.max(hiInt, predInt)),
      confidence: PyMath.roundTo(conf, 4),
      modelVersion: staticModelVersion,
      modelParamsJson: jsonEncode(audit),
      trace: _buildTrace(prepared.state, snap, predInt),
    );
  }

  @override
  PredictionTrace? explain(PredictionContext context) {
    final prepared = buildStateFromContext(context);
    if (prepared == null) return null;
    final snap = predictAsOfDay(
      prepared.state,
      currentCycleDay: prepared.currentCycleDay,
    );
    return _buildTrace(prepared.state, snap, PyMath.roundHalfEven(snap.q50));
  }

  PredictionTrace _buildTrace(
    AdaptiveModelState state,
    AdaptivePredictionSnapshot snap,
    int predInt,
  ) {
    final muDays = math.exp(state.muN);
    final halfW = 0.5 * (snap.q92 - snap.q12);
    final conf = (1.0 - snap.sigmaPost / 14.0).clamp(0.30, 0.95);
    return PredictionTrace(
      steps: <PredictionTraceStep>[
        PredictionTraceStep(
          step: 1,
          name: 'base_log_nig_summary',
          value: NumericTraceStepValue(PyMath.roundTo(muDays, 2)),
          formula:
              'Log-NIG(n_eff=${PyMath.fixedFormat(snap.nEff, 2)}, sigma_post=${PyMath.fixedFormat(snap.sigmaPost, 2)}, skip_p1=${PyMath.fixedFormat(snap.pSingleCycle, 3)})',
          description:
              'Adaptive Log-NIG statistical baseline with SkipTrack and Hawkins CUSUM.',
        ),
        PredictionTraceStep(
          step: 2,
          name: 'interval_80_summary',
          value: TextTraceStepValue(
            '${PyMath.fixedFormat(snap.q12, 2)}..${PyMath.fixedFormat(snap.q92, 2)}',
          ),
          formula:
              'q12=${PyMath.fixedFormat(snap.q12, 2)}, q50=${PyMath.fixedFormat(snap.q50, 2)}, q92=${PyMath.fixedFormat(snap.q92, 2)} (round=$predInt)',
          description:
              'Aligned 80% asymmetric predictive interval (alpha_lo=0.12, alpha_hi=0.08).',
        ),
      ],
      finalPrediction: PredictionTraceSummary(
        predictedCycleLength: snap.q50,
        confidence: conf,
        std: snap.sigmaPost,
        interval: halfW,
      ),
      algorithmStage: 'statistical_adaptive_v2',
      bayesApplied: state.validCount >= 3,
      n: state.validCount,
      modelVersion: staticModelVersion,
    );
  }
}
