// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/calendar_date.dart';
import '../data/backup/backup_service.dart';
import '../data/crypto/vault_meta_store.dart';
import '../data/migration/legacy_v3_migrator.dart';
import '../data/prefs/device_prefs_store.dart';
import '../data/prefs/ui_prefs_store.dart';
import '../data/repositories/sqlite_cycle_repository.dart';
import '../data/repositories/sqlite_cycle_signal_repository.dart';
import '../data/repositories/sqlite_daily_repository.dart';
import '../data/repositories/sqlite_prediction_repository.dart';
import '../data/repositories/sqlite_vault_repository.dart';
import '../data/repositories/sqlite_weight_log_repository.dart';
import '../domain/algo/cycle_prediction_engine.dart';
import '../domain/algo/v2/periodiq_v2_engine.dart';
import '../domain/reminder/reminder_models.dart';
import '../domain/reminder/reminder_planner.dart';
import '../domain/repositories/repositories.dart';
import '../domain/vault/vault_lock_controller.dart';
import '../domain/vault/vault_models.dart';
import '../platform/app_info/app_info_provider.dart';
import '../platform/crypto/pbkdf2_engine.dart';
import '../platform/file_io/file_io_service.dart';
import '../platform/ppg/ppg_capture_service.dart';
import '../platform/reminder/reminder_service.dart';
import '../platform/reminder/windows_reminder_service.dart';
import '../platform/secure_store/secure_store.dart';
import '../platform/sensor/tilt_sensor_service.dart';
import '../platform/storage/app_storage_paths.dart';
import '../platform/window/noop_window_controller.dart';
import '../platform/window/window_controller.dart';
import '../platform/window/windows_window_controller.dart';
import 'i18n/app_locale.dart';
import 'state/cycle_data_notifier.dart';
import 'state/vault_session_notifier.dart';

/// Injectable wall-clock source (`DateTime.now` in production).
final Provider<DateTime Function()> clockProvider =
    Provider<DateTime Function()>((Ref ref) => DateTime.now);

/// Configurable PBKDF2 iteration count (`VaultMeta.defaultKdfIterations` in
/// production; overridable in fast integration tests).
final Provider<int> kdfIterationsProvider = Provider<int>(
  (Ref ref) => VaultMeta.defaultKdfIterations,
);

/// Provides the active platform [WindowController].
///
/// Uses [WindowsWindowController] on Windows desktop and [NoopWindowController]
/// elsewhere.
final Provider<WindowController> windowControllerProvider =
    Provider<WindowController>((Ref ref) {
  final WindowController controller =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
          ? WindowsWindowController()
          : const NoopWindowController();
  ref.onDispose(controller.dispose);
  return controller;
});

/// Provides the platform-isolated [SecureStore] (`AndroidKeyStore` / Win32 DPAPI).
final Provider<SecureStore> secureStoreProvider = Provider<SecureStore>(
  (Ref ref) => MethodChannelSecureStore(),
);

/// Provides the platform-isolated [AppStoragePaths] resolver.
final Provider<AppStoragePaths> appStoragePathsProvider =
    Provider<AppStoragePaths>(
  (Ref ref) => MethodChannelAppStoragePaths(),
);

/// Provides the platform-isolated [AppInfoProvider] for About metadata.
final Provider<AppInfoProvider> appInfoProvider = Provider<AppInfoProvider>(
  (Ref ref) => MethodChannelAppInfoProvider(),
);

/// Provides the platform-isolated [FileIoService] for backup pick/save.
final Provider<FileIoService> fileIoServiceProvider = Provider<FileIoService>(
  (Ref ref) => MethodChannelFileIoService(),
);

/// Provides the platform-isolated rear-camera + flash [PpgCaptureService]
/// (`AndroidPpgCaptureService` on Android, `NoopPpgCaptureService` elsewhere).
final Provider<PpgCaptureService> ppgCaptureServiceProvider =
    Provider<PpgCaptureService>((Ref ref) {
  final PpgCaptureService service =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? AndroidPpgCaptureService()
          : const NoopPpgCaptureService();
  ref.onDispose(() {
    try {
      unawaited(service.dispose().catchError((Object _) {}));
    } catch (_) {
      // Tolerate uninitialized ServicesBinding in pure-Dart unit tests.
    }
  });
  return service;
});

