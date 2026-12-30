// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/core/special_math.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_v2_engine.dart';
import 'package:periodiq/domain/algo/adaptive_v2/features_v1.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/feature_requirement.dart';
import 'package:periodiq/domain/algo/hybrid/cqr_mondrian.dart';
import 'package:periodiq/domain/algo/hybrid/piqb_v1_reader.dart';
import 'package:periodiq/domain/algo/hybrid/stat_v1_emergency.dart';
import 'package:periodiq/domain/algo/hybrid/treeshap_cube.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';

/// Runtime 4-state degradation identifiers (Blueprint §3.2 & Conflict #8).
enum DegradationLevel {
  level0Hybrid('hybrid-mq-v1.0.0'),
  level0bColdstart('adaptive-v2-coldstart'),
  level1AdaptiveFallback('adaptive-v2-fallback'),
  level2StatV1Emergency('stat-v1-emergency');

  final String id;
  const DegradationLevel(this.id);
}

final class FusionConfig {
  final double nLow;
  final double nHigh;
  final double oodSigmaMult;
  final double oodAbsCapDays;
  final double clipSigmaMult;
  final double minCqrWidth;
  final double lambdaVar;
  final double sigmaFloorAbs;
  final double sigmaFloorRatio;
  final int minCycleDays;
  final int maxCycleDays;
  final int minWindowWidth;
  final int maxWindowWidth;
  final String alphaMode; // 'asymmetric' | 'symmetric'
  final String residualMode; // 'relative_to_q50' | 'relative_to_each_quantile'
  final bool enforcePhysiologicalLevel2;

  const FusionConfig({
    this.nLow = 2.0,
    this.nHigh = 7.0,
    this.oodSigmaMult = 4.0,
    this.oodAbsCapDays = 25.0,
    this.clipSigmaMult = 1.5,
    this.minCqrWidth = 1.0,
    this.lambdaVar = 0.20,
    this.sigmaFloorAbs = 1.2,
    this.sigmaFloorRatio = 0.55,
    this.minCycleDays = 7,
    this.maxCycleDays = 90,
    this.minWindowWidth = 2,
    this.maxWindowWidth = 30,
    this.alphaMode = 'asymmetric',
    this.residualMode = 'relative_to_q50',
    this.enforcePhysiologicalLevel2 = true,
  });
}

// ---------------------------------------------------------------------------
// Strongly-typed sequential stage objects locking Steps 1 -> 2 -> 3 -> 4 -> 5 -> 6
// ---------------------------------------------------------------------------

final class Stage1BaseOutput {
  final double qLoStat;
  final double q50Stat;
  final double qHiStat;
  final double sigmaPost;
  final double nEff;
  final double gGate;
  final double sdRawEb;
  final bool isColdstart;
  final bool baseValid;
  final CalendarDate? periodStartDate;
  final CalendarDate? referenceDate;
  final List<int> stageOrder;

  const Stage1BaseOutput({
    required this.qLoStat,
    required this.q50Stat,
    required this.qHiStat,
    required this.sigmaPost,
    required this.nEff,
    required this.gGate,
    required this.sdRawEb,
    required this.isColdstart,
    required this.baseValid,
    this.periodStartDate,
    this.referenceDate,
    this.stageOrder = const <int>[1],
  });
}

final class Stage2RawResidual {
  final Stage1BaseOutput s1;
  final (double, double, double) rawDelta;
  final bool oodTriggered;
  final String? fallbackReason;
  final List<int> stageOrder;

  const Stage2RawResidual({
    required this.s1,
    required this.rawDelta,
    required this.oodTriggered,
    this.fallbackReason,
    this.stageOrder = const <int>[1, 2],
  });
}

final class Stage3ClippedResidual {
  final Stage2RawResidual s2;
  final (double, double, double) scaledDelta;
  final (double, double, double) clippedDelta;
  final (double, double, double) qPreUnsorted;
  final bool clipApplied;
  final double rhoClamp50;
  final List<int> stageOrder;

  const Stage3ClippedResidual({
    required this.s2,
    required this.scaledDelta,
    required this.clippedDelta,
    required this.qPreUnsorted,
    required this.clipApplied,
    required this.rhoClamp50,
    this.stageOrder = const <int>[1, 2, 3],
  });
}

final class Stage4SortedPreCqr {
  final Stage3ClippedResidual s3;
  final (double, double, double) qPreSorted;
  final bool crossedRaw;
  final (int, int, int) permRaw;
  final List<int> stageOrder;

  const Stage4SortedPreCqr({
    required this.s3,
    required this.qPreSorted,
    required this.crossedRaw,
    required this.permRaw,
    this.stageOrder = const <int>[1, 2, 3, 4],
  });
}

final class Stage5CalibratedCqr {
  final Stage4SortedPreCqr s4;
  final (double, double, double) qCalUnsorted;
  final (double, double, double) qCalSorted;
  final int cqrBucket;
  final double qLoFactor;
  final double qHiFactor;
  final double cScale;
  final bool crossedCal;
  final List<int> stageOrder;

  const Stage5CalibratedCqr({
    required this.s4,
    required this.qCalUnsorted,
    required this.qCalSorted,
    required this.cqrBucket,
    required this.qLoFactor,
    required this.qHiFactor,
    required this.cScale,
    required this.crossedCal,
    this.stageOrder = const <int>[1, 2, 3, 4, 5],
  });
}

