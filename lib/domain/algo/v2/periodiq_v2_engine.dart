// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_model_state.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_v2_engine.dart';
import 'package:periodiq/domain/algo/adaptive_v2/cusum_hawkins.dart';
import 'package:periodiq/domain/algo/adaptive_v2/log_nig_welford.dart';
import 'package:periodiq/domain/algo/algo_ovulation.dart';
import 'package:periodiq/domain/algo/cycle_prediction_engine.dart';
import 'package:periodiq/domain/algo/feature_requirement.dart';
import 'package:periodiq/domain/algo/hybrid/cqr_mondrian.dart';
import 'package:periodiq/domain/algo/hybrid/hybrid_edge_ai_engine.dart';
import 'package:periodiq/domain/algo/hybrid/piqb_v1_reader.dart';
import 'package:periodiq/domain/algo/hybrid/stat_v1_emergency.dart';
import 'package:periodiq/domain/algo/hybrid/treeshap_cube.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';
import 'package:periodiq/domain/algo/statistical_prediction_engine.dart';
import 'package:periodiq/domain/algo/v2/contracts_v2.dart';
import 'package:periodiq/domain/algo/v2/multimodal_fusion.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/cycle_signal.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/entities/ovulation_window.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/entities/weight_log.dart';

/// Configuration for the PeriodIQ v2.0.0 / App v4.1.0 Dual-Regime Multi-Modal Engine.
final class V2DualRegimeConfig {
  final String gateMode; // 'hard_n6' | 'smooth_n4_6'
  final String alphaMode; // 'asymmetric' | 'symmetric'
  final bool signalAwareOnly;
  final double oodSigmaMult;
  final double oodAbsCapDays;
  final double clipSigmaMult;
  final double lambdaVar;
  final double sigmaFloorAbs;
  final double sigmaFloorRatio;
  final bool enforcePhysiologicalLevel2;

  const V2DualRegimeConfig({
    this.gateMode = 'hard_n6',
    this.alphaMode = 'asymmetric',
    this.signalAwareOnly = true,
    this.oodSigmaMult = 4.0,
    this.oodAbsCapDays = 25.0,
    this.clipSigmaMult = 1.5,
    this.lambdaVar = 0.20,
    this.sigmaFloorAbs = 1.2,
    this.sigmaFloorRatio = 0.55,
    this.enforcePhysiologicalLevel2 = true,
  });

  FusionConfig toFusionConfig() => FusionConfig(
        nLow: 0.0,
        nHigh: 1.0,
        oodSigmaMult: oodSigmaMult,
        oodAbsCapDays: oodAbsCapDays,
        clipSigmaMult: clipSigmaMult,
        lambdaVar: lambdaVar,
        sigmaFloorAbs: sigmaFloorAbs,
        sigmaFloorRatio: sigmaFloorRatio,
        alphaMode: alphaMode,
        residualMode: 'relative_to_q50',
        enforcePhysiologicalLevel2: enforcePhysiologicalLevel2,
      );
}

double _requireCalibratorDouble(
  Map<String, Object?> map,
  String key,
  String context,
) {
  final raw = map[key];
  if (raw is! num) {
    throw PiqbVerificationException(
      'calibrator_schema_invalid',
      '$context.$key must be a number',
    );
  }
  return raw.toDouble();
}

