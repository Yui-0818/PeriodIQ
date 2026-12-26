// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/repositories/repositories.dart';
import '../../domain/vault/vault_lock_controller.dart';
import '../../domain/vault/vault_models.dart';
import '../kernel_providers.dart';

/// Top-level navigation destinations inside the unlocked astronomical shell.
enum NavDestination {
  today,
  calendar,
  memory,
  insights,
  you,
  journal,
}

/// Manages active shell destination and remembers the last dock tab for
/// returning from [NavDestination.journal].
class NavDestinationNotifier extends Notifier<NavDestination> {
  NavDestination _lastDock = NavDestination.today;

  /// Most recent primary dock tab visited before opening [NavDestination.journal].
  NavDestination get lastDock => _lastDock;

  @override
  NavDestination build() => NavDestination.today;

  void select(NavDestination destination) {
    if (destination != NavDestination.journal) {
      _lastDock = destination;
    }
    state = destination;
  }

  void openJournal() {
    if (state != NavDestination.journal) {
      _lastDock = state;
    }
    state = NavDestination.journal;
  }

  void backFromJournal() {
    state = _lastDock;
  }

  void reset() {
    _lastDock = NavDestination.today;
    state = NavDestination.today;
  }
}

/// Immutable projection of the encrypted vault lifecycle state.
final class VaultSessionState {
  const VaultSessionState({
    this.bootstrapped = false,
    this.vaultState = VaultState.locked,
    this.noPassphraseEnabled = false,
    this.nickname,
    this.pendingCorruptionNotice,
    this.legacyCandidates = const <LegacyUserCandidate>[],
    this.lockedByAutoTimeout = false,
    this.busy = false,
    this.errorCode,
  });

  final bool bootstrapped;
  final VaultState vaultState;
  final bool noPassphraseEnabled;
  final String? nickname;
  final String? pendingCorruptionNotice;
  final List<LegacyUserCandidate> legacyCandidates;
  final bool lockedByAutoTimeout;
  final bool busy;
  final DomainErrorCode? errorCode;

  bool get isUnlocked => vaultState == VaultState.unlocked;

  VaultSessionState copyWith({
    bool? bootstrapped,
    VaultState? vaultState,
    bool? noPassphraseEnabled,
    String? nickname,
    bool clearNickname = false,
    String? pendingCorruptionNotice,
    bool clearPendingCorruptionNotice = false,
    List<LegacyUserCandidate>? legacyCandidates,
    bool? lockedByAutoTimeout,
    bool? busy,
    DomainErrorCode? errorCode,
    bool clearErrorCode = false,
  }) {
    return VaultSessionState(
      bootstrapped: bootstrapped ?? this.bootstrapped,
      vaultState: vaultState ?? this.vaultState,
      noPassphraseEnabled: noPassphraseEnabled ?? this.noPassphraseEnabled,
      nickname: clearNickname ? null : (nickname ?? this.nickname),
      pendingCorruptionNotice: clearPendingCorruptionNotice
          ? null
          : (pendingCorruptionNotice ?? this.pendingCorruptionNotice),
      legacyCandidates: legacyCandidates ?? this.legacyCandidates,
      lockedByAutoTimeout: lockedByAutoTimeout ?? this.lockedByAutoTimeout,
      busy: busy ?? this.busy,
      errorCode: clearErrorCode ? null : (errorCode ?? this.errorCode),
    );
  }
}

/// Coordinates cold-start vault bootstrap, unlock, 300s background lock,
/// v3 legacy migration, no-passphrase escrow, and wipe/reset flows.
class VaultSessionNotifier extends Notifier<VaultSessionState> {
  VaultRepository get _vaultRepository => ref.read(vaultRepositoryProvider);
  LegacyMigrationRepository get _legacyRepository =>
      ref.read(legacyMigrationRepositoryProvider);
  VaultLockController get _lockController =>
      ref.read(vaultLockControllerProvider);

  @override
  VaultSessionState build() => const VaultSessionState();

