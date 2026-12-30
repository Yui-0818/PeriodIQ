// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/app/i18n/app_locale.dart';
import 'package:periodiq/app/i18n/app_localizations.dart';
import 'package:periodiq/app/i18n/dict_en.dart';
import 'package:periodiq/app/i18n/dict_es.dart';
import 'package:periodiq/app/i18n/dict_zh_cn.dart';
import 'package:periodiq/app/i18n/e_layer_tokens.dart';
import 'package:periodiq/app/i18n/i18n_keys.dart';
import 'package:periodiq/bridge/bridge_protocol.dart';
import 'package:periodiq/domain/rules/daily_record_gate.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

void main() {
  group('PeriodIQ v4 Automated i18n Gates (M3-A Step 4)', () {
    test('Gate 1: 100% key parity and non-empty values across zh-CN, en, es', () {
      final zhKeys = dictZhCn.keys.toSet();
      final enKeys = dictEn.keys.toSet();
      final esKeys = dictEs.keys.toSet();

      expect(zhKeys, isNotEmpty);
      expect(zhKeys, equals(enKeys), reason: 'zh-CN vs en key mismatch');
      expect(esKeys, equals(enKeys), reason: 'es vs en key mismatch');

      for (final entry in <String, Map<String, String>>{
        'zh-CN': dictZhCn,
        'en': dictEn,
        'es': dictEs,
      }.entries) {
        for (final kv in entry.value.entries) {
          expect(
            kv.value.trim(),
            isNotEmpty,
            reason: '${entry.key}[${kv.key}] must not be empty',
          );
        }
      }
    });

    test('Gate 2: 100% {placeholder} parity per key across all 3 dictionaries', () {
      final placeholderRegex = RegExp(r'\{([A-Za-z0-9_.-]+)\}');
      Set<String> extractVars(String value) => placeholderRegex
          .allMatches(value)
          .map((Match m) => m.group(1)!)
          .toSet();

      for (final key in dictEn.keys) {
        final enVars = extractVars(dictEn[key]!);
        final zhVars = extractVars(dictZhCn[key]!);
        final esVars = extractVars(dictEs[key]!);

        expect(
          zhVars,
          equals(enVars),
          reason: 'Placeholder mismatch in zh-CN[$key]: $zhVars vs $enVars',
        );
        expect(
          esVars,
          equals(enVars),
          reason: 'Placeholder mismatch in es[$key]: $esVars vs $enVars',
        );
      }
    });

    test('Gate 3: exact E-layer lock check + Patch #1 dock.* T-layer translation check', () {
      for (final entry in ELayerTokens.lockedValues.entries) {
        expect(
          dictEn[entry.key],
          equals(entry.value),
          reason: 'en[${entry.key}] drifted from E-layer value',
        );
        expect(
          dictZhCn[entry.key],
          equals(entry.value),
          reason: 'zh-CN[${entry.key}] must keep E-layer value',
        );
        expect(
          dictEs[entry.key],
          equals(entry.value),
          reason: 'es[${entry.key}] must keep E-layer value',
        );
      }

      const dockKeys = <String>[
        I18nKeys.dockToday,
        I18nKeys.dockCal,
        I18nKeys.dockHist,
        I18nKeys.dockIns,
        I18nKeys.dockYou,
      ];
      for (final dockKey in dockKeys) {
        expect(
          ELayerTokens.lockedValues.containsKey(dockKey),
          isFalse,
          reason: 'Patch #1: $dockKey is T-layer and must NOT be locked in ELayerTokens',
        );
        expect(
          dictZhCn[dockKey],
          isNot(equals(dictEn[dockKey])),
          reason: 'Patch #1: zh-CN[$dockKey] must be translated into Chinese',
        );
        expect(
          dictEs[dockKey],
          isNot(equals(dictEn[dockKey])),
          reason: 'Patch #1: es[$dockKey] must be translated into Spanish',
        );
      }

      expect(dictZhCn[I18nKeys.dockToday], equals('今日'));
      expect(dictZhCn[I18nKeys.dockCal], equals('日历'));
      expect(dictZhCn[I18nKeys.dockHist], equals('记录'));
      expect(dictZhCn[I18nKeys.dockIns], equals('洞察'));
      expect(dictZhCn[I18nKeys.dockYou], equals('你'));

      expect(dictEn[I18nKeys.dockToday], equals('Today'));
      expect(dictEn[I18nKeys.dockCal], equals('Calendar'));
      expect(dictEn[I18nKeys.dockHist], equals('Memory'));
      expect(dictEn[I18nKeys.dockIns], equals('Insights'));
      expect(dictEn[I18nKeys.dockYou], equals('You'));

      expect(dictEs[I18nKeys.dockToday], equals('Hoy'));
      expect(dictEs[I18nKeys.dockCal], equals('Calendario'));
      expect(dictEs[I18nKeys.dockHist], equals('Memoria'));
      expect(dictEs[I18nKeys.dockIns], equals('Análisis'));
      expect(dictEs[I18nKeys.dockYou], equals('Tú'));

      // Short header locale marks & poetic portal/theme tokens.
      expect(dictZhCn[I18nKeys.langShortZh], equals('简'));
      expect(dictEn[I18nKeys.langShortEn], equals('EN'));
      expect(dictEs[I18nKeys.langShortEs], equals('ES'));
      expect(dictZhCn[I18nKeys.vaultSetupTitle], equals('启幕'));
      expect(dictZhCn[I18nKeys.vaultSetupSub], equals('设一道只属于你的密匙'));
      expect(dictZhCn[I18nKeys.youThemeDark], equals('夜'));
      expect(dictZhCn[I18nKeys.youThemeLight], equals('昼'));
      expect(dictEn[I18nKeys.youThemeDark], equals('Night'));
      expect(dictEn[I18nKeys.youThemeLight], equals('Day'));
      expect(dictEs[I18nKeys.youThemeDark], equals('Noche'));
      expect(dictEs[I18nKeys.youThemeLight], equals('Día'));

      // Deprecated Commit-3 keys remain removed from all 3 dictionaries.
      for (final deprecatedKey in const <String>[
        'vault.localOnlyFoot',
        'vault.passPolicyLength',
        'vault.passPolicyVariety',
      ]) {
        expect(dictZhCn.containsKey(deprecatedKey), isFalse);
        expect(dictEn.containsKey(deprecatedKey), isFalse);
        expect(dictEs.containsKey(deprecatedKey), isFalse);
      }
    });

    test('Gate 4: V4-I02/WCB-013 OptA zh-CN spacing around Latin, {d}/{w}, and tight {n}', () {
      final datePlaceholderAdjacentLeft = RegExp(r'[\u4e00-\u9fff]\{[dw]\}');
      final datePlaceholderAdjacentRight = RegExp(r'\{[dw]\}[\u4e00-\u9fff]');
      final numPlaceholderSpaced = RegExp(r'[\u4e00-\u9fff]\s+\{n\}|\{n\}\s+[\u4e00-\u9fff]');
      final stripPlaceholders = RegExp(r'\{[A-Za-z0-9_.-]+\}');
      final cjkFollowedByLatin = RegExp(r'[\u4e00-\u9fff][A-Za-z]');
      final latinFollowedByCjk = RegExp(r'[A-Za-z][\u4e00-\u9fff]');

      for (final entry in dictZhCn.entries) {
        final value = entry.value;
        expect(
          datePlaceholderAdjacentLeft.hasMatch(value),
          isFalse,
          reason: 'zh-CN[${entry.key}] missing space before {d}/{w}: "$value"',
        );
        expect(
          datePlaceholderAdjacentRight.hasMatch(value),
          isFalse,
          reason: 'zh-CN[${entry.key}] missing space after {d}/{w}: "$value"',
        );
        expect(
          numPlaceholderSpaced.hasMatch(value),
          isFalse,
          reason: 'zh-CN[${entry.key}] must omit space between CJK and {n} (WCB-013 OptA): "$value"',
        );

        final withoutVars = value.replaceAll(stripPlaceholders, '');
        expect(
          cjkFollowedByLatin.hasMatch(withoutVars),
          isFalse,
          reason: 'zh-CN[${entry.key}] missing space between CJK and Latin: "$value"',
        );
        expect(
          latinFollowedByCjk.hasMatch(withoutVars),
          isFalse,
          reason: 'zh-CN[${entry.key}] missing space between Latin and CJK: "$value"',
        );
      }
    });

    test('Gate 5: global banned-term scan has 0 hits across dicts and lib/app/i18n', () {
      final bannedPattern = RegExp(
        r'(注册|用户名|登录|保持登录|密码|安全期|易孕期|怀孕|避孕|受孕|'
        r'\bregister\b|\busername\b|\bsign\s*in\b|\blog\s*in\b|'
        r'\bkeep\s*signed\s*in\b|\bpassword\b|\bsesi[oó]n\b|\bcontrase[nñ]a\b|'
        r'\bsafe\s*period\b|fertile|fertility|f[eé]rtiles|f[eé]rtil|fertilidad|'
        r'per[ií]odo\s+seguro|embarazo|pregnan|contracept|anticoncep)',
        caseSensitive: false,
      );

      for (final entry in <String, Map<String, String>>{
        'zh-CN': dictZhCn,
        'en': dictEn,
        'es': dictEs,
      }.entries) {
        for (final kv in entry.value.entries) {
          final match = bannedPattern.firstMatch(kv.value);
          expect(
            match,
            isNull,
            reason:
                '${entry.key}[${kv.key}] contains banned term "${match?.group(0)}": "${kv.value}"',
          );
        }
      }

      final dir = Directory('lib/app/i18n');
      expect(dir.existsSync(), isTrue);
      final dartFiles = dir
          .listSync(recursive: true)
          .whereType<File>()
          .where((File f) => f.path.endsWith('.dart'));
      expect(dartFiles, isNotEmpty);

      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        final match = bannedPattern.firstMatch(content);
        expect(
          match,
          isNull,
          reason: '${file.path} contains banned term "${match?.group(0)}"',
        );
      }
    });

    test('Gate 6: 100% DomainErrorCode coverage and exact NoPassphraseRiskAck phrase match', () {
      for (final code in DomainErrorCode.values) {
        final key = I18nKeys.errorKeyFor(code);
        for (final locale in AppLocale.values) {
          final l10n = AppLocalizations(locale);
          expect(
            l10n.has(key),
            isTrue,
            reason: 'Missing $key for ${locale.code}',
          );
          final resolved = l10n.errorText(code);
          expect(resolved, isNot(equals(key)));
          expect(resolved.trim(), isNotEmpty);
        }
      }

      for (final locale in AppLocale.values) {
        final l10n = AppLocalizations(locale);
        final phrase = l10n.t(I18nKeys.noPassRiskPhrase);
        expect(
          phrase,
          equals(NoPassphraseRiskAck.canonicalPhraseForLocale(locale.code)),
          reason: 'Risk phrase mismatch for ${locale.code}',
        );
        expect(
          NoPassphraseRiskAck.matchesLocalizedPhrase(
            input: phrase,
            localeCode: locale.code,
          ),
          isTrue,
        );
      }

      // 100% coverage for all 18 controlled DailyRecordGate mood tags.
      for (final tagId in DailyRecordGate.allowedMoodTagIds) {
        final key = I18nKeys.moodTagKey(tagId);
        for (final locale in AppLocale.values) {
          final l10n = AppLocalizations(locale);
          expect(
            l10n.has(key),
            isTrue,
            reason: 'Missing mood tag key $key for ${locale.code}',
          );
          expect(l10n.t(key), isNot(equals(key)));
        }
      }
    });
  });

  group('PeriodIQ v4 Unified web_frontend i18n Gates (Phase 2 Step 7)', () {
    final webRoot = Directory('web_frontend');
    final dictZhFile = File('web_frontend/js/i18n/zh-CN.js');
    final dictEnFile = File('web_frontend/js/i18n/en.js');
    final dictEsFile = File('web_frontend/js/i18n/es.js');
    final indexFile = File('web_frontend/index.html');

    late Map<String, String> jsZh;
    late Map<String, String> jsEn;
    late Map<String, String> jsEs;

    setUpAll(() {
      expect(webRoot.existsSync(), isTrue);
      expect(dictZhFile.existsSync(), isTrue);
      expect(dictEnFile.existsSync(), isTrue);
      expect(dictEsFile.existsSync(), isTrue);
      expect(indexFile.existsSync(), isTrue);

      jsZh = _parseJsI18nObject(dictZhFile.readAsStringSync(), 'I18N_ZH_CN');
      jsEn = _parseJsI18nObject(dictEnFile.readAsStringSync(), 'I18N_EN');
      jsEs = _parseJsI18nObject(dictEsFile.readAsStringSync(), 'I18N_ES');
    });

    test('Gate W1: 100% key parity and non-empty values across zh-CN, en, es', () {
      expect(jsZh, isNotEmpty);
      expect(jsZh.keys.toSet(), equals(jsEn.keys.toSet()),
          reason: 'web_frontend zh-CN vs en key mismatch');
      expect(jsEs.keys.toSet(), equals(jsEn.keys.toSet()),
          reason: 'web_frontend es vs en key mismatch');

      for (final entry in <String, Map<String, String>>{
        'zh-CN': jsZh,
        'en': jsEn,
        'es': jsEs,
      }.entries) {
        for (final kv in entry.value.entries) {
          expect(
            kv.value.trim(),
            isNotEmpty,
            reason: 'web_frontend ${entry.key}[${kv.key}] must not be empty',
          );
        }
      }
    });

    test('Gate W2: 100% {placeholder} variable parity per key across all 3 JS dicts', () {
      final placeholderPattern = RegExp(r'\{([A-Za-z0-9_.-]+)\}');
      Set<String> extractPlaceholders(String value) => placeholderPattern
          .allMatches(value)
          .map((Match m) => m.group(1)!)
          .toSet();

      for (final key in jsEn.keys) {
        final expected = extractPlaceholders(jsEn[key]!);
        expect(
          extractPlaceholders(jsZh[key]!),
          equals(expected),
          reason: 'Placeholder mismatch in web_frontend zh-CN[$key]',
        );
        expect(
          extractPlaceholders(jsEs[key]!),
          equals(expected),
          reason: 'Placeholder mismatch in web_frontend es[$key]',
        );
      }
    });

    test('Gate W3: E-layer English locks and T-layer dock labels match spec', () {
      const lockedE = <String, String>{
        'shell.access': 'Access',
        'shell.pageToday': 'Today',
        'shell.pageCal': 'Calendar',
        'shell.pageHist': 'Memory',
        'shell.pageIns': 'Insights',
        'shell.pageYou': 'You',
        'shell.pageJournal': 'Journal',
        'auth.sky': 'Your sky',
        'today.todayMark': 'Today',
        'cal.dow0': 'S',
        'cal.dow1': 'M',
        'cal.dow2': 'T',
        'cal.dow3': 'W',
        'cal.dow4': 'T',
        'cal.dow5': 'F',
        'cal.dow6': 'S',
        'hist.brand': 'Memory',
        'hist.whereBegins': 'Where the sky begins.',
        'you.zone1': 'Zone 01',
        'you.zone2': 'Zone 02',
        'you.zone3': 'Zone 03',
        'you.zone4': 'Zone 04',
        'you.zone5': 'Zone 05',
        'you.noname': 'No nickname',
        'you.none': 'Nothing recorded yet',
        'you.since': 'Recording since {d}',
      };

      for (final kv in lockedE.entries) {
        expect(jsZh[kv.key], equals(kv.value),
            reason: 'E-layer zh-CN[${kv.key}]');
        expect(jsEn[kv.key], equals(kv.value),
            reason: 'E-layer en[${kv.key}]');
        expect(jsEs[kv.key], equals(kv.value),
            reason: 'E-layer es[${kv.key}]');
      }

      const dockExpected = <String, Map<String, String>>{
        'zh-CN': {
          'dock.today': '今日',
          'dock.cal': '日历',
          'dock.hist': '记录',
          'dock.ins': '洞察',
          'dock.you': '你',
        },
        'en': {
          'dock.today': 'Today',
          'dock.cal': 'Calendar',
          'dock.hist': 'Memory',
          'dock.ins': 'Insights',
          'dock.you': 'You',
        },
        'es': {
          'dock.today': 'Hoy',
          'dock.cal': 'Calendario',
          'dock.hist': 'Memoria',
          'dock.ins': 'Análisis',
          'dock.you': 'Tú',
        },
      };

      for (final entry in <String, Map<String, String>>{
        'zh-CN': jsZh,
        'en': jsEn,
        'es': jsEs,
      }.entries) {
        for (final kv in dockExpected[entry.key]!.entries) {
          expect(entry.value[kv.key], equals(kv.value),
              reason: '${entry.key}[${kv.key}]');
        }
      }
    });

    test('Gate W4: V4-I02/WCB-013 OptA zh-CN spacing around Latin, {d}/{w}, and tight {n}', () {
      final datePlaceholderAdjacentLeft = RegExp(r'[\u4e00-\u9fff]\{[dw]\}');
      final datePlaceholderAdjacentRight = RegExp(r'\{[dw]\}[\u4e00-\u9fff]');
      final numPlaceholderSpaced = RegExp(r'[\u4e00-\u9fff]\s+\{n\}|\{n\}\s+[\u4e00-\u9fff]');
      final stripPlaceholders = RegExp(r'\{[A-Za-z0-9_.-]+\}');
      final cjkFollowedByLatin = RegExp(r'[\u4e00-\u9fff][A-Za-z]');
      final latinFollowedByCjk = RegExp(r'[A-Za-z][\u4e00-\u9fff]');

      for (final entry in jsZh.entries) {
        final value = entry.value;
        expect(
          datePlaceholderAdjacentLeft.hasMatch(value) ||
              datePlaceholderAdjacentRight.hasMatch(value),
          isFalse,
          reason:
              'web_frontend zh-CN[${entry.key}] missing half-width space around {d}/{w}: "$value"',
        );
        expect(
          numPlaceholderSpaced.hasMatch(value),
          isFalse,
          reason:
              'web_frontend zh-CN[${entry.key}] must omit space between CJK and {n} (WCB-013 OptA): "$value"',
        );
        final withoutPlaceholders = value.replaceAll(stripPlaceholders, '');
        expect(
          cjkFollowedByLatin.hasMatch(withoutPlaceholders),
          isFalse,
          reason:
              'web_frontend zh-CN[${entry.key}] missing space between CJK and Latin: "$value"',
        );
        expect(
          latinFollowedByCjk.hasMatch(withoutPlaceholders),
          isFalse,
          reason:
              'web_frontend zh-CN[${entry.key}] missing space between Latin and CJK: "$value"',
        );
      }
    });

    test('Gate W5: 0 banned terms across web_frontend i18n, index.html, and pages', () {
      final bannedPattern = RegExp(
        r'(注册|用户名|登录|保持登录|密码|安全期|易孕期|怀孕|避孕|受孕|'
        r'\bregister\b|\busername\b|\bsign\s*in\b|\blog\s*in\b|'
        r'\bkeep\s*signed\s*in\b|\bpassword\b|\bsesi[oó]n\b|\bcontrase[nñ]a\b|'
        r'\bsafe\s*period\b|fertile|fertility|f[eé]rtiles|f[eé]rtil|fertilidad|'
        r'per[ií]odo\s+seguro|embarazo|pregnan|contracept|anticoncep)',
        caseSensitive: false,
      );

      for (final file in <File>[dictZhFile, dictEnFile, dictEsFile]) {
        final match = bannedPattern.firstMatch(file.readAsStringSync());
        expect(
          match,
          isNull,
          reason:
              '${file.path} contains banned term "${match?.group(0)}"',
        );
      }

      // Only the standard HTML5 masked input type attribute `type="password"` is exempt.
      final sanitizedHtml = indexFile
          .readAsStringSync()
          .replaceAll('type="password"', 'type="__masked__"');
      final htmlMatch = bannedPattern.firstMatch(sanitizedHtml);
      expect(
        htmlMatch,
        isNull,
        reason:
            'web_frontend/index.html contains banned term "${htmlMatch?.group(0)}"',
      );

      final pagesDir = Directory('web_frontend/js/pages');
      expect(pagesDir.existsSync(), isTrue);
      final pageFiles = pagesDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((File f) => f.path.endsWith('.js'))
          .toList()
        ..sort((File a, File b) => a.path.compareTo(b.path));
      expect(pageFiles.length, equals(15));

      for (final file in pageFiles) {
        final match = bannedPattern.firstMatch(file.readAsStringSync());
        expect(
          match,
          isNull,
          reason: '${file.path} contains banned term "${match?.group(0)}"',
        );
      }
    });

    test('Gate W6: 22+1 error codes, 18 mood tags, NoPassphraseRiskAck phrases, and index.html keys', () {
      final allErrorCodes = <String>{
        ...DomainErrorCode.values.map(BridgeErrorCode.fromDomainErrorCode),
        BridgeErrorCode.badRequest,
        BridgeErrorCode.unauthorized,
        BridgeErrorCode.methodNotFound,
        BridgeErrorCode.internalError,
        BridgeErrorCode.fileIoFailed,
        BridgeErrorCode.permissionDenied,
        'BRIDGE_UNAVAILABLE',
      };
      expect(allErrorCodes.length, equals(23));

      final dicts = <String, Map<String, String>>{
        'zh-CN': jsZh,
        'en': jsEn,
        'es': jsEs,
      };

      for (final code in allErrorCodes) {
        final key = 'error.$code';
        for (final entry in dicts.entries) {
          expect(
            entry.value.containsKey(key),
            isTrue,
            reason: 'Missing $key in web_frontend ${entry.key}',
          );
          expect(entry.value[key]!.trim(), isNotEmpty);
        }
      }

      expect(DailyRecordGate.allowedMoodTagIds.length, equals(18));
      for (final tagId in DailyRecordGate.allowedMoodTagIds) {
        final key = 'mood.tag.$tagId';
        for (final entry in dicts.entries) {
          expect(
            entry.value.containsKey(key),
            isTrue,
            reason: 'Missing $key in web_frontend ${entry.key}',
          );
          expect(entry.value[key]!.trim(), isNotEmpty);
        }
      }

      for (final entry in dicts.entries) {
        final phrase = entry.value['noPass.riskPhrase'];
        expect(
          phrase,
          equals(NoPassphraseRiskAck.canonicalPhraseForLocale(entry.key)),
          reason: 'noPass.riskPhrase mismatch for ${entry.key}',
        );
      }

      final html = indexFile.readAsStringSync();
      final htmlKeys = <String>{};
      for (final m in RegExp(r'data-i18n(?:-html)?="([^"]+)"').allMatches(html)) {
        htmlKeys.add(m.group(1)!.trim());
      }
      for (final m in RegExp(r'data-i18n-attr="([^"]+)"').allMatches(html)) {
        for (final pair in m.group(1)!.split(';')) {
          final trimmed = pair.trim();
          final idx = trimmed.indexOf(':');
          if (idx > 0) htmlKeys.add(trimmed.substring(idx + 1).trim());
        }
      }
      expect(htmlKeys, isNotEmpty);

      for (final key in htmlKeys) {
        for (final entry in dicts.entries) {
          expect(
            entry.value.containsKey(key),
            isTrue,
            reason: 'web_frontend/index.html key "$key" missing in ${entry.key}',
          );
        }
      }
    });
  });
}