/// Optional bundled `assets/models/v2.0.0/calibrator_v2.json` payload loaded
/// offline via `rootBundle` inside [HeadlessBridgeHost.start] (or overridden in tests).
final Provider<String?> bundledCalibratorV2JsonProvider = Provider<String?>(
  (Ref ref) => null,
);

/// Provides the platform-isolated zero-permission [TiltSensorService].
final Provider<TiltSensorService> tiltSensorServiceProvider =
    Provider<TiltSensorService>((Ref ref) {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return AndroidTiltSensorService();
  }
  return const NoopTiltSensorService();
});

/// Manages the user toggle for Android hardware tilt parallax (`V4-D12`).
class TiltParallaxEnabledNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void seed(bool enabled) {
    state = enabled;
  }

  void setEnabled(bool enabled) {
    if (state != enabled) {
      state = enabled;
    }
  }
}

final NotifierProvider<TiltParallaxEnabledNotifier, bool>
    tiltParallaxEnabledProvider =
    NotifierProvider<TiltParallaxEnabledNotifier, bool>(
  TiltParallaxEnabledNotifier.new,
);

/// Tracks transient OS/user reduced-motion preference (`SEAM3-002`).
/// Never persisted to `device_prefs.json`.
class ReducedMotionNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setReducedMotion(bool reduced) {
    if (state != reduced) {
      state = reduced;
    }
  }
}

final NotifierProvider<ReducedMotionNotifier, bool> reducedMotionProvider =
    NotifierProvider<ReducedMotionNotifier, bool>(ReducedMotionNotifier.new);

/// Tracks whether the host window/activity is actively foregrounded (`SEAM3-002`).
class AppForegroundNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void setForeground(bool foreground) {
    if (state != foreground) {
      state = foreground;
    }
  }
}

final NotifierProvider<AppForegroundNotifier, bool> appForegroundProvider =
    NotifierProvider<AppForegroundNotifier, bool>(AppForegroundNotifier.new);

/// Single-source 5-gate hardware tilt parallax predicate (`V4-D12`, `SEAM3-002`, `SEAM4-004`).
bool computeEffectiveTiltEnabled({
  required bool userEnabled,
  required bool isUnlocked,
  required bool reducedMotion,
  required String themeId,
  required bool isForeground,
}) {
  final bool isAstralTheme = themeId == ThemeIds.astralNight ||
      themeId == ThemeIds.astralDay ||
      themeId == ThemeIds.system;
  return userEnabled &&
      isUnlocked &&
      !reducedMotion &&
      isAstralTheme &&
      isForeground;
}

/// 5-gate hardware tilt parallax enablement (`V4-D12`, `SEAM3-002`, `SEAM4-004`):
/// `userEnabled && unlocked && !reducedMotion && isAstralTheme && foreground`.
final Provider<bool> effectiveTiltEnabledProvider = Provider<bool>((Ref ref) {
  return computeEffectiveTiltEnabled(
    userEnabled: ref.watch(tiltParallaxEnabledProvider),
    isUnlocked: ref.watch(
      vaultSessionProvider.select((VaultSessionState s) => s.isUnlocked),
    ),
    reducedMotion: ref.watch(reducedMotionProvider),
    themeId: ref.watch(themeIdProvider),
    isForeground: ref.watch(appForegroundProvider),
  );
});

/// Provides the non-sensitive pre-unlock [UiPrefsRepository] (`V4-D11`).
final Provider<UiPrefsRepository> uiPrefsRepositoryProvider =
    Provider<UiPrefsRepository>(
  (Ref ref) => JsonUiPrefsRepository(
    storagePaths: ref.watch(appStoragePathsProvider),
  ),
);

