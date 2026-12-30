// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import '../../core/py_math.dart';
import '../../domain/algo/algo_config.dart';
import '../../domain/algo/prediction_result.dart';
import 'app_locale.dart';
import 'app_localizations.dart';
import 'i18n_keys.dart';

/// Localized representation of a single step inside [PredictionTrace].
final class LocalizedTraceStep {
  const LocalizedTraceStep({
    required this.step,
    required this.name,
    required this.valueText,
    required this.description,
  });

  final int step;
  final String name;
  final String valueText;
  final String description;

  /// Serializes this step into a JSON-compatible map for RPC transport.
  Map<String, Object?> toJsonMap() => <String, Object?>{
        'step': step,
        'name': name,
        'valueText': valueText,
        'description': description,
      };
}

/// Fully localized explainability trace ready for progressive-disclosure UI
/// rendering across `zh-CN`, `en`, and `es` with zero hardcoded Chinese leakage.
final class LocalizedPredictionTrace {
  const LocalizedPredictionTrace({
    required this.stageLabel,
    required this.steps,
    required this.predictedCycleLength,
    required this.confidence,
    required this.std,
    required this.interval,
    required this.sampleCount,
    required this.bayesApplied,
    required this.algorithmStage,
  });

  final String stageLabel;
  final List<LocalizedTraceStep> steps;
  final double predictedCycleLength;
  final double confidence;
  final double std;
  final double interval;
  final int sampleCount;
  final bool bayesApplied;
  final String algorithmStage;

  /// Serializes this localized trace into a JSON-compatible map for RPC transport.
  Map<String, Object?> toJsonMap() => <String, Object?>{
        'stageLabel': stageLabel,
        'steps': steps
            .map((LocalizedTraceStep s) => s.toJsonMap())
            .toList(growable: false),
        'predictedCycleLength': predictedCycleLength,
        'confidence': confidence,
        'std': std,
        'interval': interval,
        'sampleCount': sampleCount,
        'bayesApplied': bayesApplied,
        'algorithmStage': algorithmStage,
      };
}

/// Transforms a golden-locked [PredictionTrace] into trilingual explanations
/// using ONLY its numeric and structured fields (`step.step`, `step.value`,
/// `trace.finalPrediction`, `trace.n`, `trace.bayesApplied`,
/// `trace.algorithmStage`) and optional [diagnostics] paired with [I18nKeys].
abstract final class TraceLocalizer {
  /// Produces a [LocalizedPredictionTrace] for [trace] in [l10n.locale].
  static LocalizedPredictionTrace localize(
    PredictionTrace trace,
    AppLocalizations l10n, {
    Map<String, Object?>? diagnostics,
  }) {
    final String stage = trace.algorithmStage;
    final bool isV2 = stage == 'v2_layer12_cqr' ||
        stage.startsWith('adaptive-v2') ||
        stage == 'statistical_adaptive_v2';
    final bool isHybrid = stage.startsWith('hybrid');
    final bool isFallback = stage.contains('fallback') ||
        stage == 'stat-v1-emergency';

    final String stageLabel;
    if (isFallback) {
      stageLabel = l10n.t(I18nKeys.insTraceStageFallback);
    } else if (isHybrid) {
      stageLabel = l10n.t(I18nKeys.insTraceStageHybrid);
    } else if (isV2) {
      stageLabel = l10n.t(I18nKeys.insTraceStageV2);
    } else {
      final bool isBayes = trace.bayesApplied || stage == 'bayesian';
      stageLabel = l10n.t(
        isBayes ? I18nKeys.insTraceStageBayes : I18nKeys.insTraceStageCold,
      );
    }

    final List<LocalizedTraceStep> localizedSteps =
        (isV2 || isHybrid || isFallback)
            ? trace.steps
                .map(
                  (PredictionTraceStep step) => _localizeV2Step(
                    step,
                    trace,
                    l10n,
                    diagnostics: diagnostics,
                  ),
                )
                .toList(growable: false)
            : trace.steps
                .map(
                  (PredictionTraceStep step) =>
                      _localizeStep(step, trace, l10n),
                )
                .toList(growable: false);

    return LocalizedPredictionTrace(
      stageLabel: stageLabel,
      steps: List<LocalizedTraceStep>.unmodifiable(localizedSteps),
      predictedCycleLength: trace.finalPrediction.predictedCycleLength,
      confidence: trace.finalPrediction.confidence,
      std: trace.finalPrediction.std,
      interval: trace.finalPrediction.interval,
      sampleCount: trace.n,
      bayesApplied: trace.bayesApplied,
      algorithmStage: trace.algorithmStage,
    );
  }

