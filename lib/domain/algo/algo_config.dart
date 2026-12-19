// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

/// Pure-Dart port of `AlgoConfig.kt` / `app/config.py` algorithm constants.
abstract final class AlgoConfig {
  // Prior parameters
  static const double priorMean = 28.0;
  static const double priorStd = 7.0;

  // Statistics window & decay
  static const int statsWindowN = 12;
  static const double weightDecay = 0.85;

  // EMA parameters
  static const double emaAlpha = 0.3;
  static const double emaFusionWeight = 0.4;

  // Prediction interval
  static const double intervalStdMult = 1.5;

  // Bayesian prior decay
  static const double priorDecayK = 5.0;

  // Cycle legality bounds
  static const int minCycleDays = 7;
  static const int maxCycleDays = 90;

  // Anomaly detection
  static const int anomalyDeviationThreshold = 14;
  static const int anomalyConsecutiveThreshold = 3;

  // Minimum std floor
  static const double minStd = 2.0;

  // Cold-start threshold (minimum legal cycle count for Bayesian branch)
  static const int coldStartThreshold = 3;

  // Notification default
  static const int notifyDaysDefault = 3;

  // Confidence bounds & cold-start values
  static const double confidenceMin = 0.3;
  static const double confidenceMax = 0.95;
  static const double confidenceCold0 = 0.3;
  static const double confidenceCold1 = 0.4;
  static const double confidenceCold2 = 0.5;
  static const double confidenceStdScale = 14.0;

  // Model version identifiers
  static const String modelVersionNone = 'none';
  static const String modelVersionCold1 = 'cold_start_1';
  static const String modelVersionCold2 = 'cold_start_2';
  static const String modelVersionBayesian = 'bayesian_v1';

  // v0.8.0 effective window & robust reweighting
  static const int statsWindowNV080 = 6;
  static const double robustMadScale = 1.4826;
  static const double robustMinScale = 2.0;
  static const double robustSoftZ = 1.5;
  static const double robustMinWeight = 0.15;

  // Stale prediction grace days
  static const int predictionStaleGraceDays = 0;

  // Ovulation calendar-rule constants
  static const int lutealPhaseDays = 14;
  static const int ovulationPreDays = 5;
  static const int ovulationPostDays = 1;

  // v0.8.1 adaptive secondary shrinkage endpoints
  static const double adaptiveShrinkRegularStd = 3.0;
  static const double adaptiveShrinkIrregularStd = 7.0;

  // Clinical observation thresholds
  static const int clinicalCycleMinDays = 21;
  static const int clinicalCycleMaxDays = 35;
  static const int clinicalPeriodMaxDays = 8;
  static const int overdueNoticeDays = 7;
  static const int clinicalWindow = 6;

  // v0.10.0 interval calibration
  static const double intervalIrregularExtra = 0.5;

  // Drift tolerances
  static const double modelParamsDriftEps = 0.01;
  static const double modelParamsDriftEpsPriorWeight = 0.001;

  // Product / gate identifiers
  static const String productName = 'PeriodIQ';
  static const String dataAnomalyCode = 'DATA_ANOMALY';

