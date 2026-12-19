// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'i18n_keys.dart';

/// E-layer brand/editorial tokens locked across all three locales (`V4-I02`).
///
/// Functional navigation labels (`dock.*`) are T-layer and are deliberately
/// excluded here so they are localized naturally per language.
abstract final class ELayerTokens {
  static const Map<String, String> lockedValues = <String, String>{
    I18nKeys.langZhCn: '简体中文',
    I18nKeys.langEn: 'English',
    I18nKeys.langEs: 'Español',
    I18nKeys.langShortZh: '简',
    I18nKeys.langShortEn: 'EN',
    I18nKeys.langShortEs: 'ES',
    I18nKeys.shellAccess: 'Access',
    I18nKeys.shellPageToday: 'Today',
    I18nKeys.shellPageCal: 'Calendar',
    I18nKeys.shellPageHist: 'Memory',
    I18nKeys.shellPageIns: 'Insights',
    I18nKeys.shellPageYou: 'You',
    I18nKeys.shellPageJournal: 'Journal',
    I18nKeys.authSky: 'Your sky',
    I18nKeys.todayMark: 'Today',
    I18nKeys.calDow0: 'S',
    I18nKeys.calDow1: 'M',
    I18nKeys.calDow2: 'T',
    I18nKeys.calDow3: 'W',
    I18nKeys.calDow4: 'T',
    I18nKeys.calDow5: 'F',
    I18nKeys.calDow6: 'S',
    I18nKeys.histBrand: 'Memory',
    I18nKeys.histWhereBegins: 'Where the sky begins.',
    I18nKeys.youZone1: 'Zone 01',
    I18nKeys.youZone2: 'Zone 02',
    I18nKeys.youZone3: 'Zone 03',
    I18nKeys.youZone4: 'Zone 04',
    I18nKeys.youZone5: 'Zone 05',
    I18nKeys.youNoName: 'No nickname',
    I18nKeys.youNone: 'Nothing recorded yet',
    I18nKeys.youSince: 'Recording since {d}',
  };
}