  /// Resolves initial cold-start vault state before or at first paint.
  Future<void> bootstrap() async {
    try {
      final VaultStatusSnapshot status = await _vaultRepository.getStatus();
      if (status.state == VaultState.uninitialized) {
        List<LegacyUserCandidate> candidates = const <LegacyUserCandidate>[];
        try {
          candidates = await _legacyRepository.inspectLegacyCandidates();
        } catch (_) {
          candidates = const <LegacyUserCandidate>[];
        }
        if (candidates.isNotEmpty) {
          _lockController.resetToUninitialized();
          state = VaultSessionState(
            bootstrapped: true,
            vaultState: VaultState.legacyMigrationRequired,
            legacyCandidates: List<LegacyUserCandidate>.unmodifiable(candidates),
          );
          return;
        }
        _lockController.resetToUninitialized();
        state = const VaultSessionState(
          bootstrapped: true,
          vaultState: VaultState.uninitialized,
        );
        return;
      }

      if (status.state == VaultState.locked && status.noPassphraseEnabled) {
        try {
          final VaultStatusSnapshot unlocked =
              await _vaultRepository.unlockWithHostedKey();
          _lockController.setNoPassphraseEnabled(unlocked.noPassphraseEnabled);
          _lockController.onUnlocked();
          state = VaultSessionState(
            bootstrapped: true,
            vaultState: VaultState.unlocked,
            noPassphraseEnabled: unlocked.noPassphraseEnabled,
            nickname: unlocked.nickname,
            pendingCorruptionNotice: unlocked.pendingCorruptionNotice,
          );
          return;
        } catch (_) {
          // Fall back to passphrase unlock screen when escrowed key is missing.
        }
      }

      if (status.state == VaultState.unlocked) {
        _lockController.setNoPassphraseEnabled(status.noPassphraseEnabled);
        _lockController.onUnlocked();
      } else {
        _lockController.setNoPassphraseEnabled(status.noPassphraseEnabled);
      }

      state = VaultSessionState(
        bootstrapped: true,
        vaultState: status.state,
        noPassphraseEnabled: status.noPassphraseEnabled,
        nickname: status.nickname,
        pendingCorruptionNotice: status.pendingCorruptionNotice,
      );
    } catch (_) {
      state = const VaultSessionState(
        bootstrapped: true,
        vaultState: VaultState.locked,
      );
    }
  }

  /// Creates the initial single-user encrypted vault and unlocks immediately.
  Future<bool> setupVault({
    required String nickname,
    required String passphrase,
    double? typicalCycleDays,
    String? selfRegularity,
  }) async {
    state = state.copyWith(busy: true, clearErrorCode: true);
    try {
      final profile = await _vaultRepository.initializeVault(
        nickname: nickname,
        passphrase: passphrase,
        typicalCycleDays: typicalCycleDays,
        selfRegularity: selfRegularity,
      );
      _lockController.setNoPassphraseEnabled(false);
      _lockController.onUnlocked();
      state = VaultSessionState(
        bootstrapped: true,
        vaultState: VaultState.unlocked,
        noPassphraseEnabled: false,
        nickname: profile.nickname,
      );
      return true;
    } on DomainError catch (e) {
      state = state.copyWith(busy: false, errorCode: e.code);
      return false;
    } catch (_) {
      state = state.copyWith(
        busy: false,
        errorCode: DomainErrorCode.validationError,
      );
      return false;
    }
  }

  /// Unlocks the local encrypted vault with [passphrase].
  Future<bool> unlock({required String passphrase}) async {
    state = state.copyWith(busy: true, clearErrorCode: true);
    try {
      final VaultStatusSnapshot status = await _vaultRepository.unlock(
        passphrase: passphrase,
      );
      _lockController.setNoPassphraseEnabled(status.noPassphraseEnabled);
      _lockController.onUnlocked();
      state = VaultSessionState(
        bootstrapped: true,
        vaultState: VaultState.unlocked,
        noPassphraseEnabled: status.noPassphraseEnabled,
        nickname: status.nickname,
        pendingCorruptionNotice: status.pendingCorruptionNotice,
      );
      return true;
    } on DomainError catch (e) {
      state = state.copyWith(busy: false, errorCode: e.code);
      return false;
    } catch (_) {
      state = state.copyWith(
        busy: false,
        errorCode: DomainErrorCode.wrongPassphrase,
      );
      return false;
    }
  }

