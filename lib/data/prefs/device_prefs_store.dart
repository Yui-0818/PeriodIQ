// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.
//
// Atomic non-sensitive device preferences persistence at
// `<dataDirPath>/device_prefs.json` (independent of `ui_prefs.json`).

import 'dart:convert';
import 'dart:io';

import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';

/// Persists strictly whitelisted non-sensitive device preferences
/// (tilt toggle, Windows close action, and reminder toggle/hour preferences).
///
/// Contains ZERO health dates, ZERO physiological data, and ZERO identifiers.
/// Falls back silently to `const DevicePrefs()` on missing, corrupt, or
/// unsupported schema payloads.
final class JsonDevicePrefsRepository implements DevicePrefsRepository {
  static const int currentSchemaVersion = 1;
  static const String defaultFileName = 'device_prefs.json';

  final AppStoragePaths _storagePaths;
  final String _fileName;

  JsonDevicePrefsRepository({
    required AppStoragePaths storagePaths,
    String fileName = defaultFileName,
  }) : this._raw(storagePaths: storagePaths, fileName: fileName);

  JsonDevicePrefsRepository._raw({
    required this._storagePaths,
    required this._fileName,
  });

  @override
  Future<DevicePrefs> load() async {
    try {
      final AppStorageLocations locations = await _storagePaths.resolve();
      final File file = File(_joinPath(locations.dataDirPath, _fileName));
      if (!file.existsSync()) {
        return const DevicePrefs();
      }
      final String raw = file.readAsStringSync();
      if (raw.trim().isEmpty) {
        return const DevicePrefs();
      }
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) {
        return const DevicePrefs();
      }
      final Object? version = decoded['schemaVersion'];
      if (version is! int || version != currentSchemaVersion) {
        return const DevicePrefs();
      }

      final bool tiltEnabled = decoded['tiltParallaxEnabled'] is bool
          ? decoded['tiltParallaxEnabled']! as bool
          : true;
      final WindowCloseAction closeAction =
          WindowCloseAction.parse(decoded['windowCloseAction']);
      final ReminderSettings reminders = _parseReminders(decoded['reminders']);

      return DevicePrefs(
        tiltParallaxEnabled: tiltEnabled,
        windowCloseAction: closeAction,
        reminders: reminders,
      );
    } catch (_) {
      return const DevicePrefs();
    }
  }

  @override
  Future<void> save(DevicePrefs prefs) async {
    final AppStorageLocations locations = await _storagePaths.resolve();
    final String filePath = _joinPath(locations.dataDirPath, _fileName);
    final ReminderSettings r = prefs.reminders;
    final Map<String, Object?> payload = <String, Object?>{
      'schemaVersion': currentSchemaVersion,
      'tiltParallaxEnabled': prefs.tiltParallaxEnabled,
      'windowCloseAction': prefs.windowCloseAction.wireValue,
      'reminders': <String, Object?>{
        'enabled': r.enabled,
        'advanceEnabled': r.advanceEnabled,
        'advanceDays': r.clampedAdvanceDays,
        'onDayEnabled': r.onDayEnabled,
        'overdueEnabled': r.overdueEnabled,
        'dailyFillEnabled': r.dailyFillEnabled,
        'cycleNotifyHour': r.clampedCycleNotifyHour,
        'dailyFillHour': r.clampedDailyFillHour,
      },
    };
    final List<int> bytes = utf8.encode(jsonEncode(payload));
    SecureFileOps.writeAtomicBytesSync(filePath, bytes);
  }

  @override
  Future<void> reset() async {
    try {
      final AppStorageLocations locations = await _storagePaths.resolve();
      final String filePath = _joinPath(locations.dataDirPath, _fileName);
      SecureFileOps.zeroOverwriteAndDeleteSync(filePath);
    } catch (_) {
      // Best-effort cleanup must never block vault wipe.
    }
  }

  static ReminderSettings _parseReminders(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      return const ReminderSettings();
    }
    return ReminderSettings(
      enabled: raw['enabled'] is bool ? raw['enabled']! as bool : false,
      advanceEnabled: raw['advanceEnabled'] is bool
          ? raw['advanceEnabled']! as bool
          : true,
      advanceDays: _parseIntInRange(
        raw['advanceDays'],
        fallback: 2,
        min: ReminderSettings.minAdvanceDays,
        max: ReminderSettings.maxAdvanceDays,
      ),
      onDayEnabled:
          raw['onDayEnabled'] is bool ? raw['onDayEnabled']! as bool : true,
      overdueEnabled: raw['overdueEnabled'] is bool
          ? raw['overdueEnabled']! as bool
          : true,
      dailyFillEnabled: raw['dailyFillEnabled'] is bool
          ? raw['dailyFillEnabled']! as bool
          : false,
      cycleNotifyHour: _parseIntInRange(
        raw['cycleNotifyHour'],
        fallback: 9,
        min: ReminderSettings.minHour,
        max: ReminderSettings.maxHour,
      ),
      dailyFillHour: _parseIntInRange(
        raw['dailyFillHour'],
        fallback: 21,
        min: ReminderSettings.minHour,
        max: ReminderSettings.maxHour,
      ),
    );
  }

  static int _parseIntInRange(
    Object? raw, {
    required int fallback,
    required int min,
    required int max,
  }) {
    if (raw is int) {
      return raw.clamp(min, max);
    }
    return fallback;
  }

  static String _joinPath(String dir, String name) {
    final String trimmed = dir.replaceAll(RegExp(r'[/\\]+$'), '');
    return '$trimmed${Platform.pathSeparator}$name';
  }
}

/// In-memory [DevicePrefsRepository] for deterministic unit and widget tests.
final class MemoryDevicePrefsRepository implements DevicePrefsRepository {
  MemoryDevicePrefsRepository([DevicePrefs initial = const DevicePrefs()])
      : _current = initial;

  DevicePrefs _current;
  int saveCount = 0;
  int resetCount = 0;

  @override
  Future<DevicePrefs> load() async => _current;

  @override
  Future<void> save(DevicePrefs prefs) async {
    _current = prefs;
    saveCount += 1;
  }

  @override
  Future<void> reset() async {
    _current = const DevicePrefs();
    resetCount += 1;
  }
}
