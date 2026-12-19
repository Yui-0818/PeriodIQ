// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/i18n/app_locale.dart';
import '../app/i18n/app_localizations.dart';
import '../app/i18n/trace_localizer.dart';
import '../app/kernel_providers.dart';
import '../app/state/cycle_data_notifier.dart';
import '../app/state/vault_session_notifier.dart';
import '../core/calendar_date.dart';
import '../domain/algo/algo_eval.dart';
import '../domain/entities/entities.dart';
import '../domain/reminder/reminder_models.dart';
import '../domain/repositories/repositories.dart';
import '../domain/rules/cycle_boundary_planner.dart';
import '../domain/vault/vault_models.dart';
import '../platform/file_io/file_io_service.dart';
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
  }) {
    _bindWindowEvents();
  }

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
    'app.info',
  };

  static const Set<String> _sensitiveInputMethods = <String>{
    'vault.setup',
    'vault.unlock',
    'vault.migrateLegacy',
    'vault.changePassphrase',
    'vault.enableNoPassphrase',
    'vault.wipeAll',
    'journal.save',
  };

  static const String _emergencyWipeConfirmationToken = 'WIPE VAULT';

  final ProviderContainer _container;
  final bool ownsContainer;
  final StreamController<BridgeEvent> _eventsController =
      StreamController<BridgeEvent>.broadcast();

  StreamSubscription<bool>? _trayHiddenSub;
  StreamSubscription<void>? _trayLockSub;
  StreamSubscription<bool>? _maximizedSub;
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
      final VaultSessionNotifier notifier =
          _container.read(vaultSessionProvider.notifier);
      if (hidden) {
        notifier.onAppPaused();
      } else {
        final bool wasUnlocked = _container.read(vaultSessionProvider).isUnlocked;
        notifier.onAppResumed();
        final VaultSessionState after = _container.read(vaultSessionProvider);
        if (wasUnlocked && !after.isUnlocked) {
          _emitVaultLocked('auto_timeout');
        }
      }
    });
    _trayLockSub = win.trayLockRequests.listen((_) async {
      if (_disposed) {
        return;
      }
      if (!_container.read(vaultSessionProvider).isUnlocked) {
        return;
      }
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
  }

  /// Parses and dispatches a raw JSON-encoded [BridgeRequest], returning a
  /// JSON-encoded [BridgeResponse] without ever echoing raw input payloads.
  Future<String> dispatchJson(String rawJson) async {
    String fallbackId = '';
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
    if (rawId is String && rawId.isNotEmpty) {
      fallbackId = rawId;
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
      'cycles.delete' => await _handleCyclesDelete(params),
      'cycles.applyBoundary' => await _handleCyclesApplyBoundary(params),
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
      'backup.saveExportFile' => await _handleBackupSaveExportFile(params),
      'backup.shareExportFile' => await _handleBackupShareExportFile(params),
      'backup.pickBackupFile' => await _handleBackupPickBackupFile(params),
      // prefs.*
      'prefs.getUi' => await _handlePrefsGetUi(),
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
      // app.*
      'app.info' => await _handleAppInfo(),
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
    if (params.containsKey('systemLocales') && params['systemLocales'] != null) {
      final List<String> tags =
          _requireStringList(params['systemLocales'], 'systemLocales');
      _container.read(systemLocaleTagsProvider.notifier).update(tags);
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

    try {
      await _container
          .read(legacyMigrationRepositoryProvider)
          .completePendingLegacyCleanupIfNeeded();
    } catch (_) {
      // Cold start must remain resilient if legacy cleanup cannot run.
    }

    await _container.read(vaultSessionProvider.notifier).bootstrap();
    final VaultSessionState session = _container.read(vaultSessionProvider);
    if (session.isUnlocked) {
      await _container.read(cycleDataProvider.notifier).refreshAll();
    }
    return serializeVaultStatus(_container.read(vaultSessionProvider));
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
    if (nickname.trim().isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Nickname cannot be empty.',
        field: 'nickname',
      );
    }

    final bool ok = await _container
        .read(vaultSessionProvider.notifier)
        .setupVault(nickname: nickname, passphrase: passphrase);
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
    if (!current.isUnlocked) {
      return const <String, Object?>{
        'locked': true,
        'alreadyLocked': true,
      };
    }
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
    if (rawToken != null) {
      if (rawToken is! String ||
          rawToken.trim() != _emergencyWipeConfirmationToken) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'Invalid emergency wipe confirmation token.',
          field: 'confirmation_token',
        );
      }
    }

    await _container
        .read(vaultSessionProvider.notifier)
        .emergencyWipeWhenLocked();
    final VaultSessionState after = _container.read(vaultSessionProvider);
    if (after.vaultState != VaultState.uninitialized) {
      throw const _BridgeCodedException(
        code: BridgeErrorCode.internalError,
        message: 'Emergency wipe failed.',
      );
    }
    _emitVaultLocked('wipe');
    return <String, Object?>{
      'wiped': true,
      'vaultState': after.vaultState.name,
    };
  }

  Future<Map<String, Object?>> _handleVaultLegacyCandidates() async {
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
    final int userId = _requireInt(params, 'userId');
    final String passphrase = _requirePassphrase(params, 'passphrase');
    final LegacyCleanupPolicy policy =
        _parseLegacyCleanupPolicy(params['cleanupPolicy']);

    final LegacyMigrationReport report = await _container
        .read(legacyMigrationRepositoryProvider)
        .migrateLegacyUser(
          userId: userId,
          passphrase: passphrase,
          cleanupPolicy: policy,
        );

    final bool unlocked = await _container
        .read(vaultSessionProvider.notifier)
        .unlock(passphrase: passphrase);
    if (!unlocked) {
      final DomainErrorCode code =
          _container.read(vaultSessionProvider).errorCode ??
              DomainErrorCode.legacyMigrationFailed;
      throw DomainError(
        code: code,
        message: BridgeError.sanitizedMessageForDomainError(code),
      );
    }
    await _container.read(cycleDataProvider.notifier).refreshAll();
    return <String, Object?>{
      'report': serializeLegacyMigrationReport(report),
      'status': serializeVaultStatus(_container.read(vaultSessionProvider)),
    };
  }

  Map<String, Object?> _handleVaultSkipLegacyMigration() {
    _container
        .read(vaultSessionProvider.notifier)
        .skipLegacyMigrationToSetup();
    return serializeVaultStatus(_container.read(vaultSessionProvider));
  }

  Map<String, Object?> _handleVaultOnAppPaused() {
    _container.read(vaultSessionProvider.notifier).onAppPaused();
    return const <String, Object?>{'paused': true};
  }

  Map<String, Object?> _handleVaultOnAppResumed() {
    final bool wasUnlocked = _container.read(vaultSessionProvider).isUnlocked;
    _container.read(vaultSessionProvider.notifier).onAppResumed();
    final VaultSessionState after = _container.read(vaultSessionProvider);
    if (wasUnlocked && !after.isUnlocked) {
      _emitVaultLocked('auto_timeout');
    }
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
    await _container.read(vaultRepositoryProvider).changePassphrase(
          currentPassphrase: currentPassphrase,
          newPassphrase: newPassphrase,
        );
    _container.read(vaultSessionProvider.notifier).clearError();
    return const <String, Object?>{'changed': true};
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
    return const <String, Object?>{'noPassphraseEnabled': false};
  }

  Future<Map<String, Object?>> _handleVaultWipeAll(
    Map<String, Object?> params,
  ) async {
    final String currentPassphrase =
        _requirePassphrase(params, 'currentPassphrase');
    final DomainErrorCode? err = await _container
        .read(vaultSessionProvider.notifier)
        .wipeAllData(currentPassphrase: currentPassphrase);
    if (err != null) {
      throw DomainError(
        code: err,
        message: BridgeError.sanitizedMessageForDomainError(err),
        field: 'currentPassphrase',
      );
    }
    _emitVaultLocked('wipe');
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
    final String? note = _optionalString(params, 'note');

    final Cycle created =
        await _container.read(cycleDataProvider.notifier).addCycle(
              periodStart: periodStart,
              periodEnd: periodEnd,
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
    final String? note = _optionalString(params, 'note');

    final Cycle updated =
        await _container.read(cycleDataProvider.notifier).updateCycle(
              id: id,
              periodStart: periodStart,
              periodEnd: periodEnd,
              note: note,
            );
    return <String, Object?>{'cycle': serializeCycle(updated)};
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

    final LocalizedPredictionTrace? localizedTrace =
        snapshot.predictionTrace == null
            ? null
            : TraceLocalizer.localize(
                snapshot.predictionTrace!,
                AppLocalizations(locale),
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
      'locale': locale.code,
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

    final LocalizedPredictionTrace? localizedTrace =
        snapshot.predictionTrace == null
            ? null
            : TraceLocalizer.localize(
                snapshot.predictionTrace!,
                AppLocalizations(locale),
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

  Future<Map<String, Object?>> _handleBackupSaveExportFile(
    Map<String, Object?> params,
  ) async {
    final BackupFileFormat format = _parseBackupFormat(params['format']);
    final String suggestedFileName =
        _requireString(params, 'suggestedFileName');
    final String content = _optionalString(params, 'content') ??
        await _container.read(cycleDataProvider.notifier).exportBackup(format);

    final FileSaveResult result =
        await _container.read(fileIoServiceProvider).saveExportFile(
              suggestedFileName: suggestedFileName,
              content: content,
              format: format,
            );
    if (result.status == FileIoStatus.failed) {
      throw _BridgeCodedException(
        code: BridgeErrorCode.fileIoFailed,
        message: result.errorMessage ?? 'Failed to save export file.',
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
    final String content = _optionalString(params, 'content') ??
        await _container.read(cycleDataProvider.notifier).exportBackup(format);

    final FileSaveResult result =
        await _container.read(fileIoServiceProvider).shareExportFile(
              suggestedFileName: suggestedFileName,
              content: content,
              format: format,
            );
    if (result.status == FileIoStatus.failed) {
      throw _BridgeCodedException(
        code: BridgeErrorCode.fileIoFailed,
        message: result.errorMessage ?? 'Failed to share export file.',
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
    final int maxBytes = rawMaxBytes == null
        ? FileIoService.defaultMaxImportBytes
        : rawMaxBytes.clamp(1, FileIoService.defaultMaxImportBytes);

    final FilePickResult result =
        await _container.read(fileIoServiceProvider).pickBackupFile(
              format: format,
              maxBytes: maxBytes,
            );
    if (result.status == FileIoStatus.failed) {
      throw _BridgeCodedException(
        code: BridgeErrorCode.fileIoFailed,
        message: result.errorMessage ?? 'Failed to pick backup file.',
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

  Future<Map<String, Object?>> _handlePrefsGetUi() async {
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
        _requireStringList(params['locales'], 'locales');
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
        await notifier.updateReminders((ReminderSettings current) {
          return current.copyWith(
            advanceEnabled: patch.advanceEnabled,
            advanceDays: patch.advanceDays,
            onDayEnabled: patch.onDayEnabled,
            overdueEnabled: patch.overdueEnabled,
            dailyFillEnabled: patch.dailyFillEnabled,
            cycleNotifyHour: patch.cycleNotifyHour,
            dailyFillHour: patch.dailyFillHour,
          );
        });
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

  // ---------------------------------------------------------------------------
  // app.*
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _handleAppInfo() async {
    final String? versionName =
        await _container.read(appInfoProvider).getVersionName();
    final WindowController win = _container.read(windowControllerProvider);
    final FileIoService fileIo = _container.read(fileIoServiceProvider);
    final reminder = _container.read(reminderServiceProvider);
    final tilt = _container.read(tiltSensorServiceProvider);

    return <String, Object?>{
      'versionName': versionName,
      'platform': defaultTargetPlatform.name,
      'supportsCustomChrome': win.supportsCustomChrome,
      'supportsTray': win.supportsTray,
      'supportsNativePicker': fileIo.supportsNativePicker,
      'supportsNativeShare': fileIo.supportsNativeShare,
      'supportsReminders': reminder.isSupported,
      'supportsTiltSensor': tilt.isSupported,
    };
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

  static LegacyCleanupPolicy _parseLegacyCleanupPolicy(Object? raw) {
    if (raw == null) {
      return LegacyCleanupPolicy.wipeAfterVerified;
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
    await _trayHiddenSub?.cancel();
    await _trayLockSub?.cancel();
    await _maximizedSub?.cancel();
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