  /// Immediately locks the vault, scrubs in-memory DEK and health data, and
  /// resets nav state.
  void _safeStopPpg() {
    try {
      final ppg = ref.read(ppgCaptureServiceProvider);
      if (ppg.isAvailable) {
        unawaited(ppg.stopCapture());
      }
    } catch (_) {
      // Tolerate uninitialized ServicesBinding in pure-Dart unit tests.
    }
  }

  Future<void> lockNow() async {
    _safeStopPpg();
    ref.read(cycleDataProvider.notifier).clearInMemory();
    await _vaultRepository.lock();
    _lockController.lockNow();
    ref.read(navDestinationProvider.notifier).reset();
    state = state.copyWith(
      vaultState: VaultState.locked,
      clearNickname: true,
      lockedByAutoTimeout: false,
      busy: false,
      clearErrorCode: true,
    );
  }

  /// Forwards app background entry to [VaultLockController].
  void onAppPaused() {
    _lockController.onAppPaused();
  }

  /// Evaluates 300-second background lock timeout when the app resumes.
  void onAppResumed() {
    _lockController.onAppResumed();
    if (state.vaultState == VaultState.unlocked &&
        _lockController.state == VaultState.locked) {
      _safeStopPpg();
      ref.read(cycleDataProvider.notifier).clearInMemory();
      ref.read(navDestinationProvider.notifier).reset();
      state = state.copyWith(
        vaultState: VaultState.locked,
        clearNickname: true,
        lockedByAutoTimeout: true,
        busy: false,
        clearErrorCode: true,
      );
    }
  }

  /// Acknowledges and clears the quarantine recovery notice.
  Future<void> acknowledgeCorruptionNotice() async {
    await _vaultRepository.acknowledgeCorruptionNotice();
    state = state.copyWith(clearPendingCorruptionNotice: true);
  }

  /// Re-wraps the active DEK under [newPassphrase] after verifying
  /// [currentPassphrase].
  Future<DomainErrorCode?> changePassphrase({
    required String currentPassphrase,
    required String newPassphrase,
  }) async {
    state = state.copyWith(busy: true, clearErrorCode: true);
    try {
      await _vaultRepository.changePassphrase(
        currentPassphrase: currentPassphrase,
        newPassphrase: newPassphrase,
      );
      state = state.copyWith(busy: false);
      return null;
    } on DomainError catch (e) {
      state = state.copyWith(busy: false, errorCode: e.code);
      return e.code;
    } catch (_) {
      state = state.copyWith(
        busy: false,
        errorCode: DomainErrorCode.wrongPassphrase,
      );
      return DomainErrorCode.wrongPassphrase;
    }
  }

  /// Escrows the vault DEK into OS secure storage after dual-step risk
  /// acknowledgement and current passphrase verification.
  Future<DomainErrorCode?> enableNoPassphraseView({
    required String currentPassphrase,
    required NoPassphraseRiskAck riskAck,
  }) async {
    state = state.copyWith(busy: true, clearErrorCode: true);
    try {
      await _vaultRepository.enableNoPassphraseView(
        currentPassphrase: currentPassphrase,
        riskAck: riskAck,
      );
      _lockController.setNoPassphraseEnabled(true);
      state = state.copyWith(
        busy: false,
        noPassphraseEnabled: true,
      );
      return null;
    } on DomainError catch (e) {
      state = state.copyWith(busy: false, errorCode: e.code);
      return e.code;
    } catch (_) {
      state = state.copyWith(
        busy: false,
        errorCode: DomainErrorCode.wrongPassphrase,
      );
      return DomainErrorCode.wrongPassphrase;
    }
  }

  /// Immediately destroys the escrowed DEK copy and restores passphrase lock.
  Future<void> disableNoPassphraseView() async {
    state = state.copyWith(busy: true, clearErrorCode: true);
    try {
      await _vaultRepository.disableNoPassphraseView();
      _lockController.setNoPassphraseEnabled(false);
      state = state.copyWith(
        busy: false,
        noPassphraseEnabled: false,
      );
    } catch (_) {
      state = state.copyWith(busy: false);
    }
  }