final class Stage6FinalPrediction {
  final double predContinuous;
  final double lowerContinuous;
  final double upperContinuous;
  final int predCycleLenInt;
  final int lowerCycleLenInt;
  final int upperCycleLenInt;
  final CalendarDate? predictedDate;
  final CalendarDate? windowLowerDate;
  final CalendarDate? windowUpperDate;
  final double wMl;
  final double sigmaMl;
  final double gGate;
  final bool clipApplied;
  final bool crossedRaw;
  final bool crossedCal;
  final int cqrBucket;
  final DegradationLevel degradationLevel;
  final String? fallbackReason;
  final List<int> stageOrder;
  final Stage5CalibratedCqr? s5Ref;

  const Stage6FinalPrediction({
    required this.predContinuous,
    required this.lowerContinuous,
    required this.upperContinuous,
    required this.predCycleLenInt,
    required this.lowerCycleLenInt,
    required this.upperCycleLenInt,
    this.predictedDate,
    this.windowLowerDate,
    this.windowUpperDate,
    required this.wMl,
    required this.sigmaMl,
    required this.gGate,
    required this.clipApplied,
    required this.crossedRaw,
    required this.crossedCal,
    required this.cqrBucket,
    required this.degradationLevel,
    this.fallbackReason,
    this.stageOrder = const <int>[1, 2, 3, 4, 5, 6],
    this.s5Ref,
  });

  /// Zero-PII audit summary matching Blueprint §3.2 (`audit_schema: 2`).
  Map<String, Object?> toAuditMap({String? bundleSha256}) {
    final fallbackTriggered =
        degradationLevel == DegradationLevel.level1AdaptiveFallback ||
            degradationLevel == DegradationLevel.level2StatV1Emergency;
    final sha12 = (bundleSha256 != null && bundleSha256.length >= 12)
        ? bundleSha256.substring(0, 12)
        : null;
    return <String, Object?>{
      'audit_schema': 2,
      'engine_id': HybridEdgeAiEngine.staticEngineId,
      'effective_model': degradationLevel.id,
      'bundle_sha256_12': ?sha12,
      'fallback': <String, Object?>{
        'triggered': fallbackTriggered,
        'reason': fallbackReason,
      },
      'g': PyMath.roundTo(gGate, 6),
      'w_ml': PyMath.roundTo(wMl, 6),
      'sigma_ml': PyMath.roundTo(sigmaMl, 6),
      'cqr_bucket': cqrBucket,
      'clip_applied': clipApplied,
      'crossed_raw': crossedRaw,
      'crossed_cal': crossedCal,
      'pred_int': predCycleLenInt,
      'lower_int': lowerCycleLenInt,
      'upper_int': upperCycleLenInt,
      'stage_order': stageOrder,
    };
  }
}

/// Exact 3-element ascending Chernozhukov monotone rearrangement with crossing flag & permutation.
((double, double, double), bool, (int, int, int)) chernozhukovSort3(
  (double, double, double) vals,
) {
  final a = vals.$1;
  final b = vals.$2;
  final c = vals.$3;
  final crossed = (a > b) || (b > c);
  final list = <double>[a, b, c];
  final order = <int>[0, 1, 2];
  // Stable sort matching Python `sorted((0, 1, 2), key=lambda i: vals[i])`.
  if (list[order[0]] > list[order[1]]) {
    final tmp = order[0];
    order[0] = order[1];
    order[1] = tmp;
  }
  if (list[order[1]] > list[order[2]]) {
    final tmp = order[1];
    order[1] = order[2];
    order[2] = tmp;
  }
  if (list[order[0]] > list[order[1]]) {
    final tmp = order[0];
    order[0] = order[1];
    order[1] = tmp;
  }
  return (
    (list[order[0]], list[order[1]], list[order[2]]),
    crossed,
    (order[0], order[1], order[2]),
  );
}

/// Pure-Dart hybrid edge AI prediction engine enforcing the locked 6-step pipeline
/// and 4-state degradation chain (Level 0 / 0-B / 1 / 2).
final class HybridEdgeAiEngine implements CyclePredictionEngine {
  static const String staticEngineId = 'hybrid_edge_ai_v1';

  static final Set<String> registeredFeatureKeysV1 = Set<String>.unmodifiable(
    kFeatureKeysV1,
  );

  static final Set<FeatureRequirement> _requiredFeatures =
      Set<FeatureRequirement>.unmodifiable(<FeatureRequirement>{
    FeatureRequirement.cycles,
    FeatureRequirement.profile,
    FeatureRequirement.adaptiveState,
  });

  final AdaptiveV2Engine baseEngine;
  final FrozenResidualBundle? bundle;
  final String? bundleLoadError;
  final FusionConfig config;

  // Reusable scratch buffers for zero-allocation hot path.
  final Float32List _featScratch = Float32List(kFeatureKeysV1.length);
  final Float64List _rawQScratch = Float64List(3);

  HybridEdgeAiEngine({
    this.baseEngine = const AdaptiveV2Engine(),
    this.bundle,
    this.bundleLoadError,
    this.config = const FusionConfig(),
  });