/// Provides the independent non-sensitive [DevicePrefsRepository] (`device_prefs.json`).
final Provider<DevicePrefsRepository> devicePrefsRepositoryProvider =
    Provider<DevicePrefsRepository>(
  (Ref ref) => JsonDevicePrefsRepository(
    storagePaths: ref.watch(appStoragePathsProvider),
  ),
);

/// Provides the active platform [ReminderService] (`V4-D13`).
final Provider<ReminderService> reminderServiceProvider =
    Provider<ReminderService>((Ref ref) {
  final ReminderService service;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    service = WindowsReminderService(
      windowController: ref.watch(windowControllerProvider),
      clock: ref.watch(clockProvider),
    );
  } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    service = AndroidReminderService();
  } else {
    service = const NoopReminderService();
  }
  ref.onDispose(service.dispose);
  return service;
});

/// Coordinates non-sensitive device preferences (`device_prefs.json`),
/// Android tilt toggle, Windows close action, and offline reminder scheduling.
class DevicePrefsNotifier extends Notifier<DevicePrefs> {
  int _reminderEpoch = 0;
  Future<void> _reminderTail = Future<void>.value();

  Future<void> _runReminderSerialized(Future<void> Function() action) {
    final Completer<void> completer = Completer<void>();
    final Future<void> prev = _reminderTail;
    _reminderTail = prev.then((_) async {
      try {
        await action();
        completer.complete();
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  @override
  DevicePrefs build() => const DevicePrefs();

  /// Seeds pre-loaded preferences without rewriting disk.
  void seed(DevicePrefs prefs) {
    state = prefs;
    ref
        .read(tiltParallaxEnabledProvider.notifier)
        .seed(prefs.tiltParallaxEnabled);
  }

  Future<void> setTiltParallaxEnabled(bool enabled) async {
    if (state.tiltParallaxEnabled == enabled) {
      return;
    }
    final DevicePrefs next = state.copyWith(tiltParallaxEnabled: enabled);
    state = next;
    ref.read(tiltParallaxEnabledProvider.notifier).setEnabled(enabled);
    await _persist(next);
  }

  Future<void> setWindowCloseAction(WindowCloseAction action) async {
    if (state.windowCloseAction == action) {
      return;
    }
    final DevicePrefs next = state.copyWith(windowCloseAction: action);
    state = next;
    await _persist(next);
    unawaited(ref.read(windowControllerProvider).setCloseAction(action));
  }

  /// Toggles default-OFF opt-in daily natural observation recording (`#5`).
  Future<void> setCervicalMucusEnabled(bool enabled) async {
    if (state.cervicalMucusEnabled == enabled) {
      return;
    }
    final DevicePrefs next = state.copyWith(cervicalMucusEnabled: enabled);
    state = next;
    await _persist(next);
  }

  /// Toggles default-OFF opt-in morning PPG capture (`#6`).
  Future<void> setPpgEnabled(bool enabled) async {
    if (state.ppgEnabled == enabled) {
      return;
    }
    final DevicePrefs next = state.copyWith(ppgEnabled: enabled);
    state = next;
    await _persist(next);
  }

  /// Persists the last observed integer UTC offset (`[-720, 840]`) for `#4`.
  Future<void> setLastTzOffsetMin(int utcOffsetMinutes) async {
    if (utcOffsetMinutes < -720 || utcOffsetMinutes > 840) {
      return;
    }
    if (state.lastTzOffsetMin == utcOffsetMinutes) {
      return;
    }
    final DevicePrefs next = state.copyWith(lastTzOffsetMin: utcOffsetMinutes);
    state = next;
    await _persist(next);
  }

  /// Clears the persisted UTC offset (`BRG-016`).
  Future<void> clearLastTzOffsetMin() async {
    if (state.lastTzOffsetMin == null) {
      return;
    }
    final DevicePrefs next = state.copyWith(clearLastTzOffsetMin: true);
    state = next;
    await _persist(next);
  }

  /// Updates the in-memory opaque `tz:<16-hex>` cycle-start dismissal mirror
  /// ONLY (`CRV-001`). Encrypted persistence lives exclusively in SQLCipher
  /// `vault_security_state`; plaintext `device_prefs.json` is never written.
  void setDismissedTzPromptCycleStart(String? token) {
    if (token == null) {
      if (state.dismissedTzPromptCycleStart != null) {
        state = state.copyWith(clearDismissedTzPromptCycleStart: true);
      }
      return;
    }
    if (!JsonDevicePrefsRepository.isValidOpaqueTzToken(token)) {
      return;
    }
    if (state.dismissedTzPromptCycleStart == token) {
      return;
    }
    state = state.copyWith(dismissedTzPromptCycleStart: token);
  }

  /// Toggles offline reminders, rolling back automatically if Android API 33+
  /// `POST_NOTIFICATIONS` permission is declined.
  ///
  /// Captures `_reminderEpoch` across the interactive `requestPermission()`
  /// await and aborts if wiped, disabled, or locked mid-flight (`BRG-011`).
  Future<bool> setReminderEnabled(bool enabled) async {
    final int epoch = _reminderEpoch;
    if (enabled) {
      final ReminderPermissionStatus perm =
          await ref.read(reminderServiceProvider).requestPermission();
      if (!ref.mounted ||
          epoch != _reminderEpoch ||
          !ref.read(vaultSessionProvider).isUnlocked) {
        return false;
      }
      if (perm == ReminderPermissionStatus.denied) {
        _reminderEpoch += 1;
        if (state.reminders.enabled) {
          final DevicePrefs rolledBack = state.copyWith(
            reminders: state.reminders.copyWith(enabled: false),
          );
          state = rolledBack;
          await _persist(rolledBack);
        }
        await _runReminderSerialized(
          () => ref.read(reminderServiceProvider).cancelAll(),
        );
        return false;
      }
    } else {
      _reminderEpoch += 1;
    }
    final DevicePrefs next = state.copyWith(
      reminders: state.reminders.copyWith(enabled: enabled),
    );
    state = next;
    await _persist(next);
    if (!ref.mounted) {
      return false;
    }
    if (enabled) {
      if (epoch != _reminderEpoch ||
          !ref.read(vaultSessionProvider).isUnlocked) {
        return false;
      }
      await rescheduleReminders();
    } else {
      await _runReminderSerialized(
        () => ref.read(reminderServiceProvider).cancelAll(),
      );
    }
    return true;
  }

  Future<void> updateReminders(
    ReminderSettings Function(ReminderSettings current) transform, {
    bool skipReschedule = false,
  }) async {
    final ReminderSettings nextReminders = transform(state.reminders);
    if (nextReminders == state.reminders) {
      return;
    }
    if (!nextReminders.enabled) {
      _reminderEpoch += 1;
    }
    final DevicePrefs next = state.copyWith(reminders: nextReminders);
    state = next;
    await _persist(next);
    if (skipReschedule) {
      return;
    }
    if (nextReminders.enabled) {
      await rescheduleReminders();
    } else {
      await _runReminderSerialized(
        () => ref.read(reminderServiceProvider).cancelAll(),
      );
    }
  }

  /// Computes neutral reminder slots from current unlocked snapshot and pushes
  /// them to the active [ReminderService]. Safe no-op while locked.
  Future<void> rescheduleReminders() {
    final int epoch = _reminderEpoch;
    return _runReminderSerialized(() async {
      if (!ref.mounted || epoch != _reminderEpoch) {
        return;
      }
      final ReminderService service = ref.read(reminderServiceProvider);
      if (!service.isSupported) {
        return;
      }
      final ReminderSettings settings = state.reminders;
      if (!settings.enabled) {
        return;
      }
      final VaultSessionState session = ref.read(vaultSessionProvider);
      final CycleDataSnapshot data = ref.read(cycleDataProvider);
      if (!session.isUnlocked || !data.loaded) {
        return;
      }
      final DateTime nowLocal = ref.read(clockProvider)().toLocal();
      final CalendarDate today = data.asOfToday ??
          CalendarDate(nowLocal.year, nowLocal.month, nowLocal.day);
      final bool hasTodayEntry = data.dailyRecordsByDate.containsKey(today) ||
          (data.journalsByDate[today]?.note.trim().isNotEmpty ?? false);
      final List<NeutralReminderSlot> slots = ReminderPlanner.plan(
        settings: settings,
        nowLocal: nowLocal,
        today: today,
        cycles: data.cyclesAsc,
        currentPrediction: data.currentFuturePrediction,
        hasTodayDailyEntry: hasTodayEntry,
      );
      final AppLocale locale = ref.read(localeProvider);
      if (!ref.mounted || epoch != _reminderEpoch) {
        return;
      }
      await service.syncSlots(slots: slots, localeCode: locale.code);
    });
  }

  /// Cancels all reminders and scrubs `device_prefs.json` on full vault wipe,
  /// serialized against any in-flight [rescheduleReminders] (`SEAM1-005`).
  Future<void> resetOnWipe() {
    _reminderEpoch += 1;
    final ReminderService reminders = ref.read(reminderServiceProvider);
    final DevicePrefsRepository repo = ref.read(devicePrefsRepositoryProvider);
    final WindowController win = ref.read(windowControllerProvider);
    state = const DevicePrefs();
    ref.read(tiltParallaxEnabledProvider.notifier).setEnabled(true);
    return _runReminderSerialized(() async {
      await reminders.cancelAll();
      await repo.reset();
      await win.setCloseAction(WindowCloseAction.exit);
    });
  }

  Future<void> _persist(DevicePrefs prefs) async {
    try {
      await ref.read(devicePrefsRepositoryProvider).save(prefs);
    } catch (_) {
      // Non-critical device preference write failure must never block UI.
    }
  }
}

final NotifierProvider<DevicePrefsNotifier, DevicePrefs> devicePrefsProvider =
    NotifierProvider<DevicePrefsNotifier, DevicePrefs>(
  DevicePrefsNotifier.new,
);

/// Manages the open theme identifier (`V4-D12`, default `'astral_night'`) and
/// persists changes to `ui_prefs.json`.
class ThemeIdNotifier extends Notifier<String> {
  @override
  String build() => ThemeIds.astralNight;

  /// Seeds initial pre-loaded theme identifier without rewriting disk.
  void seed(String themeId) {
    state = ThemeIds.normalizeThemeId(themeId);
  }

  Future<void> setThemeId(String themeId) async {
    final String normalized = ThemeIds.normalizeThemeId(themeId);
    if (state == normalized) {
      return;
    }
    state = normalized;
    final AppLocale? localeOverride = ref.read(localeOverrideProvider);
    try {
      await ref.read(uiPrefsRepositoryProvider).save(
            UiPrefs(
              themeId: normalized,
              localeCode: localeOverride?.code,
            ),
          );
    } catch (_) {
      // Non-critical UI preference save failure must never break UI interaction.
    }
  }

  Future<void> toggleAstral() {
    return setThemeId(
      state == ThemeIds.astralDay ? ThemeIds.astralNight : ThemeIds.astralDay,
    );
  }
}

final NotifierProvider<ThemeIdNotifier, String> themeIdProvider =
    NotifierProvider<ThemeIdNotifier, String>(ThemeIdNotifier.new);

/// Compatibility polarity view over [themeIdProvider] (`dark` / `light` /
/// `system`).
class ThemeModeNotifier extends Notifier<UiThemePreference> {
  @override
  UiThemePreference build() {
    final String themeId = ref.watch(themeIdProvider);
    return UiPrefs(themeId: themeId).themeMode;
  }

  /// Seeds initial pre-loaded preference without rewriting disk.
  void seed(UiThemePreference mode) {
    ref.read(themeIdProvider.notifier).seed(UiPrefs(themeMode: mode).themeId);
  }

  Future<void> setMode(UiThemePreference mode) {
    return ref
        .read(themeIdProvider.notifier)
        .setThemeId(UiPrefs(themeMode: mode).themeId);
  }

  Future<void> toggle() {
    return ref.read(themeIdProvider.notifier).toggleAstral();
  }
}

final NotifierProvider<ThemeModeNotifier, UiThemePreference> themeModeProvider =
    NotifierProvider<ThemeModeNotifier, UiThemePreference>(ThemeModeNotifier.new);

/// Tracks the current OS platform locale BCP-47 tags in pure Dart so
/// [localeProvider] stays headless-safe without touching `WidgetsBinding`.
class SystemLocaleTagsNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => const <String>['en'];

  void update(List<String> localeTags) {
    state = List<String>.unmodifiable(localeTags);
  }
}

final NotifierProvider<SystemLocaleTagsNotifier, List<String>>
    systemLocaleTagsProvider =
    NotifierProvider<SystemLocaleTagsNotifier, List<String>>(
  SystemLocaleTagsNotifier.new,
);

/// Manages optional explicit user locale override (`null` = follow system).
class LocaleOverrideNotifier extends Notifier<AppLocale?> {
  @override
  AppLocale? build() => null;

  /// Seeds initial pre-loaded locale override without rewriting disk.
  void seed(AppLocale? locale) {
    state = locale;
  }

  Future<void> setLocale(AppLocale? locale) async {
    if (state == locale) {
      return;
    }
    state = locale;
    final String themeId = ref.read(themeIdProvider);
    try {
      await ref.read(uiPrefsRepositoryProvider).save(
            UiPrefs(
              themeId: themeId,
              localeCode: locale?.code,
            ),
          );
    } catch (_) {
      // Non-critical UI preference save failure must never break UI interaction.
    }
    // Patch #3: hot-sync active locale to Windows tray menu & Android slots.enc.
    final AppLocale resolved = locale ??
        AppLocale.resolveSystemLocaleTags(ref.read(systemLocaleTagsProvider));
    unawaited(ref.read(windowControllerProvider).setTrayLocale(resolved.code));
    unawaited(ref.read(reminderServiceProvider).updateLocale(resolved.code));
  }
}

final NotifierProvider<LocaleOverrideNotifier, AppLocale?>
    localeOverrideProvider =
    NotifierProvider<LocaleOverrideNotifier, AppLocale?>(
  LocaleOverrideNotifier.new,
);

/// Resolves the active [AppLocale] from [localeOverrideProvider] or system
/// fallback chain (`zh* -> zh-CN`, `es* -> es`, else `en`).
final Provider<AppLocale> localeProvider = Provider<AppLocale>((Ref ref) {
  final AppLocale? override = ref.watch(localeOverrideProvider);
  if (override != null) {
    return override;
  }
  final List<String> systemLocaleTags = ref.watch(systemLocaleTagsProvider);
  return AppLocale.resolveFromTags(systemLocaleTags: systemLocaleTags);
});

/// Provides the native-accelerated [Pbkdf2Engine] for the current host OS.
final Provider<Pbkdf2Engine> pbkdf2EngineProvider = Provider<Pbkdf2Engine>(
  (Ref ref) => Pbkdf2Engine.createPlatformDefault(),
);

/// Provides the active [CyclePredictionEngine] strategy ([PeriodiqV2Engine]
/// defaulting to `v2_layer12_cqr` with Fail-Closed fallback).
final Provider<CyclePredictionEngine> cyclePredictionEngineProvider =
    Provider<CyclePredictionEngine>((Ref ref) {
  final String? calJson = ref.watch(bundledCalibratorV2JsonProvider);
  if (calJson != null && calJson.trim().isNotEmpty) {
    try {
      return PeriodiqV2Engine.fromCalibratorJson(calJson);
    } catch (_) {
      // Fail-Closed to uncalibrated Layer 1+2 dual-regime engine.
    }
  }
  return PeriodiqV2Engine();
});

/// Provides the concrete [SqliteVaultRepository] backing all SQLite repositories.
final Provider<SqliteVaultRepository> sqliteVaultRepositoryProvider =
    Provider<SqliteVaultRepository>((Ref ref) {
  final SqliteVaultRepository repo = SqliteVaultRepository(
    storagePaths: ref.watch(appStoragePathsProvider),
    secureStore: ref.watch(secureStoreProvider),
    pbkdf2Engine: ref.watch(pbkdf2EngineProvider),
    kdfIterations: ref.watch(kdfIterationsProvider),
    clock: ref.watch(clockProvider),
  );
  ref.onDispose(() {
    unawaited(repo.lock());
  });
  return repo;
});

/// Provides the domain [VaultRepository] contract.
final Provider<VaultRepository> vaultRepositoryProvider =
    Provider<VaultRepository>(
  (Ref ref) => ref.watch(sqliteVaultRepositoryProvider),
);

/// Provides the [VaultLockController] governing cold-launch and 300s auto-lock.
final Provider<VaultLockController> vaultLockControllerProvider =
    Provider<VaultLockController>(
  (Ref ref) => ref.watch(sqliteVaultRepositoryProvider).lockController,
);

/// Provides the domain [CycleRepository] contract.
final Provider<CycleRepository> cycleRepositoryProvider =
    Provider<CycleRepository>(
  (Ref ref) => SqliteCycleRepository(
    vault: ref.watch(sqliteVaultRepositoryProvider),
    engine: ref.watch(cyclePredictionEngineProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Provides the domain [PredictionRepository] contract.
final Provider<PredictionRepository> predictionRepositoryProvider =
    Provider<PredictionRepository>(
  (Ref ref) => SqlitePredictionRepository(
    vault: ref.watch(sqliteVaultRepositoryProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Provides the domain [DailyRepository] contract.
final Provider<DailyRepository> dailyRepositoryProvider =
    Provider<DailyRepository>(
  (Ref ref) => SqliteDailyRepository(
    vault: ref.watch(sqliteVaultRepositoryProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Provides the domain [WeightLogRepository] contract (`weight_logs`, `#3`).
final Provider<WeightLogRepository> weightLogRepositoryProvider =
    Provider<WeightLogRepository>(
  (Ref ref) => SqliteWeightLogRepository(
    vault: ref.watch(sqliteVaultRepositoryProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Provides the domain [CycleSignalRepository] contract (`cycle_signals`, `#4-#6`).
final Provider<CycleSignalRepository> cycleSignalRepositoryProvider =
    Provider<CycleSignalRepository>(
  (Ref ref) => SqliteCycleSignalRepository(
    vault: ref.watch(sqliteVaultRepositoryProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Provides the domain [BackupRepository] contract.
final Provider<BackupRepository> backupRepositoryProvider =
    Provider<BackupRepository>(
  (Ref ref) => BackupService(
    vault: ref.watch(sqliteVaultRepositoryProvider),
    snapshotStore: null,
    engine: ref.watch(cyclePredictionEngineProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Provides the domain [LegacyMigrationRepository] contract for v3 `app.db` migration.
final Provider<LegacyMigrationRepository> legacyMigrationRepositoryProvider =
    Provider<LegacyMigrationRepository>(
  (Ref ref) => LegacyV3Migrator(
    storagePaths: ref.watch(appStoragePathsProvider),
    pbkdf2Engine: ref.watch(pbkdf2EngineProvider),
    v4KdfIterations: ref.watch(kdfIterationsProvider),
    clock: ref.watch(clockProvider),
  ),
);

/// Provides the reactive [VaultSessionNotifier] and [VaultSessionState].
final NotifierProvider<VaultSessionNotifier, VaultSessionState>
    vaultSessionProvider =
    NotifierProvider<VaultSessionNotifier, VaultSessionState>(
  VaultSessionNotifier.new,
);

/// Provides the reactive [CycleDataNotifier] and [CycleDataSnapshot].
final NotifierProvider<CycleDataNotifier, CycleDataSnapshot> cycleDataProvider =
    NotifierProvider<CycleDataNotifier, CycleDataSnapshot>(
  CycleDataNotifier.new,
);

/// Provides the active [NavDestination] inside the unlocked shell.
final NotifierProvider<NavDestinationNotifier, NavDestination>
    navDestinationProvider =
    NotifierProvider<NavDestinationNotifier, NavDestination>(
  NavDestinationNotifier.new,
);
