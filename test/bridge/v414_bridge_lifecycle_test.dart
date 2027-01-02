// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/app/kernel_providers.dart';
import 'package:periodiq/bridge/bridge_dispatcher.dart';
import 'package:periodiq/bridge/bridge_protocol.dart';
import 'package:periodiq/bridge/bridge_serializers.dart';
import 'package:periodiq/bridge/headless_bridge_host.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/data/prefs/device_prefs_store.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/entities/entities.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/app_info/app_info_provider.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/file_io/file_io_service.dart';
import 'package:periodiq/platform/ppg/ppg_capture_service.dart';
import 'package:periodiq/platform/reminder/reminder_service.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/sensor/tilt_sensor_service.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';
import 'package:periodiq/platform/window/window_controller.dart';

final class _FixedStoragePaths implements AppStoragePaths {
  _FixedStoragePaths(this._baseDir);
  final Directory _baseDir;

  @override
  Future<AppStorageLocations> resolve() async {
    final Directory data = Directory('${_baseDir.path}${Platform.pathSeparator}data')
      ..createSync(recursive: true);
    final Directory snaps = Directory('${data.path}${Platform.pathSeparator}snapshots')
      ..createSync(recursive: true);
    return AppStorageLocations(
      dataDirPath: data.path,
      snapshotsDirPath: snaps.path,
      legacyV3DbPath: '${data.path}${Platform.pathSeparator}app.db',
    );
  }
}

final class _ControllableSecureStore implements SecureStore {
  final Map<String, Uint8List> _entries = <String, Uint8List>{};
  int readCalls = 0;
  Object? deleteError;
  Completer<void>? readGate;
  Completer<void>? readEntered;

  bool hasKey(String key) => _entries.containsKey(key);

  @override
  Future<Uint8List?> readBytes(String key) async {
    readCalls += 1;
    if (readEntered != null && !readEntered!.isCompleted) {
      readEntered!.complete();
    }
    if (readGate != null) {
      await readGate!.future;
    }
    final Uint8List? v = _entries[key];
    return v == null ? null : Uint8List.fromList(v);
  }

  @override
  Future<void> writeBytes(String key, Uint8List bytes) async {
    _entries[key] = Uint8List.fromList(bytes);
  }

  @override
  Future<void> delete(String key) async {
    if (deleteError != null) {
      throw deleteError!;
    }
    _entries.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    if (deleteError != null) {
      throw deleteError!;
    }
    _entries.clear();
  }
}

final class _GatedPbkdf2Engine implements Pbkdf2Engine {
  final Pbkdf2Engine _inner = const PureDartPbkdf2Engine();
  Completer<void>? gate;
  Completer<void>? entered;
  int calls = 0;
  bool gateOnce = false;

  @override
  Future<Uint8List> deriveKey({
    required String passphrase,
    required Uint8List salt,
    required int iterations,
    int keyLength = Pbkdf2Engine.requiredKeyLength,
  }) async {
    calls += 1;
    if (entered != null && !entered!.isCompleted) {
      entered!.complete();
    }
    final Completer<void>? activeGate = gate;
    if (activeGate != null) {
      if (gateOnce) {
        gate = null;
      }
      await activeGate.future;
    }
    return _inner.deriveKey(
      passphrase: passphrase,
      salt: salt,
      iterations: iterations,
      keyLength: keyLength,
    );
  }
}

final class _FakeWindowController implements WindowController {
  final StreamController<bool> _trayHidden = StreamController<bool>.broadcast();
  final StreamController<void> _trayLock = StreamController<void>.broadcast();
  final StreamController<bool> _maximized = StreamController<bool>.broadcast();
  final StreamController<void> _resumes = StreamController<void>.broadcast();

  void emitTrayHidden(bool hidden) => _trayHidden.add(hidden);
  void emitTrayLock() => _trayLock.add(null);

  @override
  bool get supportsCustomChrome => true;
  @override
  bool get supportsTray => true;
  @override
  Stream<bool> get maximizedChanges => _maximized.stream;
  @override
  Stream<bool> get trayHiddenChanges => _trayHidden.stream;
  @override
  Stream<void> get trayLockRequests => _trayLock.stream;
  @override
  Stream<void> get systemResumes => _resumes.stream;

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
  }) async {}
  @override
  Future<void> exitApp() async {}

  @override
  void dispose() {
    unawaited(_trayHidden.close());
    unawaited(_trayLock.close());
    unawaited(_maximized.close());
    unawaited(_resumes.close());
  }
}

final class _FakeFileIoService implements FileIoService {
  Object? clearError;
  Completer<void>? clearGate;
  Completer<void>? clearEntered;
  String? forcedFailureMessage;

  @override
  bool get supportsNativePicker => true;
  @override
  bool get supportsNativeShare => true;

  @override
  Future<void> clearShareCache() async {
    if (clearEntered != null && !clearEntered!.isCompleted) {
      clearEntered!.complete();
    }
    if (clearGate != null) {
      await clearGate!.future;
    }
    if (clearError != null) {
      throw clearError!;
    }
  }

  @override
  Future<FilePickResult> pickBackupFile({
    required BackupFileFormat format,
    int maxBytes = FileIoService.defaultMaxImportBytes,
  }) async {
    if (forcedFailureMessage != null) {
      return FilePickResult.failed(forcedFailureMessage);
    }
    return const FilePickResult.cancelled();
  }

  @override
  Future<FileSaveResult> saveExportFile({
    required String suggestedFileName,
    required String content,
    required BackupFileFormat format,
  }) async {
    if (forcedFailureMessage != null) {
      return FileSaveResult.failed(forcedFailureMessage);
    }
    return const FileSaveResult(status: FileIoStatus.ok, savedPath: 'ok');
  }

  @override
  Future<FileSaveResult> shareExportFile({
    required String suggestedFileName,
    required String content,
    required BackupFileFormat format,
  }) async {
    if (forcedFailureMessage != null) {
      return FileSaveResult.failed(forcedFailureMessage);
    }
    return const FileSaveResult(status: FileIoStatus.ok);
  }
}

final class _FakeAppInfoProvider implements AppInfoProvider {
  @override
  Future<String?> getVersionName() async => 'synth';
}

final class _FakeTiltSensorService implements TiltSensorService {
  @override
  bool get isSupported => true;
  @override
  Future<bool> checkAvailability() async => true;
  @override
  Stream<TiltSample> get stream => const Stream<TiltSample>.empty();
}

final class _FakePpgCaptureService implements PpgCaptureService {
  StreamController<PpgRawSample>? _controller;
  bool capturing = false;

