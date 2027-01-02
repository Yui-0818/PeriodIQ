// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException, Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/i18n/app_locale.dart';
import '../app/i18n/app_localizations.dart';
import '../app/i18n/trace_localizer.dart';
import '../app/kernel_providers.dart';
import '../app/state/cycle_data_notifier.dart';
import '../app/state/vault_session_notifier.dart';
import '../core/calendar_date.dart';
import '../core/ppg_signal_processor.dart';
import '../core/py_math.dart';
import '../data/crypto/vault_crypto_isolate.dart';
import '../data/crypto/vault_meta_store.dart';
import '../data/prefs/device_prefs_store.dart';
import '../data/repositories/sqlite_cycle_repository.dart';
import '../data/repositories/sqlite_prediction_repository.dart';
import '../data/repositories/sqlite_vault_repository.dart';
import '../domain/algo/algo_eval.dart';
import '../domain/algo/v2/contracts_v2.dart';
import '../domain/entities/entities.dart';
import '../domain/reminder/reminder_models.dart';
import '../domain/repositories/repositories.dart';
import '../domain/rules/cycle_boundary_planner.dart';
import '../domain/vault/vault_models.dart';
import '../platform/app_info/app_info_provider.dart';
import '../platform/file_io/file_io_service.dart';
import '../platform/ppg/ppg_capture_service.dart';
import '../platform/storage/app_storage_paths.dart';
import '../platform/window/window_controller.dart';
import 'bridge_protocol.dart';
import 'bridge_serializers.dart';

/// In-memory JSON-RPC dispatcher for PeriodIQ's headless Dart kernel.
///
/// Enforces a fail-closed locked-state whitelist BEFORE method routing,
/// broadcasts `vault:locked` and scrubs RAM/DEK across all four lock/wipe
/// paths, and never echoes raw passphrase or journal input in error payloads.
final class BridgeDispatcher {
  BridgeDispatcher(
    this._container, {
    this.ownsContainer = false,
    this._licensesLoader,
  }) {
    _bindWindowEvents();
  }

  /// Pre-`jsonDecode` UTF-8 request caps (`BRG-011`, `ERR-17`).
  static const int maxLockedRequestBytes = 128 * 1024;
  static const int maxUnlockedRequestBytes = 1024 * 1024;
  static const int maxBackupImportRequestBytes = 20 * 1024 * 1024;
  static const int maxJsonNestingDepth = 64;
  static const int maxSystemLocalesCount = 16;
  static const int maxSystemLocaleTagLength = 64;
  static const String thirdPartyNoticesAssetPath =
      'assets/notices/THIRD_PARTY_NOTICES.txt';

  /// Strict fail-closed whitelist permitted while the vault is not unlocked.
  static const Set<String> lockedWhitelist = <String>{
    'vault.status',
    'vault.bootstrap',
    'vault.setup',
    'vault.unlock',
    'vault.lock',
    'vault.emergencyWipe',
    'vault.legacyCandidates',
    'vault.migrateLegacy',
    'vault.skipLegacyMigration',
    'vault.onAppPaused',
    'vault.onAppResumed',
    'prefs.getUi',
    'prefs.setUi',
    'prefs.setSystemLocales',
    'window.minimize',
    'window.toggleMaximize',
    'window.isMaximized',
    'window.startDragging',
    'window.close',
    'window.setDarkAppearance',
    'window.setBackInterceptEnabled',
    'app.info',
    'app.licenses',
  };

  static const Set<String> _backupImportMethods = <String>{
    'backup.importJson',
    'backup.importCsv',
  };

  static const Set<String> _sensitiveInputMethods = <String>{
    'vault.setup',
    'vault.unlock',
    'vault.migrateLegacy',
    'vault.changePassphrase',
    'vault.enableNoPassphrase',
    'vault.wipeAll',
    'backup.restoreSnapshot',
    'journal.save',
  };

  static const String _emergencyWipeConfirmationToken = 'WIPE VAULT';

  final ProviderContainer _container;
  final bool ownsContainer;
  final Future<String> Function()? _licensesLoader;
  final StreamController<BridgeEvent> _eventsController =
      StreamController<BridgeEvent>.broadcast();

  StreamSubscription<bool>? _trayHiddenSub;
  StreamSubscription<void>? _trayLockSub;
  StreamSubscription<bool>? _maximizedSub;
  StreamSubscription<void>? _systemResumeSub;
  StreamSubscription<PpgRawSample>? _ppgSub;
  final List<double> _ppgRedSamples = <double>[];
  final List<double> _ppgGreenSamples = <double>[];
  final List<int> _ppgTimestampsMs = <int>[];
  final List<double> _ppgSaturatedRatios = <double>[];
  final List<double> _ppgWaveSamples = <double>[];
  int _ppgTargetDurationMs = 25000;
  int _ppgLastPushMs = -1000;
  int _ppgLastLumaPushMs = -1000;
  String? _ppgPendingLumaFrame;
  int _ppgPendingLumaSize = 0;
  int _ppgSessionId = 0;
  int _ppgStartToken = 0;
  bool _ppgFinalizing = false;
  bool _ppgAligned = false;
  int? _ppgStableSinceMs;
  int? _ppgMeasureStartMs;
  int? _ppgLostFingerSinceMs;
  double? _ppgLastLiveBpm;
  double _ppgLastLiveSqi = 0.0;
  int _ppgLastDspEvalMs = -1000;
  bool _isTrayHidden = false;
  int _bootstrapInFlightCount = 0;
  bool _disposed = false;

  /// Broadcast stream of asynchronous kernel/window events (`vault:locked`,
  /// `window:maximizedChanged`).
  Stream<BridgeEvent> get events => _eventsController.stream;

  bool get isDisposed => _disposed;

  void _bindWindowEvents() {
    final WindowController win = _container.read(windowControllerProvider);
    _trayHiddenSub = win.trayHiddenChanges.listen((bool hidden) {
      if (_disposed) {
        return;
      }
      _isTrayHidden = hidden;
      final VaultSessionNotifier notifier =
          _container.read(vaultSessionProvider.notifier);
      if (hidden) {
        _container.read(appForegroundProvider.notifier).setForeground(false);
        notifier.onAppPaused();
      } else {
        // Evaluate 300s lock timeout BEFORE marking foreground so expired
        // resumes never fire spurious `setTiltEnabled(true)` (`BRG-008`, `ERR-02`).
        final bool wasUnlocked = _container.read(vaultSessionProvider).isUnlocked;
        notifier.onAppResumed();
        final VaultSessionState after = _container.read(vaultSessionProvider);
        if (wasUnlocked && !after.isUnlocked) {
          _scrubPpgRamAndCancel();
          _emitVaultLocked('auto_timeout');
        }
        _container.read(appForegroundProvider.notifier).setForeground(!hidden);
      }
    });
    _trayLockSub = win.trayLockRequests.listen((_) async {
      if (_disposed) {
        return;
      }
      final VaultSessionState before = _container.read(vaultSessionProvider);
      if (!before.isUnlocked && !before.busy && _bootstrapInFlightCount == 0) {
        return;
      }
      _scrubPpgRamAndCancel();
      await _container.read(vaultSessionProvider.notifier).lockNow();
      if (!_disposed && !_container.read(vaultSessionProvider).isUnlocked) {
        _emitVaultLocked('tray');
      }
    });
    _maximizedSub = win.maximizedChanges.listen((bool isMaximized) {
      if (_disposed) {
        return;
      }
      _emitEvent(
        'window:maximizedChanged',
        <String, Object?>{'isMaximized': isMaximized},
      );
    });
    // SEAM1-004 / SEAM3-005: evaluate 300s lock timeout on OS sleep resume;
    // if still hidden in tray and unlocked, keep foreground=false and re-arm pause.
    _systemResumeSub = win.systemResumes.listen((_) {
      if (_disposed) {
        return;
      }
      final VaultSessionNotifier notifier =
          _container.read(vaultSessionProvider.notifier);
      final bool wasUnlocked = _container.read(vaultSessionProvider).isUnlocked;
      notifier.onAppResumed();
      final VaultSessionState after = _container.read(vaultSessionProvider);
      if (wasUnlocked && !after.isUnlocked) {
        _scrubPpgRamAndCancel();
        _emitVaultLocked('auto_timeout');
      } else if (_isTrayHidden && after.isUnlocked) {
        _container.read(appForegroundProvider.notifier).setForeground(false);
        notifier.onAppPaused();
      }
    });
  }

  /// Parses and dispatches a raw JSON-encoded [BridgeRequest], enforcing
  /// pre-`jsonDecode` UTF-8 byte-size & nesting-depth caps (`BRG-011`) and
  /// never echoing raw input payloads.
  Future<String> dispatchJson(String rawJson) async {
    String fallbackId = '';
    final bool isUnlocked = _container.read(vaultSessionProvider).isUnlocked;
    final int maxCap =
        isUnlocked ? maxBackupImportRequestBytes : maxLockedRequestBytes;
    final int? byteLen = _utf8ByteLengthWithinCap(rawJson, maxCap);
    if (byteLen == null) {
      return BridgeResponse.err(
        id: fallbackId,
        error: const BridgeError(
          code: BridgeErrorCode.badRequest,
          message: 'Request payload exceeds maximum allowed size.',
        ),
      ).toJsonString();
    }
    if (isUnlocked && byteLen > maxUnlockedRequestBytes) {
      final String? peekMethod = _peekUniqueTopLevelMethod(rawJson);
      if (peekMethod == null || !_backupImportMethods.contains(peekMethod)) {
        return BridgeResponse.err(
          id: fallbackId,
          error: const BridgeError(
            code: BridgeErrorCode.badRequest,
            message: 'Request payload exceeds maximum allowed size.',
          ),
        ).toJsonString();
      }
    }
    if (_exceedsMaxJsonDepth(rawJson, maxJsonNestingDepth)) {
      return BridgeResponse.err(
        id: fallbackId,
        error: const BridgeError(
          code: BridgeErrorCode.badRequest,
          message: 'Request nesting depth exceeds maximum allowed limit.',
        ),
      ).toJsonString();
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return BridgeResponse.err(
        id: fallbackId,
        error: const BridgeError(
          code: BridgeErrorCode.badRequest,
          message: 'Malformed JSON request.',
        ),
      ).toJsonString();
    }

    if (decoded is! Map<Object?, Object?>) {
      return BridgeResponse.err(
        id: fallbackId,
        error: const BridgeError(
          code: BridgeErrorCode.badRequest,
          message: 'Request payload must be a JSON object.',
        ),
      ).toJsonString();
    }

    final Object? rawId = decoded['id'];
    if (BridgeRequest.isValidId(rawId)) {
      fallbackId = rawId! as String;
    }

    final BridgeRequest request;
    try {
      request = BridgeRequest.fromJsonMap(decoded);
    } on BridgeProtocolException catch (e) {
      return BridgeResponse.err(
        id: e.requestId.isNotEmpty ? e.requestId : fallbackId,
        error: BridgeError(
          code: BridgeErrorCode.badRequest,
          message: e.message,
          field: e.field,
        ),
      ).toJsonString();
    }

    if (byteLen > maxUnlockedRequestBytes &&
        !_backupImportMethods.contains(request.method)) {
      return BridgeResponse.err(
        id: request.id,
        error: const BridgeError(
          code: BridgeErrorCode.badRequest,
          message: 'Request payload exceeds maximum allowed size.',
        ),
      ).toJsonString();
    }

    final BridgeResponse response = await dispatch(request);
    return response.toJsonString();
  }

  /// Dispatches an in-memory [BridgeRequest] through the fail-closed lock gate.
  Future<BridgeResponse> dispatch(BridgeRequest request) async {
    if (_disposed) {
      return BridgeResponse.err(
        id: request.id,
        error: const BridgeError(
          code: BridgeErrorCode.internalError,
          message: 'Bridge dispatcher has been disposed.',
        ),
      );
    }

    if (request.id.isEmpty || request.method.trim().isEmpty) {
      return BridgeResponse.err(
        id: request.id,
        error: const BridgeError(
          code: BridgeErrorCode.badRequest,
          message: 'Request id and method must be non-empty.',
        ),
      );
    }

    final String method = request.method.trim();
    final bool isUnlocked = _container.read(vaultSessionProvider).isUnlocked;

    // Fail-closed gate BEFORE method routing to avoid method-enumeration leaks.
    if (!isUnlocked && !lockedWhitelist.contains(method)) {
      return BridgeResponse.err(
        id: request.id,
        error: const BridgeError(
          code: BridgeErrorCode.unauthorized,
          message: 'Vault is locked.',
        ),
      );
    }

    final bool sensitive = _sensitiveInputMethods.contains(method);
    try {
      final Object? result = await _route(method, request.params);
      return BridgeResponse.ok(id: request.id, result: result);
    } on BridgeProtocolException catch (e) {
      return BridgeResponse.err(
        id: request.id,
        error: BridgeError(
          code: BridgeErrorCode.badRequest,
          message: e.message,
          field: e.field,
        ),
      );
    } on _BridgeCodedException catch (e) {
      return BridgeResponse.err(
        id: request.id,
        error: BridgeError(
          code: e.code,
          message: e.message,
        ),
      );
    } on DomainError catch (e) {
      return BridgeResponse.err(
        id: request.id,
        error: BridgeError.fromDomainError(
          e,
          redactSensitiveInput: sensitive,
        ),
      );
    } on FileSystemException {
      return BridgeResponse.err(
        id: request.id,
        error: const BridgeError(
          code: BridgeErrorCode.fileIoFailed,
          message: 'File I/O error.',
        ),
      );
    } catch (_) {
      return BridgeResponse.err(
        id: request.id,
        error: const BridgeError(
          code: BridgeErrorCode.internalError,
          message: 'Internal bridge error.',
        ),
      );
    }
  }