  /// Constructs a [HybridEdgeAiEngine] using all 5 Fail-Closed verification gates.
  ///
  /// Never throws: on any gate failure, silently degrades to Level 1
  /// (`statistical_adaptive_v2`) with [bundleLoadError] recorded for audit.
  factory HybridEdgeAiEngine.fromAssets({
    required String manifestJson,
    required Uint8List weightsBytes,
    AdaptiveV2Engine baseEngine = const AdaptiveV2Engine(),
    Set<String>? registeredFeatureKeys,
    int maxBundleBytes = kDefaultMaxBundleBytes,
    FusionConfig config = const FusionConfig(),
  }) {
    try {
      final verified = PiqbV1Reader.verifyAndLoad(
        manifestJson: manifestJson,
        weightsBytes: weightsBytes,
        registeredFeatureKeys: registeredFeatureKeys ?? registeredFeatureKeysV1,
        maxBundleBytes: maxBundleBytes,
      );
      final cal = verified.calibration;
      final syncedCfg = FusionConfig(
        nLow: cal.nLow,
        nHigh: cal.nHigh,
        oodSigmaMult: config.oodSigmaMult,
        oodAbsCapDays: config.oodAbsCapDays,
        clipSigmaMult: cal.clampSigmaMult,
        minCqrWidth: config.minCqrWidth,
        lambdaVar: cal.lambdaVar,
        sigmaFloorAbs: config.sigmaFloorAbs,
        sigmaFloorRatio: cal.sigmaFloorRatio,
        minCycleDays: config.minCycleDays,
        maxCycleDays: config.maxCycleDays,
        minWindowWidth: config.minWindowWidth,
        maxWindowWidth: config.maxWindowWidth,
        alphaMode: config.alphaMode,
        residualMode: config.residualMode,
        enforcePhysiologicalLevel2: config.enforcePhysiologicalLevel2,
      );
      return HybridEdgeAiEngine(
        baseEngine: baseEngine,
        bundle: verified,
        config: syncedCfg,
      );
    } on PiqbVerificationException catch (e) {
      return HybridEdgeAiEngine(
        baseEngine: baseEngine,
        bundleLoadError: e.reasonCode,
        config: config,
      );
    } on Object catch (e) {
      return HybridEdgeAiEngine(
        baseEngine: baseEngine,
        bundleLoadError: 'unexpected_load_error:$e',
        config: config,
      );
    }
  }

  @override
  String get engineId => staticEngineId;

  @override
  Set<FeatureRequirement> get requiredFeatures => _requiredFeatures;

  // -------------------------------------------------------------------------
  // Strictly-ordered 6-step pipeline functions
  // -------------------------------------------------------------------------

  static Stage1BaseOutput stage1FromValues({
    required double qLoStat,
    required double q50Stat,
    required double qHiStat,
    required double sigmaPost,
    required double nEff,
    required double sdRawEb,
    FusionConfig config = const FusionConfig(),
    CalendarDate? periodStartDate,
    CalendarDate? referenceDate,
  }) {
    final baseValid = qLoStat.isFinite &&
        q50Stat.isFinite &&
        qHiStat.isFinite &&
        sigmaPost.isFinite &&
        sigmaPost > 0.0 &&
        nEff.isFinite &&
        nEff >= 0.0;
    final g = baseValid
        ? SpecialMath.hermiteSmoothstep(
            nEff,
            low: config.nLow,
            high: config.nHigh,
          )
        : 0.0;
    return Stage1BaseOutput(
      qLoStat: qLoStat,
      q50Stat: q50Stat,
      qHiStat: qHiStat,
      sigmaPost: sigmaPost,
      nEff: nEff,
      gGate: g,
      sdRawEb: sdRawEb,
      isColdstart: g <= 0.0,
      baseValid: baseValid,
      periodStartDate: periodStartDate,
      referenceDate: referenceDate,
    );
  }

  static Stage2RawResidual stage2ForwardAndOod(
    Stage1BaseOutput s1,
    List<double>? rawDelta, {
    FusionConfig config = const FusionConfig(),
    String? bundleError,
  }) {
    if (!s1.baseValid) {
      return Stage2RawResidual(
        s1: s1,
        rawDelta: const (0.0, 0.0, 0.0),
        oodTriggered: true,
        fallbackReason: 'base_invalid',
      );
    }
    if (s1.isColdstart) {
      return Stage2RawResidual(
        s1: s1,
        rawDelta: const (0.0, 0.0, 0.0),
        oodTriggered: false,
      );
    }
    if (bundleError != null) {
      return Stage2RawResidual(
        s1: s1,
        rawDelta: const (0.0, 0.0, 0.0),
        oodTriggered: true,
        fallbackReason: bundleError,
      );
    }
    if (rawDelta == null || rawDelta.length != 3) {
      return Stage2RawResidual(
        s1: s1,
        rawDelta: const (0.0, 0.0, 0.0),
        oodTriggered: true,
        fallbackReason: 'residual_shape_invalid',
      );
    }
    var d0 = rawDelta[0];
    final d1 = rawDelta[1];
    var d2 = rawDelta[2];
    if (!d0.isFinite || !d1.isFinite || !d2.isFinite) {
      return Stage2RawResidual(
        s1: s1,
        rawDelta: const (0.0, 0.0, 0.0),
        oodTriggered: true,
        fallbackReason: 'residual_non_finite',
      );
    }
    if (config.residualMode == 'relative_to_q50') {
      d0 = d0 - (s1.qLoStat - s1.q50Stat);
      d2 = d2 - (s1.qHiStat - s1.q50Stat);
    } else if (config.residualMode != 'relative_to_each_quantile') {
      throw ArgumentError('Unsupported residualMode=${config.residualMode}');
    }
    final oodThresh = math.min(
      config.oodSigmaMult * s1.sigmaPost,
      config.oodAbsCapDays,
    );
    final maxAbs = math.max(d0.abs(), math.max(d1.abs(), d2.abs()));
    if (maxAbs > oodThresh) {
      return Stage2RawResidual(
        s1: s1,
        rawDelta: const (0.0, 0.0, 0.0),
        oodTriggered: true,
        fallbackReason:
            'ood_residual_exceeds_${PyMath.fixedFormat(oodThresh, 2)}d',
      );
    }
    return Stage2RawResidual(
      s1: s1,
      rawDelta: (d0, d1, d2),
      oodTriggered: false,
    );
  }

