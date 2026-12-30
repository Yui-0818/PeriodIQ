// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/app/kernel_providers.dart';
import 'package:periodiq/app/state/vault_session_notifier.dart';
import 'package:periodiq/bridge/bridge_dispatcher.dart';
import 'package:periodiq/bridge/bridge_protocol.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/data/migration/legacy_v3_password_verifier.dart';
import 'package:periodiq/data/prefs/device_prefs_store.dart';
import 'package:periodiq/domain/entities/entities.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/vault/vault_lock_controller.dart';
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
import 'package:sqlite3/sqlite3.dart';

final class _TestWindowController implements WindowController {
  final StreamController<bool> _trayHidden = StreamController<bool>.broadcast();
  final StreamController<void> _trayLock = StreamController<void>.broadcast();
  final StreamController<bool> _maximized = StreamController<bool>.broadcast();
  final StreamController<void> _resumes = StreamController<void>.broadcast();

  bool? lastBackInterceptEnabled;
  WindowCloseAction? lastCloseAction;
  String? lastTrayLocale;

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

  void emitTrayHidden(bool hidden) => _trayHidden.add(hidden);

  void emitSystemResume() => _resumes.add(null);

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
  Future<void> setBackInterceptEnabled(bool enabled) async {
    lastBackInterceptEnabled = enabled;
  }

  @override
  Future<void> setCloseAction(WindowCloseAction action) async {
    lastCloseAction = action;
  }

  @override
  Future<void> setTrayLocale(String localeCode) async {
    lastTrayLocale = localeCode;
  }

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

final class _DelayedFileIoService implements FileIoService {
  bool clearCompleted = false;
  int clearCalls = 0;
  Duration clearDelay = Duration.zero;
  final List<String> orderLog = <String>[];

  @override
  bool get supportsNativePicker => true;

  @override
  bool get supportsNativeShare => true;

  @override
  Future<void> clearShareCache() async {
    clearCalls += 1;
    orderLog.add('clearShareCache:start');
    if (clearDelay > Duration.zero) {
      await Future<void>.delayed(clearDelay);
    }
    clearCompleted = true;
    orderLog.add('clearShareCache:done');
  }

  @override
  Future<FilePickResult> pickBackupFile({
    required BackupFileFormat format,
    int maxBytes = FileIoService.defaultMaxImportBytes,
  }) async =>
      const FilePickResult.cancelled();

  @override
  Future<FileSaveResult> saveExportFile({
    required String suggestedFileName,
    required String content,
    required BackupFileFormat format,
  }) async =>
      FileSaveResult.ok('/virtual/$suggestedFileName');

  @override
  Future<FileSaveResult> shareExportFile({
    required String suggestedFileName,
    required String content,
    required BackupFileFormat format,
  }) async =>
      FileSaveResult.ok('/virtual/share/$suggestedFileName');
}

final class _DelayedReminderService implements ReminderService {
  bool cancelCompleted = false;
  int cancelCalls = 0;
  int syncCalls = 0;
  Duration cancelDelay = Duration.zero;
  final List<String> orderLog = <String>[];

  @override
  bool get isSupported => true;

  @override
  Future<ReminderPermissionStatus> requestPermission() async =>
      ReminderPermissionStatus.granted;

  @override
  Future<void> syncSlots({
    required List<NeutralReminderSlot> slots,
    required String localeCode,
  }) async {
    syncCalls += 1;
    orderLog.add('syncSlots');
  }

  @override
  Future<void> updateLocale(String localeCode) async {}

  @override
  Future<void> cancelAll() async {
    cancelCalls += 1;
    orderLog.add('cancelAll:start');
    if (cancelDelay > Duration.zero) {
      await Future<void>.delayed(cancelDelay);
    }
    cancelCompleted = true;
    orderLog.add('cancelAll:done');
  }

  @override
  void dispose() {}
}

final class _DelayingUnlockVaultRepository implements VaultRepository {
  Completer<VaultStatusSnapshot>? unlockGate;
  bool lockCalled = false;
  bool wipeThrowsIo = false;
  bool ppgWasStoppedBeforeWipe = false;
  final PpgCaptureService? ppgRef;
  int stopCountAtWipeEntry = 0;
  VaultLockController? _controller;

  _DelayingUnlockVaultRepository({this.ppgRef});

  void attachController(VaultLockController controller) {
    _controller = controller;
  }

  @override
  Future<VaultStatusSnapshot> getStatus() async =>
      VaultStatusSnapshot(state: VaultState.locked, noPassphraseEnabled: false);

  @override
  Future<VaultProfile> initializeVault({
    required String nickname,
    required String passphrase,
    CalendarDate? birthday,
    double? weightKg,
    double? typicalCycleDays,
    String? selfRegularity,
  }) async =>
      VaultProfile(nickname: nickname);

  @override
  Future<VaultStatusSnapshot> unlock({required String passphrase}) async {
    if (unlockGate != null) {
      return unlockGate!.future;
    }
    return VaultStatusSnapshot(
      state: VaultState.unlocked,
      noPassphraseEnabled: false,
      nickname: 'Luna',
    );
  }

  @override
  Future<VaultStatusSnapshot> unlockWithHostedKey() => unlock(passphrase: '');

  @override
  Future<void> lock() async {
    lockCalled = true;
    _controller?.lockNow();
  }

  @override
  Future<void> changePassphrase({
    required String currentPassphrase,
    required String newPassphrase,
  }) async {}

  @override
  Future<void> enableNoPassphraseView({
    required String currentPassphrase,
    required NoPassphraseRiskAck riskAck,
  }) async {}

