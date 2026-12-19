// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';

/// Immutable private daily journal entry (today-only write, max 1000 code points,
/// excluded from all export archives).
final class DailyJournal {
  static const int maxCodePoints = 1000;

  final CalendarDate recordDate;
  final String note;

  const DailyJournal({
    required this.recordDate,
    required this.note,
  });

  int get codePointLength => PyMath.unicodeCodePointLength(note);

  bool get isWithinLimit => codePointLength <= maxCodePoints;

  DailyJournal copyWith({
    CalendarDate? recordDate,
    String? note,
  }) {
    return DailyJournal(
      recordDate: recordDate ?? this.recordDate,
      note: note ?? this.note,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DailyJournal &&
          recordDate == other.recordDate &&
          note == other.note;

  @override
  int get hashCode => Object.hash(recordDate, note);

  @override
  String toString() =>
      'DailyJournal(recordDate: $recordDate, codePoints: $codePointLength)';
}
