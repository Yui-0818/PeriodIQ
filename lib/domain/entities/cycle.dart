// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';

/// Immutable menstrual cycle record with strict date and open-period invariants.
final class Cycle {
  final int? id;
  final CalendarDate periodStart;
  final CalendarDate? periodEnd;
  final double? cycleLength;
  final int? periodDays;
  final bool isAnomalous;
  final int disruptorFlags;
  final String? note;
  final String? createdAtUtc;

  Cycle({
    this.id,
    required this.periodStart,
    this.periodEnd,
    this.cycleLength,
    this.periodDays,
    this.isAnomalous = false,
    this.disruptorFlags = 0,
    this.note,
    this.createdAtUtc,
  }) {
    if (disruptorFlags < 0) {
      throw ArgumentError.value(
        disruptorFlags,
        'disruptorFlags',
        'disruptorFlags must be a non-negative bitmask',
      );
    }
    if (periodEnd == null && periodDays != null) {
      throw ArgumentError.value(
        periodDays,
        'periodDays',
        'periodDays must be null when periodEnd is null',
      );
    }
    if (periodEnd != null && periodEnd! < periodStart) {
      throw ArgumentError.value(
        periodEnd,
        'periodEnd',
        'periodEnd ($periodEnd) cannot precede periodStart ($periodStart)',
      );
    }
  }

  Cycle copyWith({
    int? id,
    bool clearId = false,
    CalendarDate? periodStart,
    CalendarDate? periodEnd,
    bool clearPeriodEnd = false,
    double? cycleLength,
    bool clearCycleLength = false,
    int? periodDays,
    bool clearPeriodDays = false,
    bool? isAnomalous,
    int? disruptorFlags,
    String? note,
    bool clearNote = false,
    String? createdAtUtc,
    bool clearCreatedAtUtc = false,
  }) {
    return Cycle(
      id: clearId ? null : (id ?? this.id),
      periodStart: periodStart ?? this.periodStart,
      periodEnd: clearPeriodEnd ? null : (periodEnd ?? this.periodEnd),
      cycleLength: clearCycleLength ? null : (cycleLength ?? this.cycleLength),
      periodDays: clearPeriodDays ? null : (periodDays ?? this.periodDays),
      isAnomalous: isAnomalous ?? this.isAnomalous,
      disruptorFlags: disruptorFlags ?? this.disruptorFlags,
      note: clearNote ? null : (note ?? this.note),
      createdAtUtc:
          clearCreatedAtUtc ? null : (createdAtUtc ?? this.createdAtUtc),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Cycle &&
          id == other.id &&
          periodStart == other.periodStart &&
          periodEnd == other.periodEnd &&
          cycleLength == other.cycleLength &&
          periodDays == other.periodDays &&
          isAnomalous == other.isAnomalous &&
          disruptorFlags == other.disruptorFlags &&
          note == other.note &&
          createdAtUtc == other.createdAtUtc;

  @override
  int get hashCode => Object.hash(
        id,
        periodStart,
        periodEnd,
        cycleLength,
        periodDays,
        isAnomalous,
        disruptorFlags,
        note,
        createdAtUtc,
      );

  @override
  String toString() =>
      'Cycle(id: $id, periodStart: $periodStart, periodEnd: $periodEnd, '
      'cycleLength: $cycleLength, periodDays: $periodDays, '
      'isAnomalous: $isAnomalous, disruptorFlags: $disruptorFlags, '
      'note: $note, createdAtUtc: $createdAtUtc)';
}
