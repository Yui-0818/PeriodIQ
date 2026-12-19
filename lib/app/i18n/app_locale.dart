// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import '../../core/calendar_date.dart';

/// Supported interface locales for PeriodIQ (`V4-I02`).
enum AppLocale {
  zhCn('zh-CN'),
  en('en'),
  es('es');

  const AppLocale(this.code);

  /// Canonical BCP-47 tag persisted in `ui_prefs.json` and domain contracts.
  final String code;

  /// Parses an exact canonical locale tag (`'zh-CN'`, `'en'`, `'es'`).
  ///
  /// Returns `null` for `null` or unrecognized tags so invalid values safely
  /// fall back to the system locale chain.
  static AppLocale? fromCode(String? code) => switch (code) {
        'zh-CN' => AppLocale.zhCn,
        'en' => AppLocale.en,
        'es' => AppLocale.es,
        _ => null,
      };

  /// Resolves the default locale from a prioritized list of BCP-47 locale tags.
  ///
  /// Matches `zh*` -> [AppLocale.zhCn], `es*` -> [AppLocale.es], `en*` ->
  /// [AppLocale.en], and defaults to [AppLocale.en].
  static AppLocale resolveSystemLocaleTags(Iterable<String> localeTags) {
    for (final String rawTag in localeTags) {
      final String normalized =
          rawTag.trim().toLowerCase().replaceAll('_', '-');
      if (normalized.isEmpty) {
        continue;
      }
      final String lang = normalized.split('-').first;
      if (lang.startsWith('zh')) {
        return AppLocale.zhCn;
      }
      if (lang.startsWith('es')) {
        return AppLocale.es;
      }
      if (lang.startsWith('en')) {
        return AppLocale.en;
      }
    }
    return AppLocale.en;
  }

  /// Resolves the active [AppLocale] from an optional explicit [preferredCode]
  /// and [systemLocaleTags] fallback chain.
  static AppLocale resolveFromTags({
    String? preferredCode,
    Iterable<String> systemLocaleTags = const <String>[],
  }) {
    return fromCode(preferredCode) ?? resolveSystemLocaleTags(systemLocaleTags);
  }

  /// Returns the CLDR cardinal plural category (`'one'` or `'other'`).
  String pluralCategory(num count) => switch (this) {
        AppLocale.zhCn => 'other',
        AppLocale.en || AppLocale.es => count == 1 ? 'one' : 'other',
      };
}

/// Formats dates with English-only month and weekday tokens across all
/// supported interface locales (`V4-I02`).
abstract final class EnglishDateFormatter {
  static const List<String> _shortMonths = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static const List<String> _fullMonths = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static const List<String> _fullWeekdays = <String>[
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  /// Formats e.g. `Dec 11`.
  static String formatShortDate(DateTime date) =>
      '${_shortMonths[date.month - 1]} ${date.day}';

  /// Formats a [CalendarDate] as e.g. `Dec 11`.
  static String formatShortCalendarDate(CalendarDate date) =>
      '${_shortMonths[date.month - 1]} ${date.day}';

  /// Formats e.g. `Dec 2026`.
  static String formatMonthYear(DateTime date) =>
      '${_shortMonths[date.month - 1]} ${date.year}';

  /// Formats a [CalendarDate] as e.g. `Dec 2026`.
  static String formatMonthYearCalendarDate(CalendarDate date) =>
      '${_shortMonths[date.month - 1]} ${date.year}';

  /// Formats a [CalendarDate] month name in full English, e.g. `December`.
  static String formatFullMonth(CalendarDate date) =>
      _fullMonths[date.month - 1];

  /// Formats a [CalendarDate] month name in short English, e.g. `Jul`.
  static String formatShortMonth(CalendarDate date) =>
      _shortMonths[date.month - 1];

  /// Formats e.g. `Friday, December 11`.
  static String formatFullDate(DateTime date) =>
      '${_fullWeekdays[date.weekday - 1]}, '
      '${_fullMonths[date.month - 1]} ${date.day}';

  /// Formats a [CalendarDate] as e.g. `Friday, December 11`.
  static String formatFullCalendarDate(CalendarDate date) =>
      '${_fullWeekdays[date.isoWeekday - 1]}, '
      '${_fullMonths[date.month - 1]} ${date.day}';

  /// Formats a [CalendarDate] span in English (`Dec 3 – 7` or `Nov 29 – Dec 3`)
  /// across all locales (`V4-I02`).
  static String formatDateRange(CalendarDate start, CalendarDate end) {
    final CalendarDate a = start <= end ? start : end;
    final CalendarDate b = start <= end ? end : start;
    if (a == b) {
      return formatShortCalendarDate(a);
    }
    if (a.year == b.year && a.month == b.month) {
      return '${_shortMonths[a.month - 1]} ${a.day} – ${b.day}';
    }
    if (a.year == b.year) {
      return '${formatShortCalendarDate(a)} – ${formatShortCalendarDate(b)}';
    }
    return '${formatShortCalendarDate(a)}, ${a.year} – '
        '${formatShortCalendarDate(b)}, ${b.year}';
  }
}
