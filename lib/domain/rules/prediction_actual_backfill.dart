// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';

/// Minimal cycle projection required by deterministic actual backfill.
final class BackfillCycleRow {
  final CalendarDate periodStart;
  final String? createdAtUtc;

  const BackfillCycleRow({
    required this.periodStart,
    this.createdAtUtc,
  });
}

/// Minimal prediction projection required by deterministic actual backfill.
final class BackfillPredictionRow {
  final int id;
  final CalendarDate predictedDate;
  final CalendarDate? actualDate;
  final int? errorDays;
  final String? createdAtUtc;

  const BackfillPredictionRow({
    required this.id,
    required this.predictedDate,
    this.actualDate,
    this.errorDays,
    this.createdAtUtc,
  });
}

/// Idempotent update descriptor produced by [PredictionActualBackfill.plan].
final class BackfillUpdate {
  final int predictionId;
  final CalendarDate actualDate;
  final int errorDays;

  const BackfillUpdate({
    required this.predictionId,
    required this.actualDate,
    required this.errorDays,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackfillUpdate &&
          predictionId == other.predictionId &&
          actualDate == other.actualDate &&
          errorDays == other.errorDays;

  @override
  int get hashCode => Object.hash(predictionId, actualDate, errorDays);

  @override
  String toString() =>
      'BackfillUpdate(predictionId: $predictionId, actualDate: $actualDate, '
      'errorDays: $errorDays)';
}

/// Pure-Dart 1:1 port of Windows `prediction_service.py:55-191` (`V4-I03`).
///
/// Uses deterministic UTC epoch-second `created_at` anchor resolution
/// (`cycles.created_at <= predictions.created_at`, canonicalizing mixed `'T'`/`' '`,
/// fractional seconds, and timezone offsets) with same-second tie protection
/// (`sameSecond >= 2` returns `null` without guessing), `preserveExisting` for
/// imports, and `editedOldStart` / `editedNewStart` tracking for start-date edits.
abstract final class PredictionActualBackfill {
  static final RegExp _utcTimestampRegex = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(Z|[+-]\d{2}:?\d{2})?$',
  );

  /// Parses SQLite/ISO-8601 timestamp [raw] into canonical UTC whole epoch
  /// seconds, or returns `null` if empty/malformed.
  static int? tryParseUtcEpochSeconds(String? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    final match = _utcTimestampRegex.firstMatch(raw.trim());
    if (match == null) {
      return null;
    }
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final day = int.tryParse(match.group(3)!);
    final hour = int.tryParse(match.group(4)!);
    final minute = int.tryParse(match.group(5)!);
    final second = int.tryParse(match.group(6)!);
    if (year == null ||
        month == null ||
        day == null ||
        hour == null ||
        minute == null ||
        second == null) {
      return null;
    }
    if (year < CalendarDate.minYear ||
        year > CalendarDate.maxYear ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        day > CalendarDate.daysInMonth(year, month) ||
        hour > 23 ||
        minute > 59 ||
        second > 59) {
      return null;
    }

    var offsetSeconds = 0;
    final tz = match.group(8);
    if (tz != null && tz != 'Z') {
      final sign = tz.startsWith('-') ? -1 : 1;
      final compact = tz.substring(1).replaceAll(':', '');
      if (compact.length != 4) {
        return null;
      }
      final tzHour = int.tryParse(compact.substring(0, 2));
      final tzMin = int.tryParse(compact.substring(2, 4));
      if (tzHour == null || tzMin == null || tzHour > 23 || tzMin > 59) {
        return null;
      }
      offsetSeconds = sign * (tzHour * 3600 + tzMin * 60);
    }

    final baseUtc = DateTime.utc(year, month, day, hour, minute, second);
    final baseSeconds = baseUtc.millisecondsSinceEpoch ~/ 1000;
    return baseSeconds - offsetSeconds;
  }
  /// Computes the list of prediction actual/error updates to persist.
  ///
  /// Idempotent: rows whose computed `(actualDate, errorDays)` already match
  /// the current row values are omitted.
  static List<BackfillUpdate> plan({
    required List<BackfillCycleRow> cycles,
    required List<BackfillPredictionRow> predictions,
    bool preserveExisting = false,
    CalendarDate? editedOldStart,
    CalendarDate? editedNewStart,
  }) {
    if (cycles.isEmpty) {
      return const <BackfillUpdate>[];
    }

    final editMode = editedOldStart != null && editedNewStart != null;
    final updates = <BackfillUpdate>[];

    for (final pred in predictions) {
      if (preserveExisting && pred.actualDate != null) {
        continue;
      }

      final existingActual = pred.actualDate;
      final CalendarDate? actual;
      if (editMode && existingActual != null) {
        if (existingActual != editedOldStart) {
          continue;
        }
        actual = editedNewStart;
      } else {
        actual = _resolveActualByAnchor(cycles, pred.createdAtUtc ?? '');
        if (actual == null) {
          continue;
        }
      }

      final errorDays = actual.daysUntil(pred.predictedDate).abs();
      if (pred.actualDate == actual && pred.errorDays == errorDays) {
        continue;
      }

      updates.add(
        BackfillUpdate(
          predictionId: pred.id,
          actualDate: actual,
          errorDays: errorDays,
        ),
      );
    }

    return updates;
  }

  /// Resolves the actual onset date for a prediction created at [predCreatedAt].
  ///
  /// - Candidates: cycles with non-empty `createdAtUtc <= predCreatedAt`.
  /// - Same-second tie guard: if `>= 2` candidates share exact
  ///   `createdAtUtc == predCreatedAt`, anchor ordering is ambiguous -> `null`.
  /// - Anchor: maximum `periodStart` among candidates.
  /// - Actual: minimum `periodStart > anchor` across all [records].
  static CalendarDate? _resolveActualByAnchor(
    List<BackfillCycleRow> records,
    String predCreatedAt,
  ) {
    final predEpochSec = tryParseUtcEpochSeconds(predCreatedAt);
    if (predEpochSec == null) {
      return null;
    }

    final candidates = <BackfillCycleRow>[];
    var sameSecond = 0;

    for (final r in records) {
      final createdSec = tryParseUtcEpochSeconds(r.createdAtUtc);
      if (createdSec == null || createdSec > predEpochSec) {
        continue;
      }
      candidates.add(r);
      if (createdSec == predEpochSec) {
        sameSecond++;
      }
    }

    if (candidates.isEmpty || sameSecond >= 2) {
      return null;
    }

    var anchor = candidates.first.periodStart;
    for (var i = 1; i < candidates.length; i++) {
      if (candidates[i].periodStart > anchor) {
        anchor = candidates[i].periodStart;
      }
    }

    CalendarDate? earliestSuccessor;
    for (final r in records) {
      if (r.periodStart > anchor) {
        if (earliestSuccessor == null || r.periodStart < earliestSuccessor) {
          earliestSuccessor = r.periodStart;
        }
      }
    }
    return earliestSuccessor;
  }
}
