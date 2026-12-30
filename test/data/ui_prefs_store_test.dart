// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/data/prefs/ui_prefs_store.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';

void main() {
  late Directory tempDir;
  late Directory dataDir;
  late FixedAppStoragePaths storagePaths;
  late JsonUiPrefsRepository store;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('periodiq_ui_prefs_');
    dataDir = Directory('${tempDir.path}/data')..createSync(recursive: true);
    storagePaths = FixedAppStoragePaths(
      AppStorageLocations(
        dataDirPath: dataDir.path,
        legacyV3DbPath: '${tempDir.path}/legacy/app.db',
        snapshotsDirPath: '${tempDir.path}/snapshots',
      ),
    );
    store = JsonUiPrefsRepository(storagePaths: storagePaths);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  File prefsFile() => File('${dataDir.path}/ui_prefs.json');

  group('JsonUiPrefsRepository (Patch #4 resilient ui_prefs.json)', () {
    test('returns default UiPrefs when file is missing', () async {
      expect(prefsFile().existsSync(), isFalse);
      final UiPrefs loaded = await store.load();
      expect(loaded, equals(const UiPrefs()));
      expect(loaded.themeMode, equals(UiThemePreference.dark));
      expect(loaded.localeCode, isNull);
    });

    test('round-trips valid preferences and enforces strict non-sensitive keys',
        () async {
      for (final UiPrefs candidate in const <UiPrefs>[
        UiPrefs(themeId: ThemeIds.astralDay, localeCode: 'zh-CN'),
        UiPrefs(themeId: ThemeIds.system, localeCode: 'es'),
        UiPrefs(themeId: ThemeIds.astralNight, localeCode: 'en'),
        UiPrefs(themeId: ThemeIds.system, localeCode: null),
        UiPrefs(themeId: 'warm_paper', localeCode: 'en'),
      ]) {
        await store.save(candidate);
        expect(prefsFile().existsSync(), isTrue);

        final Map<String, Object?> raw =
            jsonDecode(prefsFile().readAsStringSync()) as Map<String, Object?>;
        expect(
          raw.keys.toSet(),
          equals(<String>{'schemaVersion', 'themeId', 'locale'}),
        );
        expect(raw['schemaVersion'], equals(1));
        expect(raw['themeId'], equals(candidate.themeId));

        final UiPrefs loaded = await store.load();
        expect(loaded, equals(candidate));
      }
    });

    test('loads legacy themeMode payloads with backward compatibility',
        () async {
      prefsFile().writeAsStringSync(
        jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'themeMode': 'light',
          'locale': 'zh-CN',
        }),
      );
      expect(
        await store.load(),
        equals(const UiPrefs(themeId: ThemeIds.astralDay, localeCode: 'zh-CN')),
      );

      prefsFile().writeAsStringSync(
        jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'themeMode': 'dark',
          'locale': 'en',
        }),
      );
      expect(
        await store.load(),
        equals(const UiPrefs(themeId: ThemeIds.astralNight, localeCode: 'en')),
      );

      prefsFile().writeAsStringSync(
        jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'themeMode': 'system',
          'locale': null,
        }),
      );
      expect(
        await store.load(),
        equals(const UiPrefs(themeId: ThemeIds.system, localeCode: null)),
      );
    });

    test('sanitizes unknown locale on save to null', () async {
      await store.save(
        const UiPrefs(
          themeMode: UiThemePreference.light,
          localeCode: 'fr-FR',
        ),
      );
      final UiPrefs loaded = await store.load();
      expect(
        loaded,
        equals(
          const UiPrefs(themeMode: UiThemePreference.light, localeCode: null),
        ),
      );
    });

    test('silently falls back to default on empty or whitespace file', () async {
      prefsFile().writeAsStringSync('');
      expect(await store.load(), equals(const UiPrefs()));

      prefsFile().writeAsStringSync('   \n\t  ');
      expect(await store.load(), equals(const UiPrefs()));
    });

    test('silently falls back to default on corrupt JSON or wrong root type',
        () async {
      for (final String payload in const <String>[
        '{corrupt json',
        '[]',
        '123',
        '"string"',
        'true',
      ]) {
        prefsFile().writeAsStringSync(payload);
        expect(await store.load(), equals(const UiPrefs()));
      }
    });

    test('silently falls back to default on unknown schemaVersion or fields',
        () async {
      final List<Map<String, Object?>> badPayloads = <Map<String, Object?>>[
        <String, Object?>{
          'schemaVersion': 2,
          'themeMode': 'light',
          'locale': 'en',
        },
        <String, Object?>{
          'schemaVersion': '1',
          'themeMode': 'light',
          'locale': 'en',
        },
        <String, Object?>{
          'schemaVersion': 1,
          'themeMode': 'sepia',
          'locale': 'en',
        },
        <String, Object?>{
          'schemaVersion': 1,
          'themeMode': 42,
          'locale': null,
        },
        <String, Object?>{
          'schemaVersion': 1,
          'themeId': 'Bad Slug!',
          'locale': 'en',
        },
        <String, Object?>{
          'schemaVersion': 1,
          'themeId': '',
          'locale': 'en',
        },
        <String, Object?>{
          'schemaVersion': 1,
          'themeId': 99,
          'locale': 'en',
        },
      ];

      for (final Map<String, Object?> payload in badPayloads) {
        prefsFile().writeAsStringSync(jsonEncode(payload));
        expect(await store.load(), equals(const UiPrefs()));
      }
    });

    test('decouples invalid locale fallback from valid themeId (CRV-014)',
        () async {
      prefsFile().writeAsStringSync(
        jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'themeMode': 'light',
          'locale': 'ja-JP',
        }),
      );
      expect(
        await store.load(),
        equals(const UiPrefs(themeId: ThemeIds.astralDay, localeCode: null)),
      );
    });

    test('falls back to default when ui_prefs.json exceeds 64 KiB cap (CRV-014)',
        () async {
      prefsFile().writeAsStringSync(
        '{"schemaVersion":1,"themeId":"astral_day","pad":"${'x' * 70000}"}',
      );
      expect(await store.load(), equals(const UiPrefs()));
    });

    test('silently falls back when storage path resolution throws', () async {
      final JsonUiPrefsRepository failingStore = JsonUiPrefsRepository(
        storagePaths: _ThrowingStoragePaths(),
      );
      expect(await failingStore.load(), equals(const UiPrefs()));
    });
  });
}

final class _ThrowingStoragePaths implements AppStoragePaths {
  @override
  Future<AppStorageLocations> resolve() async {
    throw const FileSystemException('Simulated storage error');
  }
}