  static Stage3ClippedResidual stage3PreCqrClip(
    Stage2RawResidual s2, {
    FusionConfig config = const FusionConfig(),
  }) {
    final s1 = s2.s1;
    if (s1.isColdstart || s2.oodTriggered || !s1.baseValid) {
      return Stage3ClippedResidual(
        s2: s2,
        scaledDelta: const (0.0, 0.0, 0.0),
        clippedDelta: const (0.0, 0.0, 0.0),
        qPreUnsorted: (s1.qLoStat, s1.q50Stat, s1.qHiStat),
        clipApplied: false,
        rhoClamp50: 1.0,
      );
    }
    final g = s1.gGate;
    final limit = config.clipSigmaMult * s1.sigmaPost;
    final sc0 = g * s2.rawDelta.$1;
    final sc1 = g * s2.rawDelta.$2;
    final sc2 = g * s2.rawDelta.$3;
    final cl0 = sc0 < -limit ? -limit : (sc0 > limit ? limit : sc0);
    final cl1 = sc1 < -limit ? -limit : (sc1 > limit ? limit : sc1);
    final cl2 = sc2 < -limit ? -limit : (sc2 > limit ? limit : sc2);
    final clipApplied = (sc0 - cl0).abs() > 1e-12 ||
        (sc1 - cl1).abs() > 1e-12 ||
        (sc2 - cl2).abs() > 1e-12;
    final rho50 = sc1.abs() <= 1e-12 ? 1.0 : (cl1 / sc1);
    return Stage3ClippedResidual(
      s2: s2,
      scaledDelta: (sc0, sc1, sc2),
      clippedDelta: (cl0, cl1, cl2),
      qPreUnsorted: (s1.qLoStat + cl0, s1.q50Stat + cl1, s1.qHiStat + cl2),
      clipApplied: clipApplied,
      rhoClamp50: rho50,
    );
  }

  static Stage4SortedPreCqr stage4SortPreCqr(Stage3ClippedResidual s3) {
    final (sortedQ, crossed, perm) = chernozhukovSort3(s3.qPreUnsorted);
    return Stage4SortedPreCqr(
      s3: s3,
      qPreSorted: sortedQ,
      crossedRaw: crossed,
      permRaw: perm,
    );
  }

  static Stage5CalibratedCqr stage5ApplyCqrAndSort(
    Stage4SortedPreCqr s4,
    CalibrationCqr? calibrator, {
    FusionConfig config = const FusionConfig(),
  }) {
    final s1 = s4.s3.s2.s1;
    if (s1.isColdstart) {
      if (calibrator != null && calibrator.hasColdstartCqr && s1.baseValid) {
        final adj = calibrator.applyColdstartAdjustment(
          s4.qPreSorted.$1,
          s4.qPreSorted.$3,
          minWidth: config.minCqrWidth,
        );
        final uns = (adj.qLo, s4.qPreSorted.$2, adj.qHi);
        final (sortedQ, crossedCal, _) = chernozhukovSort3(uns);
        return Stage5CalibratedCqr(
          s4: s4,
          qCalUnsorted: uns,
          qCalSorted: sortedQ,
          cqrBucket: -2,
          qLoFactor: calibrator.qLoCold,
          qHiFactor: calibrator.qHiCold,
          cScale: 1.0,
          crossedCal: crossedCal,
        );
      }
      return Stage5CalibratedCqr(
        s4: s4,
        qCalUnsorted: s4.qPreSorted,
        qCalSorted: s4.qPreSorted,
        cqrBucket: -1,
        qLoFactor: 0.0,
        qHiFactor: 0.0,
        cScale: 1.0,
        crossedCal: false,
      );
    }

    if (calibrator == null || s4.s3.s2.oodTriggered || !s1.baseValid) {
      return Stage5CalibratedCqr(
        s4: s4,
        qCalUnsorted: s4.qPreSorted,
        qCalSorted: s4.qPreSorted,
        cqrBucket: -1,
        qLoFactor: 0.0,
        qHiFactor: 0.0,
        cScale: 1.0,
        crossedCal: false,
      );
    }

    final qLoPre = s4.qPreSorted.$1;
    final q50Pre = s4.qPreSorted.$2;
    final qHiPre = s4.qPreSorted.$3;
    final w = math.max(qHiPre - qLoPre, config.minCqrWidth);
    final interp = calibrator.interpolate(s1.sdRawEb);
    final g = s1.gGate;
    final uns = (
      qLoPre - g * interp.qLo * w,
      q50Pre,
      qHiPre + g * interp.qHi * w,
    );
    final (sortedQ, crossedCal, _) = chernozhukovSort3(uns);
    return Stage5CalibratedCqr(
      s4: s4,
      qCalUnsorted: uns,
      qCalSorted: sortedQ,
      cqrBucket: interp.bucketIdx,
      qLoFactor: interp.qLo,
      qHiFactor: interp.qHi,
      cScale: interp.cScale,
      crossedCal: crossedCal,
    );
  }

