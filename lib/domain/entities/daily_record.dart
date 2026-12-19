// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';

/// Immutable daily flow, pain, and mood observation entry matching the 6-table
/// `daily_records` contract.
///
/// Invariants:
/// - When [painPresent] is `false`, [painLevel] MUST be `null` (never `0`).
/// - When [painPresent] is `true`, [painLevel] MUST be in `1..10`.
/// - [flowLevel] and [moodLevel] MUST each be in `1..10`.
final class DailyRecord {
  final CalendarDate recordDate;
  final bool painPresent;
  final int? painLevel;
  final int flowLevel;
  final int moodLevel;
  final List<String> moodTags;
  final String? createdAtUtc;
  final String? updatedAtUtc;

  DailyRecord({
    required this.recordDate,
    required this.painPresent,
    this.painLevel,
    required this.flowLevel,
    required this.moodLevel,
    List<String> moodTags = const <String>[],
    this.createdAtUtc,
    this.updatedAtUtc,
  }) : moodTags = List<String>.unmodifiable(moodTags) {
    if (!painPresent && painLevel != null) {
      throw ArgumentError.value(
        painLevel,
        'painLevel',
        'painLevel must be null when painPresent is false',
      );
    }
    final level = painLevel;
    if (painPresent && (level == null || level < 1 || level > 10)) {
      throw ArgumentError.value(
        painLevel,
        'painLevel',
        'painLevel must be in 1..10 when painPresent is true',
      );
    }
    if (flowLevel < 1 || flowLevel > 10) {
      throw ArgumentError.value(
        flowLevel,
        'flowLevel',
        'flowLevel must be in 1..10',
      );
    }
    if (moodLevel < 1 || moodLevel > 10) {
      throw ArgumentError.value(
        moodLevel,
        'moodLevel',
        'moodLevel must be in 1..10',
      );
    }
  }

  DailyRecord copyWith({
    CalendarDate? recordDate,
    bool? painPresent,
    int? painLevel,
    bool clearPainLevel = false,
    int? flowLevel,
    int? moodLevel,
    List<String>? moodTags,
    String? createdAtUtc,
    bool clearCreatedAtUtc = false,
    String? updatedAtUtc,
    bool clearUpdatedAtUtc = false,
  }) {
    return DailyRecord(
      recordDate: recordDate ?? this.recordDate,
      painPresent: painPresent ?? this.painPresent,
      painLevel: clearPainLevel ? null : (painLevel ?? this.painLevel),
      flowLevel: flowLevel ?? this.flowLevel,
      moodLevel: moodLevel ?? this.moodLevel,
      moodTags: moodTags ?? this.moodTags,
      createdAtUtc:
          clearCreatedAtUtc ? null : (createdAtUtc ?? this.createdAtUtc),
      updatedAtUtc:
          clearUpdatedAtUtc ? null : (updatedAtUtc ?? this.updatedAtUtc),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DailyRecord &&
          recordDate == other.recordDate &&
          painPresent == other.painPresent &&
          painLevel == other.painLevel &&
          flowLevel == other.flowLevel &&
          moodLevel == other.moodLevel &&
          _stringListEquals(moodTags, other.moodTags) &&
          createdAtUtc == other.createdAtUtc &&
          updatedAtUtc == other.updatedAtUtc;

  @override
  int get hashCode => Object.hash(
        recordDate,
        painPresent,
        painLevel,
        flowLevel,
        moodLevel,
        Object.hashAll(moodTags),
        createdAtUtc,
        updatedAtUtc,
      );

  @override
  String toString() =>
      'DailyRecord(recordDate: $recordDate, painPresent: $painPresent, '
      'painLevel: $painLevel, flowLevel: $flowLevel, moodLevel: $moodLevel, '
      'moodTags: $moodTags, createdAtUtc: $createdAtUtc, '
      'updatedAtUtc: $updatedAtUtc)';
}

bool _stringListEquals(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
