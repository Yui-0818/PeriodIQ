// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

/// Immutable, DST-free Gregorian calendar date in the range `0001-01-01..9999-12-31`.
///
/// Matches Python `datetime.date` domain bounds and ISO-8601 parsing rules
/// used by PeriodIQ's desktop/Android parity layer.
final class CalendarDate implements Comparable<CalendarDate> {
  static const int minYear = 1;
  static const int maxYear = 9999;

  static final RegExp _strictIsoRegex = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final RegExp _basicIsoRegex = RegExp(r'^\d{8}$');
  static final RegExp _isoWeekRegex = RegExp(r'^\d{4}-W\d{2}-[1-7]$');

  static const List<int> _daysInCommonMonth = <int>[
    31,
    28,
    31,
    30,
    31,
    30,
    31,
    31,
    30,
    31,
    30,
    31,
  ];

  final int year;
  final int month;
  final int day;

  CalendarDate(this.year, this.month, this.day) {
    _validate(year, month, day);
  }

  const CalendarDate._unchecked(this.year, this.month, this.day);

  /// Parses strict `YYYY-MM-DD` with `1 <= year <= 9999`.
  ///
  /// Throws [FormatException] if [iso] is not a valid strict ISO calendar date.
  factory CalendarDate.parse(String iso) {
    final parsed = tryParseStrictIso(iso);
    if (parsed == null) {
      throw FormatException('Invalid ISO calendar date: "$iso"', iso);
    }
    return parsed;
  }

