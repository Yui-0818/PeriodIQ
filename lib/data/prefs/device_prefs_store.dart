// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.
//
// Atomic non-sensitive device preferences persistence at
// `<dataDirPath>/device_prefs.json` (independent of `ui_prefs.json`).

import 'dart:convert';
import 'dart:io';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/sha256_pure.dart';
import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';

/// Persists strictly whitelisted non-sensitive device preferences
/// (tilt toggle, Windows close action, reminder preferences, and opt-in signal
/// toggles).
///
/// `CRV-001`: `dismissedTzPromptCycleStart` is NO LONGER persisted to plaintext
/// `device_prefs.json` (`schemaVersion: 3`); it lives inside encrypted SQLCipher
/// `vault_security_state`. Legacy v1/v2 `tz:<16-hex>` tokens are readable via
/// [load] / [readLegacyDismissedTzToken] solely for one-shot upgrade migration
/// and scrubbed via [clearLegacyDismissedTzToken].
///
/// Contains ZERO health dates, ZERO physiological data, ZERO GPS/location
/// history, and ZERO identifiers. Falls back silently to `const DevicePrefs()`
/// on missing, corrupt, or unsupported schema payloads.
final class JsonDevicePrefsRepository implements DevicePrefsRepository {
  static const int currentSchemaVersion = 3;
  static const int maxPrefsFileBytes = 64 * 1024;
  static const String defaultFileName = 'device_prefs.json';
  static final RegExp _opaqueTzTokenPattern = RegExp(r'^tz:[0-9a-f]{16}$');

  /// Legacy v4.1.0 token helper retained solely for one-shot O(1) migration of
  /// pre-existing `device_prefs.json` `tz:` entries into encrypted SQLCipher
  /// `vault_security_state` (`CRV-001`). Do NOT persist new tokens to disk.
  static String opaqueCycleStartToken(CalendarDate periodStart) {
    final String hex = Sha256Pure.digestHex(
      utf8.encode('piq-tz-v1:${periodStart.toIso()}'),
    );
    return 'tz:${hex.substring(0, 16)}';
  }

  /// Validates that [token] matches the legacy opaque `tz:<16-hex>` format.
  static bool isValidOpaqueTzToken(Object? token) =>
      token is String && _opaqueTzTokenPattern.hasMatch(token);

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

  /// Reads a pre-existing legacy `tz:<16-hex>` token from `device_prefs.json`
  /// for one-shot v4.1.0 -> v4.1.1 migration (`CRV-001`), or `null` if absent.
  Future<String?> readLegacyDismissedTzToken() async {
    final DevicePrefs loaded = await load();
    return loaded.dismissedTzPromptCycleStart;
  }

  /// Rewrites `device_prefs.json` at [currentSchemaVersion] (`3`) with any
  /// legacy `dismissedTzPromptCycleStart` token permanently removed (`CRV-001`).
  ///
  /// Returns `false` cleanly on missing, oversized, symlinked, corrupt JSON,
  /// or I/O errors so non-critical prefs corruption never bricks vault hydration
  /// (`BRG-007`).
  Future<bool> clearLegacyDismissedTzToken() async {
    try {
      final AppStorageLocations locations = await _storagePaths.resolve();
      final String filePath = _joinPath(locations.dataDirPath, _fileName);
      if (FileSystemEntity.isLinkSync(filePath)) {
        return false;
      }
      final File file = File(filePath);
      if (!file.existsSync()) {
        return false;
      }
      final int length = file.lengthSync();
      if (length <= 0 || length > maxPrefsFileBytes) {
        return false;
      }
      final Object? decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<Object?, Object?> ||
          !decoded.containsKey('dismissedTzPromptCycleStart')) {
        return false;
      }
      final DevicePrefs current = await load();
      await save(current.copyWith(clearDismissedTzPromptCycleStart: true));
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<DevicePrefs> load() async {
    try {
      final AppStorageLocations locations = await _storagePaths.resolve();
      final String filePath = _joinPath(locations.dataDirPath, _fileName);
      if (FileSystemEntity.isLinkSync(filePath)) {
        return const DevicePrefs();
      }
      final File file = File(filePath);
      if (!file.existsSync()) {
        return const DevicePrefs();
      }
      final int fileLength = file.lengthSync();
      if (fileLength <= 0 || fileLength > maxPrefsFileBytes) {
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
      if (version is! int ||
          (version != 1 && version != 2 && version != currentSchemaVersion)) {
        return const DevicePrefs();
      }

      final bool tiltEnabled = decoded['tiltParallaxEnabled'] is bool
          ? decoded['tiltParallaxEnabled']! as bool
          : true;
      final WindowCloseAction closeAction =
          WindowCloseAction.parse(decoded['windowCloseAction']);
      final ReminderSettings reminders = _parseReminders(decoded['reminders']);
      final bool cervicalMucusEnabled = decoded['cervicalMucusEnabled'] is bool
          ? decoded['cervicalMucusEnabled']! as bool
          : false;
      final bool ppgEnabled = decoded['ppgEnabled'] is bool
          ? decoded['ppgEnabled']! as bool
          : false;
      final int? lastTzOffsetMin = _parseTzOffset(decoded['lastTzOffsetMin']);
      // Read-only legacy v1/v2 field for one-shot migration into SQLCipher.
      final Object? rawDismissed =
          version <= 2 ? decoded['dismissedTzPromptCycleStart'] : null;
      final String? dismissedTzToken = isValidOpaqueTzToken(rawDismissed)
          ? rawDismissed! as String
          : null;

      return DevicePrefs(
        tiltParallaxEnabled: tiltEnabled,
        windowCloseAction: closeAction,
        reminders: reminders,
        cervicalMucusEnabled: cervicalMucusEnabled,
        ppgEnabled: ppgEnabled,
        lastTzOffsetMin: lastTzOffsetMin,
        dismissedTzPromptCycleStart: dismissedTzToken,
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
    final int? safeTzOffset = _parseTzOffset(prefs.lastTzOffsetMin);
    // `dismissedTzPromptCycleStart` is intentionally stripped (`CRV-001`):
    // cycle-start dismissal state lives exclusively in encrypted SQLCipher.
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
      'cervicalMucusEnabled': prefs.cervicalMucusEnabled,
      'ppgEnabled': prefs.ppgEnabled,
      'lastTzOffsetMin': ?safeTzOffset,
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
      SecureFileOps.zeroOverwriteAndDeleteSync('$filePath.tmp');
      final Directory dir = File(filePath).parent;
      if (dir.existsSync()) {
        final RegExp tmpPattern = RegExp(
          '^${RegExp.escape(_fileName)}\\.[0-9a-f]{16}\\.tmp\$',
        );
        for (final FileSystemEntity entity in dir.listSync(followLinks: false)) {
          if (entity is File) {
            final String name =
                entity.path.replaceAll('\\', '/').split('/').last;
            if (tmpPattern.hasMatch(name)) {
              SecureFileOps.zeroOverwriteAndDeleteSync(entity.path);
            }
          }
        }
      }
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

  static int? _parseTzOffset(Object? raw) {
    if (raw is int && raw >= -720 && raw <= 840) {
      return raw;
    }
    return null;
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