  /// Passphrase-verified 5-point wipe from inside the unlocked vault.
  Future<DomainErrorCode?> wipeAllData({
    required String currentPassphrase,
  }) async {
    state = state.copyWith(busy: true, clearErrorCode: true);
    try {
      await _vaultRepository.wipeAllData(currentPassphrase: currentPassphrase);
      _safeStopPpg();
      unawaited(ref.read(fileIoServiceProvider).clearShareCache());
      unawaited(ref.read(devicePrefsProvider.notifier).resetOnWipe());
      ref.read(cycleDataProvider.notifier).clearInMemory();
      _lockController.resetToUninitialized();
      ref.read(navDestinationProvider.notifier).reset();
      state = const VaultSessionState(
        bootstrapped: true,
        vaultState: VaultState.uninitialized,
      );
      return null;
    } on DomainError catch (e) {
      state = state.copyWith(busy: false, errorCode: e.code);
      return e.code;
    } catch (_) {
      state = state.copyWith(
        busy: false,
        errorCode: DomainErrorCode.wrongPassphrase,
      );
      return DomainErrorCode.wrongPassphrase;
    }
  }

  /// High-friction 5-point emergency wipe & reset from the locked portal.
  Future<void> emergencyWipeWhenLocked() async {
    state = state.copyWith(busy: true, clearErrorCode: true);
    try {
      await _vaultRepository.emergencyWipeVaultWhenLocked();
      _safeStopPpg();
      unawaited(ref.read(fileIoServiceProvider).clearShareCache());
      unawaited(ref.read(devicePrefsProvider.notifier).resetOnWipe());
      ref.read(cycleDataProvider.notifier).clearInMemory();
      _lockController.resetToUninitialized();
      ref.read(navDestinationProvider.notifier).reset();
      state = const VaultSessionState(
        bootstrapped: true,
        vaultState: VaultState.uninitialized,
      );
    } catch (_) {
      state = state.copyWith(busy: false);
    }
  }

  /// Migrates a legacy v3 account into v4 encrypted storage and unlocks it.
  Future<bool> migrateLegacyUser({
    required int userId,
    required String passphrase,
    required LegacyCleanupPolicy cleanupPolicy,
  }) async {
    state = state.copyWith(busy: true, clearErrorCode: true);
    try {
      await _legacyRepository.migrateLegacyUser(
        userId: userId,
        passphrase: passphrase,
        cleanupPolicy: cleanupPolicy,
      );
      final VaultStatusSnapshot status = await _vaultRepository.unlock(
        passphrase: passphrase,
      );
      _lockController.setNoPassphraseEnabled(status.noPassphraseEnabled);
      _lockController.onUnlocked();
      state = VaultSessionState(
        bootstrapped: true,
        vaultState: VaultState.unlocked,
        noPassphraseEnabled: status.noPassphraseEnabled,
        nickname: status.nickname,
        pendingCorruptionNotice: status.pendingCorruptionNotice,
      );
      return true;
    } on DomainError catch (e) {
      state = state.copyWith(busy: false, errorCode: e.code);
      return false;
    } catch (_) {
      state = state.copyWith(
        busy: false,
        errorCode: DomainErrorCode.legacyMigrationFailed,
      );
      return false;
    }
  }

  /// Exits legacy migration into fresh v4 vault setup without touching `app.db`.
  void skipLegacyMigrationToSetup() {
    state = const VaultSessionState(
      bootstrapped: true,
      vaultState: VaultState.uninitialized,
    );
  }

  /// Updates the displayed nickname when profile metadata changes while
  /// unlocked.
  void syncNickname(String nickname) {
    if (state.isUnlocked && state.nickname != nickname) {
      state = state.copyWith(nickname: nickname);
    }
  }

  /// Clears any transient inline error indicator.
  void clearError() {
    if (state.errorCode != null) {
      state = state.copyWith(clearErrorCode: true);
    }
  }
}
