// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/domain/reminder/reminder_models.dart';

import 'window_controller.dart';

/// Zero-overhead no-op [WindowController] for mobile and fallback targets.
class NoopWindowController implements WindowController {
  const NoopWindowController();

  @override
  bool get supportsCustomChrome => false;

  @override
  bool get supportsTray => false;

  @override
  Stream<bool> get maximizedChanges => const Stream<bool>.empty();

  @override
  Stream<bool> get trayHiddenChanges => const Stream<bool>.empty();

  @override
  Stream<void> get trayLockRequests => const Stream<void>.empty();

  @override
  Stream<void> get systemResumes => const Stream<void>.empty();

  @override
  Future<void> initialize() async {}

  @override
  Future<void> startDragging() async {}

  @override
  Future<void> minimize() async {}

  @override
  Future<void> toggleMaximize() async {}

  @override
  Future<bool> isMaximized() async => false;

  @override
  Future<void> close() async {}

  @override
  Future<void> setDarkAppearance(bool isDark) async {}

  @override
  Future<void> setBackInterceptEnabled(bool enabled) async {}

  @override
  Future<void> setCloseAction(WindowCloseAction action) async {}

  @override
  Future<void> setTrayLocale(String localeCode) async {}

  @override
  Future<void> showNotification({
    required String title,
    required String body,
  }) async {}

  @override
  Future<void> exitApp() async {}

  @override
  void dispose() {}
}