/// Parses a `calibrator_v2.json` payload into a validated pure-Dart [CalibrationCqr].
CalibrationCqr parseCalibratorV2Json(String rawJson) {
  if (rawJson.length > kDefaultMaxManifestBytes ||
      (rawJson.length > kDefaultMaxManifestBytes ~/ 3 &&
          utf8.encode(rawJson).length > kDefaultMaxManifestBytes)) {
    throw const PiqbVerificationException(
      'calibrator_size_out_of_bounds',
      'calibrator JSON size exceeds $kDefaultMaxManifestBytes bytes',
    );
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } on FormatException catch (e) {
    throw PiqbVerificationException('calibrator_json_invalid', e.message);
  }
  if (decoded is! Map<String, Object?>) {
    throw const PiqbVerificationException(
      'calibrator_json_invalid',
      'Top-level calibrator JSON must be an object',
    );
  }
  try {
    final rawBuckets = decoded['buckets'];
    final rawGlobals = decoded['globals'];
    if (rawBuckets is! List<Object?> || rawBuckets.isEmpty) {
      throw const PiqbVerificationException(
        'calibrator_schema_invalid',
        'calibrator_v2.json buckets must be a non-empty array',
      );
    }
    if (rawGlobals is! Map<String, Object?>) {
      throw const PiqbVerificationException(
        'calibrator_schema_invalid',
        'calibrator_v2.json globals must be an object',
      );
    }
    final bList = <CalibrationBucket>[];
    var prevCenter = double.negativeInfinity;
    for (var i = 0; i < rawBuckets.length; i++) {
      final item = rawBuckets[i];
      if (item is! Map<String, Object?>) {
        throw PiqbVerificationException(
          'calibrator_schema_invalid',
          'calibrator bucket[$i] must be an object',
        );
      }
      final ctx = 'calibrator bucket[$i]';
      final center = _requireCalibratorDouble(item, 'center', ctx);
      final cScale = _requireCalibratorDouble(item, 'c_scale', ctx);
      final qLo = _requireCalibratorDouble(item, 'q_lo', ctx);
      final qHi = _requireCalibratorDouble(item, 'q_hi', ctx);
      if (!center.isFinite ||
          !cScale.isFinite ||
          !qLo.isFinite ||
          !qHi.isFinite) {
        throw PiqbVerificationException(
          'piqb_non_finite',
          'Non-finite calibrator bucket[$i]',
        );
      }
      if (cScale <= 0.0) {
        throw PiqbVerificationException(
          'piqb_format_invalid',
          'calibrator bucket[$i].c_scale=$cScale must be > 0',
        );
      }
      if (qLo.abs() > CalibrationCqr.maxAbsQuantileShift ||
          qHi.abs() > CalibrationCqr.maxAbsQuantileShift) {
        throw PiqbVerificationException(
          'piqb_format_invalid',
          'calibrator bucket[$i] q_lo=$qLo/q_hi=$qHi exceeds sanity bound '
              '+/-${CalibrationCqr.maxAbsQuantileShift}',
        );
      }
      if (center <= prevCenter) {
        throw PiqbVerificationException(
          'piqb_bucket_non_monotonic',
          'calibrator bucket centers must be strictly increasing at index $i',
        );
      }
      prevCenter = center;
      bList.add(
        CalibrationBucket(
          center: center,
          cScale: cScale,
          qLo: qLo,
          qHi: qHi,
        ),
      );
    }
    final csObj = decoded['coldstart_cqr'];
    if (csObj != null && csObj is! Map<String, Object?>) {
      throw const PiqbVerificationException(
        'calibrator_schema_invalid',
        'calibrator_v2.json coldstart_cqr must be an object or null',
      );
    }
    final cs = csObj as Map<String, Object?>?;
    final lambdaVar = _requireCalibratorDouble(rawGlobals, 'lambda_var', 'globals');
    final sigmaFloorRatio =
        _requireCalibratorDouble(rawGlobals, 'sigma_floor_ratio', 'globals');
    final clampSigmaMult =
        _requireCalibratorDouble(rawGlobals, 'clamp_sigma_mult', 'globals');
    final nLow = _requireCalibratorDouble(rawGlobals, 'n_low', 'globals');
    final nHigh = _requireCalibratorDouble(rawGlobals, 'n_high', 'globals');
    final zAlpha = _requireCalibratorDouble(rawGlobals, 'z_alpha', 'globals');
    final gatingMode =
        _requireCalibratorDouble(rawGlobals, 'gating_mode', 'globals');
    final reserved = _requireCalibratorDouble(rawGlobals, 'reserved', 'globals');

    var hasColdstartCqr = false;
    var qLoCold = 0.0;
    var qHiCold = 0.0;
    if (cs != null) {
      final rawEnabled = cs['enabled'];
      if (rawEnabled != null && rawEnabled is! bool) {
        throw const PiqbVerificationException(
          'calibrator_schema_invalid',
          'coldstart_cqr.enabled must be a boolean',
        );
      }
      hasColdstartCqr = (rawEnabled as bool?) ?? false;
      final rawQLoCold = cs['q_lo_cold'];
      if (rawQLoCold != null && rawQLoCold is! num) {
        throw const PiqbVerificationException(
          'calibrator_schema_invalid',
          'coldstart_cqr.q_lo_cold must be a number',
        );
      }
      final rawQHiCold = cs['q_hi_cold'];
      if (rawQHiCold != null && rawQHiCold is! num) {
        throw const PiqbVerificationException(
          'calibrator_schema_invalid',
          'coldstart_cqr.q_hi_cold must be a number',
        );
      }
      qLoCold = (rawQLoCold as num?)?.toDouble() ?? 0.0;
      qHiCold = (rawQHiCold as num?)?.toDouble() ?? 0.0;
    }
    if (!lambdaVar.isFinite ||
        !sigmaFloorRatio.isFinite ||
        !clampSigmaMult.isFinite ||
        !nLow.isFinite ||
        !nHigh.isFinite ||
        !zAlpha.isFinite ||
        !gatingMode.isFinite ||
        !reserved.isFinite ||
        !qLoCold.isFinite ||
        !qHiCold.isFinite) {
      throw const PiqbVerificationException(
        'piqb_non_finite',
        'Non-finite calibrator global hyperparameters',
      );
    }
    if (lambdaVar < 0.0 ||
        lambdaVar > 1.0 ||
        sigmaFloorRatio < 0.0 ||
        sigmaFloorRatio > 2.0 ||
        clampSigmaMult <= 0.0 ||
        nLow < 0.0 ||
        nHigh < nLow ||
        zAlpha <= 0.0 ||
        qLoCold.abs() > CalibrationCqr.maxAbsQuantileShift ||
        qHiCold.abs() > CalibrationCqr.maxAbsQuantileShift) {
      throw const PiqbVerificationException(
        'piqb_format_invalid',
        'Out-of-range calibrator global hyperparameters',
      );
    }
    final cal = CalibrationCqr(
      buckets: bList,
      lambdaVar: lambdaVar,
      sigmaFloorRatio: sigmaFloorRatio,
      clampSigmaMult: clampSigmaMult,
      nLow: nLow,
      nHigh: nHigh,
      zAlpha: zAlpha,
      gatingMode: gatingMode,
      reserved: reserved,
      hasColdstartCqr: hasColdstartCqr,
      qLoCold: qLoCold,
      qHiCold: qHiCold,
    );
    PiqbV1Reader.validateCalibrationCqr(cal);
    return cal;
  } on PiqbVerificationException {
    rethrow;
  } on Object catch (e) {
    throw PiqbVerificationException(
      'calibrator_schema_invalid',
      'Malformed calibrator fields: $e',
    );
  }
}

/// Single ergonomic facade for **PeriodIQ ML v2.0.0 / App v4.1.0**.
///
/// Implements [CyclePredictionEngine] for seamless integration with
/// `SqlitePredictionRepository` and exposes [predictMultiModal] for direct
/// multi-signal parity testing.
///
/// - Default production champion: `v2_layer12_cqr` via
///   [PeriodiqV2Engine.fromCalibratorJson].
/// - Optional mature ML (`n >= 6`, `signalAwareOnly: true`):
///   [PeriodiqV2Engine.withMatureMlAssets].
/// - 5-level Fail-Closed fallback:
///   (L0) `v2_layer12_cqr` / verified `hybrid_mq_v2_signal_aware`
///   -> (L0-B) coldstart/skeleton-only Layer 1+2 (`g=0`)
///   -> (L1) `adaptive-v2-fallback` on PIQB gate/OOD error
///   -> (L2) `stat-v1-emergency` on non-finite/physiological violation
///   -> (L3) outer `try/catch` fallback to [StatisticalPredictionEngine].
final class PeriodiqV2Engine implements CyclePredictionEngine {
  static const String staticEngineId = 'periodiq_v2_dual_regime';
  static const String defaultChampionModelId = 'v2_layer12_cqr';
  static const String matureMlModelId = 'hybrid_mq_v2_signal_aware';

  static final Set<FeatureRequirement> _requiredFeatures =
      Set<FeatureRequirement>.unmodifiable(<FeatureRequirement>{
    FeatureRequirement.cycles,
    FeatureRequirement.profile,
    FeatureRequirement.adaptiveState,
    FeatureRequirement.weightLogs,
    FeatureRequirement.cycleSignals,
  });

  static final Set<String> registeredFeatureKeysV2 = Set<String>.unmodifiable(
    kFeatureKeysV2,
  );

  final MultiModalFusion fusion;
  final CalibrationCqr? calibrator;
  final FrozenResidualBundle? bundle;
  final String? bundleLoadError;
  final V2DualRegimeConfig config;
  late final FusionConfig _fusionCfg = config.toFusionConfig();
  final Float64List _rawQScratch = Float64List(3);

  PeriodiqV2Engine({
    this.fusion = const MultiModalFusion(),
    this.calibrator,
    this.bundle,
    this.bundleLoadError,
    this.config = const V2DualRegimeConfig(),
  });

  /// Constructs a `v2_layer12_cqr` engine from `calibrator_v2.json`.
  factory PeriodiqV2Engine.fromCalibratorJson(
    String calibratorJson, {
    V2DualRegimeConfig config = const V2DualRegimeConfig(),
  }) =>
      PeriodiqV2Engine(
        calibrator: parseCalibratorV2Json(calibratorJson),
        config: config,
      );