  /// Returns whether [year] is a leap year in the proleptic Gregorian calendar.
  static bool isLeapYear(int year) =>
      year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);

  /// Returns the number of days in [month] (`1..12`) of [year].
  static int daysInMonth(int year, int month) {
    if (month < 1 || month > 12) {
      throw RangeError.range(month, 1, 12, 'month');
    }
    if (month == 2 && isLeapYear(year)) {
      return 29;
    }
    return _daysInCommonMonth[month - 1];
  }

  /// Parses ONLY strict `YYYY-MM-DD` with `1 <= year <= 9999`.
  static CalendarDate? tryParseStrictIso(Object? raw) {
    if (raw is! String || !_strictIsoRegex.hasMatch(raw)) {
      return null;
    }
    final year = int.parse(raw.substring(0, 4));
    final month = int.parse(raw.substring(5, 7));
    final day = int.parse(raw.substring(8, 10));
    return _tryBuild(year, month, day);
  }

  /// Parses Python 3.11+ `date.fromisoformat` accepted forms:
  /// - `YYYY-MM-DD`
  /// - `YYYYMMDD`
  /// - `YYYY-Www-d` (uppercase `W` only, `d` in `1..7`)
  ///
  /// Enforces `1 <= year <= 9999` and strict ISO week bounds.
  static CalendarDate? tryParseIsoFormat(Object? raw) {
    if (raw is! String) {
      return null;
    }
    if (_isoWeekRegex.hasMatch(raw)) {
      return _tryParseIsoWeek(raw);
    }
    if (_basicIsoRegex.hasMatch(raw)) {
      final year = int.parse(raw.substring(0, 4));
      final month = int.parse(raw.substring(4, 6));
      final day = int.parse(raw.substring(6, 8));
      return _tryBuild(year, month, day);
    }
    return tryParseStrictIso(raw);
  }

  /// Parses the first 10 characters as strict `YYYY-MM-DD` (for SQLite
  /// `YYYY-MM-DD HH:MM:SS` timestamp columns).
  static CalendarDate? tryParseLenientIso(String? raw) {
    if (raw == null || raw.length < 10) {
      return null;
    }
    return tryParseStrictIso(raw.substring(0, 10));
  }

  /// ISO-8601 day of week (`1` = Monday .. `7` = Sunday).
  int get isoWeekday => ((_toEpochDay(year, month, day) + 3) % 7) + 1;

  /// Returns a new [CalendarDate] shifted forward by [days] (may be negative).
  CalendarDate plusDays(int days) {
    if (days == 0) {
      return this;
    }
    return _fromEpochDay(_toEpochDay(year, month, day) + days);
  }

  /// Returns a new [CalendarDate] shifted backward by [days] (may be negative).
  CalendarDate minusDays(int days) => plusDays(-days);

  /// Returns the signed calendar day difference `other - this`.
  int daysUntil(CalendarDate other) =>
      _toEpochDay(other.year, other.month, other.day) -
      _toEpochDay(year, month, day);

  /// Formats as `YYYY-MM-DD`.
  String toIso() {
    final y = year.toString().padLeft(4, '0');
    final m = month.toString().padLeft(2, '0');
    final d = day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  bool operator <(CalendarDate other) => compareTo(other) < 0;

  bool operator <=(CalendarDate other) => compareTo(other) <= 0;

  bool operator >(CalendarDate other) => compareTo(other) > 0;

  bool operator >=(CalendarDate other) => compareTo(other) >= 0;

  @override
  int compareTo(CalendarDate other) {
    final yearCmp = year.compareTo(other.year);
    if (yearCmp != 0) return yearCmp;
    final monthCmp = month.compareTo(other.month);
    if (monthCmp != 0) return monthCmp;
    return day.compareTo(other.day);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CalendarDate &&
          year == other.year &&
          month == other.month &&
          day == other.day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() => toIso();

  static void _validate(int year, int month, int day) {
    if (year < minYear || year > maxYear) {
      throw RangeError.range(year, minYear, maxYear, 'year');
    }
    if (month < 1 || month > 12) {
      throw RangeError.range(month, 1, 12, 'month');
    }
    final maxDay = daysInMonth(year, month);
    if (day < 1 || day > maxDay) {
      throw RangeError.range(day, 1, maxDay, 'day');
    }
  }

  static CalendarDate? _tryBuild(int year, int month, int day) {
    if (year < minYear || year > maxYear || month < 1 || month > 12) {
      return null;
    }
    final maxDay = daysInMonth(year, month);
    if (day < 1 || day > maxDay) {
      return null;
    }
    return CalendarDate._unchecked(year, month, day);
  }

  static CalendarDate? _tryParseIsoWeek(String raw) {
    final isoYear = int.parse(raw.substring(0, 4));
    final week = int.parse(raw.substring(6, 8));
    final weekday = int.parse(raw.substring(9, 10));
    if (isoYear < minYear || isoYear > maxYear || week < 1) {
      return null;
    }

    final week1Monday = _isoWeek1MondayEpochDay(isoYear);
    final nextWeek1Monday = _isoWeek1MondayEpochDay(isoYear + 1);
    final maxWeeks = (nextWeek1Monday - week1Monday) ~/ 7;
    if (week > maxWeeks) {
      return null;
    }

    final epochDay = week1Monday + (week - 1) * 7 + (weekday - 1);
    return _tryFromEpochDay(epochDay);
  }

  static int _isoWeek1MondayEpochDay(int isoYear) {
    // ISO week 1 is the week containing January 4 of [isoYear].
    final jan4Epoch = _toEpochDay(isoYear, 1, 4);
    final jan4Weekday = ((jan4Epoch + 3) % 7) + 1;
    return jan4Epoch - (jan4Weekday - 1);
  }

  /// Howard Hinnant's proleptic Gregorian days-from-civil (`1970-01-01` -> `0`).
  static int _toEpochDay(int year, int month, int day) {
    final y = month <= 2 ? year - 1 : year;
    final era = y >= 0 ? y ~/ 400 : (y - 399) ~/ 400;
    final yoe = y - era * 400;
    final doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) ~/ 5 + day - 1;
    final doe = yoe * 365 + yoe ~/ 4 - yoe ~/ 100 + doy;
    return era * 146097 + doe - 719468;
  }

  static CalendarDate _fromEpochDay(int epochDay) {
    final date = _tryFromEpochDay(epochDay);
    if (date == null) {
      throw RangeError('Resulting date is outside 0001-01-01..9999-12-31');
    }
    return date;
  }

  static CalendarDate? _tryFromEpochDay(int epochDay) {
    final shifted = epochDay + 719468;
    final era = shifted >= 0
        ? shifted ~/ 146097
        : (shifted - 146096) ~/ 146097;
    final doe = shifted - era * 146097;
    final yoe = (doe - doe ~/ 1460 + doe ~/ 36524 - doe ~/ 146096) ~/ 365;
    final y = yoe + era * 400;
    final doy = doe - (365 * yoe + yoe ~/ 4 - yoe ~/ 100);
    final mp = (5 * doy + 2) ~/ 153;
    final day = doy - (153 * mp + 2) ~/ 5 + 1;
    final month = mp + (mp < 10 ? 3 : -9);
    final year = y + (month <= 2 ? 1 : 0);
    return _tryBuild(year, month, day);
  }
}