  void emit(PpgRawSample sample) => _controller?.add(sample);
  void emitError(Object error) => _controller?.addError(error);

  @override
  bool get isAvailable => true;
  @override
  Future<bool> checkAvailability() async => true;
  @override
  Future<PpgPermissionStatus> requestPermission() async =>
      PpgPermissionStatus.granted;

  @override
  Stream<PpgRawSample> startCapture({int maxDurationSec = 35}) {
    _controller = StreamController<PpgRawSample>.broadcast();
    capturing = true;
    return _controller!.stream;
  }

  @override
  Future<void> stopCapture() async {
    capturing = false;
    await _controller?.close();
    _controller = null;
  }

  @override
  Future<void> dispose() => stopCapture();
}

final class _GatedReminderService implements ReminderService {
  Completer<ReminderPermissionStatus>? permissionGate;
  Completer<void>? permissionEntered;
  List<NeutralReminderSlot> lastSlots = <NeutralReminderSlot>[];
  int syncCount = 0;
  int cancelCount = 0;

  @override
  bool get isSupported => true;

  @override
  Future<ReminderPermissionStatus> requestPermission() async {
    if (permissionEntered != null && !permissionEntered!.isCompleted) {
      permissionEntered!.complete();
    }
    if (permissionGate != null) {
      return permissionGate!.future;
    }
    return ReminderPermissionStatus.granted;
  }

  @override
  Future<void> syncSlots({
    required List<NeutralReminderSlot> slots,
    required String localeCode,
  }) async {
    syncCount += 1;
    lastSlots = List<NeutralReminderSlot>.unmodifiable(slots);
  }

  @override
  Future<void> updateLocale(String localeCode) async {}

  @override
  Future<void> cancelAll() async {
    cancelCount += 1;
    lastSlots = const <NeutralReminderSlot>[];
  }

  @override
  void dispose() {}
}

final class _FakeLegacyMigrationRepo implements LegacyMigrationRepository {
  List<LegacyUserCandidate> candidates = const <LegacyUserCandidate>[];
  Completer<void>? migrateGate;
  Completer<void>? migrateEntered;
  int migrateCalls = 0;

  @override
  Future<bool> completePendingLegacyCleanupIfNeeded() async => false;

  @override
  Future<List<LegacyUserCandidate>> inspectLegacyCandidates() async => candidates;

  @override
  Future<LegacyMigrationReport> migrateLegacyUser({
    required int userId,
    required String passphrase,
    required LegacyCleanupPolicy cleanupPolicy,
  }) async {
    migrateCalls += 1;
    if (migrateEntered != null && !migrateEntered!.isCompleted) {
      migrateEntered!.complete();
    }
    if (migrateGate != null) {
      await migrateGate!.future;
    }
    return const LegacyMigrationReport(
      migratedNickname: 'Luna',
      cyclesCount: 1,
      predictionsCount: 0,
      dailyRecordsCount: 0,
      journalsCount: 0,
      legacyWiped: false,
    );
  }
}

final class _FakeChangePassphraseThrowingVaultRepo implements VaultRepository {
  _FakeChangePassphraseThrowingVaultRepo(this.inner);
  final SqliteVaultRepository inner;
  Object? changePassphraseError;
  Object? initializeVaultError;
  Completer<void>? initGate;
  Completer<void>? initEntered;

  @override
  Future<VaultStatusSnapshot> getStatus() => inner.getStatus();
  @override
  Future<VaultProfile> initializeVault({
    required String nickname,
    required String passphrase,
    CalendarDate? birthday,
    double? weightKg,
    double? typicalCycleDays,
    String? selfRegularity,
  }) async {
    if (initEntered != null && !initEntered!.isCompleted) {
      initEntered!.complete();
    }
    if (initGate != null) {
      await initGate!.future;
    }
    if (initializeVaultError != null) {
      throw initializeVaultError!;
    }
    return inner.initializeVault(
      nickname: nickname,
      passphrase: passphrase,
      birthday: birthday,
      weightKg: weightKg,
      typicalCycleDays: typicalCycleDays,
      selfRegularity: selfRegularity,
    );
  }
  @override
  Future<VaultStatusSnapshot> unlock({required String passphrase}) =>
      inner.unlock(passphrase: passphrase);
  @override
  Future<VaultStatusSnapshot> unlockWithHostedKey() =>
      inner.unlockWithHostedKey();
  @override
  Future<void> lock() => inner.lock();
  @override
  Future<void> changePassphrase({
    required String currentPassphrase,
    required String newPassphrase,
  }) async {
    if (changePassphraseError != null) {
      throw changePassphraseError!;
    }
    await inner.changePassphrase(
      currentPassphrase: currentPassphrase,
      newPassphrase: newPassphrase,
    );
  }

  @override
  Future<void> enableNoPassphraseView({
    required String currentPassphrase,
    required NoPassphraseRiskAck riskAck,
  }) =>
      inner.enableNoPassphraseView(
        currentPassphrase: currentPassphrase,
        riskAck: riskAck,
      );
  @override
  Future<void> disableNoPassphraseView() => inner.disableNoPassphraseView();
  @override
  Future<VaultProfile> getProfile() => inner.getProfile();
  @override
  Future<VaultProfile> updateProfile(VaultProfile profile) =>
      inner.updateProfile(profile);
  @override
  Future<void> wipeAllData({required String currentPassphrase}) =>
      inner.wipeAllData(currentPassphrase: currentPassphrase);
  @override
  Future<void> emergencyWipeVaultWhenLocked() =>
      inner.emergencyWipeVaultWhenLocked();
  @override
  Future<void> acknowledgeCorruptionNotice() =>
      inner.acknowledgeCorruptionNotice();
}

final class _M3Harness {
  _M3Harness({
    required this.tempDir,
    required this.container,
    required this.dispatcher,
    required this.storagePaths,
    required this.secureStore,
    required this.pbkdf2,
    required this.window,
    required this.fileIo,
    required this.ppg,
    required this.reminders,
    required this.legacyRepo,
    required this.events,
    required this.sub,
    required this.nowBox,
  });

  final Directory tempDir;
  final ProviderContainer container;
  final BridgeDispatcher dispatcher;
  final _FixedStoragePaths storagePaths;
  final _ControllableSecureStore secureStore;
  final _GatedPbkdf2Engine pbkdf2;
  final _FakeWindowController window;
  final _FakeFileIoService fileIo;
  final _FakePpgCaptureService ppg;
  final _GatedReminderService reminders;
  final _FakeLegacyMigrationRepo legacyRepo;
  final List<BridgeEvent> events;
  final StreamSubscription<BridgeEvent> sub;
  final List<DateTime> nowBox;
  int _nextId = 1;

