// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/domain/reminder/reminder_models.dart';

/// Platform-isolated contract for desktop custom window chrome, system tray,
/// OS wake events, and local notification delivery.
abstract class WindowController {
  bool get supportsCustomChrome;

  bool get supportsTray;

  Stream<bool> get maximizedChanges;

  Stream<bool> get trayHiddenChanges;

  Stream<void> get trayLockRequests;

  Stream<void> get systemResumes;

  Future<void> initialize();

  Future<void> startDragging();

  Future<void> minimize();

  Future<void> toggleMaximize();

  Future<bool> isMaximized();

  Future<void> close();

  Future<void> setDarkAppearance(bool isDark);

  Future<void> setBackInterceptEnabled(bool enabled);

  Future<void> setCloseAction(WindowCloseAction action);

  Future<void> setTrayLocale(String localeCode);

  Future<void> showNotification({
    required String title,
    required String body,
  });

  Future<void> exitApp();

  void dispose();
}