  Future<Object?> _route(
    String method,
    Map<String, Object?> params,
  ) async {
    return switch (method) {
      // vault.*
      'vault.status' => _handleVaultStatus(),
      'vault.bootstrap' => await _handleVaultBootstrap(params),
      'vault.setup' => await _handleVaultSetup(params),
      'vault.unlock' => await _handleVaultUnlock(params),
      'vault.lock' => await _handleVaultLock(),
      'vault.emergencyWipe' => await _handleVaultEmergencyWipe(params),
      'vault.legacyCandidates' => await _handleVaultLegacyCandidates(),
      'vault.migrateLegacy' => await _handleVaultMigrateLegacy(params),
      'vault.skipLegacyMigration' => _handleVaultSkipLegacyMigration(),
      'vault.onAppPaused' => _handleVaultOnAppPaused(),
      'vault.onAppResumed' => _handleVaultOnAppResumed(),
      'vault.getProfile' => await _handleVaultGetProfile(),
      'vault.updateProfile' => await _handleVaultUpdateProfile(params),
      'vault.changePassphrase' => await _handleVaultChangePassphrase(params),
      'vault.enableNoPassphrase' => await _handleVaultEnableNoPassphrase(params),
      'vault.disableNoPassphrase' => await _handleVaultDisableNoPassphrase(),
      'vault.wipeAll' => await _handleVaultWipeAll(params),
      'vault.ackCorruptionNotice' => await _handleVaultAckCorruptionNotice(),
      // cycles.*
      'cycles.list' => await _handleCyclesList(params),
      'cycles.add' => await _handleCyclesAdd(params),
      'cycles.update' => await _handleCyclesUpdate(params),
      'cycles.setDisruptors' => await _handleCyclesSetDisruptors(params),
      'cycles.delete' => await _handleCyclesDelete(params),
      'cycles.applyBoundary' => await _handleCyclesApplyBoundary(params),
      // weights.*
      'weights.list' => await _handleWeightsList(params),
      'weights.upsert' => await _handleWeightsUpsert(params),
      'weights.delete' => await _handleWeightsDelete(params),
      // signals.*
      'signals.list' => await _handleSignalsList(params),
      'signals.upsertMucus' => await _handleSignalsUpsertMucus(params),
      'signals.reportTimezone' => await _handleSignalsReportTimezone(params),
      'signals.dismissTzPrompt' => await _handleSignalsDismissTzPrompt(params),
      // ppg.*
      'ppg.start' => await _handlePpgStart(params),
      'ppg.stop' => await _handlePpgStop(),
      // daily.*
      'daily.list' => await _handleDailyList(params),
      'daily.get' => await _handleDailyGet(params),
      'daily.upsert' => await _handleDailyUpsert(params),
      'daily.delete' => await _handleDailyDelete(params),
      // journal.*
      'journal.list' => await _handleJournalList(params),
      'journal.get' => await _handleJournalGet(params),
      'journal.save' => await _handleJournalSave(params),
      // analysis.*
      'analysis.snapshot' => await _handleAnalysisSnapshot(params),
      'analysis.trace' => await _handleAnalysisTrace(params),
      // backup.*
      'backup.exportJson' => await _handleBackupExportJson(),
      'backup.exportCsv' => await _handleBackupExportCsv(),
      'backup.importJson' => await _handleBackupImportJson(params),
      'backup.importCsv' => await _handleBackupImportCsv(params),
      'backup.listSnapshots' => await _handleBackupListSnapshots(),
      'backup.restoreSnapshot' => await _handleBackupRestoreSnapshot(params),
      'backup.saveExportFile' => await _handleBackupSaveExportFile(params),
      'backup.shareExportFile' => await _handleBackupShareExportFile(params),
      'backup.pickBackupFile' => await _handleBackupPickBackupFile(params),
      // prefs.*
      'prefs.getUi' => await _handlePrefsGetUi(params),
      'prefs.setUi' => await _handlePrefsSetUi(params),
      'prefs.setSystemLocales' => await _handlePrefsSetSystemLocales(params),
      'prefs.getDevice' => await _handlePrefsGetDevice(),
      'prefs.setDevice' => await _handlePrefsSetDevice(params),
      // window.*
      'window.minimize' => await _handleWindowMinimize(),
      'window.toggleMaximize' => await _handleWindowToggleMaximize(),
      'window.isMaximized' => await _handleWindowIsMaximized(),
      'window.startDragging' => await _handleWindowStartDragging(),
      'window.close' => await _handleWindowClose(),
      'window.setDarkAppearance' => await _handleWindowSetDarkAppearance(params),
      'window.setBackInterceptEnabled' =>
        await _handleWindowSetBackInterceptEnabled(params),
      // app.*
      'app.info' => await _handleAppInfo(),
      'app.licenses' => await _handleAppLicenses(),
      _ => throw const _BridgeCodedException(
          code: BridgeErrorCode.methodNotFound,
          message: 'Method not found.',
        ),
    };
  }

  // ---------------------------------------------------------------------------
  // vault.*
  // ---------------------------------------------------------------------------

  Map<String, Object?> _handleVaultStatus() {
    return serializeVaultStatus(_container.read(vaultSessionProvider));
  }

  Future<Map<String, Object?>> _handleVaultBootstrap(
    Map<String, Object?> params,
  ) async {
    _bootstrapInFlightCount += 1;
    try {
      if (params.containsKey('systemLocales') &&
          params['systemLocales'] != null) {
        final List<String> tags =
            _requireSystemLocaleTags(params['systemLocales'], 'systemLocales');
        _container.read(systemLocaleTagsProvider.notifier).update(tags);
      }
      if (params.containsKey('reducedMotion') &&
          params['reducedMotion'] is bool) {
        _container
            .read(reducedMotionProvider.notifier)
            .setReducedMotion(params['reducedMotion']! as bool);
      }

      final UiPrefs uiPrefs =
          await _container.read(uiPrefsRepositoryProvider).load();
      _container.read(themeIdProvider.notifier).seed(uiPrefs.themeId);
      _container
          .read(localeOverrideProvider.notifier)
          .seed(AppLocale.fromCode(uiPrefs.localeCode));

      final DevicePrefs devicePrefs =
          await _container.read(devicePrefsRepositoryProvider).load();
      _container.read(devicePrefsProvider.notifier).seed(devicePrefs);

      final WindowController win = _container.read(windowControllerProvider);
      await win.setCloseAction(devicePrefs.windowCloseAction);
      await win.setTrayLocale(_container.read(localeProvider).code);

      final VaultSessionNotifier sessionNotifier =
          _container.read(vaultSessionProvider.notifier);
      if (!sessionNotifier.bootstrappedOnce &&
          !_container.read(vaultSessionProvider).isUnlocked) {
        try {
          await _container
              .read(legacyMigrationRepositoryProvider)
              .completePendingLegacyCleanupIfNeeded();
        } catch (_) {
          // Cold start must remain resilient if legacy cleanup cannot run.
        }
      }

      await sessionNotifier.bootstrap();
      final VaultSessionState session = _container.read(vaultSessionProvider);
      if (session.isUnlocked) {
        await _container.read(cycleDataProvider.notifier).refreshAll();
      }
      return <String, Object?>{
        ...serializeVaultStatus(_container.read(vaultSessionProvider)),
        'resolvedLocale': _container.read(localeProvider).code,
      };
    } finally {
      _bootstrapInFlightCount -= 1;
    }
  }