  /// Executes all 5 Fail-Closed verification gates allowing bundle schema major
  /// `1` or `2` (without modifying frozen v1.0.0 `PiqbV1Reader.verifyAndLoad`).
  static FrozenResidualBundle verifyAndLoadV2({
    required String manifestJson,
    required Uint8List weightsBytes,
    Set<String>? registeredFeatureKeys,
    int maxBundleBytes = kDefaultMaxBundleBytes,
  }) =>
      PiqbV1Reader.verifyAndLoadSchema(
        manifestJson: manifestJson,
        weightsBytes: weightsBytes,
        allowedSchemaMajors: const <int>{1, 2},
        registeredFeatureKeys: registeredFeatureKeys ?? registeredFeatureKeysV2,
        expectedFeatureKeys: registeredFeatureKeys == null ||
                identical(registeredFeatureKeys, registeredFeatureKeysV2)
            ? kFeatureKeysV2
            : null,
        maxBundleBytes: maxBundleBytes,
      );

  /// Constructs an optional Dual-Regime engine loading `F=14` `PIQB v1` assets
  /// through all 5 Fail-Closed verification gates (never throws).
  factory PeriodiqV2Engine.withMatureMlAssets({
    required String manifestJson,
    required Uint8List weightsBytes,
    CalibrationCqr? fallbackCalibrator,
    V2DualRegimeConfig config = const V2DualRegimeConfig(
      signalAwareOnly: true,
    ),
    Set<String>? registeredFeatureKeys,
    int maxBundleBytes = kDefaultMaxBundleBytes,
  }) {
    try {
      final verified = verifyAndLoadV2(
        manifestJson: manifestJson,
        weightsBytes: weightsBytes,
        registeredFeatureKeys: registeredFeatureKeys ?? registeredFeatureKeysV2,
        maxBundleBytes: maxBundleBytes,
      );
      return PeriodiqV2Engine(
        calibrator: fallbackCalibrator ?? verified.calibration,
        bundle: verified,
        config: config,
      );
    } on PiqbVerificationException catch (e) {
      return PeriodiqV2Engine(
        calibrator: fallbackCalibrator,
        bundleLoadError: e.reasonCode,
        config: config,
      );
    } on Object catch (e) {
      return PeriodiqV2Engine(
        calibrator: fallbackCalibrator,
        bundleLoadError: 'unexpected_load_error:$e',
        config: config,
      );
    }
  }

  @override
  String get engineId => staticEngineId;

  @override
  Set<FeatureRequirement> get requiredFeatures => _requiredFeatures;

  /// Exact v2.0 Stage 1 construction matching Python `v2_mature_hybrid._make_v2_stage1`.
  static Stage1BaseOutput makeV2Stage1({
    required double qLoL12,
    required double q50L12,
    required double qHiL12,
    required double sigmaL12,
    required int nValid,
    required double nEff,
    required double sdRawEb,
    required int activeModalityMask,
    V2DualRegimeConfig config = const V2DualRegimeConfig(),
    CalendarDate? periodStartDate,
    CalendarDate? referenceDate,
  }) {
    final baseValid = qLoL12.isFinite &&
        q50L12.isFinite &&
        qHiL12.isFinite &&
        sigmaL12.isFinite &&
        sigmaL12 > 0.0 &&
        nEff.isFinite &&
        nEff >= 0.0;
    double g;
    if (!baseValid) {
      g = 0.0;
    } else if (config.signalAwareOnly && activeModalityMask == 0) {
      g = 0.0;
    } else {
      g = computeDualRegimeGate(nValid, nEff, mode: config.gateMode);
    }
    return Stage1BaseOutput(
      qLoStat: qLoL12,
      q50Stat: q50L12,
      qHiStat: qHiL12,
      sigmaPost: sigmaL12,
      nEff: nEff,
      gGate: g,
      sdRawEb: sdRawEb,
      isColdstart: g <= 0.0,
      baseValid: baseValid,
      periodStartDate: periodStartDate,
      referenceDate: referenceDate,
    );
  }

  /// Runs the Dual-Regime Layer 1+2 -> optional Layer 3 `F=14` locked 6-step pipeline.
  ///
  /// Matches Python `V2DualRegimePredictor.predict_single` bit-for-bit.
  Stage6FinalPrediction predictFromStageInputs({
    required double qLoL12,
    required double q50L12,
    required double qHiL12,
    required double sigmaL12,
    required int nValid,
    required double nEff,
    required double sdRawEb,
    required Float32List featuresV2,
    int? activeModalityMask,
    CalendarDate? periodStartDate,
    CalendarDate? referenceDate,
    (double, double, double) Function()? statV1Fallback,
  }) {
    if (featuresV2.length != kFeatureKeysV2.length) {
      throw ArgumentError(
        'Expected ${kFeatureKeysV2.length} features, got ${featuresV2.length}',
      );
    }
    final mask = activeModalityMask ??
        (featuresV2[13].isFinite ? featuresV2[13].toInt() : 0);

    var s1 = makeV2Stage1(
      qLoL12: qLoL12,
      q50L12: q50L12,
      qHiL12: qHiL12,
      sigmaL12: sigmaL12,
      nValid: nValid,
      nEff: nEff,
      sdRawEb: sdRawEb,
      activeModalityMask: mask,
      config: config,
      periodStartDate: periodStartDate,
      referenceDate: referenceDate,
    );

    List<double>? rawQ;
    String? err;
    final b = bundle;
    _rawQScratch.fillRange(0, _rawQScratch.length, 0.0);
    // ML2-003: Capture maturity eligibility before mutating `s1` when assets
    // are absent/corrupt so `audit.fallback` accurately fires on load errors.
    final wasMatureEligible = !s1.isColdstart;
    if (s1.isColdstart || b == null) {
      if (b == null && wasMatureEligible) {
        if (bundleLoadError != null) {
          err = bundleLoadError;
        } else {
          // Option A (`ML2-002`): dormant PIQB stays coldstart (`g=0`, `cqrBucket=-1`).
          s1 = Stage1BaseOutput(
            qLoStat: s1.qLoStat,
            q50Stat: s1.q50Stat,
            qHiStat: s1.qHiStat,
            sigmaPost: s1.sigmaPost,
            nEff: s1.nEff,
            gGate: 0.0,
            sdRawEb: s1.sdRawEb,
            isColdstart: true,
            baseValid: s1.baseValid,
            periodStartDate: s1.periodStartDate,
            referenceDate: s1.referenceDate,
          );
        }
      }
    } else if (bundleLoadError != null) {
      err = bundleLoadError;
    } else if (b.numHeads != kRequiredNumHeads) {
      err = 'head_count_mismatch';
    } else {
      b.evalRaw(featuresV2, _rawQScratch);
      rawQ = _rawQScratch;
    }

    final effCalibrator = calibrator ?? b?.calibration;
    final s2 = HybridEdgeAiEngine.stage2ForwardAndOod(
      s1,
      rawQ,
      config: _fusionCfg,
      bundleError: err,
    );
    _rawQScratch.fillRange(0, _rawQScratch.length, 0.0);
    final s3 = HybridEdgeAiEngine.stage3PreCqrClip(s2, config: _fusionCfg);
    final s4 = HybridEdgeAiEngine.stage4SortPreCqr(s3);
    final s5 = HybridEdgeAiEngine.stage5ApplyCqrAndSort(
      s4,
      effCalibrator,
      config: _fusionCfg,
    );
    return HybridEdgeAiEngine.stage6FuseAndFinalize(
      s5,
      config: _fusionCfg,
      statV1Fallback: statV1Fallback,
    );
  }

