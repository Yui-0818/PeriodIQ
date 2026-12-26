// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/core/sha256_pure.dart';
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

/// Parses a `calibrator_v2.json` payload into a pure-Dart [CalibrationCqr].
CalibrationCqr parseCalibratorV2Json(String rawJson) {
  final d = jsonDecode(rawJson) as Map<String, Object?>;
  final bList = (d['buckets'] as List<Object?>).map((Object? item) {
    final m = item as Map<String, Object?>;
    return CalibrationBucket(
      center: (m['center'] as num).toDouble(),
      cScale: (m['c_scale'] as num).toDouble(),
      qLo: (m['q_lo'] as num).toDouble(),
      qHi: (m['q_hi'] as num).toDouble(),
    );
  }).toList(growable: false);
  final g = d['globals'] as Map<String, Object?>;
  final cs = d['coldstart_cqr'] as Map<String, Object?>?;
  return CalibrationCqr(
    buckets: bList,
    lambdaVar: (g['lambda_var'] as num).toDouble(),
    sigmaFloorRatio: (g['sigma_floor_ratio'] as num).toDouble(),
    clampSigmaMult: (g['clamp_sigma_mult'] as num).toDouble(),
    nLow: (g['n_low'] as num).toDouble(),
    nHigh: (g['n_high'] as num).toDouble(),
    zAlpha: (g['z_alpha'] as num).toDouble(),
    gatingMode: (g['gating_mode'] as num).toDouble(),
    reserved: (g['reserved'] as num).toDouble(),
    hasColdstartCqr: (cs?['enabled'] as bool?) ?? false,
    qLoCold: (cs?['q_lo_cold'] as num?)?.toDouble() ?? 0.0,
    qHiCold: (cs?['q_hi_cold'] as num?)?.toDouble() ?? 0.0,
  );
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
  }) {
    // Gate 1: Size gate
    final nBytes = weightsBytes.length;
    if (nBytes < kPiqbHeaderSize || nBytes > maxBundleBytes) {
      throw PiqbVerificationException(
        'size_out_of_bounds',
        'weights size $nBytes B outside [$kPiqbHeaderSize, $maxBundleBytes]',
      );
    }

    final manifest = BundleManifest.fromJsonString(manifestJson);
    final expectedSize =
        (manifest.artifacts['weights_size_bytes'] as num?)?.toInt();
    if (expectedSize != null && expectedSize != nBytes) {
      throw PiqbVerificationException(
        'size_mismatch',
        'manifest weights_size_bytes=$expectedSize != actual=$nBytes',
      );
    }

    // Gate 2: SemVer (major 1 or 2) & required feature contract gate
    final parts = manifest.bundleSchemaVersion.trim().split('.');
    final major = parts.length == 3 ? int.tryParse(parts[0]) : null;
    if (major == null || (major != 1 && major != 2)) {
      throw PiqbVerificationException(
        'unsupported_schema_major',
        'bundle_schema_version="${manifest.bundleSchemaVersion}" not in supported majors {1, 2}',
      );
    }
    final reg = registeredFeatureKeys ?? registeredFeatureKeysV2;
    for (final entry in manifest.featureSchema) {
      if (entry.required && !reg.contains(entry.key)) {
        throw PiqbVerificationException(
          'missing_required_feature',
          'Required feature "${entry.key}" (slot ${entry.slot}) not registered',
        );
      }
    }

    // Gate 3: Pure-Dart FIPS 180-4 SHA-256 constant-time gate
    final expectedSha = (manifest.artifacts['weights_sha256'] as String?) ?? '';
    final actualSha = Sha256Pure.digestHex(weightsBytes);
    if (expectedSha.trim().length != 64 ||
        !Sha256Pure.constantTimeHexEquals(actualSha, expectedSha)) {
      throw const PiqbVerificationException(
        'sha256_mismatch',
        'weights_v2.piqb SHA-256 verification failed',
      );
    }

    // Gate 4: Structural & numerical PIQB gate + manifest cross-check
    final bundle = PiqbV1Reader.parseBytes(
      weightsBytes,
      precomputedSha256: actualSha,
      manifest: manifest,
    );
    if (manifest.featureSchema.length < bundle.numFeatures) {
      throw PiqbVerificationException(
        'feature_count_mismatch',
        'manifest has ${manifest.featureSchema.length} features < PIQB ${bundle.numFeatures}',
      );
    }
    for (var i = bundle.numFeatures; i < manifest.featureSchema.length; i++) {
      if (manifest.featureSchema[i].required) {
        throw PiqbVerificationException(
          'feature_count_mismatch',
          'Extra feature "${manifest.featureSchema[i].key}" beyond PIQB F=${bundle.numFeatures} is required',
        );
      }
    }
    final ts = manifest.treeSpec;
    final expT = (ts['num_trees'] as num?)?.toInt();
    final expD = (ts['depth'] as num?)?.toInt();
    final expQ = ts['quantiles'] as List<Object?>?;
    if ((expT != null && expT != bundle.numTrees) ||
        (expD != null && expD != bundle.depth) ||
        (expQ != null && expQ.length != bundle.numHeads)) {
      throw const PiqbVerificationException(
        'tree_spec_mismatch',
        'manifest tree_spec != PIQB header',
      );
    }

    // Gate 5: Canary self-test (<= tolerance)
    final canary = manifest.canarySelfTest;
    if (canary.inputF32.length != bundle.numFeatures ||
        canary.expectedRawQ.length != bundle.numHeads) {
      throw const PiqbVerificationException(
        'canary_shape_mismatch',
        'canary input/output shape mismatch',
      );
    }
    final canaryIn = Float32List.fromList(canary.inputF32);
    final actualQ = Float64List(bundle.numHeads);
    bundle.evalRaw(canaryIn, actualQ);
    var maxErr = 0.0;
    for (var k = 0; k < bundle.numHeads; k++) {
      final err = (actualQ[k] - canary.expectedRawQ[k]).abs();
      if (!err.isFinite) {
        throw const PiqbVerificationException(
          'canary_failed',
          'Non-finite canary output',
        );
      }
      if (err > maxErr) maxErr = err;
    }
    if (maxErr > canary.tolerance) {
      throw PiqbVerificationException(
        'canary_failed',
        'canary max_abs_err=$maxErr > tolerance=${canary.tolerance}',
      );
    }
    return bundle;
  }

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
    if (s1.isColdstart || b == null) {
      if (b == null && !s1.isColdstart) {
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
      if (b == null && bundleLoadError != null && !s1.isColdstart) {
        err = bundleLoadError;
      }
    } else if (bundleLoadError != null) {
      err = bundleLoadError;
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
        if (effLen == null && prevStart != null) {
          final gap = PyMath.daysBetween(prevStart, c.periodStart);
          if (gap >= LogNigWelford.minCycleDays &&
              gap <= LogNigWelford.maxCycleDays) {
            effLen = gap.toDouble();
          }
        }
        prevStart = c.periodStart;
        normalizedCycles.add(
          CycleV2(
            id: c.id,
            periodStart: c.periodStart,
            periodEnd: c.periodEnd,
            cycleLength: effLen,
            periodDays: c.periodDays,
            isAnomalous: c.isAnomalous,
            disruptorFlags: c.disruptorFlags,
          ),
        );
      }

      final profile = safe.profile;
      OnboardingPrior? onboarding;
      if (profile != null &&
          (profile.typicalCycleDays != null ||
              profile.selfRegularity != null)) {
        onboarding = OnboardingPrior(
          typicalCycleDays: profile.typicalCycleDays,
          selfRegularity: profile.selfRegularity,
        );
      }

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
                tzObs.add(
                  TimezoneObservation(
                    observedDate: sig.recordedDate,
                    utcOffsetMinutes: numVal.round(),
                  ),
                );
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
              if (bpm != null && sqi != null && sig.accepted) {
                ppgReadings.add(
                  PpgRhrReading(
                    recordedDate: sig.recordedDate,
                    bpm: bpm,
                    sqi: sqi,
                    accepted: sig.accepted,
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

      final baseResult = predictMultiModal(mmCtx);
      if (baseResult == null) {
        return const StatisticalPredictionEngine().predict(context);
      }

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
      final ovulationEstimate = AlgoOvulation.compute(
        predictedPeriodDate: baseResult.predictedDate,
        currentPeriodStart: latest.periodStart,
        currentPeriodEnd: latest.periodEnd,
        cycleStd: (baseResult.trace?.finalPrediction.std ?? 2.8),
        predictedPeriodDays: predictedPeriodDays,
        confidence: baseResult.confidence,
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

  /// Ergonomic single-call multi-modal prediction from [MultiModalPredictionContext].
  PredictionResult? predictMultiModal(MultiModalPredictionContext context) {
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

    if (safe.adaptiveState == null) {
      for (final c in sorted) {
        final len = c.cycleLength;
        if (len != null &&
            len >= LogNigWelford.minCycleDays &&
            len <= LogNigWelford.maxCycleDays) {
          state = fusion.ingestCycle(
            state,
            len,
            isAnomalous: c.isAnomalous,
            disruptorFlags: c.disruptorFlags,
            cycleStartIso: c.periodStart.toIso(),
          ).state;
          if (!c.isAnomalous && c.disruptorFlags == 0) {
            pastLegal.add(len);
          }
          pastDisruptors.add(c.disruptorFlags);
        }
      }
    } else {
      for (final c in sorted) {
        final len = c.cycleLength;
        if (len != null &&
            len >= LogNigWelford.minCycleDays &&
            len <= LogNigWelford.maxCycleDays) {
          if (!c.isAnomalous && c.disruptorFlags == 0) {
            pastLegal.add(len);
          }
          pastDisruptors.add(c.disruptorFlags);
        }
      }
    }

    final latest = sorted.last;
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
      currentDisruptorFlags: latest.disruptorFlags,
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

    final finalPred = predictFromStageInputs(
      qLoL12: qLoL12,
      q50L12: snap.q50,
      qHiL12: qHiL12,
      sigmaL12: snap.sigmaPost,
      nValid: state.validCount,
      nEff: snap.nEff,
      sdRawEb: featsMap['stat.sd_raw_eb']!,
      featuresV2: featVec.values,
      activeModalityMask: l12.activeModalityMask,
      periodStartDate: latest.periodStart,
      referenceDate: safe.referenceDate,
      statV1Fallback: () => StatV1Emergency.predictTriple(pastLegal),
    );

    final start = latest.periodStart;
    final predDate =
        finalPred.predictedDate ?? start.plusDays(finalPred.predCycleLenInt);
    final lowerDate =
        finalPred.windowLowerDate ?? start.plusDays(finalPred.lowerCycleLenInt);
    final upperDate =
        finalPred.windowUpperDate ?? start.plusDays(finalPred.upperCycleLenInt);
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

    final traceDiagnostics = _buildTraceDiagnostics(
      state: state,
      snap: snap,
      l12: l12,
      finalPred: finalPred,
      effectiveModel: effectiveModel,
      sortedCycles: sorted,
      onboarding: safe.onboardingPrior,
      wDelta: wDelta,
      tzJump: tzJump,
      featVec: featVec,
    );

    return PredictionResult(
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
  }

  static double _finiteOrZero(double v) => v.isFinite ? v : 0.0;

  Map<String, Object?> _buildTraceDiagnostics({
    required AdaptiveModelState state,
    required AdaptivePredictionSnapshot snap,
    required MultiModalPredictionResult l12,
    required Stage6FinalPrediction finalPred,
    required String effectiveModel,
    required List<CycleV2> sortedCycles,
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

    final String fallbackLevel;
    if (finalPred.degradationLevel == DegradationLevel.level2StatV1Emergency) {
      fallbackLevel = 'L2';
    } else if (finalPred.degradationLevel ==
            DegradationLevel.level1AdaptiveFallback ||
        bundleLoadError != null) {
      fallbackLevel = 'L1';
    } else if (finalPred.degradationLevel == DegradationLevel.level0Hybrid ||
        (calibrator != null && state.validCount >= 3)) {
      fallbackLevel = 'L0';
    } else {
      fallbackLevel = 'L0-B';
    }

    final double rawHermite = config.gateMode == 'smooth_n4_6'
        ? l12.dualRegimeGate
        : snap.mlGateG;
    final String cpStateName = switch (state.changepointStateEnum) {
      ChangepointState.calm => 'stable',
      ChangepointState.watch => 'monitoring',
      ChangepointState.softReset => 'soft_reset',
    };

    final bool cqrCalibrated = !isFallback &&
        (finalPred.cqrBucket >= 0 ||
            (calibrator != null && state.validCount >= 3));

    final int disruptorMaskedCount =
        sortedCycles.where((CycleV2 c) => c.disruptorFlags != 0).length;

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
          description:
              'Calibrated 80% predictive interval ($effectiveModel).',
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
