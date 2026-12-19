// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/platform/reminder/reminder_service.dart';
import 'package:periodiq/platform/window/window_controller.dart';

/// Windows desktop in-memory offline reminder scheduler (`V4-D13`).
///
/// Privacy & power guarantees:
/// - Keeps ONLY opaque [NeutralReminderSlot]s in process RAM (ZERO disk
///   plaintext files written anywhere).
/// - Arms a single wake-capped [Timer] (max 1 hour per hop to absorb wall-clock
///   drift) AND subscribes to [WindowController.systemResumes] (`WM_POWERBROADCAST`
///   `PBT_APMRESUMEAUTOMATIC`, Patch #2) so waking from sleep/hibernate
///   immediately evaluates and fires due neutral notifications.
final class WindowsReminderService implements ReminderService {
  WindowsReminderService({
    required WindowController windowController,
    DateTime Function()? clock,
  }) : this._raw(
          windowController: windowController,
          clock: clock ?? DateTime.now,
        );

  WindowsReminderService._raw({
    required this._windowController,
    required this._clock,
  }) {
    _resumeSubscription = _windowController.systemResumes.listen((_) {
      recomputeAndDispatch();
    });
  }

  static const Duration _maxSingleTimerSpan = Duration(hours: 1);
  static const Duration _dueGraceWindow = Duration(hours: 12);

  final WindowController _windowController;
  final DateTime Function() _clock;
  final List<NeutralReminderSlot> _pendingSlots = <NeutralReminderSlot>[];

  StreamSubscription<void>? _resumeSubscription;
  Timer? _nextTimer;
  String _localeCode = 'en';
  bool _disposed = false;

  @override
  bool get isSupported => _windowController.supportsTray;

  /// Snapshot of currently armed in-memory neutral slots (for inspection/tests).
  List<NeutralReminderSlot> get pendingSlots =>
      List<NeutralReminderSlot>.unmodifiable(_pendingSlots);

  @override
  Future<ReminderPermissionStatus> requestPermission() async =>
      ReminderPermissionStatus.notRequired;

  @override
  Future<void> syncSlots({
    required List<NeutralReminderSlot> slots,
    required String localeCode,
  }) async {
    if (_disposed) {
      return;
    }
    _localeCode = localeCode;
    final int nowMs = _clock().millisecondsSinceEpoch;
    _pendingSlots
      ..clear()
      ..addAll(
        slots.where((NeutralReminderSlot s) => s.triggerEpochMillis > nowMs),
      )
      ..sort(
        (NeutralReminderSlot a, NeutralReminderSlot b) =>
            a.triggerEpochMillis.compareTo(b.triggerEpochMillis),
      );
    _armNextTimer();
  }

  @override
  Future<void> updateLocale(String localeCode) async {
    if (_disposed) {
      return;
    }
    _localeCode = localeCode;
  }

  @override
  Future<void> cancelAll() async {
    _nextTimer?.cancel();
    _nextTimer = null;
    _pendingSlots.clear();
  }

  /// Re-evaluates all armed slots against wall-clock time, dispatching due
  /// neutral notifications and discarding stale slots beyond [_dueGraceWindow].
  void recomputeAndDispatch() {
    if (_disposed) {
      return;
    }
    _nextTimer?.cancel();
    _nextTimer = null;
    if (_pendingSlots.isEmpty) {
      return;
    }

    final int nowMs = _clock().millisecondsSinceEpoch;
    final int graceCutoffMs = nowMs - _dueGraceWindow.inMilliseconds;
    final List<NeutralReminderSlot> remaining = <NeutralReminderSlot>[];

    for (final NeutralReminderSlot slot in _pendingSlots) {
      if (slot.triggerEpochMillis <= nowMs) {
        if (slot.triggerEpochMillis >= graceCutoffMs) {
          final NeutralReminderCopy copy =
              NeutralReminderCopy.forLocale(_localeCode, slot.kind);
          unawaited(
            _windowController.showNotification(
              title: copy.title,
              body: copy.body,
            ),
          );
        }
      } else {
        remaining.add(slot);
      }
    }

    _pendingSlots
      ..clear()
      ..addAll(remaining);
    _armNextTimer();
  }

  void _armNextTimer() {
    _nextTimer?.cancel();
    _nextTimer = null;
    if (_disposed || _pendingSlots.isEmpty) {
      return;
    }
    final int nowMs = _clock().millisecondsSinceEpoch;
    final int deltaMs = _pendingSlots.first.triggerEpochMillis - nowMs;
    if (deltaMs <= 0) {
      recomputeAndDispatch();
      return;
    }
    final Duration delay = deltaMs > _maxSingleTimerSpan.inMilliseconds
        ? _maxSingleTimerSpan
        : Duration(milliseconds: deltaMs);
    _nextTimer = Timer(delay, recomputeAndDispatch);
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _nextTimer?.cancel();
    _nextTimer = null;
    _pendingSlots.clear();
    unawaited(_resumeSubscription?.cancel());
    _resumeSubscription = null;
  }
}
