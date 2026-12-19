// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';

/// Outcome of requesting OS notification permission (Android 13+ API 33+).
enum ReminderPermissionStatus {
  granted,
  denied,
  notRequired,
}

/// Platform-isolated offline reminder scheduling contract (`V4-D13`).
///
/// Implementations receive only opaque [NeutralReminderSlot] timestamps and a
/// locale code — never cycle records, health dates, or user secrets.
abstract interface class ReminderService {
  /// Whether this platform supports local offline reminders.
  bool get isSupported;

  /// Requests OS notification permission where required (Android API 33+).
  Future<ReminderPermissionStatus> requestPermission();

  /// Replaces the full set of pending neutral reminder slots for [localeCode].
  /// Passing an empty [slots] list cancels all pending alarms/timers.
  Future<void> syncSlots({
    required List<NeutralReminderSlot> slots,
    required String localeCode,
  });

  /// Hot-swaps the notification language for already-scheduled slots without
  /// needing to recompute domain state from the encrypted vault.
  Future<void> updateLocale(String localeCode);

  /// Cancels all pending reminders and zero-deletes any persisted slot file.
  Future<void> cancelAll();

  /// Releases timers or channel listeners on container disposal.
  void dispose();
}

/// Android offline reminder service backed by `io.github.yui0818.periodiq/reminder`,
/// hardware-encrypted `files/notify/slots.enc`, and `AlarmManager.setAndAllowWhileIdle`.
final class AndroidReminderService implements ReminderService {
  AndroidReminderService({
    MethodChannel? channel,
    this.targetPlatformOverride,
  }) : _channel = channel ?? _defaultChannel;

  static const String channelName = 'io.github.yui0818.periodiq/reminder';
  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;
  final TargetPlatform? targetPlatformOverride;

  @override
  bool get isSupported =>
      !kIsWeb &&
      (targetPlatformOverride ?? defaultTargetPlatform) ==
          TargetPlatform.android;

  @override
  Future<ReminderPermissionStatus> requestPermission() async {
    if (!isSupported) {
      return ReminderPermissionStatus.notRequired;
    }
    try {
      final String? raw =
          await _channel.invokeMethod<String>('requestPermission');
      return switch (raw) {
        'granted' => ReminderPermissionStatus.granted,
        'denied' => ReminderPermissionStatus.denied,
        _ => ReminderPermissionStatus.notRequired,
      };
    } on MissingPluginException {
      return ReminderPermissionStatus.notRequired;
    } on PlatformException {
      return ReminderPermissionStatus.denied;
    } catch (_) {
      return ReminderPermissionStatus.notRequired;
    }
  }

  @override
  Future<void> syncSlots({
    required List<NeutralReminderSlot> slots,
    required String localeCode,
  }) async {
    if (!isSupported) {
      return;
    }
    try {
      await _channel.invokeMethod<void>(
        'syncSlots',
        <String, Object?>{
          'locale': localeCode,
          'slots': slots
              .map((NeutralReminderSlot s) => s.toWireMap())
              .toList(growable: false),
        },
      );
    } catch (_) {
      // Safe no-op in headless tests or when native host is detached.
    }
  }

  @override
  Future<void> updateLocale(String localeCode) async {
    if (!isSupported) {
      return;
    }
    try {
      await _channel.invokeMethod<void>(
        'updateLocale',
        <String, Object?>{'locale': localeCode},
      );
    } catch (_) {
      // Safe no-op.
    }
  }

  @override
  Future<void> cancelAll() async {
    if (!isSupported) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('cancelAll');
    } catch (_) {
      // Safe no-op.
    }
  }

  @override
  void dispose() {}
}

/// No-op fallback for unsupported platforms.
final class NoopReminderService implements ReminderService {
  const NoopReminderService();

  @override
  bool get isSupported => false;

  @override
  Future<ReminderPermissionStatus> requestPermission() async =>
      ReminderPermissionStatus.notRequired;

  @override
  Future<void> syncSlots({
    required List<NeutralReminderSlot> slots,
    required String localeCode,
  }) async {}

  @override
  Future<void> updateLocale(String localeCode) async {}

  @override
  Future<void> cancelAll() async {}

  @override
  void dispose() {}
}

/// Deterministic in-memory [ReminderService] for unit and widget tests.
final class MemoryReminderService implements ReminderService {
  MemoryReminderService({
    this.isSupported = true,
    this.permissionResult = ReminderPermissionStatus.granted,
  });

  @override
  final bool isSupported;

  ReminderPermissionStatus permissionResult;
  List<NeutralReminderSlot> lastSlots = const <NeutralReminderSlot>[];
  String lastLocale = 'en';
  int syncCount = 0;
  int localeUpdateCount = 0;
  int cancelCount = 0;
  int permissionRequestCount = 0;

  @override
  Future<ReminderPermissionStatus> requestPermission() async {
    permissionRequestCount += 1;
    return permissionResult;
  }

  @override
  Future<void> syncSlots({
    required List<NeutralReminderSlot> slots,
    required String localeCode,
  }) async {
    lastSlots = List<NeutralReminderSlot>.unmodifiable(slots);
    lastLocale = localeCode;
    syncCount += 1;
  }

  @override
  Future<void> updateLocale(String localeCode) async {
    lastLocale = localeCode;
    localeUpdateCount += 1;
  }

  @override
  Future<void> cancelAll() async {
    lastSlots = const <NeutralReminderSlot>[];
    cancelCount += 1;
  }

  @override
  void dispose() {}
}
