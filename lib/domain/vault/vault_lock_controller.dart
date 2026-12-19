// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/domain/vault/vault_models.dart';

/// Injectable time source for deterministic lock-timeout testing.
typedef Clock = DateTime Function();

/// Pure-Dart state machine governing cold-launch lock and 300-second background
/// auto-lock (`V4-D03`).
final class VaultLockController {
  static const Duration backgroundLockTimeout = Duration(seconds: 300);

  final Clock _clock;
  final void Function()? onLockCallback;

  VaultState _state;
  bool _noPassphraseMode;
  DateTime? _pausedAt;

  VaultLockController({
    Clock? clock,
    this.onLockCallback,
    VaultState initialState = VaultState.locked,
    bool noPassphraseEnabled = false,
  })  : _clock = clock ?? DateTime.now,
        _state = initialState,
        _noPassphraseMode = noPassphraseEnabled;

  VaultState get state => _state;

  bool get noPassphraseEnabled => _noPassphraseMode;

  DateTime? get pausedAt => _pausedAt;

  /// Marks the vault as unlocked and clears any pending background timestamp.
  void onUnlocked() {
    _state = VaultState.unlocked;
    _pausedAt = null;
  }

  /// Immediately locks an unlocked vault and notifies [onLockCallback].
  void lockNow() {
    _pausedAt = null;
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
    _pausedAt ??= _clock();
  }

  /// Evaluates elapsed background time on resume and locks when
  /// [noPassphraseEnabled] is `false` and elapsed duration `>= 300s`.
  void onAppResumed() {
    final paused = _pausedAt;
    _pausedAt = null;
    if (_state != VaultState.unlocked ||
        _noPassphraseMode ||
        paused == null) {
      return;
    }
    final elapsed = _clock().difference(paused);
    if (elapsed >= backgroundLockTimeout) {
      lockNow();
    }
  }

  /// Updates whether no-passphrase viewing is enabled.
  void setNoPassphraseEnabled(bool enabled) {
    _noPassphraseMode = enabled;
  }

  /// Resets the controller in place to [VaultState.uninitialized] with
  /// no-passphrase mode disabled and any background pause timestamp cleared.
  void resetToUninitialized() {
    _state = VaultState.uninitialized;
    _noPassphraseMode = false;
    _pausedAt = null;
  }
}
