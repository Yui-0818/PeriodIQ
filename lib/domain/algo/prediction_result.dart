// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/entities/ovulation_window.dart';

/// Strongly-typed value stored in a [PredictionTraceStep].
sealed class TraceStepValue {
  const TraceStepValue();

  Object toJsonValue();

  double? get asNumeric => switch (this) {
        NumericTraceStepValue(:final double value) => value,
        TextTraceStepValue() => null,
      };

  String? get asText => switch (this) {
        NumericTraceStepValue() => null,
        TextTraceStepValue(:final String value) => value,
      };
}

/// Numeric value for trace steps 1-4 and 6.
final class NumericTraceStepValue extends TraceStepValue {
  final double value;

  const NumericTraceStepValue(this.value);

  @override
  Object toJsonValue() => value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NumericTraceStepValue && value == other.value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'NumericTraceStepValue($value)';
}

/// Formatted text value for interval trace step 5.
final class TextTraceStepValue extends TraceStepValue {
  final String value;

  const TextTraceStepValue(this.value);

  @override
  Object toJsonValue() => value;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TextTraceStepValue && value == other.value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'TextTraceStepValue($value)';
}

/// Single explainability step inside a [PredictionTrace].
final class PredictionTraceStep {
  final int step;
  final String name;
  final TraceStepValue value;
  final String formula;
  final String description;

  const PredictionTraceStep({
    required this.step,
    required this.name,
    required this.value,
    required this.formula,
    required this.description,
  });

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'step': step,
        'name': name,
        'value': value.toJsonValue(),
        'formula': formula,
        'description': description,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PredictionTraceStep &&
          step == other.step &&
          name == other.name &&
          value == other.value &&
          formula == other.formula &&
          description == other.description;

  @override
  int get hashCode => Object.hash(step, name, value, formula, description);

  @override
  String toString() =>
      'PredictionTraceStep(step: $step, name: $name, value: $value)';
}

/// Final numerical summary embedded in [PredictionTrace].
final class PredictionTraceSummary {
  final double predictedCycleLength;
  final double confidence;
  final double std;
  final double interval;

  const PredictionTraceSummary({
    required this.predictedCycleLength,
    required this.confidence,
    required this.std,
    required this.interval,
  });

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'predicted_cycle_length': predictedCycleLength,
        'confidence': confidence,
        'std': std,
        'interval': interval,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PredictionTraceSummary &&
          predictedCycleLength == other.predictedCycleLength &&
          confidence == other.confidence &&
          std == other.std &&
          interval == other.interval;

  @override
  int get hashCode =>
      Object.hash(predictedCycleLength, confidence, std, interval);

  @override
  String toString() =>
      'PredictionTraceSummary(predictedCycleLength: $predictedCycleLength, '
      'confidence: $confidence, std: $std, interval: $interval)';
}

/// Full explainability trace produced by a [CyclePredictionEngine].
final class PredictionTrace {
  final List<PredictionTraceStep> steps;
  final PredictionTraceSummary finalPrediction;
  final String algorithmStage;
  final bool bayesApplied;
  final int n;
  final String modelVersion;

  const PredictionTrace({
    required this.steps,
    required this.finalPrediction,
    required this.algorithmStage,
    required this.bayesApplied,
    required this.n,
    required this.modelVersion,
  });

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'steps': steps
            .map((PredictionTraceStep s) => s.toJsonMap())
            .toList(growable: false),
        'final_prediction': finalPrediction.toJsonMap(),
        'algorithm_stage': algorithmStage,
        'bayes_applied': bayesApplied,
        'n': n,
        'model_version': modelVersion,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PredictionTrace &&
          _stepListEquals(steps, other.steps) &&
          finalPrediction == other.finalPrediction &&
          algorithmStage == other.algorithmStage &&
          bayesApplied == other.bayesApplied &&
          n == other.n &&
          modelVersion == other.modelVersion;

  @override
  int get hashCode => Object.hash(
        Object.hashAll(steps),
        finalPrediction,
        algorithmStage,
        bayesApplied,
        n,
        modelVersion,
      );

  @override
  String toString() =>
      'PredictionTrace(stage: $algorithmStage, bayesApplied: $bayesApplied, '
      'n: $n, modelVersion: $modelVersion)';
}

/// Strategy-agnostic output returned by [CyclePredictionEngine.predict].
final class PredictionResult {
  final CalendarDate predictedDate;
  final CalendarDate windowLower;
  final CalendarDate windowUpper;
  final double confidence;
  final OvulationWindow? ovulationWindow;
  final OvulationEstimate? ovulationEstimate;
  final String modelVersion;
  final String modelParamsJson;
  final PredictionTrace? trace;
  final Map<String, Object?> metadata;

  const PredictionResult({
    required this.predictedDate,
    required this.windowLower,
    required this.windowUpper,
    required this.confidence,
    this.ovulationWindow,
    this.ovulationEstimate,
    required this.modelVersion,
    required this.modelParamsJson,
    this.trace,
    this.metadata = const <String, Object?>{},
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PredictionResult &&
          predictedDate == other.predictedDate &&
          windowLower == other.windowLower &&
          windowUpper == other.windowUpper &&
          confidence == other.confidence &&
          ovulationWindow == other.ovulationWindow &&
          ovulationEstimate == other.ovulationEstimate &&
          modelVersion == other.modelVersion &&
          modelParamsJson == other.modelParamsJson &&
          trace == other.trace &&
          _mapEquals(metadata, other.metadata);

  @override
  int get hashCode => Object.hash(
        predictedDate,
        windowLower,
        windowUpper,
        confidence,
        ovulationWindow,
        ovulationEstimate,
        modelVersion,
        modelParamsJson,
        trace,
        _deepHash(metadata),
      );

  @override
  String toString() =>
      'PredictionResult(predictedDate: $predictedDate, '
      'window: [$windowLower..$windowUpper], confidence: $confidence, '
      'modelVersion: $modelVersion)';
}

bool _stepListEquals(
  List<PredictionTraceStep> a,
  List<PredictionTraceStep> b,
) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _valueEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_valueEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) ||
          !_valueEquals(entry.value, b[entry.key])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

bool _mapEquals(Map<String, Object?> a, Map<String, Object?> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) ||
        !_valueEquals(entry.value, b[entry.key])) {
      return false;
    }
  }
  return true;
}

int _deepHash(Object? value) {
  if (value is List) {
    return Object.hash(List, Object.hashAll(value.map(_deepHash)));
  }
  if (value is Map) {
    return Object.hash(
      Map,
      Object.hashAllUnordered(
        value.entries.map(
          (MapEntry<Object?, Object?> e) =>
              Object.hash(_deepHash(e.key), _deepHash(e.value)),
        ),
      ),
    );
  }
  return value.hashCode;
}
