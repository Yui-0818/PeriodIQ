// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/data/prefs/device_prefs_store.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';

void main() {
  late Directory tempDir;
  late Directory dataDir;
  late FixedAppStoragePaths storagePaths;
  late JsonDevicePrefsRepository store;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('periodiq_device_prefs_');
    dataDir = Directory('${tempDir.path}/data')..createSync(recursive: true);
    storagePaths = FixedAppStoragePaths(
      AppStorageLocations(
        dataDirPath: dataDir.path,
        legacyV3DbPath: '${tempDir.path}/legacy/app.db',
        snapshotsDirPath: '${tempDir.path}/snapshots',
      ),
    );
    store = JsonDevicePrefsRepository(storagePaths: storagePaths);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  File prefsFile() => File('${dataDir.path}/device_prefs.json');

  group('JsonDevicePrefsRepository (independent non-sensitive device_prefs.json)',
      () {
    test('returns defaults when file is missing or corrupt', () async {
      expect(await store.load(), equals(const DevicePrefs()));

      prefsFile().writeAsStringSync('{corrupted json');
      expect(await store.load(), equals(const DevicePrefs()));

      prefsFile().writeAsStringSync(jsonEncode(<String, Object?>{
        'schemaVersion': 99,
        'tiltParallaxEnabled': false,
      }));
      expect(await store.load(), equals(const DevicePrefs()));
    });

    test('round-trips valid preferences with strict non-sensitive key whitelist',
        () async {
      const DevicePrefs custom = DevicePrefs(
        tiltParallaxEnabled: false,
        windowCloseAction: WindowCloseAction.tray,
        reminders: ReminderSettings(
          enabled: true,
          advanceEnabled: true,
          advanceDays: 5,
          onDayEnabled: false,
          overdueEnabled: true,
          dailyFillEnabled: true,
          cycleNotifyHour: 8,
          dailyFillHour: 22,
        ),
      );
      await store.save(custom);
      expect(prefsFile().existsSync(), isTrue);

      final Map<String, Object?> raw =
          jsonDecode(prefsFile().readAsStringSync()) as Map<String, Object?>;
      expect(
        raw.keys.toSet(),
        equals(<String>{
          'schemaVersion',
          'tiltParallaxEnabled',
          'windowCloseAction',
          'reminders',
          'cervicalMucusEnabled',
          'ppgEnabled',
        }),
      );
      expect(await store.load(), equals(custom));

      // Verify schema v1 backward compatibility & v2 legacy read-only token migration.
      prefsFile().writeAsStringSync(jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'tiltParallaxEnabled': true,
        'windowCloseAction': 'exit',
      }));
      expect(await store.load(), equals(const DevicePrefs()));

      final String opaqueToken =
          JsonDevicePrefsRepository.opaqueCycleStartToken(
        CalendarDate(2026, 12, 1),
      );
      // Pre-existing v4.1.0 schema v2 file can be read once for migration and scrubbed.
      prefsFile().writeAsStringSync(jsonEncode(<String, Object?>{
        'schemaVersion': 2,
        'tiltParallaxEnabled': false,
        'windowCloseAction': 'tray',
        'cervicalMucusEnabled': true,
        'ppgEnabled': true,
        'lastTzOffsetMin': 480,
        'dismissedTzPromptCycleStart': opaqueToken,
      }));
      expect(await store.readLegacyDismissedTzToken(), equals(opaqueToken));
      expect(await store.clearLegacyDismissedTzToken(), isTrue);
      final String scrubbedText = prefsFile().readAsStringSync();
      expect(scrubbedText, isNot(contains(opaqueToken)));
      expect(scrubbedText, isNot(contains('dismissedTzPromptCycleStart')));
      final Map<String, Object?> scrubbedJson =
          jsonDecode(scrubbedText) as Map<String, Object?>;
      expect(scrubbedJson['schemaVersion'], equals(3));
      expect(await store.readLegacyDismissedTzToken(), isNull);
      expect(await store.clearLegacyDismissedTzToken(), isFalse);

      // New saves (`schemaVersion: 3`) strip BOTH plaintext dates and legacy tz: tokens (`CRV-001`).
      final DevicePrefs v3Attempt = custom.copyWith(
        cervicalMucusEnabled: true,
        ppgEnabled: true,
        lastTzOffsetMin: 480,
        dismissedTzPromptCycleStart: opaqueToken,
      );
      await store.save(v3Attempt);
      final String rawText = prefsFile().readAsStringSync();
      expect(rawText, isNot(contains('2026-12-01')));
      expect(rawText, isNot(contains(opaqueToken)));
      expect(rawText, isNot(contains('dismissedTzPromptCycleStart')));
      final DevicePrefs loadedV3 = await store.load();
      expect(loadedV3.dismissedTzPromptCycleStart, isNull);
      expect(loadedV3.lastTzOffsetMin, equals(480));
      expect(loadedV3.cervicalMucusEnabled, isTrue);
      expect(loadedV3.ppgEnabled, isTrue);

      // Plaintext date passed as dismissedTzPromptCycleStart is stripped before disk write.
      await store.save(
        v3Attempt.copyWith(dismissedTzPromptCycleStart: '2026-12-01'),
      );
      expect(prefsFile().readAsStringSync(), isNot(contains('2026-12-01')));
      expect((await store.load()).dismissedTzPromptCycleStart, isNull);

      // Oversized file (> 64 KiB) falls back to defaults (`CRV-014`).
      prefsFile().writeAsStringSync(
        '{"schemaVersion":3,"pad":"${'x' * (JsonDevicePrefsRepository.maxPrefsFileBytes + 16)}"}',
      );
      expect(await store.load(), equals(const DevicePrefs()));

      // reset() clears device_prefs.json and stray atomic temp files (`CRV-014`).
      final File strayLegacyTmp = File('${prefsFile().path}.tmp')
        ..writeAsBytesSync(<int>[1, 2, 3], flush: true);
      final File strayRandTmp = File('${prefsFile().path}.0123456789abcdef.tmp')
        ..writeAsBytesSync(<int>[4, 5, 6], flush: true);
      await store.reset();
      expect(prefsFile().existsSync(), isFalse);
      expect(strayLegacyTmp.existsSync(), isFalse);
      expect(strayRandTmp.existsSync(), isFalse);
      expect(await store.load(), equals(const DevicePrefs()));
    });
  });
}
