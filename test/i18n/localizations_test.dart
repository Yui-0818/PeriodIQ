// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/app/i18n/app_locale.dart';
import 'package:periodiq/app/i18n/app_localizations.dart';
import 'package:periodiq/app/i18n/i18n_keys.dart';
import 'package:periodiq/app/i18n/trace_localizer.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';

void main() {
  group('AppLocale resolution & CLDR plurals', () {
    test('resolves pure-Dart system locale tags with zh*, es*, and en fallback', () {
      expect(
        AppLocale.resolveSystemLocaleTags(const <String>['zh-TW']),
        equals(AppLocale.zhCn),
      );
      expect(
        AppLocale.resolveSystemLocaleTags(const <String>['zh_Hans_CN']),
        equals(AppLocale.zhCn),
      );
      expect(
        AppLocale.resolveSystemLocaleTags(const <String>['es-419']),
        equals(AppLocale.es),
      );
      expect(
        AppLocale.resolveSystemLocaleTags(const <String>['en-GB']),
        equals(AppLocale.en),
      );
      expect(
        AppLocale.resolveSystemLocaleTags(const <String>['fr-FR']),
        equals(AppLocale.en),
      );
      expect(
        AppLocale.resolveSystemLocaleTags(const <String>['fr-FR', 'zh-CN']),
        equals(AppLocale.zhCn),
      );
      expect(
        AppLocale.resolveSystemLocaleTags(const <String>[]),
        equals(AppLocale.en),
      );
    });

    test('invalid preferredCode falls back to system locale tag chain', () {
      expect(
        AppLocale.resolveFromTags(
          preferredCode: 'en-US',
          systemLocaleTags: const <String>['es-ES'],
        ),
        equals(AppLocale.es),
      );
      expect(
        AppLocale.resolveFromTags(
          preferredCode: 'zh-CN',
          systemLocaleTags: const <String>['en'],
        ),
        equals(AppLocale.zhCn),
      );
      expect(
        AppLocale.resolveFromTags(
          preferredCode: 'fr-FR',
          systemLocaleTags: const <String>['zh-HK'],
        ),
        equals(AppLocale.zhCn),
      );
    });

    test('applies CLDR plural rules per locale', () {
      const zh = AppLocalizations(AppLocale.zhCn);
      const en = AppLocalizations(AppLocale.en);
      const es = AppLocalizations(AppLocale.es);

      expect(zh.plural(1, I18nKeys.uiDayBase), equals('1天'));
      expect(zh.plural(5, I18nKeys.uiDayBase), equals('5天'));

      expect(en.plural(1, I18nKeys.uiDayBase), equals('1 day'));
      expect(en.plural(0, I18nKeys.uiDayBase), equals('0 days'));
      expect(en.plural(2, I18nKeys.uiDayBase), equals('2 days'));

      expect(es.plural(1, I18nKeys.uiDayBase), equals('1 día'));
      expect(es.plural(0, I18nKeys.uiDayBase), equals('0 días'));
      expect(es.plural(2, I18nKeys.uiDayBase), equals('2 días'));
    });
  });

  group('English-only date formatting (V4-I02)', () {
    test('formats Dec 11, Friday, December 11, and Dec 2026 in all 3 locales', () {
      final dateTime = DateTime.utc(2026, 12, 11);
      final calDate = CalendarDate(2026, 12, 11);

      for (final locale in AppLocale.values) {
        final l10n = AppLocalizations(locale);
        expect(l10n.formatShortDate(dateTime), equals('Dec 11'));
        expect(l10n.formatShortCalendarDate(calDate), equals('Dec 11'));
        expect(l10n.formatFullDate(dateTime), equals('Friday, December 11'));
        expect(
          l10n.formatFullCalendarDate(calDate),
          equals('Friday, December 11'),
        );
        expect(l10n.formatMonthYear(dateTime), equals('Dec 2026'));
        expect(l10n.formatMonthYearCalendarDate(calDate), equals('Dec 2026'));
        expect(
          l10n.formatDateRange(
            CalendarDate(2026, 12, 3),
            CalendarDate(2026, 12, 7),
          ),
          equals('Dec 3 – 7'),
        );
        expect(
          l10n.formatDateRange(
            CalendarDate(2026, 11, 29),
            CalendarDate(2026, 12, 3),
          ),
          equals('Nov 29 – Dec 3'),
        );
      }
    });
  });

  group('AppLocalizations interpolation & fallback chain', () {
    test('interpolates variables and falls back gracefully on unknown keys', () {
      const l10n = AppLocalizations(AppLocale.zhCn);
      expect(
        l10n.t(I18nKeys.youSince, const <String, Object?>{'d': 'Dec 11'}),
        equals('Recording since Dec 11'),
      );
      expect(
        l10n.t(
          I18nKeys.vaultWipeStepProgress,
          const <String, Object?>{'a': 2, 'b': 4},
        ),
        equals('已完成 2 / 4 项确认'),
      );
      expect(l10n.t('missing.key'), equals('missing.key'));
      expect(l10n.has('missing.key'), isFalse);

      expect(const AppLocalizations(AppLocale.zhCn).t(I18nKeys.dockHist), '记录');
      expect(const AppLocalizations(AppLocale.es).t(I18nKeys.dockHist), 'Memoria');
      expect(const AppLocalizations(AppLocale.en).t(I18nKeys.dockHist), 'Memory');
    });
  });

  group('TraceLocalizer v2 trilingual localization', () {
    test('localizes v2 trace stages and diagnostics across zh-CN, en, and es', () {
      const trace = PredictionTrace(
        steps: <PredictionTraceStep>[
          PredictionTraceStep(
            step: 1,
            name: 'base_log_nig_summary',
            value: NumericTraceStepValue(28.5),
            formula: 'Log-NIG(n_eff=5.42, sigma_post=2.10, skip_p1=0.960)',
            description: 'Adaptive Log-NIG statistical baseline.',
          ),
          PredictionTraceStep(
            step: 2,
            name: 'multimodal_fusion_summary',
            value: NumericTraceStepValue(28.8),
            formula: 'regime=layer1_plus_layer2, mask=21, anchors=cervical_mucus',
            description: 'Dual-regime multi-signal fusion.',
          ),
          PredictionTraceStep(
            step: 3,
            name: 'interval_80_summary',
            value: TextTraceStepValue('26..31'),
            formula: 'q_lo=26.20, pred=28.80, q_hi=31.40 (round=29)',
            description: 'Calibrated 80% predictive interval.',
          ),
        ],
        finalPrediction: PredictionTraceSummary(
          predictedCycleLength: 28.8,
          confidence: 0.85,
          std: 2.1,
          interval: 2.6,
        ),
        algorithmStage: 'v2_layer12_cqr',
        bayesApplied: true,
        n: 6,
        modelVersion: 'v2_layer12_cqr',
      );

      final diagnostics = <String, Object?>{
        'engineId': 'v2_layer12_cqr',
        'regime': 'bayesian_layer12',
        'fallbackLevel': 'L0',
        'effectiveSampleSize': 5.42,
        'posterior': <String, Object?>{'muDays': 28.5},
        'skipTrack': <String, Object?>{'pNormal': 0.96},
        'changepoint': <String, Object?>{'state': 'monitoring'},
        'conformalInterval': <String, Object?>{
          'qLoDays': 26.2,
          'q50Days': 28.8,
          'qHiDays': 31.4,
          'widthDays': 5.2,
        },
        'signals': <String, Object?>{
          's1PriorDays': 29.0,
          's1Regularity': 'regular',
          'disruptorMaskedCount': 0,
          'weightDeltaPct': -0.065,
          'tzJumpHours': null,
          'mucusPeakDay': 14,
          'mucusNarrowed': true,
          'ppgAcceptedCount': 0,
        },
      };

      for (final locale in AppLocale.values) {
        final l10n = AppLocalizations(locale);
        final localized = TraceLocalizer.localize(
          trace,
          l10n,
          diagnostics: diagnostics,
        );
        expect(localized.steps.length, 3);
        expect(localized.stageLabel, equals(l10n.t(I18nKeys.insTraceStageV2)));
        expect(localized.steps[0].name, contains('Log-NIG'));
        expect(localized.steps[0].description, contains('SkipTrack'));
        expect(localized.steps[0].description, contains('CUSUM'));
        expect(localized.steps[1].description, contains(l10n.t(I18nKeys.insTraceSigS1)));
        expect(localized.steps[1].description, contains(l10n.t(I18nKeys.insTraceSigWeight)));
        expect(localized.steps[1].description, contains(l10n.t(I18nKeys.insTraceSigMucus)));
        for (final leaked in const <String>['#1', '#3', '#4', '#5', '#6']) {
          expect(localized.steps[1].description.contains(leaked), isFalse,
              reason: '${locale.code} leaked raw signal code $leaked');
        }
        expect(localized.steps[2].name, contains('80%'));
        expect(localized.steps[2].description, contains('80%'));
        expect(localized.steps[2].description, contains('26.2'));
        expect(localized.steps[2].description, contains('31.4'));
      }
    });

    test('handles negative tzJumpHours, double counts, and dynamic targetCoverage', () {
      const trace = PredictionTrace(
        steps: <PredictionTraceStep>[
          PredictionTraceStep(
            step: 1,
            name: 'base_log_nig_summary',
            value: NumericTraceStepValue(28.5),
            formula: 'Log-NIG',
            description: 'Baseline.',
          ),
          PredictionTraceStep(
            step: 2,
            name: 'multimodal_fusion_summary',
            value: NumericTraceStepValue(28.8),
            formula: 'mask=42',
            description: 'Fusion.',
          ),
          PredictionTraceStep(
            step: 3,
            name: 'interval_90_summary',
            value: TextTraceStepValue('25..32'),
            formula: 'q_lo=25.0, q_hi=32.0',
            description: 'Calibrated 90% predictive interval.',
          ),
        ],
        finalPrediction: PredictionTraceSummary(
          predictedCycleLength: 28.8,
          confidence: 0.90,
          std: 2.1,
          interval: 3.5,
        ),
        algorithmStage: 'v2_layer12_cqr',
        bayesApplied: true,
        n: 6,
        modelVersion: 'v2_layer12_cqr',
      );

      final diagnostics = <String, Object?>{
        'engineId': 'v2_layer12_cqr',
        'regime': 'bayesian_layer12',
        'effectiveSampleSize': 5.42,
        'posterior': <String, Object?>{'muDays': 28.5},
        'skipTrack': <String, Object?>{'pNormal': 0.96},
        'changepoint': <String, Object?>{'state': 'monitoring'},
        'conformalInterval': <String, Object?>{
          'targetCoverage': 0.90,
          'qLoDays': 25.0,
          'q50Days': 28.8,
          'qHiDays': 32.0,
          'widthDays': 7.0,
        },
        'signals': <String, Object?>{
          'disruptorMaskedCount': 2.0,
          'tzJumpHours': -5.0,
          'ppgAcceptedCount': 3.0,
        },
      };

      for (final locale in AppLocale.values) {
        final l10n = AppLocalizations(locale);
        final localized = TraceLocalizer.localize(
          trace,
          l10n,
          diagnostics: diagnostics,
        );
        expect(localized.steps[1].description, contains(l10n.t(I18nKeys.insTraceSigDisrupt)));
        expect(localized.steps[1].description, contains(l10n.t(I18nKeys.insTraceSigTz)));
        expect(localized.steps[1].description, contains(l10n.t(I18nKeys.insTraceSigPpg)));
        for (final leaked in const <String>['#1', '#3', '#4', '#5', '#6']) {
          expect(localized.steps[1].description.contains(leaked), isFalse);
        }
        expect(localized.steps[2].name, contains('90%'));
        expect(localized.steps[2].description, contains('90%'));
      }
    });
  });
}
