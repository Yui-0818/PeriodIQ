// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/sqlite_vault_repository.dart';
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
  int _lifecycleEpoch = 0;
  bool _bootstrappedOnce = false;
  bool _manualLockOccurred = false;

  /// Monotonic session epoch bumped on every lock/wipe/reset transition (`BRG-007`).
  int get lifecycleEpoch => _lifecycleEpoch;

  /// Whether cold-start [bootstrap] has completed at least once (`BRG-006`).
  bool get bootstrappedOnce => _bootstrappedOnce;

  VaultRepository get _vaultRepository => ref.read(vaultRepositoryProvider);
  LegacyMigrationRepository get _legacyRepository =>
      ref.read(legacyMigrationRepositoryProvider);
  VaultLockController get _lockController =>
      ref.read(vaultLockControllerProvider);

  @override
  VaultSessionState build() => const VaultSessionState();

  /// Resolves initial cold-start vault state before or at first paint.
  ///
  /// Hosted-key auto-unlock executes ONLY on the initial cold-start call
  /// (`!_bootstrappedOnce && !_manualLockOccurred`, `BRG-006`), never after an
  /// explicit manual lock within the same process.
  Future<void> bootstrap() async {
    final int epoch = _lifecycleEpoch;
    final bool allowHostedAutoUnlock =
        !_bootstrappedOnce && !_manualLockOccurred;
    try {
      final VaultStatusSnapshot status = await _vaultRepository.getStatus();
      if (!ref.mounted || epoch != _lifecycleEpoch) {
        return;
      }
      _bootstrappedOnce = true;

      if (status.state == VaultState.uninitialized) {
        List<LegacyUserCandidate> candidates = const <LegacyUserCandidate>[];
        try {
          candidates = await _legacyRepository.inspectLegacyCandidates();
        } catch (_) {
          candidates = const <LegacyUserCandidate>[];
        }
        if (!ref.mounted || epoch != _lifecycleEpoch) {
          return;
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

      if (status.state == VaultState.locked &&
          status.noPassphraseEnabled &&
          allowHostedAutoUnlock) {
        try {
          final VaultStatusSnapshot unlocked =
              await _vaultRepository.unlockWithHostedKey();
          if (!ref.mounted || epoch != _lifecycleEpoch) {
            await _vaultRepository.lock();
            _lockController.lockNow();
            return;
          }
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
          if (!ref.mounted || epoch != _lifecycleEpoch) {
            return;
          }
          // Fall back to passphrase unlock screen when escrowed key is missing/invalid.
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
      if (!ref.mounted || epoch != _lifecycleEpoch) {
        return;
      }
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
    final int epoch = _lifecycleEpoch;
    state = state.copyWith(busy: true, clearErrorCode: true);
    try {
      final profile = await _vaultRepository.initializeVault(
        nickname: nickname,
        passphrase: passphrase,
        typicalCycleDays: typicalCycleDays,
        selfRegularity: selfRegularity,
      );
      if (!ref.mounted || epoch != _lifecycleEpoch) {
        await _vaultRepository.lock();
        _lockController.lockNow();
        return false;
      }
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
      if (ref.mounted && epoch == _lifecycleEpoch) {
        state = state.copyWith(busy: false, errorCode: e.code);
      }
      return false;
    } catch (_) {
      if (ref.mounted && epoch == _lifecycleEpoch) {
        state = state.copyWith(
          busy: false,
          errorCode: DomainErrorCode.validationError,
        );
      }
      return false;
    }
  }

  /// Unlocks the local encrypted vault with [passphrase].
  ///
  /// Captures [_lifecycleEpoch] prior to awaiting PBKDF2/decryption; if
  /// [lockNow] or wipe bumps the epoch mid-flight, the unlock immediately
  /// aborts, closes the DB, and zeroes the DEK (`BRG-007`).
  Future<bool> unlock({required String passphrase}) async {
    final int epoch = _lifecycleEpoch;
    state = state.copyWith(busy: true, clearErrorCode: true);
    try {
      final VaultStatusSnapshot status = await _vaultRepository.unlock(
        passphrase: passphrase,
      );
      if (!ref.mounted || epoch != _lifecycleEpoch) {
        await _vaultRepository.lock();
        _lockController.lockNow();
        return false;
      }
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
      if (ref.mounted && epoch == _lifecycleEpoch) {
        state = state.copyWith(busy: false, errorCode: e.code);
      }
      return false;
    } catch (_) {
      if (ref.mounted && epoch == _lifecycleEpoch) {
        state = state.copyWith(
          busy: false,
          errorCode: DomainErrorCode.wrongPassphrase,
        );
      }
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
    // Synchronously flip state, clear RAM, stop PPG, and bump epoch BEFORE
    // awaiting repository lock (`BRG-007`).
    _lifecycleEpoch += 1;
    _manualLockOccurred = true;
    _safeStopPpg();
    ref.read(cycleDataProvider.notifier).clearInMemory();
    ref.read(navDestinationProvider.notifier).reset();
    state = state.copyWith(
      vaultState: VaultState.locked,
      clearNickname: true,
      lockedByAutoTimeout: false,
      busy: false,
      clearErrorCode: true,
    );
    try {
      await _vaultRepository.lock();
    } finally {
      _lockController.lockNow();
    }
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
      _lifecycleEpoch += 1;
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
      _lockController.setNoPassphraseEnabled(false);
      state = state.copyWith(busy: false, noPassphraseEnabled: false);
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
  ///
  /// Scrubs PPG BEFORE PBKDF2 verification and awaits share-cache/device-prefs/
  /// reminder cleanup before returning (`SEAM1-005`, `BRG-008`, `BRG-020`).
  Future<DomainErrorCode?> wipeAllData({
    required String currentPassphrase,
  }) async {
    state = state.copyWith(busy: true, clearErrorCode: true);
    _safeStopPpg();
    try {
      await _vaultRepository.wipeAllData(currentPassphrase: currentPassphrase);
      _lifecycleEpoch += 1;
      ref.read(cycleDataProvider.notifier).clearInMemory();
      _lockController.resetToUninitialized();
      ref.read(navDestinationProvider.notifier).reset();
      try {
        await _runIndependentWipeCleanup();
      } finally {
        _bootstrappedOnce = false;
        _manualLockOccurred = false;
        if (ref.mounted) {
          state = const VaultSessionState(
            bootstrapped: true,
            vaultState: VaultState.uninitialized,
          );
        }
      }
      return null;
    } on DomainError catch (e) {
      if (ref.mounted) {
        state = state.copyWith(busy: false, errorCode: e.code);
      }
      return e.code;
    } catch (_) {
      if (ref.mounted) {
        state = state.copyWith(busy: false);
      }
      rethrow;
    }
  }

  /// High-friction 5-point emergency wipe & reset strictly from the locked
  /// portal with mandatory `'WIPE VAULT'` confirmation token (`BRG-002`,
  /// `SEAM1-005`).
  Future<void> emergencyWipeWhenLocked({
    required String? confirmationToken,
  }) async {
    if (state.vaultState != VaultState.locked || state.isUnlocked) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Emergency wipe is only permitted while the vault is locked.',
        field: 'vault_state',
      );
    }
    if (confirmationToken == null ||
        confirmationToken.trim() !=
            SqliteVaultRepository.requiredEmergencyWipeToken) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Invalid emergency wipe confirmation token.',
        field: 'confirmation_token',
      );
    }

    _lifecycleEpoch += 1;
    state = state.copyWith(busy: true, clearErrorCode: true);
    _safeStopPpg();
    try {
      final VaultRepository repo = _vaultRepository;
      if (repo is SqliteVaultRepository) {
        await repo.emergencyWipeVaultWhenLocked(
          confirmationToken: confirmationToken,
          requireConfirmationToken: true,
        );
      } else {
        await repo.emergencyWipeVaultWhenLocked();
      }
      ref.read(cycleDataProvider.notifier).clearInMemory();
      _lockController.resetToUninitialized();
      ref.read(navDestinationProvider.notifier).reset();
      try {
        await _runIndependentWipeCleanup();
      } finally {
        _bootstrappedOnce = false;
        _manualLockOccurred = false;
        if (ref.mounted) {
          state = const VaultSessionState(
            bootstrapped: true,
            vaultState: VaultState.uninitialized,
          );
        }
      }
    } catch (_) {
      if (ref.mounted) {
        state = state.copyWith(busy: false);
      }
      rethrow;
    }
  }

  Future<void> _runIndependentWipeCleanup() async {
    Object? firstError;
    StackTrace? firstStackTrace;
    try {
      await ref.read(fileIoServiceProvider).clearShareCache();
    } catch (e, st) {
      firstError ??= e;
      firstStackTrace ??= st;
    }
    try {
      await ref.read(devicePrefsProvider.notifier).resetOnWipe();
    } catch (e, st) {
      firstError ??= e;
      firstStackTrace ??= st;
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }

  /// Migrates a legacy v3 account into v4 encrypted storage and unlocks it,
  /// returning the migration report and exact error code (`BRG-001`, `BRG-009`).
  Future<({
    LegacyMigrationReport? report,
    bool unlocked,
    DomainErrorCode? errorCode,
  })> migrateLegacyUserWithReport({
    required int userId,
    required String passphrase,
    required LegacyCleanupPolicy cleanupPolicy,
  }) async {
    if (state.vaultState != VaultState.legacyMigrationRequired) {
      const DomainErrorCode code = DomainErrorCode.validationError;
      throw const DomainError(
        code: code,
        message: 'Legacy migration is only allowed when migration is pending.',
        field: 'vault_state',
      );
    }

    final int epoch = _lifecycleEpoch;
    state = state.copyWith(busy: true, clearErrorCode: true);
    LegacyMigrationReport? report;
    bool migratedOnDisk = false;
    try {
      report = await _legacyRepository.migrateLegacyUser(
        userId: userId,
        passphrase: passphrase,
        cleanupPolicy: cleanupPolicy,
      );
      migratedOnDisk = true;
      if (!ref.mounted || epoch != _lifecycleEpoch) {
        return (
          report: report,
          unlocked: false,
          errorCode: DomainErrorCode.vaultLocked,
        );
      }

      final VaultStatusSnapshot status = await _vaultRepository.unlock(
        passphrase: passphrase,
      );
      if (!ref.mounted || epoch != _lifecycleEpoch) {
        await _vaultRepository.lock();
        _lockController.lockNow();
        return (
          report: report,
          unlocked: false,
          errorCode: DomainErrorCode.vaultLocked,
        );
      }
      _lockController.setNoPassphraseEnabled(status.noPassphraseEnabled);
      _lockController.onUnlocked();
      state = VaultSessionState(
        bootstrapped: true,
        vaultState: VaultState.unlocked,
        noPassphraseEnabled: status.noPassphraseEnabled,
        nickname: status.nickname,
        pendingCorruptionNotice: status.pendingCorruptionNotice,
      );
      return (report: report, unlocked: true, errorCode: null);
    } on DomainError catch (e) {
      if (ref.mounted && epoch == _lifecycleEpoch) {
        state = state.copyWith(
          vaultState: migratedOnDisk
              ? VaultState.locked
              : VaultState.legacyMigrationRequired,
          busy: false,
          errorCode: e.code,
        );
      }
      return (report: report, unlocked: false, errorCode: e.code);
    } catch (_) {
      const DomainErrorCode code = DomainErrorCode.legacyMigrationFailed;
      if (ref.mounted && epoch == _lifecycleEpoch) {
        state = state.copyWith(
          vaultState: migratedOnDisk
              ? VaultState.locked
              : VaultState.legacyMigrationRequired,
          busy: false,
          errorCode: code,
        );
      }
      return (report: report, unlocked: false, errorCode: code);
    }
  }

  /// Migrates a legacy v3 account into v4 encrypted storage and unlocks it.
  Future<bool> migrateLegacyUser({
    required int userId,
    required String passphrase,
    required LegacyCleanupPolicy cleanupPolicy,
  }) async {
    final res = await migrateLegacyUserWithReport(
      userId: userId,
      passphrase: passphrase,
      cleanupPolicy: cleanupPolicy,
    );
    return res.unlocked;
  }

  /// Exits legacy migration into fresh v4 vault setup without touching `app.db`.
  /// Restricted strictly to [VaultState.legacyMigrationRequired] (`BRG-001`).
  void skipLegacyMigrationToSetup() {
    if (state.vaultState != VaultState.legacyMigrationRequired) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Cannot skip legacy migration in current vault state.',
        field: 'vault_state',
      );
    }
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
