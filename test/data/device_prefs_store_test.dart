// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
        }),
      );
      expect(await store.load(), equals(custom));

      await store.reset();
      expect(prefsFile().existsSync(), isFalse);
      expect(await store.load(), equals(const DevicePrefs()));
    });
  });
}