  Future<Map<String, Object?>> _handleVaultSetup(
    Map<String, Object?> params,
  ) async {
    final VaultSessionState current = _container.read(vaultSessionProvider);
    if (current.vaultState == VaultState.locked ||
        current.vaultState == VaultState.unlocked) {
      throw const DomainError(
        code: DomainErrorCode.vaultAlreadyInitialized,
        message: 'Vault is already initialized.',
      );
    }
    if (current.vaultState == VaultState.legacyMigrationRequired) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Legacy migration must be completed or skipped before setup.',
      );
    }

    final String nickname = _requireString(params, 'nickname');
    final String passphrase = _requirePassphrase(params, 'passphrase');
    final double? typicalCycleDays = _optionalFiniteDouble(
      params,
      'typicalCycleDays',
      min: VaultProfile.minTypicalCycleDays,
      max: VaultProfile.maxTypicalCycleDays,
    );
    final String? selfRegularity = _optionalString(params, 'selfRegularity');
    if (selfRegularity != null &&
        !VaultProfile.allowedRegularities.contains(selfRegularity)) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message:
            "selfRegularity must be 'regular', 'moderate', 'irregular', or null.",
        field: 'self_regularity',
      );
    }
    if (nickname.trim().isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Nickname cannot be empty.',
        field: 'nickname',
      );
    }
    validateNicknameLength(nickname);

    final bool ok = await _container
        .read(vaultSessionProvider.notifier)
        .setupVault(
          nickname: nickname,
          passphrase: passphrase,
          typicalCycleDays: typicalCycleDays,
          selfRegularity: selfRegularity,
        );
    if (!ok) {
      final DomainErrorCode code =
          _container.read(vaultSessionProvider).errorCode ??
              DomainErrorCode.validationError;
      throw DomainError(
        code: code,
        message: BridgeError.sanitizedMessageForDomainError(code),
        field: code == DomainErrorCode.invalidPassphrase ? 'passphrase' : null,
      );
    }
    await _container.read(cycleDataProvider.notifier).refreshAll();
    return serializeVaultStatus(_container.read(vaultSessionProvider));
  }

  Future<Map<String, Object?>> _handleVaultUnlock(
    Map<String, Object?> params,
  ) async {
    final String passphrase = _requirePassphrase(params, 'passphrase');
    final bool ok = await _container
        .read(vaultSessionProvider.notifier)
        .unlock(passphrase: passphrase);
    if (!ok) {
      final DomainErrorCode code =
          _container.read(vaultSessionProvider).errorCode ??
              DomainErrorCode.wrongPassphrase;
      throw DomainError(
        code: code,
        message: BridgeError.sanitizedMessageForDomainError(code),
        field: 'passphrase',
      );
    }
    await _container.read(cycleDataProvider.notifier).refreshAll();
    return serializeVaultStatus(_container.read(vaultSessionProvider));
  }

  Future<Map<String, Object?>> _handleVaultLock() async {
    final VaultSessionState current = _container.read(vaultSessionProvider);
    if (!current.isUnlocked && !current.busy && _bootstrapInFlightCount == 0) {
      return const <String, Object?>{
        'locked': true,
        'alreadyLocked': true,
      };
    }
    _scrubPpgRamAndCancel();
    await _container.read(vaultSessionProvider.notifier).lockNow();
    _emitVaultLocked('manual');
    return const <String, Object?>{
      'locked': true,
      'alreadyLocked': false,
    };
  }

  Future<Map<String, Object?>> _handleVaultEmergencyWipe(
    Map<String, Object?> params,
  ) async {
    // BRG-002 (P0): emergency wipe is strictly locked-only; unlocked callers
    // MUST return UNAUTHORIZED (use passphrase-verified `vault.wipeAll`).
    final VaultSessionState current = _container.read(vaultSessionProvider);
    if (current.vaultState != VaultState.locked || current.isUnlocked) {
      throw const _BridgeCodedException(
        code: BridgeErrorCode.unauthorized,
        message: 'Emergency wipe is only permitted while the vault is locked.',
      );
    }
    final Object? rawConfirm = params['confirm'];
    final Object? rawSteps = params['confirmSteps'];
    if (rawConfirm != true || rawSteps != 5) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Emergency wipe requires confirm=true and confirmSteps=5.',
        field: 'confirm',
      );
    }
    final Object? rawToken = params['confirmationToken'];
    if (rawToken is! String ||
        rawToken.trim() != _emergencyWipeConfirmationToken) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Exact emergency wipe confirmation token is required.',
        field: 'confirmation_token',
      );
    }

    _scrubPpgRamAndCancel();
    try {
      await _container
          .read(vaultSessionProvider.notifier)
          .emergencyWipeWhenLocked(confirmationToken: rawToken);
    } finally {
      if (_container.read(vaultSessionProvider).vaultState ==
          VaultState.uninitialized) {
        _emitVaultLocked('wipe');
      }
    }
    final VaultSessionState after = _container.read(vaultSessionProvider);
    if (after.vaultState != VaultState.uninitialized) {
      throw const _BridgeCodedException(
        code: BridgeErrorCode.internalError,
        message: 'Emergency wipe failed.',
      );
    }
    return <String, Object?>{
      'wiped': true,
      'vaultState': after.vaultState.name,
    };
  }

  void _requireLegacyMigrationState() {
    final VaultSessionState current = _container.read(vaultSessionProvider);
    if (current.vaultState == VaultState.legacyMigrationRequired) {
      return;
    }
    if (current.isUnlocked || current.vaultState == VaultState.locked) {
      throw const _BridgeCodedException(
        code: BridgeErrorCode.unauthorized,
        message: 'Legacy migration routes are not permitted in current state.',
      );
    }
    throw const DomainError(
      code: DomainErrorCode.validationError,
      message: 'No legacy migration is pending.',
      field: 'vault_state',
    );
  }

  Future<Map<String, Object?>> _handleVaultLegacyCandidates() async {
    _requireLegacyMigrationState();
    final List<LegacyUserCandidate> candidates = await _container
        .read(legacyMigrationRepositoryProvider)
        .inspectLegacyCandidates();
    return <String, Object?>{
      'candidates': candidates
          .map(serializeLegacyUserCandidate)
          .toList(growable: false),
    };
  }

  Future<Map<String, Object?>> _handleVaultMigrateLegacy(
    Map<String, Object?> params,
  ) async {
    _requireLegacyMigrationState();
    final int userId = _requireInt(params, 'userId');
    final String passphrase = _requirePassphrase(params, 'passphrase');
    final LegacyCleanupPolicy policy =
        _parseLegacyCleanupPolicy(params['cleanupPolicy']);

    final res = await _container
        .read(vaultSessionProvider.notifier)
        .migrateLegacyUserWithReport(
          userId: userId,
          passphrase: passphrase,
          cleanupPolicy: policy,
        );
    if (!res.unlocked || res.report == null) {
      final DomainErrorCode code =
          res.errorCode ??
              _container.read(vaultSessionProvider).errorCode ??
              DomainErrorCode.legacyMigrationFailed;
      throw DomainError(
        code: code,
        message: BridgeError.sanitizedMessageForDomainError(code),
      );
    }
    await _container.read(cycleDataProvider.notifier).refreshAll();
    return <String, Object?>{
      'report': serializeLegacyMigrationReport(res.report!),
      'status': serializeVaultStatus(_container.read(vaultSessionProvider)),
    };
  }

  Map<String, Object?> _handleVaultSkipLegacyMigration() {
    _requireLegacyMigrationState();
    _container
        .read(vaultSessionProvider.notifier)
        .skipLegacyMigrationToSetup();
    return serializeVaultStatus(_container.read(vaultSessionProvider));
  }

  Map<String, Object?> _handleVaultOnAppPaused() {
    _container.read(appForegroundProvider.notifier).setForeground(false);
    _container.read(vaultSessionProvider.notifier).onAppPaused();
    return const <String, Object?>{'paused': true};
  }

  Map<String, Object?> _handleVaultOnAppResumed() {
    // Evaluate 300s lock timeout BEFORE marking foreground so expired resumes
    // never fire spurious `setTiltEnabled(true)` (`BRG-008`, `ERR-02`).
    final VaultSessionNotifier notifier =
        _container.read(vaultSessionProvider.notifier);
    final bool wasUnlocked = _container.read(vaultSessionProvider).isUnlocked;
    notifier.onAppResumed();
    final VaultSessionState after = _container.read(vaultSessionProvider);
    if (wasUnlocked && !after.isUnlocked) {
      _scrubPpgRamAndCancel();
      _emitVaultLocked('auto_timeout');
    } else if (_isTrayHidden && after.isUnlocked) {
      notifier.onAppPaused();
    }
    _container
        .read(appForegroundProvider.notifier)
        .setForeground(!_isTrayHidden);
    return <String, Object?>{
      'locked': !after.isUnlocked,
      'lockedByAutoTimeout': after.lockedByAutoTimeout,
      'vaultState': after.vaultState.name,
    };
  }

  Future<Map<String, Object?>> _handleVaultGetProfile() async {
    final VaultProfile profile =
        await _container.read(vaultRepositoryProvider).getProfile();
    return serializeVaultProfile(profile);
  }

  Future<Map<String, Object?>> _handleVaultUpdateProfile(
    Map<String, Object?> params,
  ) async {
    final VaultProfile current =
        _container.read(cycleDataProvider).profile ??
            await _container.read(vaultRepositoryProvider).getProfile();
    final VaultProfile next = parseVaultProfileUpdate(params, current: current);
    final VaultProfile updated =
        await _container.read(cycleDataProvider.notifier).updateProfile(next);
    return serializeVaultProfile(updated);
  }

  Future<Map<String, Object?>> _handleVaultChangePassphrase(
    Map<String, Object?> params,
  ) async {
    final String currentPassphrase =
        _requirePassphrase(params, 'currentPassphrase');
    final String newPassphrase = _requirePassphrase(params, 'newPassphrase');
    final DomainErrorCode? err = await _container
        .read(vaultSessionProvider.notifier)
        .changePassphrase(
          currentPassphrase: currentPassphrase,
          newPassphrase: newPassphrase,
        );
    if (err != null) {
      throw DomainError(
        code: err,
        message: BridgeError.sanitizedMessageForDomainError(err),
        field: err == DomainErrorCode.wrongPassphrase
            ? 'currentPassphrase'
            : (err == DomainErrorCode.invalidPassphrase
                ? 'newPassphrase'
                : null),
      );
    }
    return const <String, Object?>{
      'changed': true,
      'noPassphraseEnabled': false,
    };
  }

  Future<Map<String, Object?>> _handleVaultEnableNoPassphrase(
    Map<String, Object?> params,
  ) async {
    final String currentPassphrase =
        _requirePassphrase(params, 'currentPassphrase');
    final NoPassphraseRiskAck riskAck = _parseRiskAck(params);
    final DomainErrorCode? err = await _container
        .read(vaultSessionProvider.notifier)
        .enableNoPassphraseView(
          currentPassphrase: currentPassphrase,
          riskAck: riskAck,
        );
    if (err != null) {
      throw DomainError(
        code: err,
        message: BridgeError.sanitizedMessageForDomainError(err),
        field: err == DomainErrorCode.riskAckRequired
            ? 'risk_ack'
            : 'currentPassphrase',
      );
    }
    return const <String, Object?>{'noPassphraseEnabled': true};
  }

  Future<Map<String, Object?>> _handleVaultDisableNoPassphrase() async {
    await _container
        .read(vaultSessionProvider.notifier)
        .disableNoPassphraseView();
    final VaultSessionState after = _container.read(vaultSessionProvider);
    return <String, Object?>{'noPassphraseEnabled': after.noPassphraseEnabled};
  }

  Future<Map<String, Object?>> _handleVaultWipeAll(
    Map<String, Object?> params,
  ) async {
    final String currentPassphrase =
        _requirePassphrase(params, 'currentPassphrase');
    // Scrub PPG before awaiting PBKDF2 (`SEAM1-005`, `BRG-008`).
    _scrubPpgRamAndCancel();
    final DomainErrorCode? err;
    try {
      err = await _container
          .read(vaultSessionProvider.notifier)
          .wipeAllData(currentPassphrase: currentPassphrase);
    } finally {
      if (_container.read(vaultSessionProvider).vaultState ==
          VaultState.uninitialized) {
        _emitVaultLocked('wipe');
      }
    }
    if (err != null) {
      throw DomainError(
        code: err,
        message: BridgeError.sanitizedMessageForDomainError(err),
        field: err == DomainErrorCode.wrongPassphrase
            ? 'currentPassphrase'
            : null,
      );
    }
    return <String, Object?>{
      'wiped': true,
      'vaultState': _container.read(vaultSessionProvider).vaultState.name,
    };
  }

  Future<Map<String, Object?>> _handleVaultAckCorruptionNotice() async {
    await _container
        .read(vaultSessionProvider.notifier)
        .acknowledgeCorruptionNotice();
    return const <String, Object?>{'acknowledged': true};
  }

  // ---------------------------------------------------------------------------
  // cycles.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handleCyclesList(
    Map<String, Object?> params,
  ) async {
    final Object? rawOrder = params['order'];
    final String order;
    if (rawOrder == null) {
      order = 'asc';
    } else if (rawOrder == 'asc' || rawOrder == 'desc') {
      order = rawOrder as String;
    } else {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: "order must be 'asc' or 'desc'.",
        field: 'order',
      );
    }

    final CycleRepository repo = _container.read(cycleRepositoryProvider);
    final List<Cycle> cycles = order == 'desc'
        ? await repo.listCyclesDescending()
        : await repo.listCyclesAscending();
    return <String, Object?>{
      'cycles': cycles.map(serializeCycle).toList(growable: false),
    };
  }

  Future<Map<String, Object?>> _handleCyclesAdd(
    Map<String, Object?> params,
  ) async {
    final CalendarDate periodStart =
        parseRequiredCalendarDate(params['periodStart'], 'period_start');
    final CalendarDate? periodEnd =
        parseOptionalCalendarDate(params['periodEnd'], 'period_end');
    final int disruptorFlags =
        _optionalDisruptorFlags(params) ?? kDisruptorNone;
    final String? note = _optionalString(params, 'note');
    _validateCycleNoteLength(note);

    final Cycle created =
        await _container.read(cycleDataProvider.notifier).addCycle(
              periodStart: periodStart,
              periodEnd: periodEnd,
              disruptorFlags: disruptorFlags,
              note: note,
            );
    return <String, Object?>{'cycle': serializeCycle(created)};
  }

  Future<Map<String, Object?>> _handleCyclesUpdate(
    Map<String, Object?> params,
  ) async {
    final int id = _requireInt(params, 'id');
    final CalendarDate periodStart =
        parseRequiredCalendarDate(params['periodStart'], 'period_start');
    final CalendarDate? periodEnd =
        parseOptionalCalendarDate(params['periodEnd'], 'period_end');
    final int? explicitFlags = _optionalDisruptorFlags(params);
    final bool hasNoteKey = params.containsKey('note');
    // BRG-015: preserve existing note (and disruptorFlags) when omitted.
    final Cycle? existing = (explicitFlags == null || !hasNoteKey)
        ? await _container.read(cycleRepositoryProvider).getCycleById(id)
        : null;
    final int disruptorFlags =
        explicitFlags ?? existing?.disruptorFlags ?? kDisruptorNone;
    final String? note =
        hasNoteKey ? _optionalString(params, 'note') : existing?.note;
    if (hasNoteKey) {
      _validateCycleNoteLength(note);
    }

    final Cycle updated =
        await _container.read(cycleDataProvider.notifier).updateCycle(
              id: id,
              periodStart: periodStart,
              periodEnd: periodEnd,
              disruptorFlags: disruptorFlags,
              note: note,
            );
    return <String, Object?>{'cycle': serializeCycle(updated)};
  }

  Future<Map<String, Object?>> _handleCyclesSetDisruptors(
    Map<String, Object?> params,
  ) async {
    final int id = _requireInt(params, 'id');
    final int disruptorFlags = _requireInt(params, 'disruptorFlags');
    if (disruptorFlags < 0 || disruptorFlags > kDisruptorAllValidMask) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'disruptorFlags must be in 0..$kDisruptorAllValidMask.',
        field: 'disruptor_flags',
      );
    }
    final Cycle updated =
        await _container.read(cycleDataProvider.notifier).setCycleDisruptors(
              id: id,
              disruptorFlags: disruptorFlags,
            );
    return <String, Object?>{'cycle': serializeCycle(updated)};
  }

  // ---------------------------------------------------------------------------
  // weights.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handleWeightsList(
    Map<String, Object?> params,
  ) async {
    final CalendarDate? from =
        parseOptionalCalendarDate(params['from'], 'from');
    final CalendarDate? to = parseOptionalCalendarDate(params['to'], 'to');
    final List<WeightLog> logs = await _container
        .read(weightLogRepositoryProvider)
        .listWeightLogs(from: from, to: to);
    return <String, Object?>{
      'logs': logs.map(serializeWeightLog).toList(growable: false),
    };
  }

  Future<Map<String, Object?>> _handleWeightsUpsert(
    Map<String, Object?> params,
  ) async {
    final CalendarDate currentToday = _today();
    final CalendarDate recordedDate = params['recordedDate'] == null
        ? currentToday
        : parseRequiredCalendarDate(params['recordedDate'], 'recordedDate');
    if (recordedDate > currentToday) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'recordedDate cannot be after today.',
        field: 'recordedDate',
      );
    }
    final double weightKg = _requireFiniteDouble(
      params,
      'weightKg',
      min: WeightLog.minWeightKg,
      max: WeightLog.maxWeightKg,
    );
    final WeightLog saved =
        await _container.read(cycleDataProvider.notifier).upsertWeightLog(
              recordedDate: recordedDate,
              weightKg: weightKg,
            );
    return <String, Object?>{'log': serializeWeightLog(saved)};
  }

  Future<Map<String, Object?>> _handleWeightsDelete(
    Map<String, Object?> params,
  ) async {
    final CalendarDate recordedDate =
        parseRequiredCalendarDate(params['recordedDate'], 'recordedDate');
    final bool deleted = await _container
        .read(cycleDataProvider.notifier)
        .deleteWeightLog(recordedDate);
    return <String, Object?>{
      'deleted': deleted,
      'recordedDate': recordedDate.toIso(),
    };
  }

  // ---------------------------------------------------------------------------
  // signals.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handleSignalsList(
    Map<String, Object?> params,
  ) async {
    final String? signalType = _optionalString(params, 'signalType');
    if (signalType != null &&
        !CycleSignal.allowedSignalTypes.contains(signalType)) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Invalid signalType.',
        field: 'signalType',
      );
    }
    final CalendarDate? from =
        parseOptionalCalendarDate(params['from'], 'from');
    final CalendarDate? to = parseOptionalCalendarDate(params['to'], 'to');
    final List<CycleSignal> signals = await _container
        .read(cycleSignalRepositoryProvider)
        .listSignals(signalType: signalType, from: from, to: to);
    return <String, Object?>{
      'signals': signals.map(serializeCycleSignal).toList(growable: false),
    };
  }

  Future<Map<String, Object?>> _handleSignalsUpsertMucus(
    Map<String, Object?> params,
  ) async {
    final CalendarDate today = _today();
    final CalendarDate recordedDate = params['recordedDate'] == null
        ? today
        : parseRequiredCalendarDate(params['recordedDate'], 'recordedDate');
    if (recordedDate != today) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Cervical mucus observation can only be recorded for today.',
        field: 'recordedDate',
      );
    }
    final Object? rawTier = params['tier'];
    final String? tier;
    if (rawTier == null) {
      tier = null;
    } else if (rawTier is String &&
        CycleSignal.allowedMucusTiers.contains(rawTier)) {
      tier = rawTier;
    } else {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: "tier must be 'dry', 'sticky', 'eggwhite', or null.",
        field: 'tier',
      );
    }
    final CycleSignal? saved =
        await _container.read(cycleDataProvider.notifier).upsertMucus(
              recordedDate: recordedDate,
              tier: tier,
            );
    return <String, Object?>{
      'signal': saved == null ? null : serializeCycleSignal(saved),
      'deleted': saved == null,
    };
  }

  Future<Map<String, Object?>> _handleSignalsReportTimezone(
    Map<String, Object?> params,
  ) async {
    final int utcOffsetMinutes = _requireInt(params, 'utcOffsetMinutes');
    final res = await _container
        .read(cycleDataProvider.notifier)
        .reportTimezoneOffset(utcOffsetMinutes);
    return <String, Object?>{
      'jumpDetected': res.jumpDetected,
      'deltaHours': res.deltaHours,
      'promptPending': res.promptPending,
      'cycleStartToken': res.cycleStartToken,
    };
  }

  Future<Map<String, Object?>> _handleSignalsDismissTzPrompt(
    Map<String, Object?> params,
  ) async {
    final String token = _requireString(params, 'cycleStartToken');
    await _container.read(cycleDataProvider.notifier).dismissTzPrompt(token);
    return const <String, Object?>{'dismissed': true};
  }

  // ---------------------------------------------------------------------------
  // ppg.* (Android Camera2 scalar stream -> pure-Dart PpgSignalProcessor)
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handlePpgStart(
    Map<String, Object?> params,
  ) async {
    final int rawDuration = _optionalInt(params, 'durationSec') ?? 25;
    if (rawDuration < 15 || rawDuration > 30) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'durationSec must be between 15 and 30.',
        field: 'durationSec',
      );
    }
    final int startToken = ++_ppgStartToken;
    final PpgCaptureService service = _container.read(ppgCaptureServiceProvider);
    final bool available =
        service.isAvailable && await service.checkAvailability();
    if (_disposed ||
        startToken != _ppgStartToken ||
        !_container.read(vaultSessionProvider).isUnlocked) {
      return const <String, Object?>{
        'started': false,
        'permissionGranted': false,
        'available': false,
      };
    }
    if (!available) {
      _emitEvent('ppg:error', const <String, Object?>{
        'code': 'UNAVAILABLE',
        'message': 'PPG capture is not available on this device.',
      });
      return const <String, Object?>{
        'started': false,
        'permissionGranted': false,
        'available': false,
      };
    }

    final PpgPermissionStatus perm = await service.requestPermission();
    if (_disposed ||
        startToken != _ppgStartToken ||
        !_container.read(vaultSessionProvider).isUnlocked) {
      return <String, Object?>{
        'started': false,
        'permissionGranted': perm == PpgPermissionStatus.granted,
        'available': perm != PpgPermissionStatus.unavailable,
      };
    }
    if (perm != PpgPermissionStatus.granted) {
      final String errCode =
          perm == PpgPermissionStatus.denied ? 'PERMISSION_DENIED' : 'UNAVAILABLE';
      _emitEvent('ppg:error', <String, Object?>{
        'code': errCode,
        'message': perm == PpgPermissionStatus.denied
            ? 'Camera permission denied.'
            : 'PPG camera is unavailable.',
      });
      return <String, Object?>{
        'started': false,
        'permissionGranted': false,
        'available': perm != PpgPermissionStatus.unavailable,
      };
    }

    // Serialize stop -> start so prior stopCapture never tears down the new session (`BRG-013`).
    final bool hadActiveCapture = _ppgSub != null;
    _scrubPpgRamAndCancel(bumpStartToken: false);
    if (hadActiveCapture) {
      await _stopPpgAndAwait(service);
    }
    if (_disposed ||
        startToken != _ppgStartToken ||
        !_container.read(vaultSessionProvider).isUnlocked) {
      return const <String, Object?>{
        'started': false,
        'permissionGranted': true,
        'available': true,
      };
    }

    final int sessionId = _ppgSessionId;
    _ppgTargetDurationMs = rawDuration * 1000;
    _ppgLastPushMs = -1000;
    _ppgLastLumaPushMs = -1000;
    _ppgPendingLumaFrame = null;
    _ppgPendingLumaSize = 0;
    _ppgFinalizing = false;
    _ppgAligned = false;
    _ppgStableSinceMs = null;
    _ppgMeasureStartMs = null;
    _ppgLostFingerSinceMs = null;
    _ppgLastLiveBpm = null;
    _ppgLastLiveSqi = 0.0;
    _ppgLastDspEvalMs = -1000;

    final Stream<PpgRawSample> stream =
        service.startCapture(maxDurationSec: 35);
    _ppgSub = stream.listen(
      (PpgRawSample sample) {
        if (_disposed ||
            sessionId != _ppgSessionId ||
            _ppgFinalizing ||
            !_container.read(vaultSessionProvider).isUnlocked) {
          return;
        }
        final bool fingerDetected = _isPpgFingerDetected(sample);
        if (!fingerDetected) {
          _zeroAndClearDoubles(_ppgWaveSamples);
        } else {
          _ppgWaveSamples.add(sample.redMean);
          if (_ppgWaveSamples.length > 48) {
            _ppgWaveSamples.removeRange(0, _ppgWaveSamples.length - 48);
          }
        }
        if (sample.lumaFrame != null && sample.lumaSize > 0) {
          _ppgPendingLumaFrame = sample.lumaFrame;
          _ppgPendingLumaSize = sample.lumaSize;
        }

        bool stageTransitioned = false;
        if (!_ppgAligned) {
          if (!fingerDetected) {
            _ppgStableSinceMs = null;
            _clearPpgSampleBuffers();
          } else {
            _ppgStableSinceMs ??= sample.elapsedMs;
            final int stableMs = sample.elapsedMs - _ppgStableSinceMs!;
            final bool readyToLock = stableMs >= 450 &&
                (sample.fingerCovered == null ||
                    sample.aeLocked ||
                    (sample.saturatedRatio <= 0.08 && stableMs >= 900));
            if (readyToLock) {
              _ppgAligned = true;
              _ppgMeasureStartMs = sample.elapsedMs;
              _ppgLostFingerSinceMs = null;
              _ppgLastLiveBpm = null;
              _ppgLastLiveSqi = 0.0;
              _ppgLastDspEvalMs = -1000;
              _clearPpgSampleBuffers();
              _appendPpgSample(sample);
              stageTransitioned = true;
            }
          }
        } else {
          if (!fingerDetected) {
            _ppgLostFingerSinceMs ??= sample.elapsedMs;
            final int lostMs = sample.elapsedMs - _ppgLostFingerSinceMs!;
            final int measureElapsedMs =
                (sample.elapsedMs - (_ppgMeasureStartMs ?? sample.elapsedMs))
                    .clamp(0, _ppgTargetDurationMs);
            if (lostMs > 2000 && measureElapsedMs < 8000) {
              _ppgAligned = false;
              _ppgStableSinceMs = null;
              _ppgMeasureStartMs = null;
              _ppgLostFingerSinceMs = null;
              _ppgLastLiveBpm = null;
              _ppgLastLiveSqi = 0.0;
              _ppgLastDspEvalMs = -1000;
              _clearPpgSampleBuffers();
              _zeroAndClearDoubles(_ppgWaveSamples);
              stageTransitioned = true;
            } else {
              _appendPpgSample(sample);
            }
          } else {
            _ppgLostFingerSinceMs = null;
            _appendPpgSample(sample);
          }
        }

        final int effectiveElapsedMs = _effectivePpgElapsedMs(sample.elapsedMs);
        final bool reachedTarget =
            _ppgAligned && effectiveElapsedMs >= _ppgTargetDurationMs;
        final bool reachedSafetyCutoff = sample.elapsedMs >= 32500;

        if (stageTransitioned ||
            sample.elapsedMs - _ppgLastPushMs >= 85 ||
            reachedTarget ||
            reachedSafetyCutoff) {
          _ppgLastPushMs = sample.elapsedMs;
          _emitPpgLiveSample(sample, fingerDetected: fingerDetected);
        }

        if (reachedTarget || reachedSafetyCutoff) {
          unawaited(_finalizePpgCapture(sessionId));
        }
      },
      onError: (Object error) {
        if (_disposed || sessionId != _ppgSessionId || _ppgFinalizing) {
          return;
        }
        final String code;
        if (error is PlatformException) {
          code = switch (error.code) {
            'THERMAL_CUTOFF' ||
            'CAMERA_ERROR' ||
            'PERMISSION_DENIED' ||
            'UNAVAILABLE' ||
            'LOW_SAMPLING_RATE' ||
            'CANCELLED' =>
              error.code,
            _ => 'CAMERA_ERROR',
          };
        } else {
          code = 'CAMERA_ERROR';
        }
        final String message = _ppgErrorMessageForCode(code);
        _scrubPpgRamAndCancel();
        _emitEvent('ppg:error', <String, Object?>{
          'code': code,
          'message': message,
        });
      },
      onDone: () {
        if (_disposed || sessionId != _ppgSessionId || _ppgFinalizing) {
          return;
        }
        if (_ppgRedSamples.isNotEmpty) {
          unawaited(_finalizePpgCapture(sessionId));
        }
      },
      cancelOnError: true,
    );

    return const <String, Object?>{
      'started': true,
      'permissionGranted': true,
      'available': true,
    };
  }

  Future<Map<String, Object?>> _handlePpgStop() async {
    _scrubPpgRamAndCancel();
    return const <String, Object?>{'stopped': true};
  }

  static bool _isPpgFingerDetected(PpgRawSample sample) {
    if (sample.fingerCovered != null) {
      return sample.fingerCovered!;
    }
    return sample.redMean >= 60.0 && sample.saturatedRatio < 0.90;
  }

  int _effectivePpgElapsedMs(int rawElapsedMs) {
    if (!_ppgAligned) {
      return 0;
    }
    final int measureStart = _ppgMeasureStartMs ?? 0;
    if (measureStart <= 600) {
      return rawElapsedMs;
    }
    return (rawElapsedMs - measureStart).clamp(0, _ppgTargetDurationMs);
  }

  void _emitPpgLiveSample(
    PpgRawSample sample, {
    required bool fingerDetected,
  }) {
    double liveSqi = 0.0;
    if (!fingerDetected) {
      liveSqi = 0.0;
      _ppgLastLiveSqi = 0.0;
      _ppgLastLiveBpm = null;
      _ppgLastDspEvalMs = -1000;
    } else if (!_ppgAligned) {
      liveSqi = (1.0 - sample.saturatedRatio).clamp(0.0, 0.45);
      _ppgLastLiveSqi = liveSqi;
    } else if (_ppgRedSamples.length >= 120) {
      if (_ppgLastDspEvalMs < 0 ||
          sample.elapsedMs - _ppgLastDspEvalMs >= 450) {
        _ppgLastDspEvalMs = sample.elapsedMs;
        final double fs = _estimateFsHz(_ppgTimestampsMs);
        const int maxWin = 270;
        final int start =
            _ppgRedSamples.length > maxWin ? _ppgRedSamples.length - maxWin : 0;
        final List<double> redSlice = _ppgRedSamples.sublist(start);
        final List<double>? greenSlice =
            _ppgGreenSamples.length == _ppgRedSamples.length
                ? _ppgGreenSamples.sublist(start)
                : null;
        final List<int>? tsSlice =
            _ppgTimestampsMs.length == _ppgRedSamples.length
                ? _ppgTimestampsMs.sublist(start)
                : null;
        final List<double>? satSlice =
            _ppgSaturatedRatios.length == _ppgRedSamples.length
                ? _ppgSaturatedRatios.sublist(start)
                : null;
        final PpgProcessResult res = PpgSignalProcessor.processLiveCapture(
          redSlice,
          greenSamples: greenSlice,
          timestampsMs: tsSlice,
          saturatedRatios: satSlice,
          fsHz: fs,
          assume8BitScale: true,
        );
        _ppgLastLiveSqi = res.sqi;
        if (res.bpm != null &&
            res.bpm!.isFinite &&
            res.bpm! >= CycleSignal.ppgBpmMinAccepted &&
            res.bpm! <= CycleSignal.ppgBpmMaxAccepted &&
            res.sqi >= 0.55) {
          _ppgLastLiveBpm = (res.bpm! * 10.0).round() / 10.0;
        }
      }
      liveSqi = _ppgLastLiveSqi;
    } else {
      liveSqi = (1.0 - sample.saturatedRatio).clamp(0.0, 0.55);
      _ppgLastLiveSqi = liveSqi;
    }
    final String sqiState = liveSqi >= 0.75
        ? 'good'
        : (liveSqi >= 0.40 ? 'stabilizing' : 'poor');
    final int effectiveElapsedMs = _effectivePpgElapsedMs(sample.elapsedMs);
    final double progress = _ppgAligned
        ? (effectiveElapsedMs / _ppgTargetDurationMs).clamp(0.0, 1.0)
        : 0.0;
    final List<double> wave = _buildLiveWave(
      _ppgWaveSamples,
      fingerDetected: fingerDetected,
    );
    final Map<String, Object?> payload = <String, Object?>{
      'stage': _ppgAligned ? 'measuring' : 'aligning',
      'elapsedMs': effectiveElapsedMs,
      'durationMs': _ppgTargetDurationMs,
      'progress': progress,
      'liveSqi': liveSqi,
      'sqiState': sqiState,
      'liveBpm': _ppgAligned ? _ppgLastLiveBpm : null,
      'saturatedRatio': sample.saturatedRatio,
      'fingerDetected': fingerDetected,
      'aeLocked': sample.aeLocked,
      'redMean': sample.redMean,
      'wave': wave,
    };
    final String? candidateLuma = sample.lumaFrame ?? _ppgPendingLumaFrame;
    final int candidateLumaSize =
        sample.lumaFrame != null ? sample.lumaSize : _ppgPendingLumaSize;
    _ppgPendingLumaFrame = null;
    _ppgPendingLumaSize = 0;
    if (candidateLuma != null && candidateLumaSize > 0) {
      final bool shouldForwardLuma = !fingerDetected ||
          !_ppgAligned ||
          sqiState != 'good' ||
          (sample.elapsedMs - _ppgLastLumaPushMs >= 300);
      if (shouldForwardLuma) {
        _ppgLastLumaPushMs = sample.elapsedMs;
        payload['lumaFrame'] = candidateLuma;
        payload['lumaSize'] = candidateLumaSize;
      }
    }
    _emitEvent('ppg:sample', payload);
  }

  static List<double> _buildLiveWave(
    List<double> samples, {
    required bool fingerDetected,
  }) {
    if (!fingerDetected || samples.length < 4) {
      return const <double>[];
    }
    const int maxPoints = 48;
    const int halfWin = 7;
    final int count = samples.length > maxPoints ? maxPoints : samples.length;
    final int start = samples.length - count;

    final List<double> prefix = List<double>.filled(count + 1, 0.0);
    for (int i = 0; i < count; i++) {
      final double v = samples[start + i];
      prefix[i + 1] = prefix[i] + (v.isFinite ? v : 0.0);
    }

    final List<double> detrended = List<double>.filled(count, 0.0);
    double minVal = double.infinity;
    double maxVal = double.negativeInfinity;
    for (int i = 0; i < count; i++) {
      final int lo = i > halfWin ? i - halfWin : 0;
      final int hi = (i + halfWin + 1) < count ? (i + halfWin + 1) : count;
      final double localMean = (prefix[hi] - prefix[lo]) / (hi - lo);
      final double raw = samples[start + i];
      final double d = (raw.isFinite ? raw : localMean) - localMean;
      detrended[i] = d;
      if (d < minVal) minVal = d;
      if (d > maxVal) maxVal = d;
    }

    final double span = maxVal - minVal;
    if (!span.isFinite || span <= 1e-6) {
      return List<double>.filled(count, 0.0, growable: false);
    }
    final double mid = 0.5 * (maxVal + minVal);
    final double halfSpan = 0.5 * span;
    final List<double> wave = List<double>.filled(count, 0.0, growable: false);
    for (int i = 0; i < count; i++) {
      final double norm = ((detrended[i] - mid) / halfSpan).clamp(-1.0, 1.0);
      final double rounded = (norm * 1000.0).round() / 1000.0;
      wave[i] = rounded == 0.0 ? 0.0 : rounded;
    }
    return wave;
  }

  Future<void> _finalizePpgCapture(int sessionId) async {
    if (_ppgFinalizing || sessionId != _ppgSessionId) {
      return;
    }
    _ppgFinalizing = true;

    final List<double> samplesCopy = List<double>.of(_ppgRedSamples);
    final List<double> greenCopy = List<double>.of(_ppgGreenSamples);
    final List<int> tsCopy = List<int>.of(_ppgTimestampsMs);
    final List<double> satCopy = List<double>.of(_ppgSaturatedRatios);
    _clearPpgSampleBuffers();
    _zeroAndClearDoubles(_ppgWaveSamples);
    _ppgPendingLumaFrame = null;
    _ppgPendingLumaSize = 0;
    _ppgAligned = false;
    _ppgStableSinceMs = null;
    _ppgMeasureStartMs = null;
    _ppgLostFingerSinceMs = null;
    _ppgLastLiveBpm = null;
    _ppgLastLiveSqi = 0.0;
    _ppgLastDspEvalMs = -1000;

    try {
      final StreamSubscription<PpgRawSample>? sub = _ppgSub;
      _ppgSub = null;
      if (sub != null) {
        unawaited(sub.cancel());
      }
      unawaited(_container.read(ppgCaptureServiceProvider).stopCapture());

      if (_disposed || !_container.read(vaultSessionProvider).isUnlocked) {
        return;
      }

      final double fs = _estimateFsHz(tsCopy);
      final PpgProcessResult processed = PpgSignalProcessor.processLiveCapture(
        samplesCopy,
        greenSamples: greenCopy.length == samplesCopy.length ? greenCopy : null,
        timestampsMs: tsCopy.length == samplesCopy.length ? tsCopy : null,
        saturatedRatios: satCopy.length == samplesCopy.length ? satCopy : null,
        fsHz: fs,
        assume8BitScale: true,
      );

      final CalendarDate today = _today();
      final double? safeBpm =
          (processed.bpm != null && processed.bpm!.isFinite)
              ? processed.bpm
              : null;
      final double safeSqi = processed.sqi.isFinite
          ? processed.sqi.clamp(0.0, 1.0)
          : 0.0;
      final bool accepted = processed.accepted &&
          safeSqi >= CycleSignal.ppgSqiMinAccepted &&
          safeBpm != null &&
          safeBpm >= CycleSignal.ppgBpmMinAccepted &&
          safeBpm <= CycleSignal.ppgBpmMaxAccepted;

      CycleSignal? persisted;
      try {
        persisted = await _container
            .read(cycleSignalRepositoryProvider)
            .upsertSignal(
              CycleSignal(
                recordedDate: today,
                signalType: CycleSignal.typePpgRhr,
                valueNum: safeBpm,
                sqi: safeSqi,
                accepted: accepted,
              ),
            );
        if (accepted &&
            sessionId == _ppgSessionId &&
            _container.read(vaultSessionProvider).isUnlocked) {
          final PredictionRepository predRepo =
              _container.read(predictionRepositoryProvider);
          if (predRepo is SqlitePredictionRepository) {
            await predRepo.refreshUnverifiedPrediction(
              today: today,
              engine: _container.read(cyclePredictionEngineProvider),
            );
          }
          await _container.read(cycleDataProvider.notifier).refreshAll();
        }
      } catch (_) {
        // Never leak raw waveform or crash on DB error during finalization.
      }

      if (!_disposed && sessionId == _ppgSessionId) {
        final String? rejectReason =
            accepted ? null : _sanitizePpgRejectReason(processed.rejectReason);
        if (rejectReason == 'low_sampling_rate') {
          _emitEvent('ppg:error', <String, Object?>{
            'code': 'LOW_SAMPLING_RATE',
            'message': _ppgErrorMessageForCode('LOW_SAMPLING_RATE'),
          });
        } else {
          _emitEvent('ppg:result', <String, Object?>{
            'recordedDate': today.toIso(),
            'bpm': safeBpm,
            'sqi': safeSqi,
            'accepted': accepted,
            'rejectReason': rejectReason,
            'signal':
                persisted == null ? null : serializeCycleSignal(persisted),
          });
        }
      }
    } finally {
      _zeroAndClearDoubles(samplesCopy);
      _zeroAndClearDoubles(greenCopy);
      _zeroAndClearInts(tsCopy);
      _zeroAndClearDoubles(satCopy);
      // BRG-013: only clear finalizing flag if this session is still current.
      if (sessionId == _ppgSessionId) {
        _ppgFinalizing = false;
      }
    }
  }

  void _appendPpgSample(PpgRawSample sample) {
    _ppgRedSamples.add(sample.redMean);
    if (sample.greenMean != null) {
      _ppgGreenSamples.add(sample.greenMean!);
    }
    _ppgTimestampsMs.add(sample.timestampMs);
    _ppgSaturatedRatios.add(sample.saturatedRatio);
  }

  void _clearPpgSampleBuffers() {
    _zeroAndClearDoubles(_ppgRedSamples);
    _zeroAndClearDoubles(_ppgGreenSamples);
    _zeroAndClearInts(_ppgTimestampsMs);
    _zeroAndClearDoubles(_ppgSaturatedRatios);
  }

  static void _zeroAndClearDoubles(List<double> list) {
    for (int i = 0; i < list.length; i++) {
      list[i] = 0.0;
    }
    list.clear();
  }

  static void _zeroAndClearInts(List<int> list) {
    for (int i = 0; i < list.length; i++) {
      list[i] = 0;
    }
    list.clear();
  }

  void _scrubPpgRamAndCancel({bool bumpStartToken = true}) {
    if (bumpStartToken) {
      _ppgStartToken += 1;
    }
    _ppgSessionId += 1;
    _ppgFinalizing = false;
    _ppgAligned = false;
    _ppgStableSinceMs = null;
    _ppgMeasureStartMs = null;
    _ppgLostFingerSinceMs = null;
    _ppgLastLiveBpm = null;
    _ppgLastLiveSqi = 0.0;
    _ppgLastDspEvalMs = -1000;
    _clearPpgSampleBuffers();
    _zeroAndClearDoubles(_ppgWaveSamples);
    _ppgLastPushMs = -1000;
    _ppgLastLumaPushMs = -1000;
    _ppgPendingLumaFrame = null;
    _ppgPendingLumaSize = 0;
    final StreamSubscription<PpgRawSample>? sub = _ppgSub;
    _ppgSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
      _safeStopPpgService();
    }
  }

  Future<void> _stopPpgAndAwait(PpgCaptureService service) async {
    try {
      if (service.isAvailable) {
        await service.stopCapture();
      }
    } catch (_) {
      // Fail-Closed during teardown or headless unit tests without binding.
    }
  }

  void _safeStopPpgService() {
    try {
      final PpgCaptureService service =
          _container.read(ppgCaptureServiceProvider);
      if (service.isAvailable) {
        unawaited(service.stopCapture());
      }
    } catch (_) {
      // Fail-Closed during teardown or headless unit tests without binding.
    }
  }

  static double _estimateFsHz(List<int> timestampsMs) {
    if (timestampsMs.length < 2) {
      return PpgSignalProcessor.defaultFsHz;
    }
    final int spanMs = timestampsMs.last - timestampsMs.first;
    if (spanMs < 1000) {
      return PpgSignalProcessor.defaultFsHz;
    }
    final double fs = (timestampsMs.length - 1) * 1000.0 / spanMs;
    if (!fs.isFinite) {
      return PpgSignalProcessor.defaultFsHz;
    }
    return fs.clamp(1.0, 60.0);
  }

  static String _ppgErrorMessageForCode(String code) => switch (code) {
        'THERMAL_CUTOFF' => 'Capture stopped by thermal safety limit.',
        'PERMISSION_DENIED' => 'Camera permission denied.',
        'UNAVAILABLE' => 'PPG camera is unavailable.',
        'LOW_SAMPLING_RATE' =>
          'Camera frame rate is too low for heart rate capture.',
        'CANCELLED' => 'PPG capture cancelled.',
        _ => 'PPG capture error.',
      };

  static String _sanitizePpgRejectReason(String? raw) => switch (raw) {
        'low_sampling_rate' ||
        'low_sqi' ||
        'too_short' ||
        'non_finite' ||
        'flatline' ||
        'saturated_clipping' ||
        'bpm_out_of_range' ||
        'high_frequency_alias' ||
        'invalid_lag_range' ||
        'invalid_timestamps' ||
        'timestamp_gap' ||
        'invalid_channel_length' ||
        'invalid_saturation_length' ||
        'channel_mismatch' =>
          raw!,
        _ => 'low_sqi',
      };

  static void _validateCycleNoteLength(String? note) {
    if (note != null &&
        PyMath.unicodeCodePointLength(note) >
            SqliteCycleRepository.maxCycleNoteLength) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message:
            'Cycle note exceeds ${SqliteCycleRepository.maxCycleNoteLength} characters.',
        field: 'note',
      );
    }
  }

  Future<Map<String, Object?>> _handleCyclesDelete(
    Map<String, Object?> params,
  ) async {
    final int id = _requireInt(params, 'id');
    await _container.read(cycleDataProvider.notifier).deleteCycle(id);
    return <String, Object?>{'deleted': true, 'id': id};
  }

  Future<Map<String, Object?>> _handleCyclesApplyBoundary(
    Map<String, Object?> params,
  ) async {
    final String rawOp = _requireString(params, 'op');
    final CycleBoundaryOp op = switch (rawOp) {
      'start' => CycleBoundaryOp.start,
      'end' => CycleBoundaryOp.end,
      'clear' => CycleBoundaryOp.clear,
      'remove' => CycleBoundaryOp.remove,
      _ => throw const DomainError(
          code: DomainErrorCode.validationError,
          message: "op must be 'start', 'end', 'clear', or 'remove'.",
          field: 'op',
        ),
    };
    final CalendarDate day = parseRequiredCalendarDate(params['day'], 'day');
    final CycleBoundaryResult result = await _container
        .read(cycleDataProvider.notifier)
        .applyBoundaryOp(op: op, day: day);
    return serializeCycleBoundaryResult(result);
  }

  // ---------------------------------------------------------------------------
  // daily.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handleDailyList(
    Map<String, Object?> params,
  ) async {
    final CalendarDate? from =
        parseOptionalCalendarDate(params['from'], 'from');
    final CalendarDate? to = parseOptionalCalendarDate(params['to'], 'to');
    final List<DailyRecord> records = await _container
        .read(dailyRepositoryProvider)
        .listDailyRecords(from: from, to: to);
    return <String, Object?>{
      'records': records.map(serializeDailyRecord).toList(growable: false),
    };
  }

  Future<Map<String, Object?>> _handleDailyGet(
    Map<String, Object?> params,
  ) async {
    final CalendarDate date = parseRequiredCalendarDate(
      params['recordDate'] ?? params['date'],
      'record_date',
    );
    final DailyRecord? record =
        await _container.read(dailyRepositoryProvider).getDailyRecord(date);
    return <String, Object?>{
      'record': record == null ? null : serializeDailyRecord(record),
    };
  }

  Future<Map<String, Object?>> _handleDailyUpsert(
    Map<String, Object?> params,
  ) async {
    final DailyRecord input = parseDailyRecordInput(params);
    final DailyRecord saved =
        await _container.read(cycleDataProvider.notifier).saveDailyRecord(input);
    return <String, Object?>{'record': serializeDailyRecord(saved)};
  }

  Future<Map<String, Object?>> _handleDailyDelete(
    Map<String, Object?> params,
  ) async {
    final CalendarDate date = parseRequiredCalendarDate(
      params['recordDate'] ?? params['date'],
      'record_date',
    );
    await _container.read(dailyRepositoryProvider).deleteDailyRecord(date);
    await _container.read(cycleDataProvider.notifier).refreshAll();
    return <String, Object?>{'deleted': true, 'recordDate': date.toIso()};
  }

  // ---------------------------------------------------------------------------
  // journal.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handleJournalList(
    Map<String, Object?> params,
  ) async {
    final CalendarDate? from =
        parseOptionalCalendarDate(params['from'], 'from');
    final CalendarDate? to = parseOptionalCalendarDate(params['to'], 'to');
    final List<DailyJournal> journals = await _container
        .read(dailyRepositoryProvider)
        .listDailyJournals(from: from, to: to);
    return <String, Object?>{
      'journals': journals.map(serializeDailyJournal).toList(growable: false),
    };
  }

  Future<Map<String, Object?>> _handleJournalGet(
    Map<String, Object?> params,
  ) async {
    final CalendarDate date = parseRequiredCalendarDate(
      params['recordDate'] ?? params['date'],
      'record_date',
    );
    final DailyJournal? journal =
        await _container.read(dailyRepositoryProvider).getDailyJournal(date);
    return <String, Object?>{
      'journal': journal == null ? null : serializeDailyJournal(journal),
    };
  }

  Future<Map<String, Object?>> _handleJournalSave(
    Map<String, Object?> params,
  ) async {
    final CalendarDate today = _today();
    final Object? rawDate = params['recordDate'] ?? params['date'];
    final CalendarDate date = rawDate == null
        ? today
        : parseRequiredCalendarDate(rawDate, 'record_date');

    final Object? rawNote = params['note'];
    if (rawNote != null && rawNote is! String) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Journal note must be a string or null.',
        field: 'note',
      );
    }

    final DailyJournal? saved =
        await _container.read(dailyRepositoryProvider).saveDailyJournal(
              date: date,
              note: rawNote as String?,
              today: today,
            );
    await _container.read(cycleDataProvider.notifier).refreshAll();
    return <String, Object?>{
      'journal': saved == null ? null : serializeDailyJournal(saved),
      'deleted': saved == null,
    };
  }

  // ---------------------------------------------------------------------------
  // analysis.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handleAnalysisSnapshot(
    Map<String, Object?> params,
  ) async {
    final AppLocale locale = _resolveOptionalLocaleParam(params);
    CycleDataSnapshot snapshot = _container.read(cycleDataProvider);
    if (!snapshot.loaded) {
      await _container.read(cycleDataProvider.notifier).refreshAll();
      snapshot = _container.read(cycleDataProvider);
    }
    if (!snapshot.loaded && snapshot.lastError != null) {
      throw DomainError(
        code: snapshot.lastError!,
        message: BridgeError.sanitizedMessageForDomainError(snapshot.lastError!),
      );
    }

    final LocalizedPredictionTrace? localizedTrace =
        snapshot.predictionTrace == null
            ? null
            : TraceLocalizer.localize(
                snapshot.predictionTrace!,
                AppLocalizations(locale),
                diagnostics: snapshot.traceDiagnostics,
              );

    return <String, Object?>{
      'asOfToday': snapshot.asOfToday?.toIso(),
      'currentFuturePrediction': snapshot.currentFuturePrediction == null
          ? null
          : serializePrediction(snapshot.currentFuturePrediction!),
      'predictions': snapshot.predictions
          .map(serializePrediction)
          .toList(growable: false),
      'evaluationReport': snapshot.evaluationReport?.toJsonMap(),
      'backtest': snapshot.backtestSamples
          .map((BacktestSample b) => b.toJsonMap())
          .toList(growable: false),
      'ovulationEstimate': snapshot.ovulationEstimate == null
          ? null
          : serializeOvulationEstimate(snapshot.ovulationEstimate!),
      'trace': localizedTrace?.toJsonMap(),
      'traceDiagnostics': snapshot.traceDiagnostics,
      'locale': locale.code,
      'modelVersion': snapshot.modelVersion,
      'activeModalityMask': snapshot.activeModalityMask,
      'suggestDisruptorPrompt': snapshot.suggestDisruptorPrompt,
      'weightShiftWidened': snapshot.weightShiftWidened,
      'mucusNarrowed': snapshot.mucusNarrowed,
      'ppgShiftDetected': snapshot.ppgShiftDetected,
      'tzJumpPrompt': snapshot.tzJumpPrompt?.toJsonMap(),
    };
  }

  Future<Map<String, Object?>> _handleAnalysisTrace(
    Map<String, Object?> params,
  ) async {
    final AppLocale locale = _resolveOptionalLocaleParam(params);
    CycleDataSnapshot snapshot = _container.read(cycleDataProvider);
    if (!snapshot.loaded) {
      await _container.read(cycleDataProvider.notifier).refreshAll();
      snapshot = _container.read(cycleDataProvider);
    }
    if (!snapshot.loaded && snapshot.lastError != null) {
      throw DomainError(
        code: snapshot.lastError!,
        message: BridgeError.sanitizedMessageForDomainError(snapshot.lastError!),
      );
    }

    final LocalizedPredictionTrace? localizedTrace =
        snapshot.predictionTrace == null
            ? null
            : TraceLocalizer.localize(
                snapshot.predictionTrace!,
                AppLocalizations(locale),
                diagnostics: snapshot.traceDiagnostics,
              );

    return <String, Object?>{
      'locale': locale.code,
      'trace': localizedTrace?.toJsonMap(),
    };
  }

  // ---------------------------------------------------------------------------
  // backup.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handleBackupExportJson() async {
    final String content = await _container
        .read(cycleDataProvider.notifier)
        .exportBackup(BackupFileFormat.json);
    return <String, Object?>{'content': content, 'format': 'json'};
  }

  Future<Map<String, Object?>> _handleBackupExportCsv() async {
    final String content = await _container
        .read(cycleDataProvider.notifier)
        .exportBackup(BackupFileFormat.csv);
    return <String, Object?>{'content': content, 'format': 'csv'};
  }

  Future<Map<String, Object?>> _handleBackupImportJson(
    Map<String, Object?> params,
  ) async {
    final String rawJson = _requireString(params, 'rawJson');
    final bool allowAnomalies = _optionalBool(params, 'allowAnomalies') ?? false;
    final BackupImportSummary summary =
        await _container.read(cycleDataProvider.notifier).importBackup(
              format: BackupFileFormat.json,
              rawText: rawJson,
              allowAnomalies: allowAnomalies,
            );
    return serializeBackupImportSummary(summary);
  }

  Future<Map<String, Object?>> _handleBackupImportCsv(
    Map<String, Object?> params,
  ) async {
    final String rawCsv = _requireString(params, 'rawCsv');
    final bool allowAnomalies = _optionalBool(params, 'allowAnomalies') ?? false;
    final BackupImportSummary summary =
        await _container.read(cycleDataProvider.notifier).importBackup(
              format: BackupFileFormat.csv,
              rawText: rawCsv,
              allowAnomalies: allowAnomalies,
            );
    return serializeBackupImportSummary(summary);
  }

  Future<Map<String, Object?>> _handleBackupListSnapshots() async {
    final List<BackupSnapshotInfo> snapshots =
        await _container.read(backupRepositoryProvider).listEncryptedSnapshots();
    return <String, Object?>{
      'snapshots': snapshots
          .map(serializeBackupSnapshotInfo)
          .toList(growable: false),
    };
  }

  /// Restores an encrypted pre-import snapshot after mandatory current
  /// passphrase verification (`V4-D03`, `BKR-011`).
  Future<Map<String, Object?>> _handleBackupRestoreSnapshot(
    Map<String, Object?> params,
  ) async {
    final String snapshotId = _requireString(params, 'snapshotId');
    if (snapshotId.trim().isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'snapshotId cannot be empty.',
        field: 'snapshotId',
      );
    }
    final String currentPassphrase =
        _requirePassphrase(params, 'currentPassphrase');
    await _verifyCurrentPassphrase(currentPassphrase);

    final BackupImportSummary summary =
        await _container.read(backupRepositoryProvider).restoreSnapshot(
              snapshotId: snapshotId,
              today: _today(),
            );
    await _container.read(cycleDataProvider.notifier).refreshAll();
    return serializeBackupImportSummary(summary);
  }

  Future<void> _verifyCurrentPassphrase(String currentPassphrase) async {
    final AppStorageLocations locations =
        await _container.read(appStoragePathsProvider).resolve();
    final String trimmedDir =
        locations.dataDirPath.replaceAll(RegExp(r'[/\\]+$'), '');
    final String metaPath =
        '$trimmedDir${Platform.pathSeparator}${SqliteVaultRepository.metaFileName}';
    final VaultMeta? meta = VaultMetaStore(metaPath).readSync();
    if (meta == null) {
      throw const DomainError(
        code: DomainErrorCode.vaultLocked,
        message: 'Vault is not initialized.',
      );
    }
    final Uint8List kek = await VaultCryptoIsolate.deriveKek(
      passphrase: currentPassphrase,
      salt: meta.saltBytes,
      iterations: meta.kdfIterations,
      engine: _container.read(pbkdf2EngineProvider),
    );
    try {
      final Uint8List dek = await VaultCryptoIsolate.unwrapDek(
        meta.wrappedDek,
        kek,
        aad: meta.dekAad,
      );
      try {
        final bool macOk = await VaultMetaStore.verifyMetaMac(meta, dek);
        if (!macOk) {
          throw const DomainError(
            code: DomainErrorCode.validationError,
            message: 'Envelope metadata verification failed.',
            field: 'vault_meta',
          );
        }
      } finally {
        VaultCryptoIsolate.zeroFill(dek);
      }
    } finally {
      VaultCryptoIsolate.zeroFill(kek);
    }
  }

  static void _validateSuggestedExportFileName(String fileName) {
    final String trimmed = fileName.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 180 ||
        trimmed.contains('/') ||
        trimmed.contains(r'\') ||
        trimmed.contains('..') ||
        trimmed.contains('\x00')) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Invalid export file name.',
        field: 'suggestedFileName',
      );
    }
  }

  Future<Map<String, Object?>> _handleBackupSaveExportFile(
    Map<String, Object?> params,
  ) async {
    final BackupFileFormat format = _parseBackupFormat(params['format']);
    final String suggestedFileName =
        _requireString(params, 'suggestedFileName');
    _validateSuggestedExportFileName(suggestedFileName);
    if (params.containsKey('content') && params['content'] != null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Caller-supplied export content is not permitted.',
        field: 'content',
      );
    }
    final String content =
        await _container.read(cycleDataProvider.notifier).exportBackup(format);

    final FileSaveResult result =
        await _container.read(fileIoServiceProvider).saveExportFile(
              suggestedFileName: suggestedFileName,
              content: content,
              format: format,
            );
    if (result.status == FileIoStatus.failed) {
      throw const _BridgeCodedException(
        code: BridgeErrorCode.fileIoFailed,
        message: 'Failed to save export file.',
      );
    }
    return <String, Object?>{
      'status': result.status.name,
      'savedPath': result.savedPath,
    };
  }

  Future<Map<String, Object?>> _handleBackupShareExportFile(
    Map<String, Object?> params,
  ) async {
    final BackupFileFormat format = _parseBackupFormat(params['format']);
    final String suggestedFileName =
        _requireString(params, 'suggestedFileName');
    _validateSuggestedExportFileName(suggestedFileName);
    if (params.containsKey('content') && params['content'] != null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Caller-supplied export content is not permitted.',
        field: 'content',
      );
    }
    final String content =
        await _container.read(cycleDataProvider.notifier).exportBackup(format);

    final FileSaveResult result =
        await _container.read(fileIoServiceProvider).shareExportFile(
              suggestedFileName: suggestedFileName,
              content: content,
              format: format,
            );
    if (result.status == FileIoStatus.failed) {
      throw const _BridgeCodedException(
        code: BridgeErrorCode.fileIoFailed,
        message: 'Failed to share export file.',
      );
    }
    return <String, Object?>{
      'status': result.status.name,
      'savedPath': result.savedPath,
    };
  }

  Future<Map<String, Object?>> _handleBackupPickBackupFile(
    Map<String, Object?> params,
  ) async {
    final BackupFileFormat format = _parseBackupFormat(params['format']);
    final int? rawMaxBytes = _optionalInt(params, 'maxBytes');
    if (rawMaxBytes != null && rawMaxBytes <= 0) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'maxBytes must be a positive integer.',
        field: 'maxBytes',
      );
    }
    final int maxBytes = rawMaxBytes == null
        ? FileIoService.defaultMaxImportBytes
        : rawMaxBytes.clamp(1, FileIoService.defaultMaxImportBytes);

    final FilePickResult result =
        await _container.read(fileIoServiceProvider).pickBackupFile(
              format: format,
              maxBytes: maxBytes,
            );
    if (result.status == FileIoStatus.failed) {
      throw const _BridgeCodedException(
        code: BridgeErrorCode.fileIoFailed,
        message: 'Failed to pick backup file.',
      );
    }
    final PickedBackupFile? picked = result.file;
    return <String, Object?>{
      'status': result.status.name,
      if (picked != null) 'fileName': picked.fileName,
      if (picked != null) 'sizeBytes': picked.sizeBytes,
      if (picked != null) 'content': picked.decodeUtf8(),
      if (picked == null && result.sizeBytes != null)
        'sizeBytes': result.sizeBytes,
    };
  }

  // ---------------------------------------------------------------------------
  // prefs.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handlePrefsGetUi(
    Map<String, Object?> params,
  ) async {
    if (params.containsKey('systemLocales') && params['systemLocales'] != null) {
      final List<String> tags =
          _requireSystemLocaleTags(params['systemLocales'], 'systemLocales');
      _container.read(systemLocaleTagsProvider.notifier).update(tags);
    }
    final UiPrefs loaded =
        await _container.read(uiPrefsRepositoryProvider).load();
    _container.read(themeIdProvider.notifier).seed(loaded.themeId);
    _container
        .read(localeOverrideProvider.notifier)
        .seed(AppLocale.fromCode(loaded.localeCode));
    return serializeUiPrefs(
      loaded,
      resolvedLocale: _container.read(localeProvider),
    );
  }

  Future<Map<String, Object?>> _handlePrefsSetUi(
    Map<String, Object?> params,
  ) async {
    if (params.containsKey('themeId')) {
      final Object? rawThemeId = params['themeId'];
      if (rawThemeId is! String) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'themeId must be a string.',
          field: 'themeId',
        );
      }
      final String? normalized = ThemeIds.tryNormalizeThemeId(rawThemeId);
      if (normalized == null) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'Invalid themeId.',
          field: 'themeId',
        );
      }
      await _container.read(themeIdProvider.notifier).setThemeId(normalized);
      if (normalized == ThemeIds.astralNight) {
        await _container.read(windowControllerProvider).setDarkAppearance(true);
      } else if (normalized == ThemeIds.astralDay) {
        await _container
            .read(windowControllerProvider)
            .setDarkAppearance(false);
      }
    }

    if (params.containsKey('localeCode') || params['clearLocaleCode'] == true) {
      if (params['clearLocaleCode'] == true || params['localeCode'] == null) {
        await _container.read(localeOverrideProvider.notifier).setLocale(null);
      } else {
        final Object? rawLocale = params['localeCode'];
        if (rawLocale is! String) {
          throw const DomainError(
            code: DomainErrorCode.validationError,
            message: 'localeCode must be a string or null.',
            field: 'localeCode',
          );
        }
        final AppLocale? parsed = AppLocale.fromCode(rawLocale);
        if (parsed == null) {
          throw const DomainError(
            code: DomainErrorCode.validationError,
            message: 'Unsupported localeCode.',
            field: 'localeCode',
          );
        }
        await _container
            .read(localeOverrideProvider.notifier)
            .setLocale(parsed);
      }
    }

    final UiPrefs effective = UiPrefs(
      themeId: _container.read(themeIdProvider),
      localeCode: _container.read(localeOverrideProvider)?.code,
    );
    return serializeUiPrefs(
      effective,
      resolvedLocale: _container.read(localeProvider),
    );
  }

  Future<Map<String, Object?>> _handlePrefsSetSystemLocales(
    Map<String, Object?> params,
  ) async {
    if (!params.containsKey('locales')) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'locales is required.',
        field: 'locales',
      );
    }
    final List<String> tags =
        _requireSystemLocaleTags(params['locales'], 'locales');
    _container.read(systemLocaleTagsProvider.notifier).update(tags);
    final AppLocale resolved = _container.read(localeProvider);
    if (_container.read(localeOverrideProvider) == null) {
      await _container
          .read(windowControllerProvider)
          .setTrayLocale(resolved.code);
      await _container
          .read(reminderServiceProvider)
          .updateLocale(resolved.code);
    }
    return <String, Object?>{
      'locales': _container.read(systemLocaleTagsProvider),
      'resolvedLocale': resolved.code,
    };
  }

  Future<Map<String, Object?>> _handlePrefsGetDevice() async {
    final DevicePrefs loaded =
        await _container.read(devicePrefsRepositoryProvider).load();
    _container.read(devicePrefsProvider.notifier).seed(loaded);
    final VaultRepository vaultRepo = _container.read(vaultRepositoryProvider);
    if (vaultRepo is SqliteVaultRepository &&
        _container.read(vaultSessionProvider).isUnlocked) {
      final CalendarDate? dismissedDate =
          await vaultRepo.getDismissedTzCycleStart();
      _container
          .read(devicePrefsProvider.notifier)
          .setDismissedTzPromptCycleStart(
            dismissedDate == null
                ? null
                : JsonDevicePrefsRepository.opaqueCycleStartToken(
                    dismissedDate,
                  ),
          );
    } else {
      _container
          .read(devicePrefsProvider.notifier)
          .setDismissedTzPromptCycleStart(null);
    }
    return serializeDevicePrefs(_container.read(devicePrefsProvider));
  }

  Future<Map<String, Object?>> _handlePrefsSetDevice(
    Map<String, Object?> params,
  ) async {
    final DevicePrefsNotifier notifier =
        _container.read(devicePrefsProvider.notifier);

    if (params.containsKey('tiltParallaxEnabled')) {
      final Object? rawTilt = params['tiltParallaxEnabled'];
      if (rawTilt is! bool) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'tiltParallaxEnabled must be a boolean.',
          field: 'tiltParallaxEnabled',
        );
      }
      await notifier.setTiltParallaxEnabled(rawTilt);
    }

    if (params.containsKey('reducedMotion')) {
      final Object? rawReduced = params['reducedMotion'];
      if (rawReduced is! bool) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'reducedMotion must be a boolean.',
          field: 'reducedMotion',
        );
      }
      _container.read(reducedMotionProvider.notifier).setReducedMotion(rawReduced);
    }

    if (params.containsKey('windowCloseAction')) {
      final Object? rawAction = params['windowCloseAction'];
      if (rawAction != 'exit' && rawAction != 'tray') {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: "windowCloseAction must be 'exit' or 'tray'.",
          field: 'windowCloseAction',
        );
      }
      await notifier.setWindowCloseAction(WindowCloseAction.parse(rawAction));
    }

    if (params.containsKey('cervicalMucusEnabled')) {
      final Object? rawMucus = params['cervicalMucusEnabled'];
      if (rawMucus is! bool) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'cervicalMucusEnabled must be a boolean.',
          field: 'cervicalMucusEnabled',
        );
      }
      await notifier.setCervicalMucusEnabled(rawMucus);
    }

    if (params.containsKey('ppgEnabled')) {
      final Object? rawPpg = params['ppgEnabled'];
      if (rawPpg is! bool) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'ppgEnabled must be a boolean.',
          field: 'ppgEnabled',
        );
      }
      await notifier.setPpgEnabled(rawPpg);
    }

    // BRG-016: explicit `null` clears `lastTzOffsetMin`.
    if (params.containsKey('lastTzOffsetMin')) {
      if (params['lastTzOffsetMin'] == null) {
        await notifier.clearLastTzOffsetMin();
      } else {
        final int offset = _requireInt(params, 'lastTzOffsetMin');
        if (offset < -720 || offset > 840) {
          throw const DomainError(
            code: DomainErrorCode.validationError,
            message: 'lastTzOffsetMin must be in [-720, 840].',
            field: 'lastTzOffsetMin',
          );
        }
        await notifier.setLastTzOffsetMin(offset);
      }
    }

    // BRG-016 + CRV-001: explicit `null` clears encrypted SQLCipher dismissal;
    // non-null tokens are matched against cycles and persisted encrypted only.
    if (params.containsKey('dismissedTzPromptCycleStart')) {
      final VaultRepository vaultRepo =
          _container.read(vaultRepositoryProvider);
      if (params['dismissedTzPromptCycleStart'] == null) {
        if (vaultRepo is SqliteVaultRepository) {
          await vaultRepo.setDismissedTzCycleStart(null);
        }
        notifier.setDismissedTzPromptCycleStart(null);
      } else {
        final String token =
            _requireString(params, 'dismissedTzPromptCycleStart');
        if (!JsonDevicePrefsRepository.isValidOpaqueTzToken(token)) {
          throw const DomainError(
            code: DomainErrorCode.validationError,
            message: 'dismissedTzPromptCycleStart must be an opaque token.',
            field: 'dismissedTzPromptCycleStart',
          );
        }
        await _container.read(cycleDataProvider.notifier).dismissTzPrompt(token);
      }
    }

    bool? reminderPermissionGranted;
    if (params.containsKey('reminders')) {
      final Object? rawReminders = params['reminders'];
      if (rawReminders is! Map<Object?, Object?>) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'reminders must be an object.',
          field: 'reminders',
        );
      }
      final _ReminderUpdatePatch patch = _parseReminderPatch(rawReminders);
      if (patch.hasNonEnabledUpdates) {
        // BRG-018: defer reschedule/cancel to setReminderEnabled when `enabled`
        // is also present to prevent redundant OS alarm churn.
        await notifier.updateReminders(
          (ReminderSettings current) {
            return current.copyWith(
              advanceEnabled: patch.advanceEnabled,
              advanceDays: patch.advanceDays,
              onDayEnabled: patch.onDayEnabled,
              overdueEnabled: patch.overdueEnabled,
              dailyFillEnabled: patch.dailyFillEnabled,
              cycleNotifyHour: patch.cycleNotifyHour,
              dailyFillHour: patch.dailyFillHour,
            );
          },
          skipReschedule: patch.enabled != null,
        );
      }
      if (patch.enabled != null) {
        reminderPermissionGranted =
            await notifier.setReminderEnabled(patch.enabled!);
      }
    }

    final DevicePrefs current = _container.read(devicePrefsProvider);
    return <String, Object?>{
      ...serializeDevicePrefs(current),
      'reminderPermissionGranted': ?reminderPermissionGranted,
    };
  }

  // ---------------------------------------------------------------------------
  // window.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handleWindowMinimize() async {
    await _container.read(windowControllerProvider).minimize();
    return const <String, Object?>{'minimized': true};
  }

  Future<Map<String, Object?>> _handleWindowToggleMaximize() async {
    final WindowController win = _container.read(windowControllerProvider);
    await win.toggleMaximize();
    final bool maximized = await win.isMaximized();
    return <String, Object?>{'isMaximized': maximized};
  }

  Future<Map<String, Object?>> _handleWindowIsMaximized() async {
    final bool maximized =
        await _container.read(windowControllerProvider).isMaximized();
    return <String, Object?>{'isMaximized': maximized};
  }

  Future<Map<String, Object?>> _handleWindowStartDragging() async {
    await _container.read(windowControllerProvider).startDragging();
    return const <String, Object?>{'dragging': true};
  }

  Future<Map<String, Object?>> _handleWindowClose() async {
    await _container.read(windowControllerProvider).close();
    return const <String, Object?>{'closed': true};
  }

  Future<Map<String, Object?>> _handleWindowSetDarkAppearance(
    Map<String, Object?> params,
  ) async {
    final Object? rawIsDark = params['isDark'];
    if (rawIsDark is! bool) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'isDark must be a boolean.',
        field: 'isDark',
      );
    }
    await _container.read(windowControllerProvider).setDarkAppearance(rawIsDark);
    return <String, Object?>{'isDark': rawIsDark};
  }

  Future<Map<String, Object?>> _handleWindowSetBackInterceptEnabled(
    Map<String, Object?> params,
  ) async {
    final Object? rawEnabled = params['enabled'];
    if (rawEnabled is! bool) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'enabled must be a boolean.',
        field: 'enabled',
      );
    }
    await _container
        .read(windowControllerProvider)
        .setBackInterceptEnabled(rawEnabled);
    return <String, Object?>{'enabled': rawEnabled};
  }

  // ---------------------------------------------------------------------------
  // app.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handleAppInfo() async {
    final String? rawVersionName =
        await _container.read(appInfoProvider).getVersionName();
    final String? versionName;
    if (rawVersionName == null) {
      versionName = null;
    } else {
      final String cleaned = stripBuildMetadata(rawVersionName);
      versionName = cleaned.isEmpty ? null : cleaned;
    }
    final WindowController win = _container.read(windowControllerProvider);
    final FileIoService fileIo = _container.read(fileIoServiceProvider);
    final reminder = _container.read(reminderServiceProvider);
    final tilt = _container.read(tiltSensorServiceProvider);
    bool supportsTiltSensor = false;
    if (tilt.isSupported) {
      try {
        supportsTiltSensor = await tilt.checkAvailability();
      } catch (_) {
        supportsTiltSensor = false;
      }
    }
    final PpgCaptureService ppg = _container.read(ppgCaptureServiceProvider);
    bool supportsPpg = false;
    if (ppg.isAvailable) {
      try {
        supportsPpg = await ppg.checkAvailability();
      } catch (_) {
        supportsPpg = false;
      }
    }

    return <String, Object?>{
      'versionName': versionName,
      'platform': defaultTargetPlatform.name,
      'supportsCustomChrome': win.supportsCustomChrome,
      'supportsTray': win.supportsTray,
      'supportsNativePicker': fileIo.supportsNativePicker,
      'supportsNativeShare': fileIo.supportsNativeShare,
      'supportsReminders': reminder.isSupported,
      'supportsTiltSensor': supportsTiltSensor,
      'supportsPpg': supportsPpg,
    };
  }

  Future<Map<String, Object?>> _handleAppLicenses() async {
    try {
      final Future<String> Function()? loader = _licensesLoader;
      final String text = loader != null
          ? await loader()
          : await rootBundle.loadString(thirdPartyNoticesAssetPath);
      if (text.trim().isEmpty) {
        throw const _BridgeCodedException(
          code: BridgeErrorCode.fileIoFailed,
          message: 'Third-party notices asset is empty.',
        );
      }
      return <String, Object?>{'text': text};
    } on _BridgeCodedException {
      rethrow;
    } catch (_) {
      throw const _BridgeCodedException(
        code: BridgeErrorCode.fileIoFailed,
        message: 'Unable to load third-party notices.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers & Lifecycle
  // ---------------------------------------------------------------------------

  CalendarDate _today() {
    final DateTime now = _container.read(clockProvider)();
    return CalendarDate(now.year, now.month, now.day);
  }

  int _nowTsMs() => _container.read(clockProvider)().millisecondsSinceEpoch;

  void _emitVaultLocked(String reason) {
    _emitEvent(
      'vault:locked',
      <String, Object?>{
        'reason': reason,
        'tsMs': _nowTsMs(),
      },
    );
  }

  void _emitEvent(String event, Map<String, Object?> payload) {
    if (_disposed || _eventsController.isClosed) {
      return;
    }
    _eventsController.add(BridgeEvent(event: event, payload: payload));
  }

  AppLocale _resolveOptionalLocaleParam(Map<String, Object?> params) {
    if (!params.containsKey('locale') || params['locale'] == null) {
      return _container.read(localeProvider);
    }
    final Object? rawLocale = params['locale'];
    if (rawLocale is! String) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'locale must be a string.',
        field: 'locale',
      );
    }
    final AppLocale? parsed = AppLocale.fromCode(rawLocale);
    if (parsed == null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Unsupported locale code.',
        field: 'locale',
      );
    }
    return parsed;
  }

  static String _requireString(Map<String, Object?> params, String key) {
    final Object? raw = params[key];
    if (raw is! String) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$key must be a string.',
        field: key,
      );
    }
    return raw;
  }

  static String _requirePassphrase(Map<String, Object?> params, String key) {
    final Object? raw = params[key];
    if (raw is! String) {
      throw BridgeProtocolException(
        message: '$key must be a string.',
        field: key,
      );
    }
    return raw;
  }

  static String? _optionalString(Map<String, Object?> params, String key) {
    if (!params.containsKey(key) || params[key] == null) {
      return null;
    }
    final Object? raw = params[key];
    if (raw is! String) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$key must be a string or null.',
        field: key,
      );
    }
    return raw;
  }

  static int _requireInt(Map<String, Object?> params, String key) {
    final Object? raw = params[key];
    if (raw is! int) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$key must be an integer.',
        field: key,
      );
    }
    return raw;
  }

  static int? _optionalDisruptorFlags(Map<String, Object?> params) {
    if (!params.containsKey('disruptorFlags') ||
        params['disruptorFlags'] == null) {
      return null;
    }
    final Object? raw = params['disruptorFlags'];
    if (raw is! int || raw < 0 || raw > kDisruptorAllValidMask) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'disruptorFlags must be an integer in 0..$kDisruptorAllValidMask.',
        field: 'disruptor_flags',
      );
    }
    return raw;
  }

  static double _requireFiniteDouble(
    Map<String, Object?> params,
    String key, {
    required double min,
    required double max,
  }) {
    final Object? raw = params[key];
    if (raw is! num || !raw.isFinite || raw < min || raw > max) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$key must be a finite number in [$min, $max].',
        field: key,
      );
    }
    return raw.toDouble();
  }

  static double? _optionalFiniteDouble(
    Map<String, Object?> params,
    String key, {
    required double min,
    required double max,
  }) {
    if (!params.containsKey(key) || params[key] == null) {
      return null;
    }
    return _requireFiniteDouble(params, key, min: min, max: max);
  }

  static int? _optionalInt(Map<String, Object?> params, String key) {
    if (!params.containsKey(key) || params[key] == null) {
      return null;
    }
    final Object? raw = params[key];
    if (raw is! int) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$key must be an integer or null.',
        field: key,
      );
    }
    return raw;
  }

  static bool? _optionalBool(Map<String, Object?> params, String key) {
    if (!params.containsKey(key) || params[key] == null) {
      return null;
    }
    final Object? raw = params[key];
    if (raw is! bool) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$key must be a boolean or null.',
        field: key,
      );
    }
    return raw;
  }

  static List<String> _requireStringList(Object? raw, String field) {
    if (raw is! List<Object?>) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$field must be a list of strings.',
        field: field,
      );
    }
    final List<String> out = <String>[];
    for (final Object? item in raw) {
      if (item is! String) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message: '$field items must be strings.',
          field: field,
        );
      }
      out.add(item);
    }
    return List<String>.unmodifiable(out);
  }

  static NoPassphraseRiskAck _parseRiskAck(Map<String, Object?> params) {
    final Object? rawAck = params['riskAck'];
    if (rawAck == null) {
      return const NoPassphraseRiskAck();
    }
    if (rawAck is! Map<Object?, Object?>) {
      throw const DomainError(
        code: DomainErrorCode.riskAckRequired,
        message: 'Explicit risk acknowledgement is required.',
        field: 'risk_ack',
      );
    }
    final bool understood = rawAck['understoodLocalDiskExposure'] == true;
    final Object? rawPhrase = rawAck['acknowledgedPhrase'];
    if (rawPhrase != null && rawPhrase is! String) {
      throw const DomainError(
        code: DomainErrorCode.riskAckRequired,
        message: 'Explicit risk acknowledgement is required.',
        field: 'risk_ack',
      );
    }
    return NoPassphraseRiskAck(
      understoodLocalDiskExposure: understood,
      acknowledgedPhrase: (rawPhrase as String?) ?? '',
    );
  }

  static List<String> _requireSystemLocaleTags(Object? raw, String field) {
    final List<String> tags = _requireStringList(raw, field);
    if (tags.length > maxSystemLocalesCount) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$field exceeds maximum tag count.',
        field: field,
      );
    }
    for (final String tag in tags) {
      if (tag.length > maxSystemLocaleTagLength) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message: '$field contains an oversized locale tag.',
          field: field,
        );
      }
    }
    return tags;
  }

  /// Counts UTF-8 byte length in O(n) without allocating, returning `null`
  /// immediately once [cap] is exceeded (`BRG-011`).
  static int? _utf8ByteLengthWithinCap(String input, int cap) {
    int bytes = 0;
    final int len = input.length;
    for (int i = 0; i < len; i++) {
      final int cu = input.codeUnitAt(i);
      if (cu <= 0x7f) {
        bytes += 1;
      } else if (cu <= 0x7ff) {
        bytes += 2;
      } else if (cu >= 0xd800 &&
          cu <= 0xdbff &&
          i + 1 < len &&
          input.codeUnitAt(i + 1) >= 0xdc00 &&
          input.codeUnitAt(i + 1) <= 0xdfff) {
        bytes += 4;
        i += 1;
      } else {
        bytes += 3;
      }
      if (bytes > cap) {
        return null;
      }
    }
    return bytes;
  }

  /// Returns `true` if unquoted JSON object/array nesting exceeds [maxDepth].
  static bool _exceedsMaxJsonDepth(String rawJson, int maxDepth) {
    int depth = 0;
    bool inString = false;
    bool escaped = false;
    final int len = rawJson.length;
    for (int i = 0; i < len; i++) {
      final int ch = rawJson.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == 0x5c) {
          escaped = true;
        } else if (ch == 0x22) {
          inString = false;
        }
        continue;
      }
      if (ch == 0x22) {
        inString = true;
      } else if (ch == 0x7b || ch == 0x5b) {
        depth += 1;
        if (depth > maxDepth) {
          return true;
        }
      } else if (ch == 0x7d || ch == 0x5d) {
        if (depth > 0) {
          depth -= 1;
        }
      }
    }
    return false;
  }

  /// Lightweight pre-`jsonDecode` scan for a single unique top-level `"method"`
  /// string field (`BRG-011`). Returns `null` if absent, duplicated, or non-plain.
  static String? _peekUniqueTopLevelMethod(String rawJson) {
    int depth = 0;
    int i = 0;
    final int len = rawJson.length;
    String? found;
    bool expectKey = true;

    String? readSimpleString() {
      if (i >= len || rawJson.codeUnitAt(i) != 0x22) {
        return null;
      }
      final int start = ++i;
      while (i < len) {
        final int ch = rawJson.codeUnitAt(i);
        if (ch == 0x5c) {
          return null;
        }
        if (ch == 0x22) {
          final String s = rawJson.substring(start, i);
          i += 1;
          return s;
        }
        i += 1;
      }
      return null;
    }

    void skipString() {
      i += 1;
      while (i < len) {
        final int ch = rawJson.codeUnitAt(i);
        if (ch == 0x5c) {
          i += 2;
        } else if (ch == 0x22) {
          i += 1;
          return;
        } else {
          i += 1;
        }
      }
    }

    while (i < len) {
      final int ch = rawJson.codeUnitAt(i);
      if (ch == 0x20 || ch == 0x09 || ch == 0x0a || ch == 0x0d) {
        i += 1;
        continue;
      }
      if (depth == 1 && expectKey && ch == 0x22) {
        final String? key = readSimpleString();
        if (key == null) {
          return null;
        }
        while (i < len) {
          final int ws = rawJson.codeUnitAt(i);
          if (ws == 0x20 || ws == 0x09 || ws == 0x0a || ws == 0x0d) {
            i += 1;
          } else {
            break;
          }
        }
        if (i >= len || rawJson.codeUnitAt(i) != 0x3a) {
          return null;
        }
        i += 1;
        while (i < len) {
          final int ws = rawJson.codeUnitAt(i);
          if (ws == 0x20 || ws == 0x09 || ws == 0x0a || ws == 0x0d) {
            i += 1;
          } else {
            break;
          }
        }
        if (key == 'method') {
          if (found != null) {
            return null;
          }
          final String? methodVal = readSimpleString();
          if (methodVal == null) {
            return null;
          }
          found = methodVal;
        }
        expectKey = false;
        continue;
      }
      if (ch == 0x22) {
        skipString();
        continue;
      }
      if (ch == 0x7b) {
        depth += 1;
        if (depth == 1) {
          expectKey = true;
        }
      } else if (ch == 0x7d) {
        depth -= 1;
      } else if (ch == 0x5b) {
        depth += 1;
      } else if (ch == 0x5d) {
        depth -= 1;
      } else if (ch == 0x2c && depth == 1) {
        expectKey = true;
      }
      i += 1;
    }
    return found;
  }

  static LegacyCleanupPolicy _parseLegacyCleanupPolicy(Object? raw) {
    if (raw == null) {
      // DBM-001: fail closed by deferring legacy plaintext DB cleanup.
      return LegacyCleanupPolicy.deferCleanup;
    }
    if (raw is String) {
      switch (raw) {
        case 'wipeAfterVerified' || 'wipe_after_verified':
          return LegacyCleanupPolicy.wipeAfterVerified;
        case 'deferCleanup' || 'defer_cleanup':
          return LegacyCleanupPolicy.deferCleanup;
      }
    }
    throw const DomainError(
      code: DomainErrorCode.validationError,
      message: 'Invalid legacy cleanup policy.',
      field: 'cleanupPolicy',
    );
  }

  static BackupFileFormat _parseBackupFormat(Object? raw) {
    return switch (raw) {
      'json' => BackupFileFormat.json,
      'csv' => BackupFileFormat.csv,
      _ => throw const DomainError(
          code: DomainErrorCode.validationError,
          message: "format must be 'json' or 'csv'.",
          field: 'format',
        ),
    };
  }

  static _ReminderUpdatePatch _parseReminderPatch(Map<Object?, Object?> raw) {
    bool? optBool(String key) {
      if (!raw.containsKey(key)) return null;
      final Object? v = raw[key];
      if (v is! bool) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message: 'reminders.$key must be a boolean.',
          field: 'reminders.$key',
        );
      }
      return v;
    }

    int? optInt(String key) {
      if (!raw.containsKey(key)) return null;
      final Object? v = raw[key];
      if (v is! int) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message: 'reminders.$key must be an integer.',
          field: 'reminders.$key',
        );
      }
      return v;
    }

    return _ReminderUpdatePatch(
      enabled: optBool('enabled'),
      advanceEnabled: optBool('advanceEnabled'),
      advanceDays: optInt('advanceDays'),
      onDayEnabled: optBool('onDayEnabled'),
      overdueEnabled: optBool('overdueEnabled'),
      dailyFillEnabled: optBool('dailyFillEnabled'),
      cycleNotifyHour: optInt('cycleNotifyHour'),
      dailyFillHour: optInt('dailyFillHour'),
    );
  }

  /// Releases all platform stream subscriptions and closes [events].
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _scrubPpgRamAndCancel();
    await _ppgSub?.cancel();
    _ppgSub = null;
    await _trayHiddenSub?.cancel();
    await _trayLockSub?.cancel();
    await _maximizedSub?.cancel();
    await _systemResumeSub?.cancel();
    await _eventsController.close();
    if (ownsContainer) {
      _container.dispose();
    }
  }
}

final class _BridgeCodedException implements Exception {
  const _BridgeCodedException({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;
}

final class _ReminderUpdatePatch {
  const _ReminderUpdatePatch({
    this.enabled,
    this.advanceEnabled,
    this.advanceDays,
    this.onDayEnabled,
    this.overdueEnabled,
    this.dailyFillEnabled,
    this.cycleNotifyHour,
    this.dailyFillHour,
  });

  final bool? enabled;
  final bool? advanceEnabled;
  final int? advanceDays;
  final bool? onDayEnabled;
  final bool? overdueEnabled;
  final bool? dailyFillEnabled;
  final int? cycleNotifyHour;
  final int? dailyFillHour;

  bool get hasNonEnabledUpdates =>
      advanceEnabled != null ||
      advanceDays != null ||
      onDayEnabled != null ||
      overdueEnabled != null ||
      dailyFillEnabled != null ||
      cycleNotifyHour != null ||
      dailyFillHour != null;
}