  Future<BridgeResponse> call(
    String method, [
    Map<String, Object?> params = const <String, Object?>{},
  ]) =>
      dispatcher.dispatch(
        BridgeRequest(id: 'm3-${_nextId++}', method: method, params: params),
      );

  Future<void> setupAndUnlock({
    String nickname = 'Luna',
    String passphrase = 'synthetic-passphrase-1',
  }) async {
    await call('vault.bootstrap');
    final BridgeResponse res = await call('vault.setup', <String, Object?>{
      'nickname': nickname,
      'passphrase': passphrase,
    });
    expect(res.ok, isTrue);
  }

  Future<void> dispose() async {
    await sub.cancel();
    await dispatcher.dispose();
    container.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}

_M3Harness _createHarness({
  DateTime? initialNow,
  VaultRepository Function(SqliteVaultRepository)? wrapVaultRepo,
  DevicePrefsRepository? overrideDevicePrefsRepo,
}) {
  final Directory tempDir = Directory.systemTemp.createTempSync('piq_m3_test_');
  final storagePaths = _FixedStoragePaths(tempDir);
  final secureStore = _ControllableSecureStore();
  final pbkdf2 = _GatedPbkdf2Engine();
  final window = _FakeWindowController();
  final fileIo = _FakeFileIoService();
  final ppg = _FakePpgCaptureService();
  final reminders = _GatedReminderService();
  final legacyRepo = _FakeLegacyMigrationRepo();
  final nowBox = <DateTime>[initialNow ?? DateTime(2026, 12, 15, 14, 0, 0)];

  final container = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(() => nowBox[0]),
      kdfIterationsProvider.overrideWithValue(1000),
      appStoragePathsProvider.overrideWithValue(storagePaths),
      secureStoreProvider.overrideWithValue(secureStore),
      pbkdf2EngineProvider.overrideWithValue(pbkdf2),
      windowControllerProvider.overrideWithValue(window),
      fileIoServiceProvider.overrideWithValue(fileIo),
      appInfoProvider.overrideWithValue(_FakeAppInfoProvider()),
      tiltSensorServiceProvider.overrideWithValue(_FakeTiltSensorService()),
      ppgCaptureServiceProvider.overrideWithValue(ppg),
      reminderServiceProvider.overrideWithValue(reminders),
      legacyMigrationRepositoryProvider.overrideWithValue(legacyRepo),
      if (overrideDevicePrefsRepo != null)
        devicePrefsRepositoryProvider.overrideWithValue(overrideDevicePrefsRepo),
      if (wrapVaultRepo != null)
        vaultRepositoryProvider.overrideWith(
          (Ref ref) => wrapVaultRepo(ref.watch(sqliteVaultRepositoryProvider)),
        ),
    ],
  );

  final dispatcher = BridgeDispatcher(container);
  final events = <BridgeEvent>[];
  // ignore: cancel_subscriptions
  final StreamSubscription<BridgeEvent> sub = dispatcher.events.listen(events.add);

  return _M3Harness(
    tempDir: tempDir,
    container: container,
    dispatcher: dispatcher,
    storagePaths: storagePaths,
    secureStore: secureStore,
    pbkdf2: pbkdf2,
    window: window,
    fileIo: fileIo,
    ppg: ppg,
    reminders: reminders,
    legacyRepo: legacyRepo,
    events: events,
    sub: sub,
    nowBox: nowBox,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M3 BRG-003: VaultSessionNotifier mutex & epoch guards', () {
    test('enableNoPassphrase racing lock+emergencyWipe never resurrects vault_meta or hosted DEK', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      h.pbkdf2.gate = Completer<void>();
      h.pbkdf2.entered = Completer<void>();
      final Future<BridgeResponse> enableFuture = h.call(
        'vault.enableNoPassphrase',
        <String, Object?>{
          'currentPassphrase': 'synthetic-passphrase-1',
          'riskAck': <String, Object?>{
            'understoodLocalDiskExposure': true,
            'acknowledgedPhrase': NoPassphraseRiskAck.enConfirmationPhrase,
          },
        },
      );
      await h.pbkdf2.entered!.future;

      final Future<BridgeResponse> lockFuture = h.call('vault.lock');
      final Future<BridgeResponse> wipeFuture = h.call(
        'vault.emergencyWipe',
        <String, Object?>{
          'confirm': true,
          'confirmSteps': 5,
          'confirmationToken': 'WIPE VAULT',
        },
      );

      // Release PBKDF2 after lock + queued emergencyWipe.
      h.pbkdf2.gate!.complete();
      h.pbkdf2.gate = null;

      final BridgeResponse enableRes = await enableFuture;
      await lockFuture;
      final BridgeResponse wipeRes = await wipeFuture;

      expect(enableRes.ok, isFalse);
      expect(enableRes.error!.code, BridgeErrorCode.vaultLocked);
      expect(wipeRes.ok, isTrue);

      final locs = await h.storagePaths.resolve();
      final metaFile = File('${locs.dataDirPath}${Platform.pathSeparator}${SqliteVaultRepository.metaFileName}');
      expect(metaFile.existsSync(), isFalse);
      expect(h.secureStore.hasKey(SqliteVaultRepository.hostedDekKey), isFalse);
      expect(h.container.read(vaultSessionProvider).vaultState, VaultState.uninitialized);
    });

    test('concurrent enableNoPassphrase + changePassphrase serialize cleanly without metaEpoch rollback', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      final firstGate = Completer<void>();
      h.pbkdf2.gate = firstGate;
      h.pbkdf2.entered = Completer<void>();
      h.pbkdf2.gateOnce = true;

      final Future<BridgeResponse> enableFuture = h.call(
        'vault.enableNoPassphrase',
        <String, Object?>{
          'currentPassphrase': 'synthetic-passphrase-1',
          'riskAck': <String, Object?>{
            'understoodLocalDiskExposure': true,
            'acknowledgedPhrase': NoPassphraseRiskAck.enConfirmationPhrase,
          },
        },
      );
      await h.pbkdf2.entered!.future;

      final Future<BridgeResponse> changeFuture = h.call(
        'vault.changePassphrase',
        <String, Object?>{
          'currentPassphrase': 'synthetic-passphrase-1',
          'newPassphrase': 'synthetic-passphrase-2',
        },
      );

      firstGate.complete();

      final BridgeResponse enableRes = await enableFuture;
      final BridgeResponse changeRes = await changeFuture;
      expect(enableRes.ok, isTrue);
      expect(changeRes.ok, isTrue);
      expect((changeRes.result! as Map)['noPassphraseEnabled'], isFalse);

      await h.call('vault.lock');
      final BridgeResponse unlockNew = await h.call('vault.unlock', <String, Object?>{
        'passphrase': 'synthetic-passphrase-2',
      });
      expect(unlockNew.ok, isTrue);
    });

    test('generic non-DomainError exception in changePassphrase is not misreported as WRONG_PASSPHRASE', () async {
      final h = _createHarness(
        wrapVaultRepo: (SqliteVaultRepository inner) {
          final wrapper = _FakeChangePassphraseThrowingVaultRepo(inner);
          wrapper.changePassphraseError = StateError('simulated post-verify failure');
          return wrapper;
        },
      );
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      final BridgeResponse res = await h.call(
        'vault.changePassphrase',
        <String, Object?>{
          'currentPassphrase': 'synthetic-passphrase-1',
          'newPassphrase': 'synthetic-passphrase-2',
        },
      );
      expect(res.ok, isFalse);
      expect(res.error!.code, isNot(BridgeErrorCode.wrongPassphrase));
      expect(res.error!.code, BridgeErrorCode.validationError);
    });

    test('enableNoPassphrase interrupted by vault.lock (no wipe) revokes hosted DEK and cold restart stays locked', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      h.pbkdf2.gate = Completer<void>();
      h.pbkdf2.entered = Completer<void>();
      final Future<BridgeResponse> enableFuture = h.call(
        'vault.enableNoPassphrase',
        <String, Object?>{
          'currentPassphrase': 'synthetic-passphrase-1',
          'riskAck': <String, Object?>{
            'understoodLocalDiskExposure': true,
            'acknowledgedPhrase': NoPassphraseRiskAck.enConfirmationPhrase,
          },
        },
      );
      await h.pbkdf2.entered!.future;

      final BridgeResponse lockRes = await h.call('vault.lock');
      expect(lockRes.ok, isTrue);

      h.pbkdf2.gate!.complete();
      h.pbkdf2.gate = null;
      final BridgeResponse enableRes = await enableFuture;
      expect(enableRes.ok, isFalse);
      expect(enableRes.error!.code, BridgeErrorCode.vaultLocked);
      expect(h.secureStore.hasKey(SqliteVaultRepository.hostedDekKey), isFalse);

      // Simulate cold restart on the same directory -> must stay locked.
      final container2 = ProviderContainer(
        overrides: [
          kdfIterationsProvider.overrideWithValue(1000),
          appStoragePathsProvider.overrideWithValue(h.storagePaths),
          secureStoreProvider.overrideWithValue(h.secureStore),
          pbkdf2EngineProvider.overrideWithValue(h.pbkdf2),
          windowControllerProvider.overrideWithValue(h.window),
          fileIoServiceProvider.overrideWithValue(h.fileIo),
          appInfoProvider.overrideWithValue(_FakeAppInfoProvider()),
          tiltSensorServiceProvider.overrideWithValue(_FakeTiltSensorService()),
          ppgCaptureServiceProvider.overrideWithValue(h.ppg),
          reminderServiceProvider.overrideWithValue(h.reminders),
          legacyMigrationRepositoryProvider.overrideWithValue(h.legacyRepo),
        ],
      );
      final disp2 = BridgeDispatcher(container2);
      addTearDown(() async {
        await disp2.dispose();
        container2.dispose();
      });
      await disp2.dispatch(
        const BridgeRequest(id: 'boot-after-lock', method: 'vault.bootstrap'),
      );
      expect(container2.read(vaultSessionProvider).vaultState, VaultState.locked);
      expect(
        container2.read(vaultSessionProvider).noPassphraseEnabled,
        isFalse,
      );
    });
  });

  group('M3 BRG-004: bootstrap busy & coalescing', () {
    test('vault.lock mid-bootstrap cancels hosted-key auto-unlock', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();
      await h.call('vault.enableNoPassphrase', <String, Object?>{
        'currentPassphrase': 'synthetic-passphrase-1',
        'riskAck': <String, Object?>{
          'understoodLocalDiskExposure': true,
          'acknowledgedPhrase': NoPassphraseRiskAck.enConfirmationPhrase,
        },
      });
      await h.call('vault.lock');
      h.events.clear();

      // Simulate cold restart on the same directory.
      final container2 = ProviderContainer(
        overrides: [
          kdfIterationsProvider.overrideWithValue(1000),
          appStoragePathsProvider.overrideWithValue(h.storagePaths),
          secureStoreProvider.overrideWithValue(h.secureStore),
          pbkdf2EngineProvider.overrideWithValue(h.pbkdf2),
          windowControllerProvider.overrideWithValue(h.window),
          fileIoServiceProvider.overrideWithValue(h.fileIo),
          appInfoProvider.overrideWithValue(_FakeAppInfoProvider()),
          tiltSensorServiceProvider.overrideWithValue(_FakeTiltSensorService()),
          ppgCaptureServiceProvider.overrideWithValue(h.ppg),
          reminderServiceProvider.overrideWithValue(h.reminders),
          legacyMigrationRepositoryProvider.overrideWithValue(h.legacyRepo),
        ],
      );
      final disp2 = BridgeDispatcher(container2);
      final events2 = <BridgeEvent>[];
      final sub2 = disp2.events.listen(events2.add);
      addTearDown(() async {
        await sub2.cancel();
        await disp2.dispose();
        container2.dispose();
      });

      h.secureStore.readGate = Completer<void>();
      h.secureStore.readEntered = Completer<void>();

      final Future<BridgeResponse> bootFuture = disp2.dispatch(
        const BridgeRequest(id: 'b1', method: 'vault.bootstrap'),
      );
      await h.secureStore.readEntered!.future;

      final BridgeResponse lockRes = await disp2.dispatch(
        const BridgeRequest(id: 'l1', method: 'vault.lock'),
      );
      expect(lockRes.ok, isTrue);
      expect((lockRes.result! as Map)['alreadyLocked'], isFalse);

      h.secureStore.readGate!.complete();
      h.secureStore.readGate = null;
      await bootFuture;
      await pumpEventQueue();

      expect(container2.read(vaultSessionProvider).vaultState, VaultState.locked);
      expect(container2.read(sqliteVaultRepositoryProvider).hasActiveDekInMemory, isFalse);
      expect(events2.any((e) => e.event == 'vault:locked'), isTrue);
    });

    test('trayLock mid-bootstrap cancels hosted-key auto-unlock and coalesces duplicate bootstraps', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();
      await h.call('vault.enableNoPassphrase', <String, Object?>{
        'currentPassphrase': 'synthetic-passphrase-1',
        'riskAck': <String, Object?>{
          'understoodLocalDiskExposure': true,
          'acknowledgedPhrase': NoPassphraseRiskAck.enConfirmationPhrase,
        },
      });
      await h.call('vault.lock');

      final container2 = ProviderContainer(
        overrides: [
          kdfIterationsProvider.overrideWithValue(1000),
          appStoragePathsProvider.overrideWithValue(h.storagePaths),
          secureStoreProvider.overrideWithValue(h.secureStore),
          pbkdf2EngineProvider.overrideWithValue(h.pbkdf2),
          windowControllerProvider.overrideWithValue(h.window),
          fileIoServiceProvider.overrideWithValue(h.fileIo),
          appInfoProvider.overrideWithValue(_FakeAppInfoProvider()),
          tiltSensorServiceProvider.overrideWithValue(_FakeTiltSensorService()),
          ppgCaptureServiceProvider.overrideWithValue(h.ppg),
          reminderServiceProvider.overrideWithValue(h.reminders),
          legacyMigrationRepositoryProvider.overrideWithValue(h.legacyRepo),
        ],
      );
      final disp2 = BridgeDispatcher(container2);
      final events2 = <BridgeEvent>[];
      final sub2 = disp2.events.listen(events2.add);
      addTearDown(() async {
        await sub2.cancel();
        await disp2.dispose();
        container2.dispose();
      });

      h.secureStore.readCalls = 0;
      h.secureStore.readGate = Completer<void>();
      h.secureStore.readEntered = Completer<void>();

      final Future<BridgeResponse> boot1 = disp2.dispatch(
        const BridgeRequest(id: 'b1', method: 'vault.bootstrap'),
      );
      final Future<BridgeResponse> boot2 = disp2.dispatch(
        const BridgeRequest(id: 'b2', method: 'vault.bootstrap'),
      );
      await h.secureStore.readEntered!.future;

      h.window.emitTrayLock();
      await pumpEventQueue();
      h.secureStore.readGate!.complete();
      h.secureStore.readGate = null;
      await Future.wait(<Future<BridgeResponse>>[boot1, boot2]);
      await pumpEventQueue();

      expect(h.secureStore.readCalls, 1);
      expect(container2.read(vaultSessionProvider).vaultState, VaultState.locked);
      expect(container2.read(sqliteVaultRepositoryProvider).hasActiveDekInMemory, isFalse);
      expect(
        events2.any((e) => e.event == 'vault:locked' && e.payload['reason'] == 'tray'),
        isTrue,
      );
    });
  });

  group('M3 BRG-005: disableNoPassphrase propagates revocation errors', () {
    test('returns ok:false and keeps noPassphraseEnabled:true when SecureStore.delete throws', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      await h.call('vault.enableNoPassphrase', <String, Object?>{
        'currentPassphrase': 'synthetic-passphrase-1',
        'riskAck': <String, Object?>{
          'understoodLocalDiskExposure': true,
          'acknowledgedPhrase': NoPassphraseRiskAck.enConfirmationPhrase,
        },
      });
      h.secureStore.deleteError = StateError('keystore delete failed');

      final BridgeResponse res = await h.call('vault.disableNoPassphrase');
      expect(res.ok, isFalse);

      final BridgeResponse status = await h.call('vault.status');
      expect((status.result! as Map)['noPassphraseEnabled'], isTrue);
      expect(h.secureStore.hasKey(SqliteVaultRepository.hostedDekKey), isTrue);
    });
  });

  group('M3 BRG-006: wipe transition before async cleanup & vault:locked in finally', () {
    test('wipeAll exits unlocked before slow cleanup and still emits vault:locked when cleanup throws', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();
      h.events.clear();

      h.fileIo.clearGate = Completer<void>();
      h.fileIo.clearEntered = Completer<void>();
      h.fileIo.clearError = StateError('share cache wipe failed');

      final Future<BridgeResponse> wipeFuture = h.call(
        'vault.wipeAll',
        <String, Object?>{'currentPassphrase': 'synthetic-passphrase-1'},
      );
      await h.fileIo.clearEntered!.future;

      expect(h.container.read(vaultSessionProvider).isUnlocked, isFalse);
      final BridgeResponse midWipeList = await h.call('cycles.list');
      expect(midWipeList.ok, isFalse);
      expect(midWipeList.error!.code, BridgeErrorCode.unauthorized);

      h.fileIo.clearGate!.complete();
      final BridgeResponse wipeRes = await wipeFuture;
      await pumpEventQueue();

      expect(wipeRes.ok, isFalse);
      expect(h.container.read(vaultSessionProvider).vaultState, VaultState.uninitialized);
      expect(
        h.events.any((e) => e.event == 'vault:locked' && e.payload['reason'] == 'wipe'),
        isTrue,
      );
    });

    test('emergencyWipe emits vault:locked(wipe) even when post-wipe cleanup throws', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();
      await h.call('vault.lock');
      h.events.clear();

      h.fileIo.clearError = StateError('share cache wipe failed');
      final BridgeResponse res = await h.call(
        'vault.emergencyWipe',
        <String, Object?>{
          'confirm': true,
          'confirmSteps': 5,
          'confirmationToken': 'WIPE VAULT',
        },
      );
      await pumpEventQueue();

      expect(res.ok, isFalse);
      expect(h.container.read(vaultSessionProvider).vaultState, VaultState.uninitialized);
      expect(
        h.events.any((e) => e.event == 'vault:locked' && e.payload['reason'] == 'wipe'),
        isTrue,
      );
    });

    test('wrong-passphrase wipeAll interrupted by vault.lock never emits bogus vault:locked(wipe)', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();
      h.events.clear();

      h.pbkdf2.gate = Completer<void>();
      h.pbkdf2.entered = Completer<void>();
      final Future<BridgeResponse> wipeFuture = h.call(
        'vault.wipeAll',
        <String, Object?>{'currentPassphrase': 'wrong-passphrase'},
      );
      await h.pbkdf2.entered!.future;

      final BridgeResponse lockRes = await h.call('vault.lock');
      expect(lockRes.ok, isTrue);

      h.pbkdf2.gate!.complete();
      h.pbkdf2.gate = null;
      final BridgeResponse wipeRes = await wipeFuture;
      await pumpEventQueue();

      expect(wipeRes.ok, isFalse);
      expect(h.container.read(vaultSessionProvider).vaultState, VaultState.locked);
      expect(
        h.events.any((e) => e.event == 'vault:locked' && e.payload['reason'] == 'wipe'),
        isFalse,
      );
      expect(
        h.events.any((e) => e.event == 'vault:locked' && e.payload['reason'] == 'manual'),
        isTrue,
      );
    });
  });

  group('M3 BRG-007: corrupt device_prefs.json recovery', () {
    test('clearLegacyDismissedTzToken and analysis.* recover cleanly from corrupt JSON', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();
      await h.call('vault.lock');

      final locs = await h.storagePaths.resolve();
      final prefsFile = File(
        '${locs.dataDirPath}${Platform.pathSeparator}${JsonDevicePrefsRepository.defaultFileName}',
      );
      prefsFile.writeAsStringSync('{corrupt-json');

      final prefsStore = JsonDevicePrefsRepository(storagePaths: h.storagePaths);
      expect(await prefsStore.clearLegacyDismissedTzToken(), isFalse);

      final BridgeResponse unlockRes = await h.call(
        'vault.unlock',
        <String, Object?>{'passphrase': 'synthetic-passphrase-1'},
      );
      expect(unlockRes.ok, isTrue);
      expect(h.container.read(cycleDataProvider).loaded, isTrue);

      final BridgeResponse snap = await h.call('analysis.snapshot');
      expect(snap.ok, isTrue);
      final BridgeResponse trace = await h.call('analysis.trace');
      expect(trace.ok, isTrue);
    });
  });

  group('M3 BRG-008: expired resume never fires spurious setTiltEnabled(true)', () {
    test('paused -> +301s -> resumed emits vault:locked without setTiltEnabled(true)', () async {
      final h = _createHarness(initialNow: DateTime(2026, 12, 15, 10, 0, 0));
      final tiltCalls = <bool>[];
      final hostEvents = <String>[];
      const channel = MethodChannel('piq_m3_tilt_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'setTiltEnabled') {
          tiltCalls.add(call.arguments as bool);
        } else if (call.method == 'onEvent') {
          hostEvents.add(call.arguments as String);
        }
        return null;
      });
      final host = await HeadlessBridgeHost.start(
        container: h.container,
        ownsContainer: false,
        channel: channel,
      );
      addTearDown(() async {
        await host.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        await h.dispose();
      });

      await h.setupAndUnlock();
      await pumpEventQueue();
      expect(tiltCalls, contains(true));

      await host.dispatcher.dispatch(
        const BridgeRequest(id: 'p1', method: 'vault.onAppPaused'),
      );
      await pumpEventQueue();
      tiltCalls.clear();
      hostEvents.clear();

      h.nowBox[0] = h.nowBox[0].add(const Duration(seconds: 301));
      await host.dispatcher.dispatch(
        const BridgeRequest(id: 'r1', method: 'vault.onAppResumed'),
      );
      await pumpEventQueue();

      expect(tiltCalls, isNot(contains(true)));
      expect(hostEvents.any((e) => e.contains('auto_timeout')), isTrue);
    });

    test('tray hidden -> +301s -> tray visible emits vault:locked without setTiltEnabled(true)', () async {
      final h = _createHarness(initialNow: DateTime(2026, 12, 15, 10, 0, 0));
      final tiltCalls = <bool>[];
      const channel = MethodChannel('piq_m3_tray_tilt_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'setTiltEnabled') {
          tiltCalls.add(call.arguments as bool);
        }
        return null;
      });
      final host = await HeadlessBridgeHost.start(
        container: h.container,
        ownsContainer: false,
        channel: channel,
      );
      addTearDown(() async {
        await host.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        await h.dispose();
      });

      await h.setupAndUnlock();
      await pumpEventQueue();
      expect(tiltCalls, contains(true));

      h.window.emitTrayHidden(true);
      await pumpEventQueue();
      tiltCalls.clear();

      h.nowBox[0] = h.nowBox[0].add(const Duration(seconds: 301));
      h.window.emitTrayHidden(false);
      await pumpEventQueue();

      expect(tiltCalls, isNot(contains(true)));
      expect(h.container.read(vaultSessionProvider).isUnlocked, isFalse);
    });
  });

  group('M3 BRG-009: daily.upsert reschedules reminders', () {
    test('saving today daily record removes/shifts today dailyFill slot', () async {
      final h = _createHarness(initialNow: DateTime(2026, 12, 15, 14, 0, 0));
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-12-14',
        'periodEnd': null,
      });
      await h.call('prefs.setDevice', <String, Object?>{
        'reminders': <String, Object?>{
          'enabled': true,
          'dailyFillEnabled': true,
          'dailyFillHour': 21,
          'cycleNotifyHour': 9,
        },
      });
      await pumpEventQueue();

      final todayEpochEnd = DateTime(2026, 12, 15, 23, 59, 59).millisecondsSinceEpoch;
      final beforeDailyFill = h.reminders.lastSlots
          .where((s) => s.kind == ReminderKind.dailyFill)
          .toList();
      expect(beforeDailyFill, isNotEmpty);
      expect(beforeDailyFill.first.triggerEpochMillis, lessThanOrEqualTo(todayEpochEnd));
      final int syncBefore = h.reminders.syncCount;

      final BridgeResponse upsertRes = await h.call('daily.upsert', <String, Object?>{
        'recordDate': '2026-12-15',
        'painPresent': false,
        'painLevel': null,
        'flowLevel': 4,
        'moodLevel': 6,
        'moodTags': <String>['calm'],
      });
      expect(upsertRes.ok, isTrue);
      await pumpEventQueue();

      expect(h.reminders.syncCount, greaterThan(syncBefore));
      final afterDailyFill = h.reminders.lastSlots
          .where((s) => s.kind == ReminderKind.dailyFill)
          .toList();
      expect(
        afterDailyFill.every((s) => s.triggerEpochMillis > todayEpochEnd),
        isTrue,
      );
    });
  });

  group('M3 BRG-010: bridge error sanitization', () {
    test('backup.*File and ppg:error never leak raw OS paths or native messages', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      h.fileIo.forcedFailureMessage = r'C:\Users\SecretUser\vault.db permission denied';
      for (final call in <({String method, Map<String, Object?> params})>[
        (
          method: 'backup.saveExportFile',
          params: <String, Object?>{'format': 'json', 'suggestedFileName': 'b.json'},
        ),
        (
          method: 'backup.shareExportFile',
          params: <String, Object?>{'format': 'json', 'suggestedFileName': 'b.json'},
        ),
        (
          method: 'backup.pickBackupFile',
          params: <String, Object?>{'format': 'json'},
        ),
      ]) {
        final BridgeResponse res = await h.call(call.method, call.params);
        expect(res.ok, isFalse);
        expect(res.error!.code, BridgeErrorCode.fileIoFailed);
        final String wire = res.toJsonString();
        expect(wire, isNot(contains('SecretUser')));
        expect(wire, isNot(contains('vault.db')));
      }

      h.events.clear();
      await h.call('ppg.start', <String, Object?>{'durationSec': 15});
      h.ppg.emitError(
        PlatformException(
          code: 'CAMERA_ERROR',
          message: '/data/user/0/secret/camera_debug.log',
        ),
      );
      await pumpEventQueue();

      final errEv = h.events.where((e) => e.event == 'ppg:error').single;
      expect(errEv.payload['code'], 'CAMERA_ERROR');
      expect(errEv.toJsonString(), isNot(contains('/data/user/0/secret')));
    });
  });

  group('M3 BRG-011: setReminderEnabled epoch guard', () {
    test('resetOnWipe during pending requestPermission prevents post-wipe re-enable', () async {
      final memPrefs = MemoryDevicePrefsRepository();
      final h = _createHarness(overrideDevicePrefsRepo: memPrefs);
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      h.reminders.permissionGate = Completer<ReminderPermissionStatus>();
      h.reminders.permissionEntered = Completer<void>();

      final Future<bool> enableFuture =
          h.container.read(devicePrefsProvider.notifier).setReminderEnabled(true);
      await h.reminders.permissionEntered!.future;

      await h.container.read(devicePrefsProvider.notifier).resetOnWipe();
      final int savesAfterWipe = memPrefs.saveCount;

      h.reminders.permissionGate!.complete(ReminderPermissionStatus.granted);
      final bool enabled = await enableFuture;

      expect(enabled, isFalse);
      expect(h.container.read(devicePrefsProvider).reminders.enabled, isFalse);
      expect(memPrefs.saveCount, savesAfterWipe);
    });
  });

  group('M3 BRG-012: lockNow mid-setup/migration & skipLegacyMigration epoch', () {
    test('vault.lock mid-setup stays uninitialized when setup fails before write, and reconciles to locked when written', () async {
      // (a) initializeVault fails before writing vault_meta.json -> stays uninitialized.
      late _FakeChangePassphraseThrowingVaultRepo failWrapper;
      final hFail = _createHarness(
        wrapVaultRepo: (SqliteVaultRepository inner) {
          failWrapper = _FakeChangePassphraseThrowingVaultRepo(inner);
          return failWrapper;
        },
      );
      addTearDown(hFail.dispose);
      await hFail.call('vault.bootstrap');

      failWrapper.initGate = Completer<void>();
      failWrapper.initEntered = Completer<void>();
      failWrapper.initializeVaultError = StateError('disk full before write');
      final Future<BridgeResponse> setupFailFuture = hFail.call(
        'vault.setup',
        <String, Object?>{
          'nickname': 'Luna',
          'passphrase': 'synthetic-passphrase-1',
        },
      );
      await failWrapper.initEntered!.future;
      await hFail.call('vault.lock');
      expect(
        hFail.container.read(vaultSessionProvider).vaultState,
        VaultState.uninitialized,
      );
      failWrapper.initGate!.complete();
      failWrapper.initGate = null;
      final BridgeResponse setupFailRes = await setupFailFuture;
      expect(setupFailRes.ok, isFalse);
      expect(
        hFail.container.read(vaultSessionProvider).vaultState,
        VaultState.uninitialized,
      );

      // (b) initializeVault writes vault_meta.json -> reconciles cleanly to locked.
      final hOk = _createHarness();
      addTearDown(hOk.dispose);
      await hOk.call('vault.bootstrap');

      hOk.pbkdf2.gate = Completer<void>();
      hOk.pbkdf2.entered = Completer<void>();
      final Future<BridgeResponse> setupOkFuture = hOk.call(
        'vault.setup',
        <String, Object?>{
          'nickname': 'Luna',
          'passphrase': 'synthetic-passphrase-1',
        },
      );
      await hOk.pbkdf2.entered!.future;
      await hOk.call('vault.lock');
      expect(
        hOk.container.read(vaultSessionProvider).vaultState,
        VaultState.uninitialized,
      );
      hOk.pbkdf2.gate!.complete();
      hOk.pbkdf2.gate = null;
      final BridgeResponse setupOkRes = await setupOkFuture;
      expect(setupOkRes.ok, isFalse);
      expect(
        hOk.container.read(vaultSessionProvider).vaultState,
        VaultState.locked,
      );
      expect(
        hOk.container.read(sqliteVaultRepositoryProvider).hasActiveDekInMemory,
        isFalse,
      );
    });

    test('skipLegacyMigrationToSetup bumps epoch and cancels in-flight migration unlock', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      h.legacyRepo.candidates = const <LegacyUserCandidate>[
        LegacyUserCandidate(
          id: 1,
          username: 'luna',
          nickname: 'Luna',
          cycleCount: 3,
          journalCount: 0,
        ),
      ];
      await h.call('vault.bootstrap');
      expect(
        h.container.read(vaultSessionProvider).vaultState,
        VaultState.legacyMigrationRequired,
      );

      h.legacyRepo.migrateGate = Completer<void>();
      h.legacyRepo.migrateEntered = Completer<void>();

      final Future<BridgeResponse> migrateFuture = h.call(
        'vault.migrateLegacy',
        <String, Object?>{
          'userId': 1,
          'passphrase': 'synthetic-passphrase-1',
          'cleanupPolicy': 'deferCleanup',
        },
      );
      await h.legacyRepo.migrateEntered!.future;

      final BridgeResponse skipRes = await h.call('vault.skipLegacyMigration');
      expect(skipRes.ok, isTrue);
      expect(
        h.container.read(vaultSessionProvider).vaultState,
        VaultState.uninitialized,
      );

      h.legacyRepo.migrateGate!.complete();
      h.legacyRepo.migrateGate = null;
      final BridgeResponse migrateRes = await migrateFuture;
      expect(migrateRes.ok, isFalse);
      expect(h.container.read(vaultSessionProvider).isUnlocked, isFalse);
      expect(
        h.container.read(vaultSessionProvider).vaultState,
        VaultState.uninitialized,
      );
    });

    test('lockNow mid-migrateLegacy preserves legacyMigrationRequired state', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      h.legacyRepo.candidates = const <LegacyUserCandidate>[
        LegacyUserCandidate(
          id: 1,
          username: 'luna',
          nickname: 'Luna',
          cycleCount: 3,
          journalCount: 0,
        ),
      ];
      await h.call('vault.bootstrap');

      h.legacyRepo.migrateGate = Completer<void>();
      h.legacyRepo.migrateEntered = Completer<void>();

      final Future<BridgeResponse> migrateFuture = h.call(
        'vault.migrateLegacy',
        <String, Object?>{
          'userId': 1,
          'passphrase': 'synthetic-passphrase-1',
          'cleanupPolicy': 'deferCleanup',
        },
      );
      await h.legacyRepo.migrateEntered!.future;

      await h.call('vault.lock');
      expect(
        h.container.read(vaultSessionProvider).vaultState,
        VaultState.legacyMigrationRequired,
      );

      h.legacyRepo.migrateGate!.complete();
      h.legacyRepo.migrateGate = null;
      final BridgeResponse migrateRes = await migrateFuture;
      expect(migrateRes.ok, isFalse);
      expect(h.container.read(vaultSessionProvider).isUnlocked, isFalse);
    });
  });

  group('M3 BRG-013: write-path note & nickname caps with lossless legacy reads', () {
    test('enforces 2000-rune note cap on writes and 64-rune nickname cap while reading legacy >2000-rune row losslessly', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.call('vault.bootstrap');

      // Oversized nickname rejected on setup.
      final BridgeResponse badSetup = await h.call('vault.setup', <String, Object?>{
        'nickname': 'a' * (kMaxNicknameCodePoints + 1),
        'passphrase': 'synthetic-passphrase-1',
      });
      expect(badSetup.ok, isFalse);
      expect(badSetup.error!.code, BridgeErrorCode.validationError);

      // Exact cap succeeds.
      final BridgeResponse okSetup = await h.call('vault.setup', <String, Object?>{
        'nickname': 'a' * kMaxNicknameCodePoints,
        'passphrase': 'synthetic-passphrase-1',
      });
      expect(okSetup.ok, isTrue);

      // Oversized nickname rejected on updateProfile.
      final BridgeResponse badNick = await h.call('vault.updateProfile', <String, Object?>{
        'nickname': 'b' * (kMaxNicknameCodePoints + 1),
      });
      expect(badNick.ok, isFalse);
      expect(badNick.error!.code, BridgeErrorCode.validationError);

      // 2001-rune note rejected on cycles.add.
      final BridgeResponse badAdd = await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-10-01',
        'periodEnd': '2026-10-05',
        'note': 'x' * 2001,
      });
      expect(badAdd.ok, isFalse);
      expect(badAdd.error!.code, BridgeErrorCode.validationError);

      // 2000-rune note succeeds and round-trips through backup export -> import.
      final String exactNote = '中' * 2000;
      final BridgeResponse okAdd = await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-10-01',
        'periodEnd': '2026-10-05',
        'note': exactNote,
      });
      expect(okAdd.ok, isTrue);
      final int cycleId = ((okAdd.result! as Map)['cycle'] as Map)['id'] as int;

      final BridgeResponse badUpdate = await h.call('cycles.update', <String, Object?>{
        'id': cycleId,
        'periodStart': '2026-10-01',
        'periodEnd': '2026-10-06',
        'note': 'y' * 2001,
      });
      expect(badUpdate.ok, isFalse);
      expect(badUpdate.error!.code, BridgeErrorCode.validationError);

      final BridgeResponse exported = await h.call('backup.exportJson');
      expect(exported.ok, isTrue);
      final String rawJson = (exported.result! as Map)['content'] as String;
      final BridgeResponse imported = await h.call('backup.importJson', <String, Object?>{
        'rawJson': rawJson,
      });
      expect(imported.ok, isTrue);

      // Legacy DB row with 2500-rune note reads losslessly (DEC-06).
      final String legacyNote = 'z' * 2500;
      final db = h.container.read(sqliteVaultRepositoryProvider).requireOpenDatabase();
      db.rawDb.execute(
        'UPDATE cycles SET note = ? WHERE period_start = ?;',
        <Object?>[legacyNote, '2026-10-01'],
      );
      final BridgeResponse listed = await h.call('cycles.list');
      expect(listed.ok, isTrue);
      final List<Object?> cycles = (listed.result! as Map)['cycles'] as List<Object?>;
      expect((cycles.single as Map)['note'], legacyNote);
    });
  });

  group('M3 ALGO-002/003 Part B: low_sampling_rate & assume8BitScale wiring', () {
    test('5 Hz live capture emits ppg:error LOW_SAMPLING_RATE instead of clamping to 15 Hz', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();
      h.events.clear();

      await h.call('ppg.start', <String, Object?>{'durationSec': 15});
      const double freqHz = 68.0 / 60.0;
      for (int i = 0; i <= 80; i++) {
        final int tMs = i * 200; // 5 Hz over 16s
        final double t = tMs / 1000.0;
        h.ppg.emit(
          PpgRawSample(
            timestampMs: tMs,
            redMean: 180.0 + 4.0 * math.sin(2.0 * math.pi * freqHz * t),
            greenMean: 1.0 + 0.2 * math.sin(2.0 * math.pi * freqHz * t),
            saturatedRatio: 0.0,
            elapsedMs: tMs,
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final errEvents = h.events.where((e) => e.event == 'ppg:error').toList();
      expect(errEvents, hasLength(1));
      expect(errEvents.single.payload['code'], 'LOW_SAMPLING_RATE');
      expect(h.events.where((e) => e.event == 'ppg:result'), isEmpty);
    });

    test('8-bit Red + dark 8-bit Green live capture is accepted with assume8BitScale: true', () async {
      final h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();
      h.events.clear();

      await h.call('ppg.start', <String, Object?>{'durationSec': 15});
      const double fs = 30.0;
      const double freqHz = 68.0 / 60.0;
      for (int i = 0; i <= 450; i++) {
        final double t = i / fs;
        final int tMs = (t * 1000).round();
        h.ppg.emit(
          PpgRawSample(
            timestampMs: tMs,
            redMean: 180.0 + 4.0 * math.sin(2.0 * math.pi * freqHz * t),
            greenMean: 1.0 + 0.3 * math.sin(2.0 * math.pi * freqHz * t),
            saturatedRatio: 0.0,
            elapsedMs: tMs,
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final resultEv = h.events.where((e) => e.event == 'ppg:result').single;
      expect(resultEv.payload['accepted'], isTrue);
      expect(h.events.where((e) => e.event == 'ppg:error'), isEmpty);
    });
  });
}
