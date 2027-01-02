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
import '../../platform/file_io/file_io_service.dart';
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
  int _activeLifecycleOps = 0;
  Future<void> _lifecycleTail = Future<void>.value();
  Future<void>? _inFlightBootstrap;

  /// Monotonic session epoch bumped on every lock/wipe/reset transition (`BRG-007`).
  int get lifecycleEpoch => _lifecycleEpoch;

  /// Whether cold-start [bootstrap] has completed at least once (`BRG-006`).
  bool get bootstrappedOnce => _bootstrappedOnce;

  VaultRepository get _vaultRepository => ref.read(vaultRepositoryProvider);
  LegacyMigrationRepository get _legacyRepository =>
      ref.read(legacyMigrationRepositoryProvider);
  VaultLockController get _lockController =>
      ref.read(vaultLockControllerProvider);

  /// Serializes vault envelope and lifecycle mutators (`BRG-003`, `BRG-004`).
  ///
  /// Assigns `_lifecycleTail` and bumps `_activeLifecycleOps` BEFORE running
  /// the synchronous prefix so any re-entrant listener triggered by
  /// `state = ...` queues strictly behind the active slot. Starts
  /// synchronously when idle so `busy: true` and `_lifecycleEpoch` capture
  /// happen immediately before the first `await`. [lockNow] and
  /// [onAppResumed] intentionally stay synchronous in bumping
  /// [_lifecycleEpoch] and scrubbing RAM so lock finality is never delayed.
  Future<T> _runLifecycleSerialized<T>(Future<T> Function() action) {
    final Completer<T> completer = Completer<T>();
    final Completer<void> slotDone = Completer<void>();
    final bool idle = _activeLifecycleOps == 0;
    final Future<void> prevTail = _lifecycleTail;
    _lifecycleTail = slotDone.future;
    _activeLifecycleOps += 1;

    Future<void> execute() async {
      try {
        final T result = await action();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        _activeLifecycleOps -= 1;
        slotDone.complete();
      }
    }

    if (idle) {
      unawaited(execute());
    } else {
      unawaited(prevTail.then((_) => execute()));
    }
    return completer.future;
  }

  @override
  VaultSessionState build() => const VaultSessionState();

  /// Resolves initial cold-start vault state before or at first paint.
  ///
  /// Coalesces concurrent calls, marks `busy: true` synchronously so mid-boot
  /// `vault.lock` / tray lock cancels post-boot auto-unlock (`BRG-004`), and
  /// executes hosted-key auto-unlock ONLY on the initial cold-start call
  /// (`!_bootstrappedOnce && !_manualLockOccurred`, `BRG-006`).
  Future<void> bootstrap() {
    final Future<void>? existing = _inFlightBootstrap;
    if (existing != null) {
      return existing;
    }
    final int epoch = _lifecycleEpoch;
    final bool allowHostedAutoUnlock =
        !_bootstrappedOnce && !_manualLockOccurred;
    state = state.copyWith(busy: true, clearErrorCode: true);
    final Future<void> run = _runLifecycleSerialized<void>(() async {
      try {
        await _bootstrapImpl(
          epoch: epoch,
          allowHostedAutoUnlock: allowHostedAutoUnlock,
        );
      } finally {
        _inFlightBootstrap = null;
      }
    });
    _inFlightBootstrap = run;
    return run;
  }

  Future<void> _bootstrapImpl({
    required int epoch,
    required bool allowHostedAutoUnlock,
  }) async {
    if (!ref.mounted || epoch != _lifecycleEpoch) {
      return;
    }
    final VaultRepository vaultRepo = _vaultRepository;
    final LegacyMigrationRepository legacyRepo = _legacyRepository;
    final VaultLockController lockController = _lockController;
    try {
      final VaultStatusSnapshot status = await vaultRepo.getStatus();
      if (!ref.mounted || epoch != _lifecycleEpoch) {
        return;
      }
      _bootstrappedOnce = true;

      if (status.state == VaultState.uninitialized) {
        List<LegacyUserCandidate> candidates = const <LegacyUserCandidate>[];
        try {
          candidates = await legacyRepo.inspectLegacyCandidates();
        } catch (_) {
          candidates = const <LegacyUserCandidate>[];
        }
        if (!ref.mounted || epoch != _lifecycleEpoch) {
          return;
        }
        if (candidates.isNotEmpty) {
          lockController.resetToUninitialized();
          state = VaultSessionState(
            bootstrapped: true,
            vaultState: VaultState.legacyMigrationRequired,
            legacyCandidates: List<LegacyUserCandidate>.unmodifiable(candidates),
          );
          return;
        }
        lockController.resetToUninitialized();
        state = const VaultSessionState(
          bootstrapped: true,
          vaultState: VaultState.uninitialized,
        );
        return;
      }

      if (status.state == VaultState.locked &&
          status.noPassphraseEnabled &&
          allowHostedAutoUnlock &&
          !_manualLockOccurred) {
        try {
          final VaultStatusSnapshot unlocked =
              await vaultRepo.unlockWithHostedKey();
          if (!ref.mounted || epoch != _lifecycleEpoch) {
            await vaultRepo.lock();
            lockController.lockNow();
            return;
          }
          lockController.setNoPassphraseEnabled(unlocked.noPassphraseEnabled);
          lockController.onUnlocked();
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
        lockController.setNoPassphraseEnabled(status.noPassphraseEnabled);
        lockController.onUnlocked();
      } else {
        lockController.setNoPassphraseEnabled(status.noPassphraseEnabled);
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
  }) =>
      _runLifecycleSerialized<bool>(() async {
        final int epoch = _lifecycleEpoch;
        if (!ref.mounted) {
          return false;
        }
        final VaultRepository vaultRepo = _vaultRepository;
        final VaultLockController lockController = _lockController;
        state = state.copyWith(busy: true, clearErrorCode: true);
        try {
          final profile = await vaultRepo.initializeVault(
            nickname: nickname,
            passphrase: passphrase,
            typicalCycleDays: typicalCycleDays,
            selfRegularity: selfRegularity,
          );
          if (!ref.mounted || epoch != _lifecycleEpoch) {
            await vaultRepo.lock();
            try {
              final VaultStatusSnapshot status = await vaultRepo.getStatus();
              if (status.state != VaultState.uninitialized) {
                lockController.lockNow();
                if (ref.mounted) {
                  state = const VaultSessionState(
                    bootstrapped: true,
                    vaultState: VaultState.locked,
                  );
                }
              } else {
                lockController.resetToUninitialized();
                if (ref.mounted) {
                  state = const VaultSessionState(
                    bootstrapped: true,
                    vaultState: VaultState.uninitialized,
                  );
                }
              }
            } catch (_) {
              lockController.lockNow();
            }
            return false;
          }
          lockController.setNoPassphraseEnabled(false);
          lockController.onUnlocked();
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
      });

  /// Unlocks the local encrypted vault with [passphrase].
  ///
  /// Captures [_lifecycleEpoch] prior to awaiting PBKDF2/decryption; if
  /// [lockNow] or wipe bumps the epoch mid-flight, the unlock immediately
  /// aborts, closes the DB, and zeroes the DEK (`BRG-007`).
  Future<bool> unlock({required String passphrase}) =>
      _runLifecycleSerialized<bool>(() async {
        final int epoch = _lifecycleEpoch;
        if (!ref.mounted) {
          return false;
        }
        final VaultRepository vaultRepo = _vaultRepository;
        final VaultLockController lockController = _lockController;
        state = state.copyWith(busy: true, clearErrorCode: true);
        try {
          final VaultStatusSnapshot status = await vaultRepo.unlock(
            passphrase: passphrase,
          );
          if (!ref.mounted || epoch != _lifecycleEpoch) {
            await vaultRepo.lock();
            lockController.lockNow();
            return false;
          }
          lockController.setNoPassphraseEnabled(status.noPassphraseEnabled);
          lockController.onUnlocked();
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
      });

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
    // Preserve `uninitialized` / `legacyMigrationRequired` so aborting setup
    // or migration never traps the FSM in `VaultState.locked` (`BRG-012`).
    _lifecycleEpoch += 1;
    _manualLockOccurred = true;
    final VaultRepository vaultRepo = _vaultRepository;
    final VaultLockController lockController = _lockController;
    _safeStopPpg();
    ref.read(cycleDataProvider.notifier).clearInMemory();
    ref.read(navDestinationProvider.notifier).reset();
    final VaultState prevState = state.vaultState;
    final bool hasVaultState =
        prevState == VaultState.unlocked || prevState == VaultState.locked;
    final VaultState nextState = hasVaultState ? VaultState.locked : prevState;
    state = state.copyWith(
      vaultState: nextState,
      clearNickname: true,
      lockedByAutoTimeout: false,
      busy: false,
      clearErrorCode: true,
    );
    try {
      await vaultRepo.lock();
    } finally {
      if (hasVaultState) {
        lockController.lockNow();
      } else {
        lockController.resetToUninitialized();
      }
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
    if (ref.mounted) {
      state = state.copyWith(clearPendingCorruptionNotice: true);
    }
  }

  /// Re-wraps the active DEK under [newPassphrase] after verifying
  /// [currentPassphrase].
  Future<DomainErrorCode?> changePassphrase({
    required String currentPassphrase,
    required String newPassphrase,
  }) =>
      _runLifecycleSerialized<DomainErrorCode?>(() async {
        final int epoch = _lifecycleEpoch;
        if (!ref.mounted || !state.isUnlocked) {
          return DomainErrorCode.vaultLocked;
        }
        final VaultRepository vaultRepo = _vaultRepository;
        final VaultLockController lockController = _lockController;
        state = state.copyWith(busy: true, clearErrorCode: true);
        try {
          await vaultRepo.changePassphrase(
            currentPassphrase: currentPassphrase,
            newPassphrase: newPassphrase,
          );
          if (!ref.mounted || epoch != _lifecycleEpoch) {
            return DomainErrorCode.vaultLocked;
          }
          lockController.setNoPassphraseEnabled(false);
          state = state.copyWith(busy: false, noPassphraseEnabled: false);
          return null;
        } on DomainError catch (e) {
          if (ref.mounted && epoch == _lifecycleEpoch) {
            state = state.copyWith(busy: false, errorCode: e.code);
          }
          return e.code;
        } catch (_) {
          if (ref.mounted && epoch == _lifecycleEpoch) {
            state = state.copyWith(
              busy: false,
              errorCode: DomainErrorCode.validationError,
            );
          }
          return DomainErrorCode.validationError;
        }
      });

  /// Escrows the vault DEK into OS secure storage after dual-step risk
  /// acknowledgement and current passphrase verification.
  ///
  /// Rolls back newly written escrow if lock or disposal interrupts PBKDF2
  /// (`BRG-003`), preventing silent no-passphrase auto-unlock on next boot.
  Future<DomainErrorCode?> enableNoPassphraseView({
    required String currentPassphrase,
    required NoPassphraseRiskAck riskAck,
  }) =>
      _runLifecycleSerialized<DomainErrorCode?>(() async {
        final int epoch = _lifecycleEpoch;
        if (!ref.mounted || !state.isUnlocked) {
          return DomainErrorCode.vaultLocked;
        }
        final VaultRepository vaultRepo = _vaultRepository;
        final VaultLockController lockController = _lockController;
        final bool wasNoPassphraseEnabled = state.noPassphraseEnabled;
        state = state.copyWith(busy: true, clearErrorCode: true);
        try {
          await vaultRepo.enableNoPassphraseView(
            currentPassphrase: currentPassphrase,
            riskAck: riskAck,
          );
          if (!ref.mounted || epoch != _lifecycleEpoch) {
            if (!wasNoPassphraseEnabled) {
              try {
                await vaultRepo.disableNoPassphraseView();
              } catch (_) {
                // Best-effort revocation after lock/dispose interruption.
              }
              lockController.setNoPassphraseEnabled(false);
            }
            return DomainErrorCode.vaultLocked;
          }
          lockController.setNoPassphraseEnabled(true);
          state = state.copyWith(
            busy: false,
            noPassphraseEnabled: true,
          );
          return null;
        } on DomainError catch (e) {
          if (ref.mounted && epoch == _lifecycleEpoch) {
            state = state.copyWith(busy: false, errorCode: e.code);
          }
          return e.code;
        } catch (_) {
          if (ref.mounted && epoch == _lifecycleEpoch) {
            state = state.copyWith(
              busy: false,
              errorCode: DomainErrorCode.validationError,
            );
          }
          return DomainErrorCode.validationError;
        }
      });

  /// Immediately destroys the escrowed DEK copy and restores passphrase lock.
  ///
  /// Propagates revocation failures instead of silently returning success
  /// (`BRG-005`).
  Future<void> disableNoPassphraseView() =>
      _runLifecycleSerialized<void>(() async {
        final int epoch = _lifecycleEpoch;
        if (!ref.mounted || !state.isUnlocked) {
          throw const DomainError(
            code: DomainErrorCode.vaultLocked,
            message: 'Vault is locked.',
          );
        }
        final VaultRepository vaultRepo = _vaultRepository;
        final VaultLockController lockController = _lockController;
        state = state.copyWith(busy: true, clearErrorCode: true);
        try {
          await vaultRepo.disableNoPassphraseView();
          if (!ref.mounted || epoch != _lifecycleEpoch) {
            throw const DomainError(
              code: DomainErrorCode.vaultLocked,
              message: 'Vault state changed while revoking no-passphrase view.',
            );
          }
          lockController.setNoPassphraseEnabled(false);
          state = state.copyWith(
            busy: false,
            noPassphraseEnabled: false,
          );
        } catch (_) {
          if (ref.mounted && epoch == _lifecycleEpoch) {
            state = state.copyWith(busy: false);
          }
          rethrow;
        }
      });

  /// Passphrase-verified 5-point wipe from inside the unlocked vault.
  ///
  /// Scrubs PPG BEFORE PBKDF2 verification, transitions `vaultState` out of
  /// `unlocked` immediately after on-disk wipe (before async cleanup), and
  /// awaits share-cache/device-prefs/reminder cleanup (`SEAM1-005`, `BRG-006`,
  /// `BRG-008`, `BRG-020`).
  Future<DomainErrorCode?> wipeAllData({
    required String currentPassphrase,
  }) =>
      _runLifecycleSerialized<DomainErrorCode?>(() async {
        final int epoch = _lifecycleEpoch;
        if (!ref.mounted || !state.isUnlocked) {
          return DomainErrorCode.vaultLocked;
        }
        final VaultRepository vaultRepo = _vaultRepository;
        final VaultLockController lockController = _lockController;
        final fileIo = ref.read(fileIoServiceProvider);
        final devicePrefsNotifier = ref.read(devicePrefsProvider.notifier);
        state = state.copyWith(busy: true, clearErrorCode: true);
        _safeStopPpg();
        bool wipedOnDisk = false;
        try {
          await vaultRepo.wipeAllData(currentPassphrase: currentPassphrase);
          wipedOnDisk = true;
          _lifecycleEpoch += 1;
          if (ref.mounted) {
            ref.read(cycleDataProvider.notifier).clearInMemory();
            ref.read(navDestinationProvider.notifier).reset();
            state = const VaultSessionState(
              bootstrapped: true,
              vaultState: VaultState.uninitialized,
              busy: true,
            );
          }
          lockController.resetToUninitialized();
          try {
            await _runIndependentWipeCleanup(
              fileIo: fileIo,
              devicePrefsNotifier: devicePrefsNotifier,
            );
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
          if (ref.mounted && !wipedOnDisk && epoch == _lifecycleEpoch) {
            state = state.copyWith(busy: false, errorCode: e.code);
          }
          return e.code;
        } catch (_) {
          if (ref.mounted && !wipedOnDisk && epoch == _lifecycleEpoch) {
            state = state.copyWith(busy: false);
          }
          rethrow;
        }
      });

  /// High-friction 5-point emergency wipe & reset strictly from the locked
  /// portal with mandatory `'WIPE VAULT'` confirmation token (`BRG-002`,
  /// `BRG-006`, `SEAM1-005`).
  Future<void> emergencyWipeWhenLocked({
    required String? confirmationToken,
  }) =>
      _runLifecycleSerialized<void>(() async {
        if (!ref.mounted ||
            state.vaultState != VaultState.locked ||
            state.isUnlocked) {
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
        final int wipeEpoch = _lifecycleEpoch;
        final VaultRepository repo = _vaultRepository;
        final VaultLockController lockController = _lockController;
        final fileIo = ref.read(fileIoServiceProvider);
        final devicePrefsNotifier = ref.read(devicePrefsProvider.notifier);
        state = state.copyWith(busy: true, clearErrorCode: true);
        _safeStopPpg();
        bool wipedOnDisk = false;
        try {
          if (repo is SqliteVaultRepository) {
            await repo.emergencyWipeVaultWhenLocked(
              confirmationToken: confirmationToken,
              requireConfirmationToken: true,
            );
          } else {
            await repo.emergencyWipeVaultWhenLocked();
          }
          wipedOnDisk = true;
          if (ref.mounted) {
            ref.read(cycleDataProvider.notifier).clearInMemory();
            ref.read(navDestinationProvider.notifier).reset();
            state = const VaultSessionState(
              bootstrapped: true,
              vaultState: VaultState.uninitialized,
              busy: true,
            );
          }
          lockController.resetToUninitialized();
          try {
            await _runIndependentWipeCleanup(
              fileIo: fileIo,
              devicePrefsNotifier: devicePrefsNotifier,
            );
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
          if (ref.mounted && !wipedOnDisk && wipeEpoch == _lifecycleEpoch) {
            state = state.copyWith(busy: false);
          }
          rethrow;
        }
      });

  Future<void> _runIndependentWipeCleanup({
    required FileIoService fileIo,
    required DevicePrefsNotifier devicePrefsNotifier,
  }) async {
    Object? firstError;
    StackTrace? firstStackTrace;
    try {
      await fileIo.clearShareCache();
    } catch (e, st) {
      firstError ??= e;
      firstStackTrace ??= st;
    }
    try {
      await devicePrefsNotifier.resetOnWipe();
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
  }) =>
      _runLifecycleSerialized<({
        LegacyMigrationReport? report,
        bool unlocked,
        DomainErrorCode? errorCode,
      })>(() async {
        if (!ref.mounted ||
            state.vaultState != VaultState.legacyMigrationRequired) {
          throw const DomainError(
            code: DomainErrorCode.validationError,
            message: 'Legacy migration is only allowed when migration is pending.',
            field: 'vault_state',
          );
        }

        final int epoch = _lifecycleEpoch;
        final VaultRepository vaultRepo = _vaultRepository;
        final LegacyMigrationRepository legacyRepo = _legacyRepository;
        final VaultLockController lockController = _lockController;
        state = state.copyWith(busy: true, clearErrorCode: true);
        LegacyMigrationReport? report;
        bool migratedOnDisk = false;
        try {
          report = await legacyRepo.migrateLegacyUser(
            userId: userId,
            passphrase: passphrase,
            cleanupPolicy: cleanupPolicy,
          );
          migratedOnDisk = true;
          if (!ref.mounted || epoch != _lifecycleEpoch) {
            try {
              final VaultStatusSnapshot status = await vaultRepo.getStatus();
              if (status.state != VaultState.uninitialized) {
                await vaultRepo.lock();
                lockController.lockNow();
                if (ref.mounted) {
                  state = const VaultSessionState(
                    bootstrapped: true,
                    vaultState: VaultState.locked,
                  );
                }
              }
            } catch (_) {
              await vaultRepo.lock();
              lockController.lockNow();
            }
            return (
              report: report,
              unlocked: false,
              errorCode: DomainErrorCode.vaultLocked,
            );
          }

          final VaultStatusSnapshot status = await vaultRepo.unlock(
            passphrase: passphrase,
          );
          if (!ref.mounted || epoch != _lifecycleEpoch) {
            await vaultRepo.lock();
            lockController.lockNow();
            return (
              report: report,
              unlocked: false,
              errorCode: DomainErrorCode.vaultLocked,
            );
          }
          lockController.setNoPassphraseEnabled(status.noPassphraseEnabled);
          lockController.onUnlocked();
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
      });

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
  /// Bumps [_lifecycleEpoch] so any in-flight migration aborts instead of
  /// unlocking after skip (`BRG-012`).
  void skipLegacyMigrationToSetup() {
    if (state.vaultState != VaultState.legacyMigrationRequired) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Cannot skip legacy migration in current vault state.',
        field: 'vault_state',
      );
    }
    _lifecycleEpoch += 1;
    _lockController.resetToUninitialized();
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