  @override
  Future<void> disableNoPassphraseView() async {}

  @override
  Future<VaultProfile> getProfile() async => const VaultProfile(nickname: 'Luna');

  @override
  Future<VaultProfile> updateProfile(VaultProfile profile) async => profile;

  @override
  Future<void> wipeAllData({required String currentPassphrase}) async {
    final PpgCaptureService? p = ppgRef;
    if (p is FakePpgCaptureService) {
      stopCountAtWipeEntry = p.stopCount;
      ppgWasStoppedBeforeWipe = p.stopCount > 0;
    }
    if (wipeThrowsIo) {
      throw const FileSystemException('Simulated disk failure');
    }
  }

  @override
  Future<void> emergencyWipeVaultWhenLocked() async {}

  @override
  Future<void> acknowledgeCorruptionNotice() async {}
}

final class _SecurityHarness {
  _SecurityHarness({
    required this.tempDir,
    required this.storagePaths,
    required this.secureStore,
    required this.windowController,
    required this.fileIoService,
    required this.reminderService,
    required this.ppgService,
    required this.container,
    required this.dispatcher,
    required this.getNow,
    required this.setNow,
  });

  final Directory tempDir;
  final FixedAppStoragePaths storagePaths;
  final MemorySecureStore secureStore;
  final _TestWindowController windowController;
  final _DelayedFileIoService fileIoService;
  final _DelayedReminderService reminderService;
  final FakePpgCaptureService ppgService;
  final ProviderContainer container;
  final BridgeDispatcher dispatcher;
  final DateTime Function() getNow;
  final void Function(DateTime) setNow;

  int _seq = 0;

  Future<BridgeResponse> call(
    String method, [
    Map<String, Object?> params = const <String, Object?>{},
  ]) {
    _seq += 1;
    return dispatcher.dispatch(
      BridgeRequest(id: 'sec-$_seq', method: method, params: params),
    );
  }

  Future<void> setupAndUnlock({
    String nickname = 'Luna',
    String passphrase = 'strong-synthetic-pass-1',
  }) async {
    expect((await call('vault.bootstrap')).ok, isTrue);
    expect(
      (await call('vault.setup', <String, Object?>{
        'nickname': nickname,
        'passphrase': passphrase,
      }))
          .ok,
      isTrue,
    );
  }

  Future<void> dispose() async {
    await dispatcher.dispose();
    container.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}

_SecurityHarness _createHarness({
  DateTime? initialNow,
  Future<String> Function()? licensesLoader,
}) {
  final Directory tempDir =
      Directory.systemTemp.createTempSync('piq_m4_sec_gate_');
  final Directory dataDir = Directory('${tempDir.path}/data')
    ..createSync(recursive: true);
  final Directory snapshotsDir = Directory('${tempDir.path}/snapshots')
    ..createSync(recursive: true);
  final FixedAppStoragePaths storagePaths = FixedAppStoragePaths(
    AppStorageLocations(
      dataDirPath: dataDir.path,
      legacyV3DbPath: '${tempDir.path}/legacy/app.db',
      snapshotsDirPath: snapshotsDir.path,
    ),
  );
  final MemorySecureStore secureStore = MemorySecureStore();
  final _TestWindowController winCtrl = _TestWindowController();
  final _DelayedFileIoService fileIo = _DelayedFileIoService();
  final _DelayedReminderService reminders = _DelayedReminderService();
  final FakePpgCaptureService ppg = FakePpgCaptureService();
  DateTime fakeNow = initialNow ?? DateTime(2026, 12, 20, 12, 0, 0);

  final ProviderContainer container = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(() => fakeNow),
      kdfIterationsProvider.overrideWithValue(1000),
      pbkdf2EngineProvider.overrideWithValue(const PureDartPbkdf2Engine()),
      appStoragePathsProvider.overrideWithValue(storagePaths),
      secureStoreProvider.overrideWithValue(secureStore),
      windowControllerProvider.overrideWithValue(winCtrl),
      fileIoServiceProvider.overrideWithValue(fileIo),
      reminderServiceProvider.overrideWithValue(reminders),
      tiltSensorServiceProvider
          .overrideWithValue(const NoopTiltSensorService()),
      ppgCaptureServiceProvider.overrideWithValue(ppg),
      appInfoProvider.overrideWithValue(const FixedAppInfoProvider('9.9.9')),
    ],
  );
  final BridgeDispatcher dispatcher = BridgeDispatcher(
    container,
    licensesLoader: licensesLoader ??
        () => File('assets/notices/THIRD_PARTY_NOTICES.txt').readAsString(),
  );
  return _SecurityHarness(
    tempDir: tempDir,
    storagePaths: storagePaths,
    secureStore: secureStore,
    windowController: winCtrl,
    fileIoService: fileIo,
    reminderService: reminders,
    ppgService: ppg,
    container: container,
    dispatcher: dispatcher,
    getNow: () => fakeNow,
    setNow: (DateTime next) => fakeNow = next,
  );
}