  static CalendarDate _safePlusDays(CalendarDate base, int days) {
    final minDate = CalendarDate(CalendarDate.minYear, 1, 1);
    final maxDate = CalendarDate(CalendarDate.maxYear, 12, 31);
    final minDelta = base.daysUntil(minDate);
    final maxDelta = base.daysUntil(maxDate);
    final clamped = days < minDelta ? minDelta : (days > maxDelta ? maxDelta : days);
    return base.plusDays(clamped);
  }

  static Stage6FinalPrediction stage6FuseAndFinalize(
    Stage5CalibratedCqr s5, {
    FusionConfig config = const FusionConfig(),
    (double, double, double) Function()? statV1Fallback,
  }) {
    final s4 = s5.s4;
    final s3 = s4.s3;
    final s2 = s3.s2;
    final s1 = s2.s1;

    Stage6FinalPrediction emergencyFallback(String reason) {
      double fbLo;
      double fbPred;
      double fbHi;
      if (statV1Fallback != null) {
        final triple = statV1Fallback();
        fbLo = triple.$1;
        fbPred = triple.$2;
        fbHi = triple.$3;
      } else {
        final baseP = s1.q50Stat.isFinite ? s1.q50Stat : 28.0;
        fbPred = baseP
            .clamp(config.minCycleDays.toDouble(), config.maxCycleDays.toDouble());
        final halfW =
            (s1.sigmaPost.isFinite && s1.sigmaPost > 0.0 ? s1.sigmaPost : 4.0)
                .clamp(2.0, 12.0);
        fbLo = math.max(config.minCycleDays.toDouble(), fbPred - halfW);
        fbHi = math.min(config.maxCycleDays.toDouble(), fbPred + halfW);
      }
      if (!fbLo.isFinite || !fbPred.isFinite || !fbHi.isFinite) {
        fbLo = 17.5;
        fbPred = 28.0;
        fbHi = 38.5;
      }
      final (sortedTriple, _, _) = chernozhukovSort3((fbLo, fbPred, fbHi));
      fbLo = sortedTriple.$1;
      fbPred = sortedTriple.$2;
      fbHi = sortedTriple.$3;

      var pi = PyMath.roundHalfEven(fbPred)
          .clamp(config.minCycleDays, config.maxCycleDays);
      var li = PyMath.roundHalfEven(fbLo).clamp(config.minCycleDays, pi);
      var ui = PyMath.roundHalfEven(fbHi).clamp(pi, config.maxCycleDays);
      if (ui - li < config.minWindowWidth) {
        li = math.max(config.minCycleDays, pi - 1);
        ui = math.min(config.maxCycleDays, li + config.minWindowWidth);
      } else if (ui - li > config.maxWindowWidth) {
        final half = config.maxWindowWidth ~/ 2;
        li = math.max(config.minCycleDays, pi - half);
        ui = math.min(config.maxCycleDays, li + config.maxWindowWidth);
      }

      CalendarDate? pDate;
      CalendarDate? wlDate;
      CalendarDate? wuDate;
      final ps = s1.periodStartDate;
      if (ps != null) {
        pDate = _safePlusDays(ps, pi);
        final ref = s1.referenceDate;
        if (ref != null && pDate <= ref) {
          pDate = _safePlusDays(ref, 1);
          pi = ps.daysUntil(pDate);
          if (pi > config.maxCycleDays) {
            // ML2-009: Clamp width and sync continuous fields for extreme t
            // (e.g. t = 1200) while preserving frozen v1.0.0 hyb_475 (pi = 62).
            final half = config.maxWindowWidth ~/ 2;
            li = math.max(config.minCycleDays, pi - half);
            ui = math.max(pi, li + config.minWindowWidth);
            if (ui - li > config.maxWindowWidth) {
              ui = li + config.maxWindowWidth;
            }
            fbPred = pi.toDouble();
            fbLo = math.min(li.toDouble(), fbPred);
            fbHi = math.max(ui.toDouble(), fbPred);
          } else {
            li = math.min(li, pi);
            ui = math.max(ui, pi);
          }
        }
        wlDate = _safePlusDays(ps, li);
        wuDate = _safePlusDays(ps, ui);
      }

      final safeSigma =
          (s1.sigmaPost.isFinite && s1.sigmaPost > 0.0) ? s1.sigmaPost : 7.0;

      return Stage6FinalPrediction(
        predContinuous: fbPred,
        lowerContinuous: fbLo,
        upperContinuous: fbHi,
        predCycleLenInt: pi,
        lowerCycleLenInt: li,
        upperCycleLenInt: ui,
        predictedDate: pDate,
        windowLowerDate: wlDate,
        windowUpperDate: wuDate,
        wMl: 0.0,
        sigmaMl: safeSigma,
        gGate: 0.0,
        clipApplied: false,
        crossedRaw: s4.crossedRaw,
        crossedCal: s5.crossedCal,
        cqrBucket: -1,
        degradationLevel: DegradationLevel.level2StatV1Emergency,
        fallbackReason: reason,
        s5Ref: s5,
      );
    }

    if (!s1.baseValid) {
      return emergencyFallback('base_state_invalid');
    }

    final qLoCal = s5.qCalSorted.$1;
    final q50Cal = s5.qCalSorted.$2;
    final qHiCal = s5.qCalSorted.$3;

    DegradationLevel level;
    String? fbReason;
    double wMl;
    double sigmaMl;
    double loCont;
    double predCont;
    double hiCont;

    if (s1.isColdstart) {
      level = DegradationLevel.level0bColdstart;
      wMl = 0.0;
      sigmaMl = s1.sigmaPost;
      final (sorted, _, _) = chernozhukovSort3(
        (math.min(qLoCal, s1.q50Stat), s1.q50Stat, math.max(qHiCal, s1.q50Stat)),
      );
      loCont = sorted.$1;
      predCont = sorted.$2;
      hiCont = sorted.$3;
    } else if (s2.oodTriggered) {
      level = DegradationLevel.level1AdaptiveFallback;
      fbReason = s2.fallbackReason;
      wMl = 0.0;
      sigmaMl = s1.sigmaPost;
      final (sorted, _, _) =
          chernozhukovSort3((s1.qLoStat, s1.q50Stat, s1.qHiStat));
      loCont = sorted.$1;
      predCont = sorted.$2;
      hiCont = sorted.$3;
    } else {
      level = DegradationLevel.level0Hybrid;
      final hLo = math.max(q50Cal - qLoCal, 0.5);
      final hHi = math.max(qHiCal - q50Cal, 0.5);
      final sAsym = math.sqrt(0.5 * (hLo * hLo + hHi * hHi));
      final sigmaRaw = s5.cScale * sAsym;
      final lam = config.lambdaVar;
      final sigmaShrunk = math.sqrt(
        math.max(
          0.0,
          (1.0 - lam) * sigmaRaw * sigmaRaw +
              lam * s1.sigmaPost * s1.sigmaPost,
        ),
      );
      final sigmaFloor =
          math.max(config.sigmaFloorAbs, config.sigmaFloorRatio * s1.sigmaPost);
      sigmaMl = math.max(sigmaFloor, sigmaShrunk);

      final precStat = 1.0 / (s1.sigmaPost * s1.sigmaPost);
      final precMl = s1.gGate / (sigmaMl * sigmaMl);
      wMl = precMl / (precStat + precMl);
      predCont = s1.q50Stat + wMl * (q50Cal - s1.q50Stat);
      loCont = math.min(qLoCal, predCont);
      hiCont = math.max(qHiCal, predCont);
    }

    if (!predCont.isFinite || !loCont.isFinite || !hiCont.isFinite) {
      return emergencyFallback('non_finite_final_continuous');
    }

    final predInt = PyMath.roundHalfEven(predCont);
    final loInt = PyMath.roundHalfEven(loCont);
    final hiInt = PyMath.roundHalfEven(hiCont);

    CalendarDate? pDate;
    CalendarDate? wlDate;
    CalendarDate? wuDate;
    if (config.enforcePhysiologicalLevel2) {
      final widthInt = hiInt - loInt;
      // ML2-009: Reject lo < minCycleDays across all levels, and hi > maxCycleDays
      // on ML hybrid outputs (SkipTrackFw multi-cycle survival at CD60+ may
      // legitimately exceed 90d on L0-B/L1 fallback).
      final hiOk = level != DegradationLevel.level0Hybrid ||
          hiInt <= config.maxCycleDays;
      var ok = loInt >= config.minCycleDays &&
          hiOk &&
          predInt >= config.minCycleDays &&
          predInt <= config.maxCycleDays &&
          loInt <= predInt &&
          predInt <= hiInt &&
          widthInt >= config.minWindowWidth &&
          widthInt <= config.maxWindowWidth;
      final ps = s1.periodStartDate;
      if (ps != null) {
        pDate = _safePlusDays(ps, predInt);
        wlDate = _safePlusDays(ps, loInt);
        wuDate = _safePlusDays(ps, hiInt);
        final ref = s1.referenceDate;
        if (ref != null && pDate <= ref) {
          ok = false;
        }
      }
      if (!ok) {
        return emergencyFallback(
          'physiological_invariant_violation(lo=$loInt,pred=$predInt,hi=$hiInt)',
        );
      }
    } else {
      final ps = s1.periodStartDate;
      if (ps != null) {
        pDate = _safePlusDays(ps, predInt);
        wlDate = _safePlusDays(ps, loInt);
        wuDate = _safePlusDays(ps, hiInt);
      }
    }

    return Stage6FinalPrediction(
      predContinuous: predCont,
      lowerContinuous: loCont,
      upperContinuous: hiCont,
      predCycleLenInt: predInt,
      lowerCycleLenInt: loInt,
      upperCycleLenInt: hiInt,
      predictedDate: pDate,
      windowLowerDate: wlDate,
      windowUpperDate: wuDate,
      wMl: wMl,
      sigmaMl: sigmaMl,
      gGate: s1.gGate,
      clipApplied: s3.clipApplied,
      crossedRaw: s4.crossedRaw,
      crossedCal: s5.crossedCal,
      cqrBucket: s5.cqrBucket,
      degradationLevel: level,
      fallbackReason: fbReason,
      s5Ref: s5,
    );
  }