  /// Sanitizes optional S1 self-report prior fields individually (`ALGO-006`).
  ///
  /// Drops malformed/out-of-range fields rather than throwing so a single bad
  /// persisted profile column cannot downgrade the entire v2 engine to L3
  /// `bayesian_v1` in Release AOT builds (where `VaultProfile` asserts are
  /// stripped).
  static OnboardingPrior? sanitizeOnboardingPrior({
    double? typicalCycleDays,
    String? selfRegularity,
  }) {
    final double? safeTypical = VaultProfile.sanitizeTypicalCycleDays(
      typicalCycleDays,
    );
    final String? safeReg = VaultProfile.sanitizeSelfRegularity(
      selfRegularity,
    );
    if (safeTypical == null && safeReg == null) {
      return null;
    }
    return OnboardingPrior(
      typicalCycleDays: safeTypical,
      selfRegularity: safeReg,
    );
  }

  /// Strategy interface entry point consuming standard [PredictionContext].
  ///
  /// Populates `ovulationWindow`, `ovulationEstimate`, `trace`, and v4.1
  /// `metadata` keys, with outer Level-3 Fail-Closed fallback to
  /// [StatisticalPredictionEngine].
  @override
  PredictionResult? predict(PredictionContext context) {
    try {
      final safe = context.asOfReferenceDate();
      final rawCycles = safe.cycles;
      if (rawCycles == null || rawCycles.isEmpty) {
        return null;
      }

      final sorted = List<Cycle>.of(rawCycles)
        ..sort((Cycle a, Cycle b) {
          final cmp = a.periodStart.compareTo(b.periodStart);
          if (cmp != 0) return cmp;
          return (a.id ?? 0).compareTo(b.id ?? 0);
        });

      final normalizedCycles = <CycleV2>[];
      CalendarDate? prevStart;
      for (final c in sorted) {
        double? effLen = c.cycleLength;
        if (effLen != null && !effLen.isFinite) {
          effLen = null;
        }
        if (effLen == null && prevStart != null) {
          final gap = PyMath.daysBetween(prevStart, c.periodStart);
          if (gap >= LogNigWelford.minCycleDays &&
              gap <= LogNigWelford.maxCycleDays) {
            effLen = gap.toDouble();
          }
        }
        prevStart = c.periodStart;
        // ALGO-006: Sanitize optional cycle fields per row so a single
        // malformed row never collapses the entire v2 engine to L3 bayesian_v1.
        final CalendarDate? sanitizedEnd =
            (c.periodEnd != null && !(c.periodEnd! < c.periodStart))
                ? c.periodEnd
                : null;
        final int? sanitizedPeriodDays =
            (sanitizedEnd != null && c.periodDays != null && c.periodDays! >= 1)
                ? c.periodDays
                : null;
        final int sanitizedDisruptorFlags =
            c.disruptorFlags < 0 ? kDisruptorNone : c.disruptorFlags;
        normalizedCycles.add(
          CycleV2(
            id: c.id,
            periodStart: c.periodStart,
            periodEnd: sanitizedEnd,
            cycleLength: effLen,
            periodDays: sanitizedPeriodDays,
            isAnomalous: c.isAnomalous,
            disruptorFlags: sanitizedDisruptorFlags,
          ),
        );
      }

      final profile = safe.profile;
      final OnboardingPrior? onboarding = sanitizeOnboardingPrior(
        typicalCycleDays: profile?.typicalCycleDays,
        selfRegularity: profile?.selfRegularity,
      );

      final tzObs = <TimezoneObservation>[];
      final mucusLogs = <CervicalMucusLog>[];
      final ppgReadings = <PpgRhrReading>[];
      final signals = safe.cycleSignals;
      if (signals != null) {
        for (final sig in signals) {
          switch (sig.signalType) {
            case CycleSignal.typeTzOffsetMin:
              final numVal = sig.valueNum;
              if (numVal != null && numVal.isFinite) {
                final int offsetMin = numVal.round();
                if (offsetMin >= -720 && offsetMin <= 840) {
                  tzObs.add(
                    TimezoneObservation(
                      observedDate: sig.recordedDate,
                      utcOffsetMinutes: offsetMin,
                    ),
                  );
                }
              }
            case CycleSignal.typeCervicalMucus:
              final tier = sig.valueText;
              if (tier != null && kMucusTiers.contains(tier)) {
                mucusLogs.add(
                  CervicalMucusLog(
                    recordedDate: sig.recordedDate,
                    tier: tier,
                  ),
                );
              }
            case CycleSignal.typePpgRhr:
              final bpm = sig.valueNum;
              final sqi = sig.sqi;
              if (bpm != null &&
                  sqi != null &&
                  sig.accepted &&
                  bpm.isFinite &&
                  sqi.isFinite &&
                  sqi >= kPpgSqiMinAccepted &&
                  sqi <= 1.0 &&
                  bpm >= kPpgBpmMinAccepted &&
                  bpm <= kPpgBpmMaxAccepted) {
                ppgReadings.add(
                  PpgRhrReading(
                    recordedDate: sig.recordedDate,
                    bpm: bpm,
                    sqi: sqi,
                    accepted: true,
                  ),
                );
              }
          }
        }
      }

      final mmCtx = MultiModalPredictionContext(
        referenceDate: safe.referenceDate,
        cycles: normalizedCycles,
        dailyRecords: safe.dailyRecords ?? const <DailyRecord>[],
        profile: profile,
        onboardingPrior: onboarding,
        weightLogs: safe.weightLogs ?? const <WeightLog>[],
        timezoneObservations: tzObs,
        mucusLogs: mucusLogs,
        ppgReadings: ppgReadings,
        adaptiveState: safe.adaptiveState,
        extraSignals: safe.extraSignals,
      );

      final computed = _predictMultiModalInternal(mmCtx);
      if (computed == null) {
        return const StatisticalPredictionEngine().predict(context);
      }
      final baseResult = computed.result;
      final l12 = computed.l12;

      final periodDaysHistory = normalizedCycles
          .where(
            (CycleV2 c) =>
                c.periodEnd != null && c.periodDays != null && c.periodDays! >= 1,
          )
          .map((CycleV2 c) => c.periodDays!.toDouble())
          .toList(growable: false);
      final int? predictedPeriodDays = periodDaysHistory.isEmpty
          ? null
          : PyMath.intRound(PyMath.median(periodDaysHistory));

      final latest = normalizedCycles.last;
      final calendarEstimate = AlgoOvulation.compute(
        predictedPeriodDate: baseResult.predictedDate,
        currentPeriodStart: latest.periodStart,
        currentPeriodEnd: latest.periodEnd,
        cycleStd: (baseResult.trace?.finalPrediction.std ?? 2.8),
        predictedPeriodDays: predictedPeriodDays,
        confidence: baseResult.confidence,
        clampPastBleed: true,
      );
      // ML2-008: Preserve mucus/PPG anchored ovulation windows instead of
      // letting calendar fallback overwrite them.
      final ovulationEstimate = _resolveOvulationEstimate(
        calendarEstimate: calendarEstimate,
        l12: l12,
        currentPeriodStart: latest.periodStart,
        currentPeriodEnd: latest.periodEnd,
        predictedPeriodDate: baseResult.predictedDate,
        predictedPeriodDays: predictedPeriodDays,
        fallbackStd: baseResult.trace?.finalPrediction.std ?? 2.8,
      );

      return PredictionResult(
        predictedDate: baseResult.predictedDate,
        windowLower: baseResult.windowLower,
        windowUpper: baseResult.windowUpper,
        confidence: baseResult.confidence,
        ovulationWindow: ovulationEstimate.ovulationWindow,
        ovulationEstimate: ovulationEstimate,
        modelVersion: baseResult.modelVersion,
        modelParamsJson: baseResult.modelParamsJson,
        trace: baseResult.trace,
        metadata: baseResult.metadata,
      );
    } on Object {
      // Level 3 outer Fail-Closed fallback to frozen v1 statistical engine.
      return const StatisticalPredictionEngine().predict(context);
    }
  }

