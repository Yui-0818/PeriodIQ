// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';

/// Immutable timestamped body-weight entry for relative 90-day shift (`#3`).
///
/// Strictly stores body mass in kg (`[25.0, 250.0]` kg) for relative shifts.
final class WeightLog {
  static const double minWeightKg = 25.0;
  static const double maxWeightKg = 250.0;

  final int? id;
  final CalendarDate recordedDate;
  final double weightKg;
  final String? createdAtUtc;

  WeightLog({
    this.id,
    required this.recordedDate,
    required this.weightKg,
    this.createdAtUtc,
  }) {
    if (!weightKg.isFinite ||
        weightKg < minWeightKg ||
        weightKg > maxWeightKg) {
      throw ArgumentError.value(
        weightKg,
        'weightKg',
        'weightKg must be finite in [$minWeightKg, $maxWeightKg]',
      );
    }
  }

  WeightLog copyWith({
    int? id,
    bool clearId = false,
    CalendarDate? recordedDate,
    double? weightKg,
    String? createdAtUtc,
    bool clearCreatedAtUtc = false,
  }) {
    return WeightLog(
      id: clearId ? null : (id ?? this.id),
      recordedDate: recordedDate ?? this.recordedDate,
      weightKg: weightKg ?? this.weightKg,
      createdAtUtc:
          clearCreatedAtUtc ? null : (createdAtUtc ?? this.createdAtUtc),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WeightLog &&
          id == other.id &&
          recordedDate == other.recordedDate &&
          weightKg == other.weightKg &&
          createdAtUtc == other.createdAtUtc;

  @override
  int get hashCode => Object.hash(id, recordedDate, weightKg, createdAtUtc);

  @override
  String toString() =>
      'WeightLog(id: $id, recordedDate: $recordedDate, weightKg: $weightKg, '
      'createdAtUtc: $createdAtUtc)';
}
