// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

/// Open, immutable capability key declaring what inputs a
/// [CyclePredictionEngine] requires.
///
/// Built-in keys cover v4.0 statistical models and v4.1 multi-signal inputs,
/// while `.signal(...)` and `.custom(...)` allow future edge/hybrid engines to
/// declare extra feature dependencies without breaking existing contracts.
final class FeatureRequirement {
  final String key;

  const FeatureRequirement._(this.key);

  /// Historical cycle timeline (`List<Cycle>`).
  static const FeatureRequirement cycles = FeatureRequirement._('cycles');

  /// Daily symptom/flow/mood logs (`List<DailyRecord>`).
  static const FeatureRequirement dailyRecords =
      FeatureRequirement._('daily_records');

  /// Local vault profile (`VaultProfile`).
  static const FeatureRequirement profile = FeatureRequirement._('profile');

  /// Persisted statistical model state (`StatisticalModelState`).
  static const FeatureRequirement statisticalState =
      FeatureRequirement._('statistical_state');

  /// Persisted v2 adaptive model state (`AdaptiveModelState`).
  static const FeatureRequirement adaptiveState =
      FeatureRequirement._('adaptive_state');

  /// Timestamped body-weight logs (`List<WeightLog>`).
  static const FeatureRequirement weightLogs =
      FeatureRequirement._('weight_logs');

  /// Unified causal multi-signal observations (`List<CycleSignal>`).
  static const FeatureRequirement cycleSignals =
      FeatureRequirement._('cycle_signals');

  /// Named multimodal timed signal stream (e.g. `'bbt_celsius'`).
  const FeatureRequirement.signal(String signalKey)
      : key = 'signal:$signalKey';

  /// Arbitrary custom feature key for future inference engines.
  const FeatureRequirement.custom(this.key);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FeatureRequirement && key == other.key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => 'FeatureRequirement($key)';
}
