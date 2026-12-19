// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import '../../core/calendar_date.dart';
import '../../domain/entities/cycle.dart';
import '../../domain/entities/daily_record.dart';
import 'app_locale.dart';
import 'app_localizations.dart';
import 'i18n_keys.dart';

/// Structured key-value metric item rendered inside Journal editorial marginalia.
final class JournalMarginaliaMetric {
  const JournalMarginaliaMetric({
    required this.label,
    required this.value,
    this.ratio = '',
  });

  final String label;
  final String value;
  final String ratio;
}

/// 100% localized editorial date, weekday, month horizon, relative-time,
/// period-day context, and daily marginalia formatter for the journal view.
final class JournalLocaleFormatter {
  const JournalLocaleFormatter(this.l10n);

  final AppLocalizations l10n;

  static const List<String> _weekdaysZhCn = <String>[
    '星期一',
    '星期二',
    '星期三',
    '星期四',
    '星期五',
    '星期六',
    '星期日',
  ];

  static const List<String> _weekdaysEn = <String>[
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static const List<String> _weekdaysEs = <String>[
    'Lunes',
    'Martes',
    'Miércoles',
    'Jueves',
    'Viernes',
    'Sábado',
    'Domingo',
  ];

  static const List<String> _monthsEn = <String>[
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

  static const List<String> _monthsEsTitle = <String>[
    'Enero',
    'Febrero',
    'Marzo',
    'Abril',
    'Mayo',
    'Junio',
    'Julio',
    'Agosto',
    'Septiembre',
    'Octubre',
    'Noviembre',
    'Diciembre',
  ];

  static const List<String> _monthsEsLower = <String>[
    'enero',
    'febrero',
    'marzo',
    'abril',
    'mayo',
    'junio',
    'julio',
    'agosto',
    'septiembre',
    'octubre',
    'noviembre',
    'diciembre',
  ];

  /// Fully localized weekday (`星期一..星期日` / `Monday..Sunday` / `Lunes..Domingo`).
  String weekdayName(CalendarDate date) {
    final int idx = (date.isoWeekday - 1).clamp(0, 6);
    return switch (l10n.locale) {
      AppLocale.zhCn => _weekdaysZhCn[idx],
      AppLocale.en => _weekdaysEn[idx],
      AppLocale.es => _weekdaysEs[idx],
    };
  }

  /// Fully localized month-year stamp (`2026 年 12 月` / `December 2026` / `Diciembre 2026`).
  String monthYearStamp(CalendarDate date) {
    final int mIdx = (date.month - 1).clamp(0, 11);
    return switch (l10n.locale) {
      AppLocale.zhCn => '${date.year} 年 ${date.month} 月',
      AppLocale.en => '${_monthsEn[mIdx]} ${date.year}',
      AppLocale.es => '${_monthsEsTitle[mIdx]} ${date.year}',
    };
  }

  /// Localized today subline beside the hero day numeral (`星期六 · 2026 年 12 月`).
  String todaySubline(CalendarDate today) =>
      '${weekdayName(today)} · ${monthYearStamp(today)}';

  /// Fully localized full today header line:
  /// - `zh-CN`: `2026年12月12日 星期六 · 4 天`
  /// - `en`: `Saturday, December 12 · 4 days`
  /// - `es`: `Sábado, 12 de diciembre · 4 días`
  String heroMetaLine(CalendarDate today, int rememberedCount) {
    final int mIdx = (today.month - 1).clamp(0, 11);
    final String wd = weekdayName(today);
    final String fullDate = switch (l10n.locale) {
      AppLocale.zhCn => '${today.year}年${today.month}月${today.day}日 $wd',
      AppLocale.en => '$wd, ${_monthsEn[mIdx]} ${today.day}',
      AppLocale.es => '$wd, ${today.day} de ${_monthsEsLower[mIdx]}',
    };
    final String countTail = rememberedCount > 0
        ? l10n.plural(rememberedCount, I18nKeys.uiDayBase)
        : l10n.t(I18nKeys.jrnStEmpty);
    return '$fullDate · $countTail';
  }

  /// Localized relative time (`昨天` / `N 天前` / `Yesterday` / `N days ago` / `Ayer` / `Hace N días`).
  String relativeDaysAgo(int daysAgo) {
    if (daysAgo == 1) {
      return switch (l10n.locale) {
        AppLocale.zhCn => '昨天',
        AppLocale.en => 'Yesterday',
        AppLocale.es => 'Ayer',
      };
    }
    if (daysAgo > 1) {
      return switch (l10n.locale) {
        AppLocale.zhCn => '$daysAgo 天前',
        AppLocale.en => '$daysAgo days ago',
        AppLocale.es => 'Hace $daysAgo días',
      };
    }
    return l10n.t(I18nKeys.uiToday);
  }

  /// Localized period-day badge (`经期第 N 天` / `Period day N` / `Día N del período`).
  String periodDayContext(int periodDay) {
    return switch (l10n.locale) {
      AppLocale.zhCn => '经期第 $periodDay 天',
      AppLocale.en => 'Period day $periodDay',
      AppLocale.es => 'Día $periodDay del período',
    };
  }

  /// Combined relative time + optional period-day context (`2 天前 · 经期第 2 天`).
  String pastEntrySubtitle({
    required int daysAgo,
    int? periodDayNumber,
  }) {
    final String rel = relativeDaysAgo(daysAgo);
    if (periodDayNumber == null) {
      return rel;
    }
    return '$rel · ${periodDayContext(periodDayNumber)}';
  }

  /// Resolves the 1-based period day index when [date] falls inside a recorded cycle.
  static int? resolvePeriodDayNumber(
    List<Cycle> cyclesAsc,
    CalendarDate date,
    CalendarDate today,
  ) {
    for (final Cycle cycle in cyclesAsc.reversed) {
      final CalendarDate rawEnd = cycle.periodEnd ?? today;
      final CalendarDate end =
          rawEnd < cycle.periodStart ? cycle.periodStart : rawEnd;
      if (date >= cycle.periodStart && date <= end) {
        return cycle.periodStart.daysUntil(date) + 1;
      }
    }
    return null;
  }

  /// Builds structured editorial key-value metrics for a period day's [DailyRecord].
  List<JournalMarginaliaMetric> marginaliaMetrics(DailyRecord record) {
    final String flowLabel =
        l10n.t(I18nKeys.calFlowLabel).split('·').first.trim();
    final String painLabel = l10n.t(I18nKeys.calPainLabel).trim();
    final String moodLabel =
        l10n.t(I18nKeys.calMoodLabel).split('·').first.trim();

    final String flowTier = switch (record.flowLevel) {
      <= 2 => l10n.t(I18nKeys.calFlowTier1),
      <= 4 => l10n.t(I18nKeys.calFlowTier2),
      <= 7 => l10n.t(I18nKeys.calFlowTier3),
      _ => l10n.t(I18nKeys.calFlowTier4),
    };

    final String painValue;
    final String painRatio;
    if (record.painPresent && record.painLevel != null) {
      final int lvl = record.painLevel!;
      painValue = switch (lvl) {
        <= 3 => l10n.t(I18nKeys.calPainMild),
        <= 7 => l10n.t(I18nKeys.calPainModerate),
        _ => l10n.t(I18nKeys.calPainSevere),
      };
      painRatio = '$lvl/10';
    } else {
      painValue = l10n.t(I18nKeys.uiNone);
      painRatio = '';
    }

    final String moodTier = switch (record.moodLevel) {
      <= 3 => l10n.t(I18nKeys.calMoodLow),
      <= 7 => l10n.t(I18nKeys.calMoodCalm),
      _ => l10n.t(I18nKeys.calMoodBright),
    };

    return <JournalMarginaliaMetric>[
      JournalMarginaliaMetric(
        label: flowLabel,
        value: flowTier,
        ratio: '${record.flowLevel}/10',
      ),
      JournalMarginaliaMetric(
        label: painLabel,
        value: painValue,
        ratio: painRatio,
      ),
      JournalMarginaliaMetric(
        label: moodLabel,
        value: moodTier,
        ratio: '${record.moodLevel}/10',
      ),
    ];
  }

  /// Resolves localized tag names for [DailyRecord.moodTags].
  List<String> marginaliaTags(DailyRecord record) {
    return record.moodTags
        .where((String id) => id.trim().isNotEmpty)
        .map((String id) => l10n.t(I18nKeys.moodTagKey(id)))
        .toList(growable: false);
  }
}