  static LocalizedTraceStep _localizeV2Step(
    PredictionTraceStep step,
    PredictionTrace trace,
    AppLocalizations l10n, {
    Map<String, Object?>? diagnostics,
  }) {
    final String unitShort = l10n.locale == AppLocale.zhCn
        ? l10n.t(I18nKeys.uiDaysUnit)
        : 'd';

    final Map<String, Object?>? posterior =
        diagnostics?['posterior'] as Map<String, Object?>?;
    final Map<String, Object?>? skipTrack =
        diagnostics?['skipTrack'] as Map<String, Object?>?;
    final Map<String, Object?>? changepoint =
        diagnostics?['changepoint'] as Map<String, Object?>?;
    final Map<String, Object?>? conformal =
        diagnostics?['conformalInterval'] as Map<String, Object?>?;
    final Map<String, Object?>? signals =
        diagnostics?['signals'] as Map<String, Object?>?;

    if (step.name == 'base_log_nig_summary' || step.step == 1) {
      final double mu = _asDouble(posterior?['muDays']) ??
          step.value.asNumeric ??
          trace.finalPrediction.predictedCycleLength;
      final double nEff = _asDouble(diagnostics?['effectiveSampleSize']) ??
          _extractFormulaParam(step.formula, 'n_eff') ??
          trace.n.toDouble();
      final double pNormal = _asDouble(skipTrack?['pNormal']) ??
          _extractFormulaParam(step.formula, 'skip_p1') ??
          1.0;
      final String cpKey = switch (changepoint?['state']) {
        'monitoring' => I18nKeys.insTraceCpMonitoring,
        'soft_reset' => I18nKeys.insTraceCpSoftReset,
        _ => I18nKeys.insTraceCpStable,
      };
      final String muStr = _formatDecimal(mu, maxDecimals: 2);
      final String nEffStr = _formatDecimal(nEff, maxDecimals: 2);
      final String pNormStr = _formatDecimal(pNormal * 100.0, maxDecimals: 1);
      return LocalizedTraceStep(
        step: step.step,
        name: l10n.t(I18nKeys.insTraceV2Step1Name),
        valueText: '$muStr $unitShort',
        description: l10n.t(
          I18nKeys.insTraceV2Step1Desc,
          <String, Object?>{
            'mu': muStr,
            'nEff': nEffStr,
            'pNorm': pNormStr,
            'cp': l10n.t(cpKey),
          },
        ),
      );
    }

    if (step.name == 'multimodal_fusion_summary' ||
        (step.step == 2 && step.name != 'interval_80_summary')) {
      final double v = _asDouble(conformal?['q50Days']) ??
          step.value.asNumeric ??
          trace.finalPrediction.predictedCycleLength;
      final String valStr = _formatDecimal(v, maxDecimals: 2);
      final String regimeKey = switch (diagnostics?['regime']) {
        'mature_hybrid_ml' => I18nKeys.insTraceRegimeHybrid,
        'fallback' => I18nKeys.insTraceRegimeFallback,
        _ => trace.algorithmStage.contains('fallback') ||
                trace.algorithmStage == 'stat-v1-emergency'
            ? I18nKeys.insTraceRegimeFallback
            : (trace.algorithmStage.startsWith('hybrid')
                ? I18nKeys.insTraceRegimeHybrid
                : I18nKeys.insTraceRegimeL12),
      };
      final String signalSummary = _formatActiveSignals(signals, step.formula, l10n);
      return LocalizedTraceStep(
        step: step.step,
        name: l10n.t(I18nKeys.insTraceV2Step2Name),
        valueText: '$valStr $unitShort',
        description: l10n.t(
          I18nKeys.insTraceV2Step2Desc,
          <String, Object?>{
            'regime': l10n.t(regimeKey),
            'signals': signalSummary,
            'val': valStr,
          },
        ),
      );
    }

    if (step.name == 'interval_80_summary' || step.step == 3) {
      final double pred = _asDouble(conformal?['q50Days']) ??
          trace.finalPrediction.predictedCycleLength;
      final double qLo = _asDouble(conformal?['qLoDays']) ??
          _extractFormulaParam(step.formula, 'q_lo') ??
          _extractFormulaParam(step.formula, 'q12') ??
          (pred - trace.finalPrediction.interval);
      final double qHi = _asDouble(conformal?['qHiDays']) ??
          _extractFormulaParam(step.formula, 'q_hi') ??
          _extractFormulaParam(step.formula, 'q92') ??
          (pred + trace.finalPrediction.interval);
      final double width = _asDouble(conformal?['widthDays']) ??
          math.max(0.0, qHi - qLo);
      final double rawCov = _asDouble(conformal?['targetCoverage']) ?? 0.80;
      final int pct = (rawCov <= 1.0 ? rawCov * 100.0 : rawCov).round().clamp(1, 100);
      final String loStr = _formatDecimal(qLo, maxDecimals: 1);
      final String hiStr = _formatDecimal(qHi, maxDecimals: 1);
      final String widthStr = _formatDecimal(width, maxDecimals: 1);
      final String stdStr =
          _formatDecimal(trace.finalPrediction.std, maxDecimals: 2);
      return LocalizedTraceStep(
        step: step.step,
        name: l10n.t(
          I18nKeys.insTraceV2Step3Name,
          <String, Object?>{'pct': pct},
        ),
        valueText: '$loStr–$hiStr $unitShort',
        description: l10n.t(
          I18nKeys.insTraceV2Step3Desc,
          <String, Object?>{
            'pct': pct,
            'lo': loStr,
            'hi': hiStr,
            'width': widthStr,
            'std': stdStr,
          },
        ),
      );
    }

    return _localizeStep(step, trace, l10n);
  }