  /// Runs the locked 6-step sequential pipeline on a precomputed base snapshot.
  Stage6FinalPrediction runPipeline({
    required Stage1BaseOutput s1,
    required Float32List? featuresF32,
    List<double>? overrideRawDelta,
    (double, double, double) Function()? statV1Fallback,
  }) {
    List<double>? rawDelta;
    String? err = bundleLoadError;
    _rawQScratch.fillRange(0, _rawQScratch.length, 0.0);
    if (overrideRawDelta != null) {
      rawDelta = overrideRawDelta;
    } else if (!s1.isColdstart && s1.baseValid && err == null) {
      final b = bundle;
      if (b == null) {
        err = 'bundle_missing';
      } else if (b.numHeads != kRequiredNumHeads) {
        err = 'head_count_mismatch';
      } else if (featuresF32 == null || featuresF32.length != b.numFeatures) {
        err = 'feature_shape_invalid';
      } else {
        b.evalRaw(featuresF32, _rawQScratch);
        rawDelta = _rawQScratch;
      }
    }
    final s2 = stage2ForwardAndOod(
      s1,
      rawDelta,
      config: config,
      bundleError: err,
    );
    _rawQScratch.fillRange(0, _rawQScratch.length, 0.0);
    final s3 = stage3PreCqrClip(s2, config: config);
    final s4 = stage4SortPreCqr(s3);
    final s5 = stage5ApplyCqrAndSort(s4, bundle?.calibration, config: config);
    return stage6FuseAndFinalize(
      s5,
      config: config,
      statV1Fallback: statV1Fallback,
    );
  }