  @override
  PredictionTrace? explain(PredictionContext context) {
    try {
      final result = predict(context);
      if (result?.trace != null) {
        return result!.trace;
      }
      return const StatisticalPredictionEngine().explain(context);
    } on Object {
      return const StatisticalPredictionEngine().explain(context);
    }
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

  static OvulationEstimate _resolveOvulationEstimate({
    required OvulationEstimate calendarEstimate,
    required MultiModalPredictionResult l12,
    required CalendarDate currentPeriodStart,
    required CalendarDate? currentPeriodEnd,
    required CalendarDate predictedPeriodDate,
    required int? predictedPeriodDays,
    required double fallbackStd,
  }) {
    final anchored = l12.snapshot.ovulationWindow;
    if (!l12.snapshot.isAnchored ||
        anchored == null ||
        anchored.tier != OvulationConfidenceTier.anchored ||
        anchored.ovulationDayOffset == null ||
        !anchored.ovulationDayOffset!.isFinite ||
        !(predictedPeriodDate > currentPeriodStart)) {
      return calendarEstimate;
    }

    // `ovulationDayOffset` from CervicalMucusDetector / PpgRhrDetector is a
    // 1-based cycle day (`periodStart.daysUntil(date) + 1`).
    final ovOffsetDays = PyMath.roundHalfEven(anchored.ovulationDayOffset!) - 1;
    final ovDay = _safePlusDays(currentPeriodStart, ovOffsetDays);
    if (!(ovDay > currentPeriodStart) || !(ovDay < predictedPeriodDate)) {
      return calendarEstimate;
    }

    final winStartRaw = anchored.windowStartOffset != null
        ? _safePlusDays(
            currentPeriodStart,
            PyMath.roundHalfEven(anchored.windowStartOffset!) - 1,
          )
        : _safePlusDays(ovDay, -2);
    final winEndRaw = anchored.windowEndOffset != null
        ? _safePlusDays(
            currentPeriodStart,
            PyMath.roundHalfEven(anchored.windowEndOffset!) - 1,
          )
        : _safePlusDays(ovDay, 1);

    final CalendarDate? bleedEnd =
        currentPeriodEnd ?? calendarEstimate.currentPeriodPredictedEnd;
    final PeriodEndBasis? follicularBasis = currentPeriodEnd != null
        ? PeriodEndBasis.actual
        : (bleedEnd != null ? PeriodEndBasis.predicted : null);

    var winStart = winStartRaw < currentPeriodStart
        ? currentPeriodStart
        : winStartRaw;
    var winEnd = winEndRaw < predictedPeriodDate
        ? winEndRaw
        : _safePlusDays(predictedPeriodDate, -1);
    if (bleedEnd != null) {
      final minAfterBleed = _safePlusDays(bleedEnd, 1);
      if (winStart < minAfterBleed && winEnd >= minAfterBleed) {
        winStart = minAfterBleed;
      }
    }
    if (winStart > ovDay) winStart = ovDay;
    if (winEnd < ovDay) winEnd = ovDay;

    final phaseSpans = <CyclePhaseSpan>[];
    if (bleedEnd != null) {
      final fs = _safePlusDays(bleedEnd, 1);
      final fe = _safePlusDays(winStart, -1);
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
    final ls = _safePlusDays(winEnd, 1);
    final le = _safePlusDays(predictedPeriodDate, -1);
    if (!(ls > le)) {
      phaseSpans.add(
        CyclePhaseSpan(
          phase: CyclePhase.luteal,
          basis: null,
          range: DateRange(start: ls, end: le),
        ),
      );
    }

    final sigmaVal = anchored.sigmaO.isFinite && anchored.sigmaO >= 0.0
        ? anchored.sigmaO
        : fallbackStd;
    final sigmaRounded = PyMath.roundTo(math.max(sigmaVal, 0.0), 2);
    final basisLabel = l12.fusedAnchorSources.isEmpty
        ? 'anchored'
        : l12.fusedAnchorSources.join('+');

    return OvulationEstimate(
      available: true,
      ovulationWindow: OvulationWindow(
        ovulationDay: ovDay,
        windowStart: winStart,
        windowEnd: winEnd,
        sigmaDays: sigmaRounded,
        confidence: anchored.confidence,
      ),
      sigmaDays: sigmaRounded,
      phaseSpans: List<CyclePhaseSpan>.unmodifiable(phaseSpans),
      predictedPeriodDays: predictedPeriodDays,
      currentPeriodPredictedEnd: calendarEstimate.currentPeriodPredictedEnd,
      nextPeriodPredictedEnd: calendarEstimate.nextPeriodPredictedEnd,
      predictedPeriodWindows: calendarEstimate.predictedPeriodWindows,
      basis: basisLabel,
    );
  }

  /// Ergonomic single-call multi-modal prediction from [MultiModalPredictionContext].
  PredictionResult? predictMultiModal(MultiModalPredictionContext context) =>
      _predictMultiModalInternal(context)?.result;

  ({PredictionResult result, MultiModalPredictionResult l12})?
      _predictMultiModalInternal(MultiModalPredictionContext context) {
    final safe = context.asOfReferenceDate();
    if (safe.cycles.isEmpty) return null;

    final sorted = List<CycleV2>.of(safe.cycles)
      ..sort((CycleV2 a, CycleV2 b) {
        final cmp = a.periodStart.compareTo(b.periodStart);
        if (cmp != 0) return cmp;
        return (a.id ?? 0).compareTo(b.id ?? 0);
      });

    final age = safe.profile?.ageYearsAsOf(safe.referenceDate);
    var state = safe.adaptiveState ??
        buildInitialStateWithS1(age: age, onboarding: safe.onboardingPrior);
    final pastLegal = <double>[];
    final pastDisruptors = <int>[];
    final disruptorDates =
        AdaptiveV2Engine.extractDisruptorDates(safe.extraSignals);

    if (safe.adaptiveState == null) {
      for (var i = 0; i < sorted.length; i++) {
        final c = sorted[i];
        final len = c.cycleLength;
        if (len != null &&
            len.isFinite &&
            len >= LogNigWelford.minCycleDays &&
            len <= LogNigWelford.maxCycleDays) {
          // SEAM2-002: event flags on cycle i-1 mask the interval ending at
          // start[i]. SEAM2-003: do not suppress legal [7..90] intervals based
          // on stat-v1's >14d median heuristic (`c.isAnomalous`) so CUSUM adapts.
          final prev = i > 0 ? sorted[i - 1] : null;
          final prevFlags = prev != null ? prev.disruptorFlags : kDisruptorNone;
          final prevHasSignal =
              prev != null && disruptorDates.contains(prev.periodStart);
          final prevDisrupted = prevFlags != 0 || prevHasSignal;
          state = fusion.ingestCycle(
            state,
            len,
            isAnomalous: prevDisrupted,
            disruptorFlags: prevFlags,
            cycleStartIso: c.periodStart.toIso(),
          ).state;
          if (!prevDisrupted) {
            pastLegal.add(len);
          }
          pastDisruptors.add(
            prevDisrupted ? (prevFlags != 0 ? prevFlags : 1) : kDisruptorNone,
          );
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
          final prevFlags = prev != null ? prev.disruptorFlags : kDisruptorNone;
          final prevHasSignal =
              prev != null && disruptorDates.contains(prev.periodStart);
          final prevDisrupted = prevFlags != 0 || prevHasSignal;
          if (!prevDisrupted) {
            pastLegal.add(len);
          }
          pastDisruptors.add(
            prevDisrupted ? (prevFlags != 0 ? prevFlags : 1) : kDisruptorNone,
          );
        }
      }
    }

    final latest = sorted.last;
    final latestHasSignal = disruptorDates.contains(latest.periodStart);
    final latestDisrupted = latest.disruptorFlags != 0 || latestHasSignal;
    final currentDisruptorFlags = latest.disruptorFlags != 0
        ? latest.disruptorFlags
        : (latestHasSignal ? 1 : kDisruptorNone);
    final currentCd =
        math.max(1, latest.periodStart.daysUntil(safe.referenceDate) + 1);

    final wDelta = computeWeightDelta90dPct(safe.weightLogs, safe.referenceDate);
    final tzJump = computeTzShiftHours(
      safe.timezoneObservations,
      latest.periodStart,
      safe.referenceDate,
    );

    final mucusObs = safe.mucusLogs
        .where((CervicalMucusLog m) => m.recordedDate >= latest.periodStart)
        .map(
          (CervicalMucusLog m) => MucusObservation(
            cycleDay: latest.periodStart.daysUntil(m.recordedDate) + 1,
            grade: m.tier,
          ),
        )
        .toList(growable: false);
    final ppgObs = safe.ppgReadings
        .where((PpgRhrReading p) => p.recordedDate >= latest.periodStart)
        .map(
          (PpgRhrReading p) => PpgRhrObservation(
            cycleDay: latest.periodStart.daysUntil(p.recordedDate) + 1,
            bpm: p.bpm,
            sqi: p.sqi,
          ),
        )
        .toList(growable: false);

    final l12 = fusion.predict(
      state,
      currentCycleDay: currentCd,
      currentDisruptorFlags: currentDisruptorFlags,
      weightDelta90dPct: wDelta.isFinite ? wDelta : null,
      tzShiftHours: tzJump.isFinite ? tzJump : null,
      mucusObservations: mucusObs,
      ppgObservations: ppgObs,
      hasOnboarding: safe.onboardingPrior?.isPresent ?? false,
      regimeGateMode: config.gateMode,
    );

    final featsMap = extractFeaturesV2(
      pastLegal,
      state,
      ageYears: age,
      onboarding: safe.onboardingPrior,
      pastDisruptorFlags: pastDisruptors.isEmpty ? null : pastDisruptors,
      weightDelta90dPct: wDelta.isFinite ? wDelta : null,
      tzShiftHours: tzJump.isFinite ? tzJump : null,
      mucusPeakCd: l12.mucusPeak?.confirmed == true
          ? l12.mucusPeak!.peakCd?.toDouble()
          : null,
      ppgRhrLutealDelta:
          (l12.ppgShift != null && l12.ppgShift!.lutealDeltaBpm.isFinite)
              ? l12.ppgShift!.lutealDeltaBpm
              : null,
    );
    final featVec = FeatureVectorV2.fromMap(featsMap);

    final snap = l12.snapshot;
    final qLoL12 = config.alphaMode == 'asymmetric' ? snap.q12 : snap.q10;
    final qHiL12 = config.alphaMode == 'asymmetric' ? snap.q92 : snap.q90;

    // ML2-004 (`ERR-07`): Gate CatBoost using the feature-backed active
    // modality mask (slot 13) so a lone PPG sample with NaN luteal delta never
    // unlocks CatBoost, while keeping predictFromStageInputs parity intact.
    final finalPred = predictFromStageInputs(
      qLoL12: qLoL12,
      q50L12: snap.q50,
      qHiL12: qHiL12,
      sigmaL12: snap.sigmaPost,
      nValid: state.validCount,
      nEff: snap.nEff,
      sdRawEb: featsMap['stat.sd_raw_eb']!,
      featuresV2: featVec.values,
      activeModalityMask: featVec.activeModalityMask,
      periodStartDate: latest.periodStart,
      referenceDate: safe.referenceDate,
      statV1Fallback: () => StatV1Emergency.predictTriple(pastLegal),
    );

    final start = latest.periodStart;
    final predDate = finalPred.predictedDate ??
        _safePlusDays(start, finalPred.predCycleLenInt);
    final lowerDate = finalPred.windowLowerDate ??
        _safePlusDays(start, finalPred.lowerCycleLenInt);
    final upperDate = finalPred.windowUpperDate ??
        _safePlusDays(start, finalPred.upperCycleLenInt);
    final conf = PyMath.roundTo(
      (1.0 - finalPred.sigmaMl / 14.0).clamp(0.30, 0.95),
      4,
    );

    final isUsingMl = finalPred.degradationLevel == DegradationLevel.level0Hybrid;
    final effectiveModel = isUsingMl
        ? matureMlModelId
        : (finalPred.degradationLevel == DegradationLevel.level2StatV1Emergency
            ? DegradationLevel.level2StatV1Emergency.id
            : (bundleLoadError != null
                ? DegradationLevel.level1AdaptiveFallback.id
                : (calibrator != null
                    ? defaultChampionModelId
                    : AdaptiveV2Engine.staticModelVersion)));

    final audit = <String, Object?>{
      ...finalPred.toAuditMap(bundleSha256: bundle?.weightsSha256),
      'engine_id': staticEngineId,
      'effective_model': effectiveModel,
      'regime': l12.regime,
      'dual_regime_gate': PyMath.roundTo(l12.dualRegimeGate, 6),
      'active_modality_mask': l12.activeModalityMask,
      'feature_modality_mask': featVec.activeModalityMask,
      'suggest_disruptor_prompt': l12.suggestDisruptorPrompt,
      'suppress_skip_prompt': l12.suppressSkipPrompt,
      'fused_anchor_sources': l12.fusedAnchorSources,
      'bundle_load_error': ?bundleLoadError,
    };

    final trace = _buildTrace(
      state: state,
      l12: l12,
      finalPred: finalPred,
      effectiveModel: effectiveModel,
      conf: conf,
    );

    final disruptorMaskedCount =
        pastDisruptors.where((int f) => f != 0).length +
            (latestDisrupted ? 1 : 0);

    final traceDiagnostics = _buildTraceDiagnostics(
      state: state,
      snap: snap,
      l12: l12,
      finalPred: finalPred,
      effectiveModel: effectiveModel,
      disruptorMaskedCount: disruptorMaskedCount,
      onboarding: safe.onboardingPrior,
      wDelta: wDelta,
      tzJump: tzJump,
      featVec: featVec,
    );

    final result = PredictionResult(
      predictedDate: predDate,
      windowLower: lowerDate,
      windowUpper: upperDate,
      confidence: conf,
      modelVersion: effectiveModel,
      modelParamsJson: jsonEncode(audit),
      trace: trace,
      metadata: <String, Object?>{
        'active_modality_mask': l12.activeModalityMask,
        'suggest_disruptor_prompt': l12.suggestDisruptorPrompt,
        'suppress_skip_prompt': l12.suppressSkipPrompt,
        'weight_delta_90d_pct': wDelta.isFinite ? wDelta : null,
        'mucus_peak_confirmed': l12.mucusPeak?.confirmed ?? false,
        'ppg_shift_detected': l12.ppgShift?.shiftDetected ?? false,
        'fused_anchor_sources': l12.fusedAnchorSources,
        'regime': l12.regime,
        'trace_diagnostics': traceDiagnostics,
      },
    );
    return (result: result, l12: l12);
  }

  static double _finiteOrZero(double v) => v.isFinite ? v : 0.0;

  Map<String, Object?> _buildTraceDiagnostics({
    required AdaptiveModelState state,
    required AdaptivePredictionSnapshot snap,
    required MultiModalPredictionResult l12,
    required Stage6FinalPrediction finalPred,
    required String effectiveModel,
    required int disruptorMaskedCount,
    required OnboardingPrior? onboarding,
    required double wDelta,
    required double tzJump,
    required FeatureVectorV2 featVec,
  }) {
    final bool isFallback =
        finalPred.degradationLevel == DegradationLevel.level1AdaptiveFallback ||
            finalPred.degradationLevel == DegradationLevel.level2StatV1Emergency ||
            bundleLoadError != null;
    final String regime = finalPred.degradationLevel == DegradationLevel.level0Hybrid
        ? 'mature_hybrid_ml'
        : (isFallback ? 'fallback' : 'bayesian_layer12');

    // ML2-002 / SEAM2-001 (Option A): Only claim calibrated / L0 when a real
    // CQR bucket was applied (`cqrBucket >= 0`) without fallback.
    final bool cqrCalibrated = !isFallback && finalPred.cqrBucket >= 0;

    final String fallbackLevel;
    if (finalPred.degradationLevel == DegradationLevel.level2StatV1Emergency) {
      fallbackLevel = 'L2';
    } else if (finalPred.degradationLevel ==
            DegradationLevel.level1AdaptiveFallback ||
        bundleLoadError != null) {
      fallbackLevel = 'L1';
    } else if (cqrCalibrated) {
      fallbackLevel = 'L0';
    } else {
      fallbackLevel = 'L0-B';
    }

    // ML2-014: Always emit the actual active Dual-Regime gate (`0.0` when dormant).
    final double rawHermite = finalPred.gGate;
    final String cpStateName = switch (state.changepointStateEnum) {
      ChangepointState.calm => 'stable',
      ChangepointState.watch => 'monitoring',
      ChangepointState.softReset => 'soft_reset',
    };

    final List<Map<String, Object?>> treeShap = <Map<String, Object?>>[];
    final FrozenResidualBundle? activeBundle = bundle;
    final Stage5CalibratedCqr? s5 = finalPred.s5Ref;
    if (finalPred.degradationLevel == DegradationLevel.level0Hybrid &&
        activeBundle != null &&
        activeBundle.leafWeights != null &&
        s5 != null) {
      final shap = TreeShapCube.compute(activeBundle, featVec.values);
      final dual = TreeShapCube.dualChannelDecomposition(
        shap,
        gGate: finalPred.gGate,
        wMl: finalPred.wMl,
        rhoClamp50: s5.s4.s3.rhoClamp50,
        wStat: s5.s4.s3.s2.s1.qHiStat - s5.s4.s3.s2.s1.qLoStat,
        cScale: s5.cScale,
        qLoCqrFactor: s5.qLoFactor,
        qHiCqrFactor: s5.qHiFactor,
        wPreWidth: math.max(
          s5.s4.qPreSorted.$3 - s5.s4.qPreSorted.$1,
          _fusionCfg.minCqrWidth,
        ),
        permRaw: s5.s4.permRaw,
      );
      for (var f = 0;
          f < kFeatureKeysV2.length && f < dual.pointPhi.length;
          f++) {
        final double contrib = dual.pointPhi[f];
        if (contrib.isFinite && contrib.abs() >= 1e-4) {
          treeShap.add(<String, Object?>{
            'feature': kFeatureKeysV2[f],
            'contributionDays': PyMath.roundTo(contrib, 4),
          });
        }
      }
      treeShap.sort((Map<String, Object?> a, Map<String, Object?> b) {
        final double va = (a['contributionDays']! as double).abs();
        final double vb = (b['contributionDays']! as double).abs();
        return vb.compareTo(va);
      });
    }

    final double qLo = _finiteOrZero(PyMath.roundTo(finalPred.lowerContinuous, 4));
    final double q50 = _finiteOrZero(PyMath.roundTo(finalPred.predContinuous, 4));
    final double qHi = _finiteOrZero(PyMath.roundTo(finalPred.upperContinuous, 4));
    final double width = _finiteOrZero(PyMath.roundTo(math.max(0.0, qHi - qLo), 4));

    return Map<String, Object?>.unmodifiable(<String, Object?>{
      'engineId': effectiveModel,
      'regime': regime,
      'fallbackLevel': fallbackLevel,
      'sampleCount': state.validCount,
      'effectiveSampleSize': _finiteOrZero(PyMath.roundTo(snap.nEff, 4)),
      'hermiteGate': _finiteOrZero(PyMath.roundTo(rawHermite, 4)),
      'posterior': Map<String, Object?>.unmodifiable(<String, Object?>{
        'muDays': _finiteOrZero(PyMath.roundTo(math.exp(state.muN), 4)),
        'priorMuDays': _finiteOrZero(PyMath.roundTo(math.exp(state.mu0), 4)),
        'sigmaDays': _finiteOrZero(PyMath.roundTo(snap.sigmaPost, 4)),
        'logMuN': _finiteOrZero(PyMath.roundTo(state.muN, 6)),
        'logSigmaPost': _finiteOrZero(PyMath.roundTo(snap.sPredLog, 6)),
      }),
      'skipTrack': Map<String, Object?>.unmodifiable(<String, Object?>{
        'pNormal': _finiteOrZero(PyMath.roundTo(snap.pSingleCycle, 6)),
        'pSkipped': _finiteOrZero(PyMath.roundTo(snap.pMissedCycle, 6)),
      }),
      'changepoint': Map<String, Object?>.unmodifiable(<String, Object?>{
        'state': cpStateName,
        'resetCount': state.cpResetCount,
        'sPos': _finiteOrZero(PyMath.roundTo(state.cpSPos, 4)),
        'sNeg': _finiteOrZero(PyMath.roundTo(state.cpSNeg, 4)),
        'sVar': _finiteOrZero(PyMath.roundTo(state.cpSVar, 4)),
      }),
      'conformalInterval': Map<String, Object?>.unmodifiable(<String, Object?>{
        'targetCoverage': 0.80,
        'qLoDays': qLo,
        'q50Days': q50,
        'qHiDays': qHi,
        'widthDays': width,
        'tier': cqrCalibrated ? 'calibrated' : 'uncalibrated',
      }),
      'signals': Map<String, Object?>.unmodifiable(<String, Object?>{
        's1PriorDays': onboarding?.typicalCycleDays,
        's1Regularity': onboarding?.selfRegularity,
        'disruptorMaskedCount': disruptorMaskedCount,
        'weightDeltaPct':
            wDelta.isFinite ? PyMath.roundTo(wDelta, 4) : null,
        'weightShiftWidened': wDelta.isFinite && wDelta.abs() >= 0.05,
        'tzJumpHours':
            (tzJump.isFinite && tzJump > 0.0) ? PyMath.roundTo(tzJump, 2) : null,
        'mucusPeakDay':
            l12.mucusPeak?.confirmed == true ? l12.mucusPeak!.peakCd : null,
        'mucusNarrowed': l12.mucusPeak?.confirmed ?? false,
        'ppgRhrDeltaBpm':
            (l12.ppgShift != null && l12.ppgShift!.lutealDeltaBpm.isFinite)
                ? PyMath.roundTo(l12.ppgShift!.lutealDeltaBpm, 2)
                : null,
        'ppgAcceptedCount': l12.ppgShift?.nTotalAccepted ?? 0,
      }),
      'treeShap': List<Map<String, Object?>>.unmodifiable(treeShap),
    });
  }

  PredictionTrace _buildTrace({
    required AdaptiveModelState state,
    required MultiModalPredictionResult l12,
    required Stage6FinalPrediction finalPred,
    required String effectiveModel,
    required double conf,
  }) {
    final snap = l12.snapshot;
    final halfW = 0.5 * (finalPred.upperContinuous - finalPred.lowerContinuous);
    return PredictionTrace(
      steps: <PredictionTraceStep>[
        PredictionTraceStep(
          step: 1,
          name: 'base_log_nig_summary',
          value: NumericTraceStepValue(PyMath.roundTo(math.exp(state.muN), 2)),
          formula:
              'Log-NIG(n_eff=${PyMath.fixedFormat(snap.nEff, 2)}, sigma_post=${PyMath.fixedFormat(snap.sigmaPost, 2)}, skip_p1=${PyMath.fixedFormat(snap.pSingleCycle, 3)})',
          description:
              'Adaptive Log-NIG statistical baseline with SkipTrack and Hawkins CUSUM.',
        ),
        PredictionTraceStep(
          step: 2,
          name: 'multimodal_fusion_summary',
          value: NumericTraceStepValue(PyMath.roundTo(finalPred.predContinuous, 2)),
          formula:
              'regime=${l12.regime}, mask=${l12.activeModalityMask}, anchors=${l12.fusedAnchorSources.isEmpty ? "none" : l12.fusedAnchorSources.join("+")}',
          description:
              'Dual-regime multi-signal fusion (model=$effectiveModel).',
        ),
        PredictionTraceStep(
          step: 3,
          name: 'interval_80_summary',
          value: TextTraceStepValue(
            '${finalPred.lowerCycleLenInt}..${finalPred.upperCycleLenInt}',
          ),
          formula:
              'q_lo=${PyMath.fixedFormat(finalPred.lowerContinuous, 2)}, pred=${PyMath.fixedFormat(finalPred.predContinuous, 2)}, q_hi=${PyMath.fixedFormat(finalPred.upperContinuous, 2)} (round=${finalPred.predCycleLenInt})',
          description: finalPred.cqrBucket >= 0
              ? 'Calibrated 80% predictive interval ($effectiveModel).'
              : 'Uncalibrated 80% predictive interval ($effectiveModel).',
        ),
      ],
      finalPrediction: PredictionTraceSummary(
        predictedCycleLength: finalPred.predContinuous,
        confidence: conf,
        std: finalPred.sigmaMl,
        interval: halfW,
      ),
      algorithmStage: effectiveModel,
      bayesApplied: state.validCount >= 3,
      n: state.validCount,
      modelVersion: effectiveModel,
    );
  }
}
