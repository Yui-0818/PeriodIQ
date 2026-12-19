// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';

/// Strongly-typed value carried by a [TimedSignal].
sealed class SignalValue {
  const SignalValue();
}

/// Scalar numeric measurement (e.g. basal body temperature, resting HR).
final class NumericSignal extends SignalValue {
  final double value;
  final String? unit;

  const NumericSignal(this.value, {this.unit});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NumericSignal && value == other.value && unit == other.unit;

  @override
  int get hashCode => Object.hash(value, unit);

  @override
  String toString() =>
      unit == null ? 'NumericSignal($value)' : 'NumericSignal($value $unit)';
}

/// Categorical label observation.
final class CategorySignal extends SignalValue {
  final String label;

  const CategorySignal(this.label);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CategorySignal && label == other.label;

  @override
  int get hashCode => label.hashCode;

  @override
  String toString() => 'CategorySignal($label)';
}

/// Boolean indicator observation.
final class FlagSignal extends SignalValue {
  final bool value;

  const FlagSignal(this.value);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is FlagSignal && value == other.value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'FlagSignal($value)';
}

/// Time-anchored feature observation for future multimodal/hybrid engines.
final class TimedSignal {
  final CalendarDate date;
  final SignalValue value;
  final int? timestampUtcMillis;
  final String? source;

  const TimedSignal({
    required this.date,
    required this.value,
    this.timestampUtcMillis,
    this.source,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimedSignal &&
          date == other.date &&
          value == other.value &&
          timestampUtcMillis == other.timestampUtcMillis &&
          source == other.source;

  @override
  int get hashCode => Object.hash(date, value, timestampUtcMillis, source);

  @override
  String toString() =>
      'TimedSignal(date: $date, value: $value, '
      'timestampUtcMillis: $timestampUtcMillis, source: $source)';
}
