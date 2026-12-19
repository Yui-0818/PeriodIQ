// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import '../../core/calendar_date.dart';
import '../../domain/vault/vault_models.dart';
import 'app_locale.dart';
import 'dict_en.dart';
import 'dict_es.dart';
import 'dict_zh_cn.dart';
import 'i18n_keys.dart';

/// Runtime localization resolver supporting the `active -> en -> zh-CN -> key`
/// lookup chain, `{var}` interpolation, CLDR plurals, and English-only date
/// tokens (`V4-I02`).
final class AppLocalizations {
  const AppLocalizations(this.locale);

  final AppLocale locale;

  static final RegExp _varPattern = RegExp(r'\{([A-Za-z0-9_.-]+)\}');

  /// Returns the static dictionary map for [locale].
  static Map<String, String> dictionaryFor(AppLocale locale) => switch (locale) {
        AppLocale.zhCn => dictZhCn,
        AppLocale.en => dictEn,
        AppLocale.es => dictEs,
      };

  /// Looks up [key] across `active -> en -> zh-CN`, returning `null` if absent.
  String? lookupRaw(String key) {
    return dictionaryFor(locale)[key] ?? dictEn[key] ?? dictZhCn[key];
  }

  /// Returns `true` when [key] resolves to a non-null dictionary entry.
  bool has(String key) => lookupRaw(key) != null;

  /// Translates [key] with optional `{name}` variable interpolation.
  String t(
    String key, [
    Map<String, Object?> vars = const <String, Object?>{},
  ]) {
    final String? template = lookupRaw(key);
    if (template == null) {
      return key;
    }
    if (vars.isEmpty) {
      return template;
    }
    return template.replaceAllMapped(_varPattern, (Match match) {
      final String varKey = match.group(1)!;
      if (!vars.containsKey(varKey)) {
        return match.group(0)!;
      }
      return '${vars[varKey]}';
    });
  }

  /// Resolves a CLDR plural key (`$baseKey.one` / `$baseKey.other`) with `n`
  /// bound automatically unless overridden in [vars].
  String plural(
    num count,
    String baseKey, [
    Map<String, Object?> vars = const <String, Object?>{},
  ]) {
    final String category = locale.pluralCategory(count);
    final Map<String, Object?> merged = <String, Object?>{
      'n': count,
      ...vars,
    };
    return t('$baseKey.$category', merged);
  }

  /// Resolves localized copy for any [DomainErrorCode].
  String errorText(DomainErrorCode code) => t(I18nKeys.errorKeyFor(code));

  /// Formats `Dec 11` in English across all locales (`V4-I02`).
  String formatShortDate(DateTime date) =>
      EnglishDateFormatter.formatShortDate(date);

  /// Formats `Dec 11` from a [CalendarDate] across all locales (`V4-I02`).
  String formatShortCalendarDate(CalendarDate date) =>
      EnglishDateFormatter.formatShortCalendarDate(date);

  /// Formats `Dec 2026` in English across all locales (`V4-I02`).
  String formatMonthYear(DateTime date) =>
      EnglishDateFormatter.formatMonthYear(date);

  /// Formats `Dec 2026` from a [CalendarDate] across all locales (`V4-I02`).
  String formatMonthYearCalendarDate(CalendarDate date) =>
      EnglishDateFormatter.formatMonthYearCalendarDate(date);

  /// Formats `December` from a [CalendarDate] across all locales (`V4-I02`).
  String formatFullMonth(CalendarDate date) =>
      EnglishDateFormatter.formatFullMonth(date);

  /// Formats `Jul` from a [CalendarDate] across all locales (`V4-I02`).
  String formatShortMonth(CalendarDate date) =>
      EnglishDateFormatter.formatShortMonth(date);

  /// Formats `Friday, December 11` in English across all locales (`V4-I02`).
  String formatFullDate(DateTime date) =>
      EnglishDateFormatter.formatFullDate(date);

  /// Formats `Friday, December 11` from a [CalendarDate] across all locales.
  String formatFullCalendarDate(CalendarDate date) =>
      EnglishDateFormatter.formatFullCalendarDate(date);

  /// Formats a [CalendarDate] span in English (`Dec 3 – 7` or `Nov 29 – Dec 3`)
  /// across all locales (`V4-I02`).
  String formatDateRange(CalendarDate start, CalendarDate end) =>
      EnglishDateFormatter.formatDateRange(start, end);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppLocalizations && locale == other.locale;

  @override
  int get hashCode => locale.hashCode;
}