Map<String, String> _parseJsI18nObject(String source, String expectedConst) {
  final marker = 'const $expectedConst = {';
  final startBrace = source.indexOf(marker);
  if (startBrace == -1) {
    throw FormatException('Missing "$marker" in JS i18n dictionary');
  }

  final out = <String, String>{};
  var i = startBrace + marker.length;

  void skipWhitespaceAndComments() {
    while (i < source.length) {
      final ch = source.codeUnitAt(i);
      if (ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D) {
        i++;
        continue;
      }
      if (ch == 0x2F && i + 1 < source.length) {
        final next = source.codeUnitAt(i + 1);
        if (next == 0x2F) {
          i += 2;
          while (i < source.length && source.codeUnitAt(i) != 0x0A) {
            i++;
          }
          continue;
        }
        if (next == 0x2A) {
          i += 2;
          while (i + 1 < source.length &&
              !(source.codeUnitAt(i) == 0x2A && source.codeUnitAt(i + 1) == 0x2F)) {
            i++;
          }
          i += 2;
          continue;
        }
      }
      break;
    }
  }

  String readJsString() {
    final quote = source.codeUnitAt(i);
    if (quote != 0x27 && quote != 0x22) {
      throw FormatException('Expected quote at offset $i');
    }
    i++;
    final sb = StringBuffer();
    while (i < source.length) {
      final ch = source.codeUnitAt(i);
      if (ch == quote) {
        i++;
        return sb.toString();
      }
      if (ch == 0x5C) {
        i++;
        if (i >= source.length) throw const FormatException('Unterminated escape');
        final esc = source.codeUnitAt(i);
        i++;
        switch (esc) {
          case 0x6E:
            sb.write('\n');
          case 0x72:
            sb.write('\r');
          case 0x74:
            sb.write('\t');
          case 0x5C:
            sb.write('\\');
          case 0x27:
            sb.write("'");
          case 0x22:
            sb.write('"');
          case 0x75:
            final hex = source.substring(i, i + 4);
            sb.writeCharCode(int.parse(hex, radix: 16));
            i += 4;
          default:
            sb.writeCharCode(esc);
        }
        continue;
      }
      sb.writeCharCode(ch);
      i++;
    }
    throw const FormatException('Unterminated string literal in JS i18n dict');
  }

  while (true) {
    skipWhitespaceAndComments();
    if (i >= source.length) {
      throw const FormatException('Unexpected EOF before closing brace');
    }
    if (source.codeUnitAt(i) == 0x7D) break;

    final key = readJsString();
    skipWhitespaceAndComments();
    if (i >= source.length || source.codeUnitAt(i) != 0x3A) {
      throw FormatException('Expected ":" after key "$key" at $i');
    }
    i++;
    skipWhitespaceAndComments();
    final val = readJsString();
    if (out.containsKey(key)) {
      throw FormatException('Duplicate i18n key "$key"');
    }
    out[key] = val;
    skipWhitespaceAndComments();
    if (i < source.length && source.codeUnitAt(i) == 0x2C) {
      i++;
    }
  }
  return out;
}