  @override
  PredictionResult? predict(PredictionContext context) {
    final prepared = baseEngine.buildStateFromContext(context);
    if (prepared == null) return null;
    final snap = baseEngine.predictAsOfDay(
      prepared.state,
      currentCycleDay: prepared.currentCycleDay,
    );
    final age = context.profile?.ageYearsAsOf(context.referenceDate);
    final feats = extractFeaturesV1(
      prepared.pastLegalCycles,
      prepared.state,
      ageYears: age,
    );
    final sdRawEb = feats['stat.sd_raw_eb']!;
    final qLoStat = config.alphaMode == 'asymmetric' ? snap.q12 : snap.q10;
    final qHiStat = config.alphaMode == 'asymmetric' ? snap.q92 : snap.q90;

    final s1 = stage1FromValues(
      qLoStat: qLoStat,
      q50Stat: snap.q50,
      qHiStat: qHiStat,
      sigmaPost: snap.sigmaPost,
      nEff: snap.nEff,
      sdRawEb: sdRawEb,
      config: config,
      periodStartDate: prepared.latestCycle.periodStart,
      referenceDate: context.referenceDate,
    );

    Float32List? xF32;
    if (!s1.isColdstart && bundle != null) {
      for (var i = 0; i < kFeatureKeysV1.length; i++) {
        _featScratch[i] = feats[kFeatureKeysV1[i]] ?? double.nan;
      }
      xF32 = _featScratch;
    }

    final finalPred = runPipeline(
      s1: s1,
      featuresF32: xF32,
      statV1Fallback: () =>
          StatV1Emergency.predictTriple(prepared.pastLegalCycles),
    );
    final start = prepared.latestCycle.periodStart;
    final predDate =
        finalPred.predictedDate ?? start.plusDays(finalPred.predCycleLenInt);
    final lowerDate =
        finalPred.windowLowerDate ?? start.plusDays(finalPred.lowerCycleLenInt);
    final upperDate =
        finalPred.windowUpperDate ?? start.plusDays(finalPred.upperCycleLenInt);
    final conf = (1.0 - finalPred.sigmaMl / 14.0).clamp(0.30, 0.95);
    final audit = finalPred.toAuditMap(bundleSha256: bundle?.weightsSha256);

    return PredictionResult(
      predictedDate: predDate,
      windowLower: lowerDate,
      windowUpper: upperDate,
      confidence: PyMath.roundTo(conf, 4),
      modelVersion: finalPred.degradationLevel.id,
      modelParamsJson: jsonEncode(audit),
    );
  }