  static final Map<String, double> _numberMap = <String, double>{
    'PRIOR_MEAN': priorMean,
    'PRIOR_STD': priorStd,
    'STATS_WINDOW_N': statsWindowN.toDouble(),
    'WEIGHT_DECAY': weightDecay,
    'EMA_ALPHA': emaAlpha,
    'EMA_FUSION_WEIGHT': emaFusionWeight,
    'INTERVAL_STD_MULT': intervalStdMult,
    'PRIOR_DECAY_K': priorDecayK,
    'MIN_CYCLE_DAYS': minCycleDays.toDouble(),
    'MAX_CYCLE_DAYS': maxCycleDays.toDouble(),
    'ANOMALY_DEVIATION_THRESHOLD': anomalyDeviationThreshold.toDouble(),
    'ANOMALY_CONSECUTIVE_THRESHOLD': anomalyConsecutiveThreshold.toDouble(),
    'MIN_STD': minStd,
    'COLD_START_THRESHOLD': coldStartThreshold.toDouble(),
    'NOTIFY_DAYS_DEFAULT': notifyDaysDefault.toDouble(),
    'CONFIDENCE_MIN': confidenceMin,
    'CONFIDENCE_MAX': confidenceMax,
    'CONFIDENCE_COLD_0': confidenceCold0,
    'CONFIDENCE_COLD_1': confidenceCold1,
    'CONFIDENCE_COLD_2': confidenceCold2,
    'CONFIDENCE_STD_SCALE': confidenceStdScale,
    'STATS_WINDOW_N_V080': statsWindowNV080.toDouble(),
    'ROBUST_MAD_SCALE': robustMadScale,
    'ROBUST_MIN_SCALE': robustMinScale,
    'ROBUST_SOFT_Z': robustSoftZ,
    'ROBUST_MIN_WEIGHT': robustMinWeight,
    'PREDICTION_STALE_GRACE_DAYS': predictionStaleGraceDays.toDouble(),
    'LUTEAL_PHASE_DAYS': lutealPhaseDays.toDouble(),
    'OVULATION_PRE_DAYS': ovulationPreDays.toDouble(),
    'OVULATION_POST_DAYS': ovulationPostDays.toDouble(),
    'ADAPTIVE_SHRINK_REGULAR_STD': adaptiveShrinkRegularStd,
    'ADAPTIVE_SHRINK_IRREGULAR_STD': adaptiveShrinkIrregularStd,
    'CLINICAL_CYCLE_MIN_DAYS': clinicalCycleMinDays.toDouble(),
    'CLINICAL_CYCLE_MAX_DAYS': clinicalCycleMaxDays.toDouble(),
    'CLINICAL_PERIOD_MAX_DAYS': clinicalPeriodMaxDays.toDouble(),
    'OVERDUE_NOTICE_DAYS': overdueNoticeDays.toDouble(),
    'CLINICAL_WINDOW': clinicalWindow.toDouble(),
    'INTERVAL_IRREGULAR_EXTRA': intervalIrregularExtra,
    'MODEL_PARAMS_DRIFT_EPS': modelParamsDriftEps,
    'MODEL_PARAMS_DRIFT_EPS_PRIOR_WEIGHT': modelParamsDriftEpsPriorWeight,
  };

  static final Map<String, int> _intMap = <String, int>{
    'STATS_WINDOW_N': statsWindowN,
    'MIN_CYCLE_DAYS': minCycleDays,
    'MAX_CYCLE_DAYS': maxCycleDays,
    'ANOMALY_DEVIATION_THRESHOLD': anomalyDeviationThreshold,
    'ANOMALY_CONSECUTIVE_THRESHOLD': anomalyConsecutiveThreshold,
    'COLD_START_THRESHOLD': coldStartThreshold,
    'NOTIFY_DAYS_DEFAULT': notifyDaysDefault,
    'STATS_WINDOW_N_V080': statsWindowNV080,
    'PREDICTION_STALE_GRACE_DAYS': predictionStaleGraceDays,
    'LUTEAL_PHASE_DAYS': lutealPhaseDays,
    'OVULATION_PRE_DAYS': ovulationPreDays,
    'OVULATION_POST_DAYS': ovulationPostDays,
    'CLINICAL_CYCLE_MIN_DAYS': clinicalCycleMinDays,
    'CLINICAL_CYCLE_MAX_DAYS': clinicalCycleMaxDays,
    'CLINICAL_PERIOD_MAX_DAYS': clinicalPeriodMaxDays,
    'OVERDUE_NOTICE_DAYS': overdueNoticeDays,
    'CLINICAL_WINDOW': clinicalWindow,
  };

  static const Map<String, String> _textMap = <String, String>{
    'MODEL_VERSION_NONE': modelVersionNone,
    'MODEL_VERSION_COLD_1': modelVersionCold1,
    'MODEL_VERSION_COLD_2': modelVersionCold2,
    'MODEL_VERSION_BAYESIAN': modelVersionBayesian,
    'PRODUCT_NAME': productName,
    'DATA_ANOMALY_CODE': dataAnomalyCode,
  };

  static double number(String name) {
    final value = _numberMap[name];
    if (value == null) {
      throw ArgumentError.value(name, 'name', 'config.$name not found');
    }
    return value;
  }

  static int intValue(String name) {
    final value = _intMap[name];
    if (value == null) {
      throw ArgumentError.value(name, 'name', 'config.$name not found');
    }
    return value;
  }

  static String text(String name) {
    final value = _textMap[name];
    if (value == null) {
      throw ArgumentError.value(name, 'name', 'config.$name not found');
    }
    return value;
  }
}
