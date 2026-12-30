// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:periodiq/domain/vault/vault_models.dart';

/// Injectable time source for deterministic lock-timeout testing.
typedef Clock = DateTime Function();

/// Injectable monotonic elapsed-duration source (e.g. `elapsedRealtime` or
/// `GetTickCount64` from platform layer, or [Stopwatch.elapsed] in pure Dart).
typedef MonotonicClock = Duration Function();

/// Pure-Dart state machine governing cold-launch lock and 300-second background
/// auto-lock (`V4-D03`, `CRV-004`).
///
/// Uses a monotonic [Stopwatch] by default (never fooled by wall-clock
/// rollback), fails closed on negative elapsed duration, and optionally fires
/// a proactive background [Timer] when [enableBackgroundTimer] is enabled.
final class VaultLockController {
  static const Duration backgroundLockTimeout = Duration(seconds: 300);

  final Clock _clock;
  final MonotonicClock _monotonicClock;
  final bool _useWallClock;
  final bool enableBackgroundTimer;
  final void Function()? onLockCallback;

  VaultState _state;
  bool _noPassphraseMode;
  DateTime? _pausedAt;
  Duration? _pausedMonotonic;
  Timer? _backgroundTimer;

  VaultLockController({
    Clock? clock,
    MonotonicClock? monotonicClock,
    this.onLockCallback,
    VaultState initialState = VaultState.locked,
    bool noPassphraseEnabled = false,
    this.enableBackgroundTimer = false,
  })  : _clock = clock ?? DateTime.now,
        _monotonicClock = monotonicClock ?? _defaultStopwatchElapsed(),
        // Preserve deterministic fake wall-clock behavior when a caller passes
        // `clock` without `monotonicClock`; still fail closed on rollback!
        _useWallClock = clock != null && monotonicClock == null,
        _state = initialState,
        _noPassphraseMode = noPassphraseEnabled;

  static MonotonicClock _defaultStopwatchElapsed() {
    final Stopwatch stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  VaultState get state => _state;

  bool get noPassphraseEnabled => _noPassphraseMode;

  DateTime? get pausedAt => _pausedAt;

  /// Marks the vault as unlocked and clears any pending background timestamp.
  void onUnlocked() {
    _cancelTimer();
    _state = VaultState.unlocked;
    _pausedAt = null;
    _pausedMonotonic = null;
  }

  /// Immediately locks an unlocked vault and notifies [onLockCallback].
  void lockNow() {
    _cancelTimer();
    _pausedAt = null;
    _pausedMonotonic = null;
    if (_state != VaultState.unlocked) {
      return;
    }
    _state = VaultState.locked;
    onLockCallback?.call();
  }

  /// Records when the app entered the background while unlocked.
  void onAppPaused() {
    if (_state != VaultState.unlocked) {
      return;
    }
    if (_pausedAt == null && _pausedMonotonic == null) {
      _pausedAt = _clock();
      _pausedMonotonic = _monotonicClock();
    }
    if (enableBackgroundTimer && !_noPassphraseMode && _backgroundTimer == null) {
      _backgroundTimer = Timer(backgroundLockTimeout, () {
        _backgroundTimer = null;
        if (_state == VaultState.unlocked && !_noPassphraseMode) {
          lockNow();
        }
      });
    }
  }

  /// Evaluates elapsed background time on resume and locks when
  /// [noPassphraseEnabled] is `false` and elapsed duration is negative (clock
  /// rollback — fail closed) or `>= 300s`.
  void onAppResumed() {
    _cancelTimer();
    final DateTime? pausedWall = _pausedAt;
    final Duration? pausedMono = _pausedMonotonic;
    _pausedAt = null;
    _pausedMonotonic = null;
    if (_state != VaultState.unlocked ||
        _noPassphraseMode ||
        (pausedWall == null && pausedMono == null)) {
      return;
    }
    final Duration elapsed = _useWallClock && pausedWall != null
        ? _clock().difference(pausedWall)
        : _monotonicClock() - (pausedMono ?? Duration.zero);
    if (elapsed < Duration.zero || elapsed >= backgroundLockTimeout) {
      lockNow();
    }
  }

  /// Updates whether no-passphrase viewing is enabled.
  void setNoPassphraseEnabled(bool enabled) {
    _noPassphraseMode = enabled;
    if (enabled) {
      _cancelTimer();
    }
  }

  /// Resets the controller in place to [VaultState.uninitialized] with
  /// no-passphrase mode disabled and any background pause timestamp cleared.
  /// Invokes [onLockCallback] if resetting from [VaultState.unlocked] so any
  /// in-memory DEK/database handles are released immediately.
  void resetToUninitialized() {
    _cancelTimer();
    final bool wasUnlocked = _state == VaultState.unlocked;
    _state = VaultState.uninitialized;
    _noPassphraseMode = false;
    _pausedAt = null;
    _pausedMonotonic = null;
    if (wasUnlocked) {
      onLockCallback?.call();
    }
  }

  /// Cancels any active proactive background timer.
  void dispose() {
    _cancelTimer();
  }

  void _cancelTimer() {
    final Timer? timer = _backgroundTimer;
    _backgroundTimer = null;
    timer?.cancel();
  }
}