  static double? _asDouble(Object? raw) =>
      raw is num && raw.isFinite ? raw.toDouble() : null;

  static double? _extractFormulaParam(String formula, String key) {
    final Match? m = RegExp('(?:^|[,( ])$key=([-+]?\\d+(?:\\.\\d+)?)')
        .firstMatch(formula);
    if (m == null) {
      return null;
    }
    final double? parsed = double.tryParse(m.group(1)!);
    return (parsed != null && parsed.isFinite) ? parsed : null;
  }

  static String _formatActiveSignals(
    Map<String, Object?>? signals,
    String formula,
    AppLocalizations l10n,
  ) {
    if (signals != null) {
      final List<String> tags = <String>[];
      if (signals['s1PriorDays'] != null || signals['s1Regularity'] != null) {
        tags.add(l10n.t(I18nKeys.insTraceSigS1));
      }
      final Object? disruptors = signals['disruptorMaskedCount'];
      if (disruptors is num && disruptors.isFinite && disruptors > 0) {
        tags.add(l10n.t(I18nKeys.insTraceSigDisrupt));
      }
      if (signals['weightDeltaPct'] != null) {
        tags.add(l10n.t(I18nKeys.insTraceSigWeight));
      }
      final double? tzJump = _asDouble(signals['tzJumpHours']);
      if (tzJump != null && tzJump.abs() > 0.0) {
        tags.add(l10n.t(I18nKeys.insTraceSigTz));
      }
      if (signals['mucusNarrowed'] == true || signals['mucusPeakDay'] != null) {
        tags.add(l10n.t(I18nKeys.insTraceSigMucus));
      }
      final Object? ppgCount = signals['ppgAcceptedCount'];
      if (ppgCount is num && ppgCount.isFinite && ppgCount > 0) {
        tags.add(l10n.t(I18nKeys.insTraceSigPpg));
      }
      if (tags.isNotEmpty) {
        return tags.join(' · ');
      }
      return l10n.t(I18nKeys.insTraceSignalsNone);
    }
    final Match? maskMatch = RegExp(r'mask=(\d+)').firstMatch(formula);
    final int mask = maskMatch == null ? 0 : (int.tryParse(maskMatch.group(1)!) ?? 0);
    if (mask == 0) {
      return l10n.t(I18nKeys.insTraceSignalsNone);
    }
    final List<String> tags = <String>[];
    if ((mask & (1 << 0)) != 0) tags.add(l10n.t(I18nKeys.insTraceSigS1));
    if ((mask & (1 << 1)) != 0) tags.add(l10n.t(I18nKeys.insTraceSigDisrupt));
    if ((mask & (1 << 2)) != 0) tags.add(l10n.t(I18nKeys.insTraceSigWeight));
    if ((mask & (1 << 3)) != 0) tags.add(l10n.t(I18nKeys.insTraceSigTz));
    if ((mask & (1 << 4)) != 0) tags.add(l10n.t(I18nKeys.insTraceSigMucus));
    if ((mask & (1 << 5)) != 0) tags.add(l10n.t(I18nKeys.insTraceSigPpg));
    return tags.isEmpty ? l10n.t(I18nKeys.insTraceSignalsNone) : tags.join(' · ');
  }

