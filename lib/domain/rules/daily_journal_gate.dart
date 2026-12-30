// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/entities/daily_journal.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

/// Pure-Dart validation gate for today-only private daily journals (`V4-I05`).
///
/// Exact order (`JournalGate.kt:30-45`, limit [DailyJournal.maxCodePoints] =
/// 1000 Unicode code points):
/// 1. `note` is `null` or `String` with `runes.length <= 1000`, else
///    [DomainErrorCode.validationError].
/// 2. `day <= today`, else [DomainErrorCode.validationError].
/// 3. `day == today`; if `day < today`, throws [DomainErrorCode.journalReadonly].
/// 4. `null` or whitespace-only returns `null` (delete row); non-blank text is
///    preserved verbatim without trimming.
abstract final class DailyJournalGate {
  static DailyJournal? validate({
    required Object? note,
    required CalendarDate day,
    required CalendarDate today,
  }) {
    if (note != null && note is! String) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'note must be a string or null.',
        field: 'note',
      );
    }
    if (note is String &&
        PyMath.unicodeCodePointLength(note) > DailyJournal.maxCodePoints) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message:
            'Journal note cannot exceed ${DailyJournal.maxCodePoints} '
            'characters.',
        field: 'note',
      );
    }
    if (day > today) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: 'Journal date cannot be after today (${today.toIso()}).',
        field: 'record_date',
      );
    }
    if (day < today) {
      throw DomainError(
        code: DomainErrorCode.journalReadonly,
        message:
            'Only today\'s journal can be edited; ${day.toIso()} is readonly.',
        field: 'record_date',
      );
    }
    if (note is! String || note.trim().isEmpty) {
      return null;
    }
    return DailyJournal(recordDate: day, note: note);
  }
}