  @override
  PredictionTrace? explain(PredictionContext context) {
    final prepared = baseEngine.buildStateFromContext(context);
    if (prepared == null) return null;
    final snap = baseEngine.predictAsOfDay(
      prepared.state,
      currentCycleDay: prepared.currentCycleDay,
    );
    final age = context.profile?.ageYearsAsOf(context.referenceDate);
    final feats = extractFeaturesV1(
      prepared.pastLegalCycles,
      prepared.state,
      ageYears: age,
    );
    final sdRawEb = feats['stat.sd_raw_eb']!;
    final qLoStat = config.alphaMode == 'asymmetric' ? snap.q12 : snap.q10;
    final qHiStat = config.alphaMode == 'asymmetric' ? snap.q92 : snap.q90;

    final s1 = stage1FromValues(
      qLoStat: qLoStat,
      q50Stat: snap.q50,
      qHiStat: qHiStat,
      sigmaPost: snap.sigmaPost,
      nEff: snap.nEff,
      sdRawEb: sdRawEb,
      config: config,
      periodStartDate: prepared.latestCycle.periodStart,
      referenceDate: context.referenceDate,
    );

    final xF32 = Float32List(kFeatureKeysV1.length);
    for (var i = 0; i < kFeatureKeysV1.length; i++) {
      xF32[i] = feats[kFeatureKeysV1[i]] ?? double.nan;
    }

    final finalPred = runPipeline(
      s1: s1,
      featuresF32: xF32,
      statV1Fallback: () =>
          StatV1Emergency.predictTriple(prepared.pastLegalCycles),
    );

    final steps = <PredictionTraceStep>[
      PredictionTraceStep(
        step: 1,
        name: 'base_log_nig_summary',
        value: NumericTraceStepValue(PyMath.roundTo(snap.q50, 2)),
        formula:
            'Log-NIG(n_eff=${PyMath.fixedFormat(snap.nEff, 2)}, sigma_post=${PyMath.fixedFormat(snap.sigmaPost, 2)}, skip_p1=${PyMath.fixedFormat(snap.pSingleCycle, 3)})',
        description: 'Adaptive Log-NIG statistical baseline.',
      ),
    ];

    final b = bundle;
    final s5 = finalPred.s5Ref;
    if (finalPred.degradationLevel == DegradationLevel.level0Hybrid &&
        b != null &&
        b.leafWeights != null &&
        s5 != null) {
      final shap = TreeShapCube.compute(b, xF32);
      final dual = TreeShapCube.dualChannelDecomposition(
        shap,
        gGate: finalPred.gGate,
        wMl: finalPred.wMl,
        rhoClamp50: s5.s4.s3.rhoClamp50,
        wStat: s1.qHiStat - s1.qLoStat,
        cScale: s5.cScale,
        qLoCqrFactor: s5.qLoFactor,
        qHiCqrFactor: s5.qHiFactor,
        wPreWidth: math.max(
          s5.s4.qPreSorted.$3 - s5.s4.qPreSorted.$1,
          config.minCqrWidth,
        ),
        permRaw: s5.s4.permRaw,
      );
      final ptFams = TreeShapCube.aggregateByFamily(
        dual.pointPhi,
        kFeatureKeysV1,
        familyMap: kDefaultFeatureFamilies,
      );
      steps.add(
        PredictionTraceStep(
          step: 2,
          name: 'hybrid_gating_fusion',
          value: NumericTraceStepValue(PyMath.roundTo(dual.pointTotal, 4)),
          formula:
              'g=${PyMath.fixedFormat(finalPred.gGate, 3)}, w_ML=${PyMath.fixedFormat(finalPred.wMl, 3)}, point_err=${dual.pointClosureErr.toStringAsExponential(2)}',
          description: 'Smooth Hermite gating and inverse-variance fusion.',
        ),
      );
      steps.add(
        PredictionTraceStep(
          step: 3,
          name: 'residual_point_drivers',
          value: NumericTraceStepValue(PyMath.roundTo(dual.pointTotal, 4)),
          formula: ptFams.entries
              .map((MapEntry<String, double> e) =>
                  '${e.key}(${PyMath.fixedFormat(e.value, 3)})')
              .join(' + '),
          description: 'Exact Cube-Fold TreeSHAP point attribution by family.',
        ),
      );
      steps.add(
        PredictionTraceStep(
          step: 4,
          name: 'residual_window_drivers',
          value: NumericTraceStepValue(PyMath.roundTo(dual.widthTotal, 3)),
          formula:
              'stat(${PyMath.fixedFormat(dual.widthBaseStat, 2)}) + tree(${PyMath.fixedFormat(dual.widthBaseTree, 2)}) + cqr(${PyMath.fixedFormat(dual.widthCqrMargin, 2)}), err=${dual.widthClosureErr.toStringAsExponential(2)}',
          description: 'Exact dual-channel 80% window width decomposition.',
        ),
      );
    } else {
      steps.add(
        PredictionTraceStep(
          step: 2,
          name: 'degradation_status',
          value: TextTraceStepValue(finalPred.degradationLevel.id),
          formula: 'reason=${finalPred.fallbackReason ?? "none"}',
          description:
              'Operating in ${finalPred.degradationLevel.id} mode.',
        ),
      );
    }

    return PredictionTrace(
      steps: steps,
      finalPrediction: PredictionTraceSummary(
        predictedCycleLength: finalPred.predContinuous,
        confidence: (1.0 - finalPred.sigmaMl / 14.0).clamp(0.30, 0.95),
        std: finalPred.sigmaMl,
        interval: 0.5 * (finalPred.upperContinuous - finalPred.lowerContinuous),
      ),
      algorithmStage: finalPred.degradationLevel == DegradationLevel.level0Hybrid
          ? 'hybrid_mq_v1'
          : finalPred.degradationLevel.id,
      bayesApplied: prepared.state.validCount >= 3,
      n: prepared.state.validCount,
      modelVersion: finalPred.degradationLevel.id,
    );
  }
}