  static LocalizedTraceStep _localizeStep(
    PredictionTraceStep step,
    PredictionTrace trace,
    AppLocalizations l10n,
  ) {
    final String unitShort = l10n.locale == AppLocale.zhCn
        ? l10n.t(I18nKeys.uiDaysUnit)
        : 'd';

    switch (step.step) {
      case 1:
        final double v = step.value.asNumeric ??
            trace.finalPrediction.predictedCycleLength;
        final String valStr = _formatDecimal(v, maxDecimals: 2);
        final int w = trace.n > 0
            ? math.min(trace.n, AlgoConfig.statsWindowNV080)
            : AlgoConfig.statsWindowNV080;
        return LocalizedTraceStep(
          step: step.step,
          name: l10n.t(I18nKeys.insTraceStep1Name),
          valueText: '$valStr $unitShort',
          description: l10n.t(
            I18nKeys.insTraceStep1Desc,
            <String, Object?>{'w': w, 'val': valStr},
          ),
        );

      case 2:
        final double v = step.value.asNumeric ??
            trace.finalPrediction.predictedCycleLength;
        final String valStr = _formatDecimal(v, maxDecimals: 2);
        return LocalizedTraceStep(
          step: step.step,
          name: l10n.t(I18nKeys.insTraceStep2Name),
          valueText: '$valStr $unitShort',
          description: l10n.t(
            I18nKeys.insTraceStep2Desc,
            <String, Object?>{'n': trace.n, 'val': valStr},
          ),
        );

      case 3:
        final double v = step.value.asNumeric ??
            trace.finalPrediction.predictedCycleLength;
        final String valStr = _formatDecimal(v, maxDecimals: 2);
        return LocalizedTraceStep(
          step: step.step,
          name: l10n.t(I18nKeys.insTraceStep3Name),
          valueText: '$valStr $unitShort',
          description: l10n.t(
            I18nKeys.insTraceStep3Desc,
            <String, Object?>{'val': valStr},
          ),
        );

      case 4:
        final double v = step.value.asNumeric ??
            trace.finalPrediction.predictedCycleLength;
        final String valStr = _formatDecimal(v, maxDecimals: 2);
        final double pwNum = (!trace.bayesApplied || trace.n <= 0)
            ? 100.0
            : PyMath.roundTo(
                100.0 / (1.0 + trace.n / AlgoConfig.priorDecayK),
                1,
              );
        final String pwStr = _formatDecimal(pwNum, maxDecimals: 1);
        return LocalizedTraceStep(
          step: step.step,
          name: l10n.t(I18nKeys.insTraceStep4Name),
          valueText: '$valStr $unitShort',
          description: l10n.t(
            I18nKeys.insTraceStep4Desc,
            <String, Object?>{'val': valStr, 'pw': pwStr},
          ),
        );

      case 5:
        final String predStr = _formatDecimal(
          trace.finalPrediction.predictedCycleLength,
          maxDecimals: 1,
        );
        final String halfStr = _formatDecimal(
          trace.finalPrediction.interval,
          maxDecimals: 1,
        );
        final String stdStr = _formatDecimal(
          trace.finalPrediction.std,
          maxDecimals: 2,
        );
        final String rangeText =
            '$predStr ± $halfStr ${l10n.t(I18nKeys.uiDaysUnit)}';
        return LocalizedTraceStep(
          step: step.step,
          name: l10n.t(I18nKeys.insTraceStep5Name),
          valueText: rangeText,
          description: l10n.t(
            I18nKeys.insTraceStep5Desc,
            <String, Object?>{
              'std': stdStr,
              'half': halfStr,
              'val': rangeText,
            },
          ),
        );

      case 6:
        final double rawConf =
            step.value.asNumeric ?? trace.finalPrediction.confidence;
        final double pct = PyMath.roundTo(rawConf * 100.0, 1);
        final String confStr = _formatDecimal(pct, maxDecimals: 1);
        return LocalizedTraceStep(
          step: step.step,
          name: l10n.t(I18nKeys.insTraceStep6Name),
          valueText: '$confStr%',
          description: l10n.t(
            I18nKeys.insTraceStep6Desc,
            <String, Object?>{'conf': confStr},
          ),
        );

      default:
        final double? numeric = step.value.asNumeric;
        final String fallbackVal = numeric != null
            ? _formatDecimal(numeric, maxDecimals: 2)
            : _formatDecimal(
                trace.finalPrediction.predictedCycleLength,
                maxDecimals: 2,
              );
        return LocalizedTraceStep(
          step: step.step,
          name: '${l10n.t(I18nKeys.insTraceToggle)} ${step.step}',
          valueText: fallbackVal,
          description: fallbackVal,
        );
    }
  }

  static String _formatDecimal(double value, {int maxDecimals = 2}) {
    if (!value.isFinite) {
      return '—';
    }
    final double rounded = PyMath.roundTo(value, maxDecimals);
    final String fixed = rounded.toStringAsFixed(maxDecimals);
    if (!fixed.contains('.')) {
      return fixed;
    }
    return fixed
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
}