void _createLegacyV3Schema(Database db) {
  db.execute('''
CREATE TABLE users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  username TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  nickname TEXT,
  avatar TEXT,
  birthday TEXT,
  weight_kg REAL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
  db.execute('''
CREATE TABLE cycles (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  period_start DATE NOT NULL,
  period_end DATE,
  cycle_length INTEGER,
  period_days INTEGER,
  note TEXT DEFAULT '',
  is_anomalous BOOLEAN DEFAULT 0,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
  db.execute('''
CREATE TABLE predictions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  predicted_date DATE NOT NULL,
  predicted_start_upper DATE NOT NULL,
  predicted_start_lower DATE NOT NULL,
  confidence REAL NOT NULL,
  model_version TEXT NOT NULL,
  model_params_json TEXT NOT NULL,
  actual_date DATE,
  error_days INTEGER,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
  db.execute('''
CREATE TABLE model_params (
  user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  mean_cycle REAL NOT NULL DEFAULT 28.0,
  std_cycle REAL NOT NULL DEFAULT 7.0,
  n_records INTEGER NOT NULL DEFAULT 0,
  ema_cycle REAL NOT NULL DEFAULT 28.0,
  prior_mean REAL NOT NULL DEFAULT 28.0,
  prior_std REAL NOT NULL DEFAULT 7.0,
  prior_weight REAL NOT NULL DEFAULT 0.5,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
  db.execute('''
CREATE TABLE daily_records (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  record_date DATE NOT NULL,
  pain_present BOOLEAN NOT NULL DEFAULT 0,
  pain_level INTEGER,
  flow_level INTEGER NOT NULL,
  mood_level INTEGER NOT NULL,
  mood_note TEXT,
  mood_tags TEXT NOT NULL DEFAULT '[]',
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  UNIQUE(user_id, record_date)
);
''');
  db.execute('''
CREATE TABLE daily_journal (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  record_date DATE NOT NULL,
  note TEXT,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  UNIQUE(user_id, record_date)
);
''');
}

void main() {
  group('Gate 2B — CHAIN-1: Emergency wipe, wipe cleanup & error honesty', () {
    test('BRG-002 (P0): emergencyWipe returns UNAUTHORIZED when unlocked and requires exact WIPE VAULT token when locked',
        () async {
      final _SecurityHarness h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      final File dbFile =
          File('${h.storagePaths.locations.dataDirPath}/periodiq_v4.db');
      final File metaFile =
          File('${h.storagePaths.locations.dataDirPath}/vault_meta.json');
      expect(dbFile.existsSync(), isTrue);
      expect(metaFile.existsSync(), isTrue);

      // Unlocked + valid token MUST STILL fail with UNAUTHORIZED.
      final BridgeResponse unlockedWipe = await h.call(
        'vault.emergencyWipe',
        <String, Object?>{
          'confirm': true,
          'confirmSteps': 5,
          'confirmationToken': 'WIPE VAULT',
        },
      );
      expect(unlockedWipe.ok, isFalse);
      expect(unlockedWipe.error?.code, BridgeErrorCode.unauthorized);
      expect(dbFile.existsSync(), isTrue);
      expect(metaFile.existsSync(), isTrue);

      // Lock, then test missing and wrong confirmation tokens.
      expect((await h.call('vault.lock')).ok, isTrue);

      final BridgeResponse missingToken = await h.call(
        'vault.emergencyWipe',
        <String, Object?>{'confirm': true, 'confirmSteps': 5},
      );
      expect(missingToken.ok, isFalse);
      expect(missingToken.error?.code, BridgeErrorCode.validationError);
      expect(dbFile.existsSync(), isTrue);

      final BridgeResponse wrongToken = await h.call(
        'vault.emergencyWipe',
        <String, Object?>{
          'confirm': true,
          'confirmSteps': 5,
          'confirmationToken': 'DELETE',
        },
      );
      expect(wrongToken.ok, isFalse);
      expect(wrongToken.error?.code, BridgeErrorCode.validationError);
      expect(dbFile.existsSync(), isTrue);

      // Also drop dummy `.corrupt-*`, `-journal`, and `device_prefs.json` artifacts.
      final File corruptFile = File(
        '${h.storagePaths.locations.dataDirPath}/periodiq_v4.db.corrupt-20261201',
      )..writeAsStringSync('corrupt');
      final File journalFile = File(
        '${h.storagePaths.locations.dataDirPath}/periodiq_v4.db-journal',
      )..writeAsStringSync('journal');
      final File devicePrefsFile = File(
        '${h.storagePaths.locations.dataDirPath}/device_prefs.json',
      )..writeAsStringSync('{"schemaVersion":3}');

      h.fileIoService.clearDelay = const Duration(milliseconds: 25);
      h.reminderService.cancelDelay = const Duration(milliseconds: 25);

      final BridgeResponse goodWipe = await h.call(
        'vault.emergencyWipe',
        <String, Object?>{
          'confirm': true,
          'confirmSteps': 5,
          'confirmationToken': 'WIPE VAULT',
        },
      );
      expect(goodWipe.ok, isTrue);
      // SEAM1-005 / BRG-008: cleanup MUST finish BEFORE returning wiped:true.
      expect(h.fileIoService.clearCompleted, isTrue);
      expect(h.reminderService.cancelCompleted, isTrue);
      expect(dbFile.existsSync(), isFalse);
      expect(metaFile.existsSync(), isFalse);
      expect(corruptFile.existsSync(), isFalse);
      expect(journalFile.existsSync(), isFalse);
      expect(devicePrefsFile.existsSync(), isFalse);
    });

    test('SEAM1-005 & BRG-020: wipeAll stops PPG before PBKDF2, awaits cleanup, and never misreports IO errors as WRONG_PASSPHRASE',
        () async {
      final FakePpgCaptureService ppg = FakePpgCaptureService();
      final _DelayedFileIoService fileIo = _DelayedFileIoService()
        ..clearDelay = const Duration(milliseconds: 20);
      final _DelayedReminderService reminders = _DelayedReminderService()
        ..cancelDelay = const Duration(milliseconds: 20);
      final _DelayingUnlockVaultRepository fakeVault =
          _DelayingUnlockVaultRepository(ppgRef: ppg);
      final VaultLockController lockCtrl =
          VaultLockController(initialState: VaultState.unlocked);
      fakeVault.attachController(lockCtrl);

      final ProviderContainer container = ProviderContainer(
        overrides: [
          vaultRepositoryProvider.overrideWithValue(fakeVault),
          vaultLockControllerProvider.overrideWithValue(lockCtrl),
          ppgCaptureServiceProvider.overrideWithValue(ppg),
          fileIoServiceProvider.overrideWithValue(fileIo),
          reminderServiceProvider.overrideWithValue(reminders),
          devicePrefsRepositoryProvider
              .overrideWithValue(MemoryDevicePrefsRepository()),
          windowControllerProvider.overrideWithValue(_TestWindowController()),
        ],
      );
      final BridgeDispatcher dispatcher = BridgeDispatcher(container);
      addTearDown(() async {
        await dispatcher.dispose();
        container.dispose();
      });

      // Seed unlocked state.
      expect(await container.read(vaultSessionProvider.notifier).unlock(passphrase: 'ok'), isTrue);
      expect((await dispatcher.dispatch(const BridgeRequest(id: 'p1', method: 'ppg.start', params: <String, Object?>{'durationSec': 15}))).ok, isTrue);
      final int stopsBeforeWipe = ppg.stopCount;

      // Case A: IO exception during wipeAll -> FILE_IO_FAILED, NOT WRONG_PASSPHRASE.
      fakeVault.wipeThrowsIo = true;
      final BridgeResponse ioErr = await dispatcher.dispatch(
        const BridgeRequest(
          id: 'w1',
          method: 'vault.wipeAll',
          params: <String, Object?>{'currentPassphrase': 'valid-passphrase'},
        ),
      );
      expect(ioErr.ok, isFalse);
      expect(ioErr.error?.code, BridgeErrorCode.fileIoFailed);
      expect(ioErr.error?.field, isNull);
      // PPG was stopped BEFORE wipeAllData ran!
      expect(fakeVault.stopCountAtWipeEntry, greaterThan(stopsBeforeWipe));

      // Case B: Success awaits both clearShareCache and cancelAll before returning.
      fakeVault.wipeThrowsIo = false;
      final BridgeResponse okWipe = await dispatcher.dispatch(
        const BridgeRequest(
          id: 'w2',
          method: 'vault.wipeAll',
          params: <String, Object?>{'currentPassphrase': 'valid-passphrase'},
        ),
      );
      expect(okWipe.ok, isTrue);
      expect(fileIo.clearCompleted, isTrue);
      expect(reminders.cancelCompleted, isTrue);
    });

    test('BRG-020: saveExportFile & shareExportFile reject caller-supplied content and traversal filenames',
        () async {
      final _SecurityHarness h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      final BridgeResponse spoofSave = await h.call(
        'backup.saveExportFile',
        <String, Object?>{
          'format': 'json',
          'suggestedFileName': 'safe.json',
          'content': '{"injected_journal":"secret"}',
        },
      );
      expect(spoofSave.ok, isFalse);
      expect(spoofSave.error?.code, BridgeErrorCode.validationError);

      final BridgeResponse spoofShare = await h.call(
        'backup.shareExportFile',
        <String, Object?>{
          'format': 'csv',
          'suggestedFileName': 'safe.csv',
          'content': 'injected',
        },
      );
      expect(spoofShare.ok, isFalse);
      expect(spoofShare.error?.code, BridgeErrorCode.validationError);

      final BridgeResponse traversal = await h.call(
        'backup.saveExportFile',
        <String, Object?>{
          'format': 'json',
          'suggestedFileName': '../escape.json',
        },
      );
      expect(traversal.ok, isFalse);
      expect(traversal.error?.code, BridgeErrorCode.validationError);
    });
  });

  group('Gate 2B — CHAIN-2: Legacy migration defaults & FSM gating', () {
    test('DBM-001 + BRG-001/005/009: default migrateLegacy preserves 2-user app.db and migration routes fail closed outside legacyMigrationRequired',
        () async {
      final _SecurityHarness h = _createHarness();
      addTearDown(h.dispose);

      // Default pre-bootstrap locked state rejects legacy routes with UNAUTHORIZED.
      for (final String route in const <String>[
        'vault.legacyCandidates',
        'vault.skipLegacyMigration',
        'vault.migrateLegacy',
      ]) {
        final BridgeResponse r = await h.call(
          route,
          route == 'vault.migrateLegacy'
              ? <String, Object?>{'userId': 1, 'passphrase': 'x'}
              : const <String, Object?>{},
        );
        expect(r.ok, isFalse);
        expect(r.error?.code, BridgeErrorCode.unauthorized);
      }

      // Uninitialized state (post-bootstrap with no legacy DB) rejects with VALIDATION_ERROR.
      expect((await h.call('vault.bootstrap')).ok, isTrue);
      for (final String route in const <String>[
        'vault.legacyCandidates',
        'vault.skipLegacyMigration',
        'vault.migrateLegacy',
      ]) {
        final BridgeResponse r = await h.call(
          route,
          route == 'vault.migrateLegacy'
              ? <String, Object?>{'userId': 1, 'passphrase': 'x'}
              : const <String, Object?>{},
        );
        expect(r.ok, isFalse);
        expect(r.error?.code, BridgeErrorCode.validationError);
      }

      // Create 2-user v3 legacy app.db.
      final File legacyFile = File(h.storagePaths.locations.legacyV3DbPath);
      legacyFile.parent.createSync(recursive: true);
      final Database db = sqlite3.open(legacyFile.path);
      _createLegacyV3Schema(db);
      final LegacyV3PasswordVerifier verifier = LegacyV3PasswordVerifier(
        pbkdf2Engine: const PureDartPbkdf2Engine(),
      );
      final String hash1 = await verifier.hashForTesting(
        passphrase: 'user1-legacy-pass',
        iterations: 1000,
      );
      final String hash2 = await verifier.hashForTesting(
        passphrase: 'user2-legacy-pass',
        iterations: 1000,
      );
      db.execute(
        'INSERT INTO users (id, username, password_hash, nickname) VALUES (1, ?, ?, ?);',
        <Object?>['alice', hash1, 'Alice'],
      );
      db.execute(
        'INSERT INTO users (id, username, password_hash, nickname) VALUES (2, ?, ?, ?);',
        <Object?>['bob', hash2, 'Bob'],
      );
      db.execute(
        'INSERT INTO cycles (user_id, period_start, period_end, cycle_length, period_days) '
        'VALUES (1, ?, ?, 28, 5);',
        <Object?>['2026-11-10', '2026-11-14'],
      );
      db.close();

      final BridgeResponse boot = await h.call('vault.bootstrap');
      expect((boot.result! as Map)['vaultState'], 'legacyMigrationRequired');

      // Omitting cleanupPolicy MUST default to deferCleanup (legacy app.db kept!).
      final BridgeResponse mig = await h.call(
        'vault.migrateLegacy',
        <String, Object?>{
          'userId': 1,
          'passphrase': 'user1-legacy-pass',
        },
      );
      expect(mig.ok, isTrue);
      final Map<String, Object?> migMap = mig.result! as Map<String, Object?>;
      expect((migMap['report']! as Map<String, Object?>)['legacyWiped'], isFalse);
      expect(legacyFile.existsSync(), isTrue);

      // Unlocked state rejects all 3 legacy routes with UNAUTHORIZED.
      for (final String route in const <String>[
        'vault.legacyCandidates',
        'vault.skipLegacyMigration',
        'vault.migrateLegacy',
      ]) {
        final BridgeResponse r = await h.call(route);
        expect(r.ok, isFalse);
        expect(r.error?.code, BridgeErrorCode.unauthorized);
      }

      // Locked state also rejects all 3 legacy routes with UNAUTHORIZED (no leak!).
      expect((await h.call('vault.lock')).ok, isTrue);
      for (final String route in const <String>[
        'vault.legacyCandidates',
        'vault.skipLegacyMigration',
        'vault.migrateLegacy',
      ]) {
        final BridgeResponse r = await h.call(route);
        expect(r.ok, isFalse);
        expect(r.error?.code, BridgeErrorCode.unauthorized);
      }
    });
  });

  group('Gate 2B — CHAIN-3: Encrypted TZ dismissal, size caps, future weight & partial cycle update', () {
    test('CRV-001 + BRG-016: legacy tz: migrates to SQLCipher and scrubs disk; null clears both fields',
        () async {
      final _SecurityHarness h = _createHarness();
      addTearDown(h.dispose);
      await h.setupAndUnlock();
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-12-01',
        'periodEnd': '2026-12-05',
      });
      await h.call('vault.lock');

      final String legacyToken = JsonDevicePrefsRepository.opaqueCycleStartToken(
        CalendarDate(2026, 12, 1),
      );
      final File prefsFile =
          File('${h.storagePaths.locations.dataDirPath}/device_prefs.json');
      SecureFileOps.writeAtomicBytesSync(
        prefsFile.path,
        utf8.encode(jsonEncode(<String, Object?>{
          'schemaVersion': 2,
          'tiltParallaxEnabled': true,
          'windowCloseAction': 'exit',
          'lastTzOffsetMin': 480,
          'dismissedTzPromptCycleStart': legacyToken,
        })),
      );

      // Unlock triggers one-shot O(1) migration into SQLCipher and strips disk!
      expect(
        (await h.call('vault.unlock', <String, Object?>{
          'passphrase': 'strong-synthetic-pass-1',
        }))
            .ok,
        isTrue,
      );
      final String scrubbed = prefsFile.readAsStringSync();
      expect(scrubbed, isNot(contains('tz:')));
      expect(scrubbed, isNot(contains('2026-12-01')));

      final CalendarDate? stored = await h.container
          .read(sqliteVaultRepositoryProvider)
          .getDismissedTzCycleStart();
      expect(stored, equals(CalendarDate(2026, 12, 1)));

      // Unmatched valid tz: token must NOT clear existing encrypted dismissal.
      final BridgeResponse unmatched = await h.call(
        'prefs.setDevice',
        <String, Object?>{
          'dismissedTzPromptCycleStart': 'tz:0123456789abcdef',
        },
      );
      expect(unmatched.ok, isTrue);
      expect(
        await h.container
            .read(sqliteVaultRepositoryProvider)
            .getDismissedTzCycleStart(),
        equals(CalendarDate(2026, 12, 1)),
      );

      // Explicit null clears both fields (`BRG-016`).
      final BridgeResponse cleared = await h.call(
        'prefs.setDevice',
        <String, Object?>{
          'lastTzOffsetMin': null,
          'dismissedTzPromptCycleStart': null,
        },
      );
      expect(cleared.ok, isTrue);
      final Map<String, Object?> dev = cleared.result! as Map<String, Object?>;
      expect(dev['lastTzOffsetMin'], isNull);
      expect(dev['dismissedTzPromptCycleStart'], isNull);
      expect(
        await h.container
            .read(sqliteVaultRepositoryProvider)
            .getDismissedTzCycleStart(),
        isNull,
      );
    });

    test('BRG-011 + SEAM1-006 + BRG-015 + BRG-018: size/depth caps, future weight rejection, note preservation, maxBytes <= 0',
        () async {
      final _SecurityHarness h = _createHarness(
        initialNow: DateTime(2026, 12, 20, 12, 0, 0),
      );
      addTearDown(h.dispose);

      // Locked > 128 KiB rejected before jsonDecode.
      final String overLocked =
          '{"id":"1","method":"vault.status","params":{"pad":"${'a' * (128 * 1024 + 64)}"}}';
      final Map<String, Object?> lockedCapRes =
          jsonDecode(await h.dispatcher.dispatchJson(overLocked))
              as Map<String, Object?>;
      expect(lockedCapRes['ok'], isFalse);
      expect(
        (lockedCapRes['error']! as Map<String, Object?>)['code'],
        BridgeErrorCode.badRequest,
      );

      // Deep nesting rejected before jsonDecode.
      final String deepJson = '${'[' * 70}${']' * 70}';
      final Map<String, Object?> deepRes =
          jsonDecode(await h.dispatcher.dispatchJson(deepJson))
              as Map<String, Object?>;
      expect(deepRes['ok'], isFalse);
      expect(
        (deepRes['error']! as Map<String, Object?>)['code'],
        BridgeErrorCode.badRequest,
      );

      await h.setupAndUnlock();

      // General unlocked > 1 MiB rejected before jsonDecode.
      final String overGeneral =
          '{"id":"2","method":"cycles.add","params":{"pad":"${'b' * (1024 * 1024 + 64)}"}}';
      final Map<String, Object?> generalCapRes =
          jsonDecode(await h.dispatcher.dispatchJson(overGeneral))
              as Map<String, Object?>;
      expect(generalCapRes['ok'], isFalse);
      expect(
        (generalCapRes['error']! as Map<String, Object?>)['code'],
        BridgeErrorCode.badRequest,
      );

      // Unlocked > 20 MiB backup.importJson rejected before jsonDecode.
      final String overBackup =
          '{"id":"3","method":"backup.importJson","params":{"rawJson":"${'c' * (20 * 1024 * 1024 + 64)}"}}';
      final Map<String, Object?> backupCapRes =
          jsonDecode(await h.dispatcher.dispatchJson(overBackup))
              as Map<String, Object?>;
      expect(backupCapRes['ok'], isFalse);
      expect(
        (backupCapRes['error']! as Map<String, Object?>)['code'],
        BridgeErrorCode.badRequest,
      );

      // SEAM1-006: future weight rejected.
      final BridgeResponse futureWeight = await h.call(
        'weights.upsert',
        <String, Object?>{
          'recordedDate': '2026-12-21',
          'weightKg': 55.0,
        },
      );
      expect(futureWeight.ok, isFalse);
      expect(futureWeight.error?.code, BridgeErrorCode.validationError);

      // BRG-015: cycles.update preserves omitted note, clears explicit null.
      final BridgeResponse added = await h.call(
        'cycles.add',
        <String, Object?>{
          'periodStart': '2026-11-01',
          'periodEnd': '2026-11-05',
          'note': 'keep me',
        },
      );
      final int id = ((added.result! as Map)['cycle']! as Map)['id']! as int;
      final BridgeResponse updOmit = await h.call(
        'cycles.update',
        <String, Object?>{
          'id': id,
          'periodStart': '2026-11-02',
          'periodEnd': '2026-11-06',
        },
      );
      expect(((updOmit.result! as Map)['cycle']! as Map)['note'], 'keep me');
      final BridgeResponse updClear = await h.call(
        'cycles.update',
        <String, Object?>{
          'id': id,
          'periodStart': '2026-11-02',
          'periodEnd': '2026-11-06',
          'note': null,
        },
      );
      expect(((updClear.result! as Map)['cycle']! as Map)['note'], isNull);

      // BRG-018: pickBackupFile rejects maxBytes <= 0.
      final BridgeResponse badMax = await h.call(
        'backup.pickBackupFile',
        <String, Object?>{'format': 'json', 'maxBytes': 0},
      );
      expect(badMax.ok, isFalse);
      expect(badMax.error?.code, BridgeErrorCode.validationError);
    });
  });

  group('Gate 2B — CHAIN-4: Lock epoch, systemResumes, new routes, RTD-001, SEAM2-005 & PPG forwarding', () {
    test('BRG-007: lockNow() during suspended unlock synchronously locks and aborts late unlock',
        () async {
      final _DelayingUnlockVaultRepository fakeVault =
          _DelayingUnlockVaultRepository();
      final VaultLockController lockCtrl =
          VaultLockController(initialState: VaultState.locked);
      fakeVault.attachController(lockCtrl);
      fakeVault.unlockGate = Completer<VaultStatusSnapshot>();

      final ProviderContainer container = ProviderContainer(
        overrides: [
          vaultRepositoryProvider.overrideWithValue(fakeVault),
          vaultLockControllerProvider.overrideWithValue(lockCtrl),
          ppgCaptureServiceProvider.overrideWithValue(const NoopPpgCaptureService()),
          windowControllerProvider.overrideWithValue(_TestWindowController()),
        ],
      );
      addTearDown(container.dispose);

      final VaultSessionNotifier notifier =
          container.read(vaultSessionProvider.notifier);
      final Future<bool> unlockFuture =
          notifier.unlock(passphrase: 'delayed-passphrase');
      expect(container.read(vaultSessionProvider).busy, isTrue);

      // Trigger lock BEFORE PBKDF2/unlock completes.
      await notifier.lockNow();
      expect(container.read(vaultSessionProvider).vaultState, VaultState.locked);

      // Now complete the stale unlock -> MUST abort and lock repo!
      fakeVault.unlockGate!.complete(
        VaultStatusSnapshot(
          state: VaultState.unlocked,
          noPassphraseEnabled: false,
          nickname: 'Luna',
        ),
      );
      expect(await unlockFuture, isFalse);
      expect(container.read(vaultSessionProvider).vaultState, VaultState.locked);
      expect(fakeVault.lockCalled, isTrue);
    });

    test('SEAM1-004: systemResumes locks after >=300s and re-arms pause when hidden in tray',
        () async {
      final _SecurityHarness h = _createHarness();
      addTearDown(h.dispose);
      final List<BridgeEvent> events = <BridgeEvent>[];
      final StreamSubscription<BridgeEvent> sub =
          h.dispatcher.events.listen(events.add);
      addTearDown(sub.cancel);

      await h.setupAndUnlock();
      h.windowController.emitTrayHidden(true);
      await pumpEventQueue();

      // Wake at +100s -> stays unlocked AND re-arms pause while still hidden in tray.
      h.setNow(h.getNow().add(const Duration(seconds: 100)));
      h.windowController.emitSystemResume();
      await pumpEventQueue();
      expect(h.container.read(vaultSessionProvider).isUnlocked, isTrue);
      expect(h.container.read(appForegroundProvider), isFalse);

      // Wake again at +301s -> auto_timeout locks & emits vault:locked.
      h.setNow(h.getNow().add(const Duration(seconds: 301)));
      h.windowController.emitSystemResume();
      await pumpEventQueue();
      expect(h.container.read(vaultSessionProvider).isUnlocked, isFalse);
      expect(
        events
            .where((BridgeEvent e) => e.event == 'vault:locked')
            .single
            .payload['reason'],
        'auto_timeout',
      );
    });

    test('new RPC routes (window.setBackInterceptEnabled, app.licenses, backup.restoreSnapshot) & RTD-001 locale handshake',
        () async {
      final _SecurityHarness h = _createHarness();
      addTearDown(h.dispose);

      // RTD-001: prefs.getUi accepts systemLocales pre-unlock; vault.bootstrap returns resolvedLocale.
      final BridgeResponse uiRes = await h.call(
        'prefs.getUi',
        <String, Object?>{
          'systemLocales': <String>['zh-CN', 'en-US'],
        },
      );
      expect(uiRes.ok, isTrue);
      expect((uiRes.result! as Map)['resolvedLocale'], 'zh-CN');

      final BridgeResponse bootRes = await h.call(
        'vault.bootstrap',
        <String, Object?>{
          'systemLocales': <String>['zh-CN'],
        },
      );
      expect(bootRes.ok, isTrue);
      expect((bootRes.result! as Map)['resolvedLocale'], 'zh-CN');

      // window.setBackInterceptEnabled works while locked/uninitialized.
      final BridgeResponse backOn = await h.call(
        'window.setBackInterceptEnabled',
        <String, Object?>{'enabled': true},
      );
      expect(backOn.ok, isTrue);
      expect(h.windowController.lastBackInterceptEnabled, isTrue);

      // app.licenses works while locked/uninitialized.
      final BridgeResponse lic = await h.call('app.licenses');
      expect(lic.ok, isTrue);
      final String licText = (lic.result! as Map)['text']! as String;
      expect(licText, contains('Inter'));
      expect(licText, contains('sqlite3mc'));
      expect(licText, contains('WebView2'));

      // backup.restoreSnapshot is blocked while uninitialized/locked.
      expect(
        (await h.call('backup.restoreSnapshot')).error?.code,
        BridgeErrorCode.unauthorized,
      );

      await h.setupAndUnlock();
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-10-01',
        'periodEnd': '2026-10-05',
      });
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-10-29',
        'periodEnd': '2026-11-02',
      });
      final String export1 = ((await h.call('backup.exportJson')).result!
          as Map)['content']! as String;

      // Trigger import to create an encrypted pre-import snapshot (2 cycles).
      final String modifiedJson = jsonEncode(<String, Object?>{
        'cycles': <Map<String, Object?>>[
          <String, Object?>{
            'period_start': '2026-11-15',
            'period_end': '2026-11-19',
          },
        ],
        'predictions': <Object?>[],
      });
      expect(
        (await h.call('backup.importJson', <String, Object?>{
          'rawJson': modifiedJson,
          'allowAnomalies': true,
        }))
            .ok,
        isTrue,
      );
      final List<Object?> snaps =
          ((await h.call('backup.listSnapshots')).result! as Map)['snapshots']!
              as List<Object?>;
      expect(snaps, isNotEmpty);
      final String snapId = (snaps.first! as Map)['snapshotId']! as String;

      // Wrong passphrase MUST fail without echoing secret.
      const String wrongSecret = 'WRONG_RESTORE_PASS_991';
      final BridgeResponse badRestore = await h.call(
        'backup.restoreSnapshot',
        <String, Object?>{
          'snapshotId': snapId,
          'currentPassphrase': wrongSecret,
        },
      );
      expect(badRestore.ok, isFalse);
      expect(badRestore.error?.code, BridgeErrorCode.wrongPassphrase);
      expect(badRestore.toJsonString(), isNot(contains(wrongSecret)));

      // Valid passphrase restores snapshot back to 2 cycles!
      final BridgeResponse goodRestore = await h.call(
        'backup.restoreSnapshot',
        <String, Object?>{
          'snapshotId': snapId,
          'currentPassphrase': 'strong-synthetic-pass-1',
        },
      );
      expect(goodRestore.ok, isTrue);
      expect((goodRestore.result! as Map)['cyclesCount'], 2);
      expect(export1, isNotEmpty);

      // SEAM4-003: changePassphrase must return noPassphraseEnabled:false and
      // keep VaultSessionState / vault.status in sync immediately.
      final BridgeResponse enNoPass = await h.call(
        'vault.enableNoPassphrase',
        <String, Object?>{
          'currentPassphrase': 'strong-synthetic-pass-1',
          'riskAck': <String, Object?>{
            'understoodLocalDiskExposure': true,
            'acknowledgedPhrase': NoPassphraseRiskAck.enConfirmationPhrase,
          },
        },
      );
      expect(enNoPass.ok, isTrue);
      expect(
        ((await h.call('vault.status')).result!
            as Map<String, Object?>)['noPassphraseEnabled'],
        isTrue,
      );
      final BridgeResponse chRes = await h.call(
        'vault.changePassphrase',
        <String, Object?>{
          'currentPassphrase': 'strong-synthetic-pass-1',
          'newPassphrase': 'strong-synthetic-pass-2',
        },
      );
      expect(chRes.ok, isTrue);
      final Map<String, Object?> chMap = chRes.result! as Map<String, Object?>;
      expect(chMap['changed'], isTrue);
      expect(chMap['noPassphraseEnabled'], isFalse);
      expect(
        ((await h.call('vault.status')).result!
            as Map<String, Object?>)['noPassphraseEnabled'],
        isFalse,
      );
    });

    test('SEAM2-005: CycleDataNotifier.refreshAll excludes >90d gap persisted prediction from evaluationReport & backtest',
        () async {
      final _SecurityHarness h = _createHarness(
        initialNow: DateTime(2026, 12, 20, 12, 0, 0),
      );
      addTearDown(h.dispose);
      await h.setupAndUnlock();

      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-01-01',
        'periodEnd': '2026-01-05',
      });
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-01-29',
        'periodEnd': '2026-02-02',
      });
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-02-26',
        'periodEnd': '2026-03-02',
      });
      // Inject a huge >90d tracking gap (2026-02-26 -> 2026-08-01 = 156 days)
      // and a verified persisted prediction spanning that gap directly in SQLCipher.
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-08-01',
        'periodEnd': '2026-08-05',
      });
      await h.container.read(cycleDataProvider.notifier).refreshAll();
      final int evalBefore =
          h.container.read(cycleDataProvider).evaluationReport?.evaluated ?? 0;

      // Inject a verified persisted prediction spanning the 156d >90d gap directly in SQLCipher.
      final db = h.container.read(sqliteVaultRepositoryProvider).requireOpenDatabase();
      final String nowUtc = PyMath.formatSqliteUtc(h.getNow());
      db.rawDb.execute(
        'INSERT INTO predictions '
        '(predicted_date, predicted_start_lower, predicted_start_upper, confidence, '
        'model_version, model_params_json, actual_date, error_days, created_at) '
        'VALUES (?, ?, ?, 0.8, ?, ?, ?, ?, ?);',
        <Object?>[
          '2026-03-26',
          '2026-03-23',
          '2026-03-29',
          'stat-v1',
          '{}',
          '2026-08-01',
          128,
          nowUtc,
        ],
      );

      await h.container.read(cycleDataProvider.notifier).refreshAll();
      final snap = h.container.read(cycleDataProvider);
      expect(
        snap.backtestSamples.any((s) => s.actualDate == CalendarDate(2026, 8, 1)),
        isFalse,
      );
      expect(
        snap.evaluationReport?.evaluated ?? 0,
        equals(evalBefore),
      );
    });

    test('PPG-007 / PPG-009: dispatcher forwards saturatedRatios & rejects clipped capture even when redMean is clean',
        () async {
      final _SecurityHarness h = _createHarness();
      addTearDown(h.dispose);
      final List<BridgeEvent> events = <BridgeEvent>[];
      final StreamSubscription<BridgeEvent> sub =
          h.dispatcher.events.listen(events.add);
      addTearDown(sub.cancel);

      await h.setupAndUnlock();
      expect(
        (await h.call('ppg.start', <String, Object?>{'durationSec': 15})).ok,
        isTrue,
      );

      const double fs = 30.0;
      const double freqHz = 70.0 / 60.0;
      for (int i = 0; i <= 450; i++) {
        final double t = i / fs;
        final double red = 180.0 + 4.0 * math.sin(2.0 * math.pi * freqHz * t);
        // Clean redMean sine, but camera reports 50% saturated pixels per frame!
        h.ppgService.emit(
          PpgRawSample(
            timestampMs: (t * 1000).round(),
            redMean: red,
            saturatedRatio: 0.50,
            elapsedMs: (t * 1000).round(),
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final BridgeEvent res =
          events.where((BridgeEvent e) => e.event == 'ppg:result').single;
      expect(res.payload['accepted'], isFalse);
    });
  });
}
