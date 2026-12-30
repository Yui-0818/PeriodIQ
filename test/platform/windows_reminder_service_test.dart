// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/platform/reminder/reminder_service.dart';
import 'package:periodiq/platform/reminder/windows_reminder_service.dart';
import 'package:periodiq/platform/window/window_controller.dart';

class _TestTrayWindowController implements WindowController {
  final StreamController<void> _resumeCtrl = StreamController<void>.broadcast();
  final List<({String title, String body})> notifications =
      <({String title, String body})>[];

  void emitSystemResume() => _resumeCtrl.add(null);

  @override
  bool get supportsCustomChrome => true;

  @override
  bool get supportsTray => true;

  @override
  Stream<bool> get maximizedChanges => const Stream<bool>.empty();

  @override
  Stream<bool> get trayHiddenChanges => const Stream<bool>.empty();

  @override
  Stream<void> get trayLockRequests => const Stream<void>.empty();

  @override
  Stream<void> get systemResumes => _resumeCtrl.stream;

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
  }) async {
    notifications.add((title: title, body: body));
  }

  @override
  Future<void> exitApp() async {}

  @override
  void dispose() {
    unawaited(_resumeCtrl.close());
  }
}

void main() {
  group('WindowsReminderService (in-memory neutral slots + sleep wake)', () {
    test('fires due neutral slot on system resume and honors trilingual hot-switch',
        () async {
      DateTime now = DateTime(2026, 4, 10, 8, 50);
      final _TestTrayWindowController window = _TestTrayWindowController();
      addTearDown(window.dispose);

      final WindowsReminderService service = WindowsReminderService(
        windowController: window,
        clock: () => now,
      );
      addTearDown(service.dispose);

      expect(service.isSupported, isTrue);
      expect(
        await service.requestPermission(),
        equals(ReminderPermissionStatus.notRequired),
      );

      final int triggerMs = DateTime(2026, 4, 10, 9, 0).millisecondsSinceEpoch;
      await service.syncSlots(
        slots: <NeutralReminderSlot>[
          NeutralReminderSlot(
            kind: ReminderKind.onDay,
            triggerEpochMillis: triggerMs,
          ),
        ],
        localeCode: 'en',
      );
      expect(service.pendingSlots.length, equals(1));

      // Hot-switch locale before firing (Patch #3).
      await service.updateLocale('zh-CN');

      // Simulate PC sleeping past 09:00 and waking up at 09:15 (Patch #2).
      now = DateTime(2026, 4, 10, 9, 15);
      window.emitSystemResume();
      await Future<void>.delayed(Duration.zero);

      expect(window.notifications.length, equals(1));
      expect(window.notifications.single.title, equals('PeriodIQ'));
      expect(window.notifications.single.body, equals('今天有一条待确认记录'));
      expect(service.pendingSlots, isEmpty);
    });

    test('cancelAll clears pending in-memory slots and suppresses notifications',
        () async {
      DateTime now = DateTime(2026, 4, 10, 8, 0);
      final _TestTrayWindowController window = _TestTrayWindowController();
      addTearDown(window.dispose);

      final WindowsReminderService service = WindowsReminderService(
        windowController: window,
        clock: () => now,
      );
      addTearDown(service.dispose);

      await service.syncSlots(
        slots: <NeutralReminderSlot>[
          NeutralReminderSlot(
            kind: ReminderKind.dailyFill,
            triggerEpochMillis:
                DateTime(2026, 4, 10, 21, 0).millisecondsSinceEpoch,
          ),
        ],
        localeCode: 'es',
      );
      expect(service.pendingSlots.length, equals(1));

      await service.cancelAll();
      expect(service.pendingSlots, isEmpty);

      now = DateTime(2026, 4, 10, 21, 5);
      window.emitSystemResume();
      await Future<void>.delayed(Duration.zero);
      expect(window.notifications, isEmpty);
    });
  });
}
