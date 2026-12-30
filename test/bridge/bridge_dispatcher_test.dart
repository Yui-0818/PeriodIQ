// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/app/kernel_providers.dart';
import 'package:periodiq/bridge/bridge_dispatcher.dart';
import 'package:periodiq/bridge/bridge_protocol.dart';
import 'package:periodiq/data/migration/legacy_v3_password_verifier.dart';
import 'package:periodiq/data/prefs/device_prefs_store.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';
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

final class _RecordingWindowController implements WindowController {
  _RecordingWindowController();

  @override
  bool get supportsCustomChrome => true;

  @override
  bool get supportsTray => true;

  final StreamController<bool> _maximizedCtrl =
      StreamController<bool>.broadcast();
  final StreamController<bool> _trayHiddenCtrl =
      StreamController<bool>.broadcast();
  final StreamController<void> _trayLockCtrl =
      StreamController<void>.broadcast();
  final StreamController<void> _systemResumesCtrl =
      StreamController<void>.broadcast();

  bool _isMaximized = false;
  bool? lastDarkAppearance;
  bool? lastBackInterceptEnabled;
  WindowCloseAction? lastCloseAction;
  final List<WindowCloseAction> closeActionHistory = <WindowCloseAction>[];
  String? lastTrayLocale;
  int minimizeCalls = 0;
  int toggleMaximizeCalls = 0;
  int startDraggingCalls = 0;
  int closeCalls = 0;

  @override
  Stream<bool> get maximizedChanges => _maximizedCtrl.stream;

  @override
  Stream<bool> get trayHiddenChanges => _trayHiddenCtrl.stream;

  @override
  Stream<void> get trayLockRequests => _trayLockCtrl.stream;

  @override
  Stream<void> get systemResumes => _systemResumesCtrl.stream;

  void emitTrayHidden(bool hidden) => _trayHiddenCtrl.add(hidden);

  void emitTrayLock() => _trayLockCtrl.add(null);

  void emitSystemResume() => _systemResumesCtrl.add(null);

  void emitMaximized(bool maximized) {
    _isMaximized = maximized;
    _maximizedCtrl.add(maximized);
  }

  @override
  Future<void> initialize() async {}

  @override
  Future<void> startDragging() async {
    startDraggingCalls += 1;
  }

  @override
  Future<void> minimize() async {
    minimizeCalls += 1;
  }

  @override
  Future<void> toggleMaximize() async {
    toggleMaximizeCalls += 1;
    _isMaximized = !_isMaximized;
  }

  @override
  Future<bool> isMaximized() async => _isMaximized;

  @override
  Future<void> close() async {
    closeCalls += 1;
  }

  @override
  Future<void> setDarkAppearance(bool isDark) async {
    lastDarkAppearance = isDark;
  }

  @override
  Future<void> setBackInterceptEnabled(bool enabled) async {
    lastBackInterceptEnabled = enabled;
  }

  @override
  Future<void> setCloseAction(WindowCloseAction action) async {
    lastCloseAction = action;
    closeActionHistory.add(action);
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
    unawaited(_maximizedCtrl.close());
    unawaited(_trayHiddenCtrl.close());
    unawaited(_trayLockCtrl.close());
    unawaited(_systemResumesCtrl.close());
  }
}

final class _Harness {
  _Harness({
    required this.tempDir,
    required this.storagePaths,
    required this.secureStore,
    required this.windowController,
    required this.reminderService,
    required this.fileIoService,
    required this.container,
    required this.dispatcher,
    required this.getNow,
    required this.setNow,
  });

  final Directory tempDir;
  final FixedAppStoragePaths storagePaths;
  final MemorySecureStore secureStore;
  final _RecordingWindowController windowController;
  final MemoryReminderService reminderService;
  final MemoryFileIoService fileIoService;
  final ProviderContainer container;
  final BridgeDispatcher dispatcher;
  final DateTime Function() getNow;
  final void Function(DateTime next) setNow;

  int _seq = 0;

  Future<BridgeResponse> call(
    String method, [
    Map<String, Object?> params = const <String, Object?>{},
  ]) {
    _seq += 1;
    return dispatcher.dispatch(
      BridgeRequest(
        id: 'req-$_seq',
        method: method,
        params: params,
      ),
    );
  }

  Future<void> setupAndUnlock({
    String nickname = 'Luna',
    String passphrase = 'correct-horse-battery',
  }) async {
    final BridgeResponse boot = await call('vault.bootstrap');
    expect(boot.ok, isTrue);
    final BridgeResponse setup = await call('vault.setup', <String, Object?>{
      'nickname': nickname,
      'passphrase': passphrase,
    });
    expect(setup.ok, isTrue);
  }

  Future<void> dispose() async {
    await dispatcher.dispose();
    container.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}

_Harness _createHarness({
  DateTime? initialNow,
  String versionName = '9.9.9-test',
  ReminderPermissionStatus reminderPermission = ReminderPermissionStatus.granted,
  PpgCaptureService ppgCaptureService = const NoopPpgCaptureService(),
}) {
  final Directory tempDir =
      Directory.systemTemp.createTempSync('periodiq_bridge_test_');
  final Directory dataDir = Directory('${tempDir.path}/data')
    ..createSync(recursive: true);
  final Directory snapshotsDir = Directory('${tempDir.path}/snapshots')
    ..createSync(recursive: true);
  final String legacyPath = '${tempDir.path}/legacy/app.db';

  final FixedAppStoragePaths storagePaths = FixedAppStoragePaths(
    AppStorageLocations(
      dataDirPath: dataDir.path,
      legacyV3DbPath: legacyPath,
      snapshotsDirPath: snapshotsDir.path,
    ),
  );
  final MemorySecureStore secureStore = MemorySecureStore();
  final _RecordingWindowController windowCtrl = _RecordingWindowController();
  final MemoryReminderService reminderService = MemoryReminderService(
    isSupported: true,
    permissionResult: reminderPermission,
  );
  final MemoryFileIoService fileIoService = MemoryFileIoService(
    supportsNativePicker: true,
    supportsNativeShare: true,
  );

  DateTime fakeNow = initialNow ?? DateTime(2026, 12, 11, 12, 0, 0);

  final ProviderContainer container = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(() => fakeNow),
      kdfIterationsProvider.overrideWithValue(1000),
      pbkdf2EngineProvider.overrideWithValue(const PureDartPbkdf2Engine()),
      appStoragePathsProvider.overrideWithValue(storagePaths),
      secureStoreProvider.overrideWithValue(secureStore),
      windowControllerProvider.overrideWithValue(windowCtrl),
      reminderServiceProvider.overrideWithValue(reminderService),
      fileIoServiceProvider.overrideWithValue(fileIoService),
      tiltSensorServiceProvider.overrideWithValue(const NoopTiltSensorService()),
      ppgCaptureServiceProvider.overrideWithValue(ppgCaptureService),
      appInfoProvider.overrideWithValue(FixedAppInfoProvider(versionName)),
    ],
  );
  final BridgeDispatcher dispatcher = BridgeDispatcher(container);

  return _Harness(
    tempDir: tempDir,
    storagePaths: storagePaths,
    secureStore: secureStore,
    windowController: windowCtrl,
    reminderService: reminderService,
    fileIoService: fileIoService,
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
  group('BridgeProtocol & DomainError mapping', () {
    test('maps all 16 DomainErrorCode values to unique wire codes', () {
      final Set<String> mappedCodes = <String>{};
      for (final DomainErrorCode code in DomainErrorCode.values) {
        final BridgeError err = BridgeError.fromDomainError(
          DomainError(
            code: code,
            message: 'sample-$code',
            field: 'sampleField',
          ),
        );
        expect(err.code, isNotEmpty);
        expect(err.message, 'sample-$code');
        expect(err.field, 'sampleField');
        mappedCodes.add(err.code);
      }
      expect(mappedCodes.length, equals(DomainErrorCode.values.length));
      expect(
        mappedCodes,
        containsAll(<String>[
          BridgeErrorCode.wrongPassphrase,
          BridgeErrorCode.invalidPassphrase,
          BridgeErrorCode.riskAckRequired,
          BridgeErrorCode.vaultLocked,
          BridgeErrorCode.vaultAlreadyInitialized,
          BridgeErrorCode.journalReadonly,
          BridgeErrorCode.dailyWindow,
          BridgeErrorCode.notPeriodDay,
          BridgeErrorCode.invalidDaily,
          BridgeErrorCode.importTooLarge,
          BridgeErrorCode.emptyImport,
          BridgeErrorCode.invalidImport,
          BridgeErrorCode.dataAnomaly,
          BridgeErrorCode.validationError,
          BridgeErrorCode.corruptionRecovered,
          BridgeErrorCode.legacyMigrationFailed,
        ]),
      );
    });

    test('dispatchJson handles malformed JSON and invalid envelopes cleanly',
        () async {
      final _Harness h = _createHarness();
      addTearDown(h.dispose);

      const String secret = 'SECRET_BAD_JSON_PASSPHRASE_881';
      final String badJsonRaw = await h.dispatcher
          .dispatchJson('{"id":"r1","method":"vault.unlock","pass":"$secret"');
      final Map<String, Object?> badJson =
          jsonDecode(badJsonRaw) as Map<String, Object?>;
      expect(badJson['ok'], isFalse);
      expect(
        (badJson['error']! as Map<String, Object?>)['code'],
        BridgeErrorCode.badRequest,
      );
      expect(badJsonRaw.contains(secret), isFalse);

      final String nonMapRaw = await h.dispatcher.dispatchJson('["not-object"]');
      final Map<String, Object?> nonMap =
          jsonDecode(nonMapRaw) as Map<String, Object?>;
      expect(nonMap['ok'], isFalse);
      expect(
        (nonMap['error']! as Map<String, Object?>)['code'],
        BridgeErrorCode.badRequest,
      );

      final String badParamsRaw = await h.dispatcher
          .dispatchJson('{"id":"r2","method":"vault.status","params":[1,2]}');
      final Map<String, Object?> badParams =
          jsonDecode(badParamsRaw) as Map<String, Object?>;
      expect(badParams['id'], 'r2');
      expect(badParams['ok'], isFalse);
      expect(
        (badParams['error']! as Map<String, Object?>)['code'],
        BridgeErrorCode.badRequest,
      );
    });
  });

  group('Fail-Closed locked-state whitelist & user patches 1-3', () {
    const List<String> nonWhitelistedMethods = <String>[
      'vault.getProfile',
      'vault.updateProfile',
      'vault.changePassphrase',
      'vault.enableNoPassphrase',
      'vault.disableNoPassphrase',
      'vault.wipeAll',
      'vault.ackCorruptionNotice',
      'cycles.list',
      'cycles.add',
      'cycles.update',
      'cycles.delete',
      'cycles.applyBoundary',
      'daily.list',
      'daily.get',
      'daily.upsert',
      'daily.delete',
      'journal.list',
      'journal.get',
      'journal.save',
      'analysis.snapshot',
      'analysis.trace',
      'backup.exportJson',
      'backup.exportCsv',
      'backup.importJson',
      'backup.importCsv',
      'backup.listSnapshots',
      'backup.saveExportFile',
      'backup.shareExportFile',
      'backup.pickBackupFile',
      'prefs.getDevice',
      'prefs.setDevice',
      'unknown.method',
      'cycles.nonExistent',
      'admin.dumpSecrets',
    ];

    test('blocks every non-whitelisted and unknown method BEFORE routing when uninitialized or locked',
        () async {
      final _Harness h = _createHarness();
      addTearDown(h.dispose);

      // 1. Uninitialized state
      for (final String method in nonWhitelistedMethods) {
        final BridgeResponse res = await h.call(method);
        expect(res.ok, isFalse, reason: '$method must fail when uninitialized');
        expect(
          res.error?.code,
          BridgeErrorCode.unauthorized,
          reason: '$method must return UNAUTHORIZED (not METHOD_NOT_FOUND)',
        );
      }

      // 2. Setup, then lock -> locked state
      await h.setupAndUnlock();
      final BridgeResponse lockRes = await h.call('vault.lock');
      expect(lockRes.ok, isTrue);

      for (final String method in nonWhitelistedMethods) {
        final BridgeResponse res = await h.call(method);
        expect(res.ok, isFalse, reason: '$method must fail when locked');
        expect(
          res.error?.code,
          BridgeErrorCode.unauthorized,
          reason: '$method must return UNAUTHORIZED when locked',
        );
      }

      // 3. Status while locked never leaks nickname or pendingCorruptionNotice
      final BridgeResponse statusLocked = await h.call('vault.status');
      expect(statusLocked.ok, isTrue);
      final Map<String, Object?> statusMap =
          statusLocked.result! as Map<String, Object?>;
      expect(statusMap['vaultState'], 'locked');
      expect(statusMap.containsKey('nickname'), isFalse);
      expect(statusMap.containsKey('pendingCorruptionNotice'), isFalse);

      // 4. Unknown method returns METHOD_NOT_FOUND only AFTER unlocking
      final BridgeResponse unlockRes = await h.call(
        'vault.unlock',
        <String, Object?>{'passphrase': 'correct-horse-battery'},
      );
      expect(unlockRes.ok, isTrue);

      final BridgeResponse unknownUnlocked = await h.call('unknown.method');
      expect(unknownUnlocked.ok, isFalse);
      expect(unknownUnlocked.error?.code, BridgeErrorCode.methodNotFound);
    });

    test('Patch #1: prefs.setSystemLocales & vault.bootstrap(systemLocales) preserve OS locale chain pre-unlock',
        () async {
      final _Harness h = _createHarness();
      addTearDown(h.dispose);

      // vault.bootstrap with systemLocales
      final BridgeResponse bootRes = await h.call(
        'vault.bootstrap',
        <String, Object?>{
          'systemLocales': <String>['zh-TW', 'en-US'],
        },
      );
      expect(bootRes.ok, isTrue);
      expect(h.windowController.lastTrayLocale, 'zh-CN');

      final BridgeResponse ui1 = await h.call('prefs.getUi');
      expect(ui1.ok, isTrue);
      expect((ui1.result! as Map<String, Object?>)['resolvedLocale'], 'zh-CN');

      // prefs.setSystemLocales in locked state updates follow-system resolution
      final BridgeResponse sysEs = await h.call(
        'prefs.setSystemLocales',
        <String, Object?>{
          'locales': <String>['es-MX', 'en'],
        },
      );
      expect(sysEs.ok, isTrue);
      expect(
        (sysEs.result! as Map<String, Object?>)['resolvedLocale'],
        'es',
      );
      expect(h.windowController.lastTrayLocale, 'es');
      expect(h.reminderService.lastLocale, 'es');

      // Unsupported locale falls back to 'en'
      final BridgeResponse sysFr = await h.call(
        'prefs.setSystemLocales',
        <String, Object?>{
          'locales': <String>['fr-FR'],
        },
      );
      expect(sysFr.ok, isTrue);
      expect(
        (sysFr.result! as Map<String, Object?>)['resolvedLocale'],
        'en',
      );
    });

    test('Patch #2: vault.lock is in whitelist and idempotent without duplicate vault:locked events',
        () async {
      final _Harness h = _createHarness();
      addTearDown(h.dispose);

      final List<BridgeEvent> lockedEvents = <BridgeEvent>[];
      final StreamSubscription<BridgeEvent> sub = h.dispatcher.events
          .where((BridgeEvent e) => e.event == 'vault:locked')
          .listen(lockedEvents.add);
      addTearDown(sub.cancel);

      // Uninitialized vault.lock -> idempotent success, no event
      final BridgeResponse lockUninit = await h.call('vault.lock');
      expect(lockUninit.ok, isTrue);
      expect(
        lockUninit.result,
        equals(<String, Object?>{'locked': true, 'alreadyLocked': true}),
      );
      await pumpEventQueue();
      expect(lockedEvents, isEmpty);

      // Setup + unlock, then manual lock -> emits exactly 1 manual event
      await h.setupAndUnlock();
      final BridgeResponse lockFirst = await h.call('vault.lock');
      expect(lockFirst.ok, isTrue);
      expect(
        lockFirst.result,
        equals(<String, Object?>{'locked': true, 'alreadyLocked': false}),
      );
      await pumpEventQueue();
      expect(lockedEvents.length, 1);
      expect(lockedEvents.single.payload['reason'], 'manual');

      // Second vault.lock while already locked -> idempotent, NO duplicate event
      final BridgeResponse lockSecond = await h.call('vault.lock');
      expect(lockSecond.ok, isTrue);
      expect(
        lockSecond.result,
        equals(<String, Object?>{'locked': true, 'alreadyLocked': true}),
      );
      await pumpEventQueue();
      expect(lockedEvents.length, 1);
    });

    test('Patch #3a: vault.bootstrap syncs pre-unlock devicePrefs.windowCloseAction to WindowController',
        () async {
      final _Harness h = _createHarness();
      addTearDown(h.dispose);

      final JsonDevicePrefsRepository repo =
          JsonDevicePrefsRepository(storagePaths: h.storagePaths);
      await repo.save(
        const DevicePrefs(
          tiltParallaxEnabled: false,
          windowCloseAction: WindowCloseAction.tray,
        ),
      );

      final BridgeResponse bootRes = await h.call('vault.bootstrap');
      expect(bootRes.ok, isTrue);
      expect(h.container.read(vaultSessionProvider).isUnlocked, isFalse);
      expect(
        h.windowController.lastCloseAction,
        WindowCloseAction.tray,
      );
      expect(
        h.container.read(devicePrefsProvider).windowCloseAction,
        WindowCloseAction.tray,
      );
    });

    test('Patch #3b: zero plaintext echo of passphrase or journal note in ANY BridgeError',
        () async {
      final _Harness h = _createHarness();
      addTearDown(h.dispose);

      const String secretPass = 'S3cr3t!Passphrase#XYZ_991';
      const String shortSecret = 's'; // invalid (<6 chars)
      const String secretJournal = 'PRIVATE_JOURNAL_SECRET_TEXT_442';

      await h.call('vault.bootstrap');

      // 1. vault.setup with invalid single-char repeated passphrase
      final BridgeResponse setupShort = await h.call(
        'vault.setup',
        <String, Object?>{
          'nickname': 'Luna',
          'passphrase': shortSecret * 6,
        },
      );
      expect(setupShort.ok, isFalse);
      expect(setupShort.error?.code, BridgeErrorCode.invalidPassphrase);
      expect(
        setupShort.toJsonString().contains(shortSecret * 6),
        isFalse,
      );

      // Valid setup
      final BridgeResponse setupOk = await h.call(
        'vault.setup',
        <String, Object?>{
          'nickname': 'Luna',
          'passphrase': 'valid-passphrase-1',
        },
      );
      expect(setupOk.ok, isTrue);

      // 2. vault.changePassphrase wrong currentPassphrase
      final BridgeResponse changeWrong = await h.call(
        'vault.changePassphrase',
        <String, Object?>{
          'currentPassphrase': secretPass,
          'newPassphrase': 'another-valid-pass-2',
        },
      );
      expect(changeWrong.ok, isFalse);
      expect(changeWrong.error?.code, BridgeErrorCode.wrongPassphrase);
      expect(changeWrong.toJsonString().contains(secretPass), isFalse);

      // 3. vault.enableNoPassphrase wrong passphrase
      final BridgeResponse nopassWrong = await h.call(
        'vault.enableNoPassphrase',
        <String, Object?>{
          'currentPassphrase': secretPass,
          'riskAck': <String, Object?>{
            'understoodLocalDiskExposure': true,
            'acknowledgedPhrase':
                NoPassphraseRiskAck.enConfirmationPhrase,
          },
        },
      );
      expect(nopassWrong.ok, isFalse);
      expect(nopassWrong.error?.code, BridgeErrorCode.wrongPassphrase);
      expect(nopassWrong.toJsonString().contains(secretPass), isFalse);

      // 4. vault.wipeAll wrong passphrase
      final BridgeResponse wipeWrong = await h.call(
        'vault.wipeAll',
        <String, Object?>{'currentPassphrase': secretPass},
      );
      expect(wipeWrong.ok, isFalse);
      expect(wipeWrong.error?.code, BridgeErrorCode.wrongPassphrase);
      expect(wipeWrong.toJsonString().contains(secretPass), isFalse);

      // 5. journal.save > 1,000 code points & non-today rejection never echo note
      final String oversizedJournal =
          '$secretJournal${'a' * (1001 - secretJournal.length)}';
      final BridgeResponse journalOver = await h.call(
        'journal.save',
        <String, Object?>{
          'recordDate': '2026-12-11',
          'note': oversizedJournal,
        },
      );
      expect(journalOver.ok, isFalse);
      expect(journalOver.error?.code, BridgeErrorCode.validationError);
      expect(journalOver.toJsonString().contains(secretJournal), isFalse);

      final BridgeResponse journalPast = await h.call(
        'journal.save',
        <String, Object?>{
          'recordDate': '2026-12-10',
          'note': secretJournal,
        },
      );
      expect(journalPast.ok, isFalse);
      expect(journalPast.error?.code, BridgeErrorCode.journalReadonly);
      expect(journalPast.toJsonString().contains(secretJournal), isFalse);

      // 6. vault.unlock wrong passphrase never echoes secretPass
      await h.call('vault.lock');
      final BridgeResponse unlockWrong = await h.call(
        'vault.unlock',
        <String, Object?>{'passphrase': secretPass},
      );
      expect(unlockWrong.ok, isFalse);
      expect(unlockWrong.error?.code, BridgeErrorCode.wrongPassphrase);
      expect(unlockWrong.toJsonString().contains(secretPass), isFalse);
    });
  });

  group('4-path vault:locked broadcast + RAM & DEK scrub', () {
    test('manual lock, 300s timeout, trayHidden/trayLock, wipeAll, and emergencyWipe scrub RAM + DEK and broadcast vault:locked',
        () async {
      final _Harness h = _createHarness();
      addTearDown(h.dispose);

      final List<BridgeEvent> events = <BridgeEvent>[];
      final StreamSubscription<BridgeEvent> sub =
          h.dispatcher.events.listen(events.add);
      addTearDown(sub.cancel);

      await h.setupAndUnlock();
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-11-10',
        'periodEnd': '2026-11-14',
      });
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-12-09',
        'periodEnd': null,
      });
      await h.call('journal.save', <String, Object?>{
        'recordDate': '2026-12-11',
        'note': 'Sensitive RAM entry',
      });

      final repo = h.container.read(sqliteVaultRepositoryProvider);
      expect(h.container.read(cycleDataProvider).loaded, isTrue);
      expect(h.container.read(cycleDataProvider).cyclesAsc, isNotEmpty);
      expect(repo.hasActiveDekInMemory, isTrue);

      // Path 1: 300s onAppPaused / onAppResumed timeout
      events.clear();
      await h.call('vault.onAppPaused');
      h.setNow(h.getNow().add(const Duration(seconds: 299)));
      final BridgeResponse underTimeout = await h.call('vault.onAppResumed');
      expect(
        (underTimeout.result! as Map<String, Object?>)['locked'],
        isFalse,
      );
      expect(repo.hasActiveDekInMemory, isTrue);

      await h.call('vault.onAppPaused');
      h.setNow(h.getNow().add(const Duration(seconds: 300)));
      final BridgeResponse atTimeout = await h.call('vault.onAppResumed');
      expect((atTimeout.result! as Map<String, Object?>)['locked'], isTrue);
      expect(
        (atTimeout.result! as Map<String, Object?>)['lockedByAutoTimeout'],
        isTrue,
      );
      expect(h.container.read(cycleDataProvider).loaded, isFalse);
      expect(h.container.read(cycleDataProvider).cyclesAsc, isEmpty);
      expect(h.container.read(cycleDataProvider).journalsByDate, isEmpty);
      expect(repo.hasActiveDekInMemory, isFalse);
      await pumpEventQueue();
      expect(
        events.where((BridgeEvent e) => e.event == 'vault:locked').single.payload['reason'],
        'auto_timeout',
      );

      // Path 2: Windows trayHiddenChanges (300s)
      events.clear();
      await h.call('vault.unlock', <String, Object?>{
        'passphrase': 'correct-horse-battery',
      });
      expect(h.container.read(cycleDataProvider).loaded, isTrue);
      expect(repo.hasActiveDekInMemory, isTrue);

      h.windowController.emitTrayHidden(true);
      await pumpEventQueue();
      h.setNow(h.getNow().add(const Duration(seconds: 301)));
      h.windowController.emitTrayHidden(false);
      await pumpEventQueue();

      expect(h.container.read(vaultSessionProvider).isUnlocked, isFalse);
      expect(h.container.read(cycleDataProvider).loaded, isFalse);
      expect(repo.hasActiveDekInMemory, isFalse);
      expect(
        events.where((BridgeEvent e) => e.event == 'vault:locked').single.payload['reason'],
        'auto_timeout',
      );

      // Path 3: Windows trayLockRequests
      events.clear();
      await h.call('vault.unlock', <String, Object?>{
        'passphrase': 'correct-horse-battery',
      });
      expect(repo.hasActiveDekInMemory, isTrue);

      h.windowController.emitTrayLock();
      await pumpEventQueue();

      expect(h.container.read(vaultSessionProvider).isUnlocked, isFalse);
      expect(h.container.read(cycleDataProvider).loaded, isFalse);
      expect(repo.hasActiveDekInMemory, isFalse);
      expect(
        events.where((BridgeEvent e) => e.event == 'vault:locked').single.payload['reason'],
        'tray',
      );

      // Path 4a: vault.wipeAll
      events.clear();
      await h.call('vault.unlock', <String, Object?>{
        'passphrase': 'correct-horse-battery',
      });
      final BridgeResponse wipeRes = await h.call('vault.wipeAll', <String, Object?>{
        'currentPassphrase': 'correct-horse-battery',
      });
      expect(wipeRes.ok, isTrue);
      expect(h.container.read(vaultSessionProvider).vaultState, VaultState.uninitialized);
      expect(h.container.read(cycleDataProvider).loaded, isFalse);
      expect(repo.hasActiveDekInMemory, isFalse);
      await pumpEventQueue();
      expect(
        events.where((BridgeEvent e) => e.event == 'vault:locked').single.payload['reason'],
        'wipe',
      );

      // Path 4b: vault.emergencyWipe (locked state, 5-step confirmation)
      await h.call('vault.setup', <String, Object?>{
        'nickname': 'Luna',
        'passphrase': 'correct-horse-battery',
      });
      await h.call('vault.lock');
      await pumpEventQueue();
      events.clear();

      final BridgeResponse badEmergency = await h.call(
        'vault.emergencyWipe',
        <String, Object?>{
          'confirm': true,
          'confirmSteps': 4,
          'confirmationToken': 'WIPE VAULT',
        },
      );
      expect(badEmergency.ok, isFalse);
      expect(badEmergency.error?.code, BridgeErrorCode.validationError);

      final BridgeResponse missingToken = await h.call(
        'vault.emergencyWipe',
        <String, Object?>{'confirm': true, 'confirmSteps': 5},
      );
      expect(missingToken.ok, isFalse);
      expect(missingToken.error?.code, BridgeErrorCode.validationError);

      final BridgeResponse goodEmergency = await h.call(
        'vault.emergencyWipe',
        <String, Object?>{
          'confirm': true,
          'confirmSteps': 5,
          'confirmationToken': 'WIPE VAULT',
        },
      );
      expect(goodEmergency.ok, isTrue);
      expect(h.container.read(vaultSessionProvider).vaultState, VaultState.uninitialized);
      await pumpEventQueue();
      expect(
        events.where((BridgeEvent e) => e.event == 'vault:locked').single.payload['reason'],
        'wipe',
      );
    });
  });

  group('All 9 namespaces end-to-end RPC coverage', () {
    test('cycles.*, daily.*, journal.*, analysis.*, vault.profile/passphrase/noPassphrase',
        () async {
      final _Harness h = _createHarness();
      addTearDown(h.dispose);

      await h.setupAndUnlock(nickname: 'Aria');

      // vault.getProfile & vault.updateProfile
      final BridgeResponse getProf = await h.call('vault.getProfile');
      expect(getProf.ok, isTrue);
      expect((getProf.result! as Map<String, Object?>)['nickname'], 'Aria');

      final BridgeResponse updProf = await h.call('vault.updateProfile', <String, Object?>{
        'nickname': 'Selene',
        'birthday': '1998-05-12',
        'weightKg': 52.5,
      });
      expect(updProf.ok, isTrue);
      final Map<String, Object?> profMap = updProf.result! as Map<String, Object?>;
      expect(profMap['nickname'], 'Selene');
      expect(profMap['birthday'], '1998-05-12');
      expect(profMap['weightKg'], 52.5);
      expect(
        ((await h.call('vault.status')).result! as Map<String, Object?>)['nickname'],
        'Selene',
      );

      // cycles.add, cycles.list (asc/desc), cycles.update, cycles.applyBoundary, cycles.delete
      final BridgeResponse add1 = await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-10-12',
        'periodEnd': '2026-10-16',
        'note': 'oct',
      });
      expect(add1.ok, isTrue);
      final int id1 =
          ((add1.result! as Map<String, Object?>)['cycle']! as Map<String, Object?>)['id']!
              as int;

      final BridgeResponse add2 = await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-11-10',
        'periodEnd': '2026-11-14',
      });
      expect(add2.ok, isTrue);

      final BridgeResponse boundaryStart = await h.call(
        'cycles.applyBoundary',
        <String, Object?>{'op': 'start', 'day': '2026-12-09'},
      );
      expect(boundaryStart.ok, isTrue);
      expect((boundaryStart.result! as Map<String, Object?>)['applied'], isTrue);
      expect((boundaryStart.result! as Map<String, Object?>)['kind'], 'create');

      final BridgeResponse boundaryExtend = await h.call(
        'cycles.applyBoundary',
        <String, Object?>{'op': 'end', 'day': '2026-12-11'},
      );
      expect(boundaryExtend.ok, isTrue);
      expect(
        (boundaryExtend.result! as Map<String, Object?>)['applied'],
        isTrue,
      );
      expect((boundaryExtend.result! as Map<String, Object?>)['kind'], 'extend');

      final BridgeResponse listDesc = await h.call(
        'cycles.list',
        <String, Object?>{'order': 'desc'},
      );
      expect(listDesc.ok, isTrue);
      final List<Object?> cyclesDesc =
          (listDesc.result! as Map<String, Object?>)['cycles']! as List<Object?>;
      expect(cyclesDesc.length, 3);
      expect(
        (cyclesDesc.first! as Map<String, Object?>)['periodStart'],
        '2026-12-09',
      );

      final BridgeResponse upd1 = await h.call('cycles.update', <String, Object?>{
        'id': id1,
        'periodStart': '2026-10-13',
        'periodEnd': '2026-10-17',
      });
      expect(upd1.ok, isTrue);
      // BRG-015: omitted `note` must preserve existing cycle note.
      expect(
        ((upd1.result! as Map<String, Object?>)['cycle']!
            as Map<String, Object?>)['note'],
        'oct',
      );

      // daily.upsert, daily.get, daily.list, daily.delete + gates
      final BridgeResponse badWindow = await h.call('daily.upsert', <String, Object?>{
        'recordDate': '2026-11-10',
        'painPresent': false,
        'flowLevel': 5,
        'moodLevel': 6,
      });
      expect(badWindow.ok, isFalse);
      expect(badWindow.error?.code, BridgeErrorCode.dailyWindow);

      final BridgeResponse upsertDaily = await h.call('daily.upsert', <String, Object?>{
        'recordDate': '2026-12-11',
        'painPresent': true,
        'painLevel': 4,
        'flowLevel': 6,
        'moodLevel': 7,
        'moodTags': <String>['calm', 'fatigue'],
      });
      expect(upsertDaily.ok, isTrue);

      final BridgeResponse getDaily = await h.call('daily.get', <String, Object?>{
        'recordDate': '2026-12-11',
      });
      expect(getDaily.ok, isTrue);
      expect(
        ((getDaily.result! as Map<String, Object?>)['record']!
            as Map<String, Object?>)['painLevel'],
        4,
      );

      final BridgeResponse listDaily = await h.call('daily.list', <String, Object?>{
        'from': '2026-12-01',
        'to': '2026-12-31',
      });
      expect(
        ((listDaily.result! as Map<String, Object?>)['records']! as List).length,
        1,
      );

      // journal.save (1000 Unicode code points via 4-byte emoji), journal.get, journal.list
      final String thousandEmoji = '\u{1F319}' * 1000;
      expect(thousandEmoji.length, 2000); // UTF-16 length > 1000, code points == 1000
      final BridgeResponse jSaveOk = await h.call('journal.save', <String, Object?>{
        'recordDate': '2026-12-11',
        'note': thousandEmoji,
      });
      expect(jSaveOk.ok, isTrue);
      expect(
        ((jSaveOk.result! as Map<String, Object?>)['journal']!
            as Map<String, Object?>)['codePointLength'],
        1000,
      );

      final BridgeResponse jOver = await h.call('journal.save', <String, Object?>{
        'recordDate': '2026-12-11',
        'note': '$thousandEmoji!',
      });
      expect(jOver.ok, isFalse);
      expect(jOver.error?.code, BridgeErrorCode.validationError);

      final BridgeResponse jGet = await h.call('journal.get', <String, Object?>{
        'recordDate': '2026-12-11',
      });
      expect(jGet.ok, isTrue);
      expect(
        ((jGet.result! as Map<String, Object?>)['journal']!
            as Map<String, Object?>)['note'],
        thousandEmoji,
      );

      final BridgeResponse jList = await h.call('journal.list');
      expect(
        ((jList.result! as Map<String, Object?>)['journals']! as List).length,
        1,
      );

      // analysis.snapshot & analysis.trace
      final BridgeResponse snap = await h.call(
        'analysis.snapshot',
        <String, Object?>{'locale': 'zh-CN'},
      );
      expect(snap.ok, isTrue);
      final Map<String, Object?> snapMap = snap.result! as Map<String, Object?>;
      expect(snapMap['locale'], 'zh-CN');
      expect(snapMap['currentFuturePrediction'], isNotNull);
      expect(snapMap['ovulationEstimate'], isNotNull);
      expect(snapMap['evaluationReport'], isNotNull);
      expect(snapMap['trace'], isNotNull);
      expect(snapMap['backtest'], isA<List<Object?>>());
      final List<Object?> backtestList = snapMap['backtest']! as List<Object?>;
      expect(backtestList, isNotEmpty);
      for (final Object? rawItem in backtestList) {
        final Map<String, Object?> item = rawItem! as Map<String, Object?>;
        expect(item['predictedDate'], isA<String>());
        expect(item['actualDate'], isA<String>());
        expect(item['signedErrorDays'], isA<int>());
        expect(item['source'], anyOf('persisted', 'replay'));
      }

      final BridgeResponse traceEs = await h.call(
        'analysis.trace',
        <String, Object?>{'locale': 'es'},
      );
      expect(traceEs.ok, isTrue);
      expect((traceEs.result! as Map<String, Object?>)['locale'], 'es');
      expect((traceEs.result! as Map<String, Object?>)['trace'], isNotNull);

      // daily.delete & cycles.delete
      final BridgeResponse delDaily = await h.call('daily.delete', <String, Object?>{
        'recordDate': '2026-12-11',
      });
      expect(delDaily.ok, isTrue);
      expect(
        ((await h.call('daily.get', <String, Object?>{'recordDate': '2026-12-11'})).result!
            as Map<String, Object?>)['record'],
        isNull,
      );

      final BridgeResponse delCycle = await h.call('cycles.delete', <String, Object?>{
        'id': id1,
      });
      expect(delCycle.ok, isTrue);

      // vault.changePassphrase, vault.enableNoPassphrase, hosted auto-unlock, disableNoPassphrase
      final BridgeResponse chPass = await h.call('vault.changePassphrase', <String, Object?>{
        'currentPassphrase': 'correct-horse-battery',
        'newPassphrase': 'new-secure-passphrase-2',
      });
      expect(chPass.ok, isTrue);

      final BridgeResponse riskFail = await h.call('vault.enableNoPassphrase', <String, Object?>{
        'currentPassphrase': 'new-secure-passphrase-2',
        'riskAck': <String, Object?>{'acknowledgedPhrase': 'wrong phrase'},
      });
      expect(riskFail.ok, isFalse);
      expect(riskFail.error?.code, BridgeErrorCode.riskAckRequired);

      final BridgeResponse riskOk = await h.call('vault.enableNoPassphrase', <String, Object?>{
        'currentPassphrase': 'new-secure-passphrase-2',
        'riskAck': <String, Object?>{
          'understoodLocalDiskExposure': true,
          'acknowledgedPhrase': NoPassphraseRiskAck.zhCnConfirmationPhrase,
        },
      });
      expect(riskOk.ok, isTrue);

      // BRG-006: manual lock in same process must NOT be overridden by bootstrap.
      await h.call('vault.lock');
      final BridgeResponse reBootSame = await h.call('vault.bootstrap');
      expect(reBootSame.ok, isTrue);
      expect(
        (reBootSame.result! as Map<String, Object?>)['vaultState'],
        'locked',
      );

      // Hosted DEK auto-unlock via bootstrap on a genuinely fresh container/dispatcher.
      final ProviderContainer freshContainer = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(h.getNow),
          kdfIterationsProvider.overrideWithValue(1000),
          pbkdf2EngineProvider.overrideWithValue(const PureDartPbkdf2Engine()),
          appStoragePathsProvider.overrideWithValue(h.storagePaths),
          secureStoreProvider.overrideWithValue(h.secureStore),
          windowControllerProvider.overrideWithValue(_RecordingWindowController()),
          reminderServiceProvider.overrideWithValue(MemoryReminderService()),
          fileIoServiceProvider.overrideWithValue(MemoryFileIoService()),
          tiltSensorServiceProvider
              .overrideWithValue(const NoopTiltSensorService()),
          appInfoProvider
              .overrideWithValue(const FixedAppInfoProvider('9.9.9-test')),
        ],
      );
      final BridgeDispatcher freshDispatcher = BridgeDispatcher(freshContainer);
      addTearDown(() async {
        await freshDispatcher.dispose();
        freshContainer.dispose();
      });
      final BridgeResponse bootHosted = await freshDispatcher.dispatch(
        const BridgeRequest(id: 'fresh-boot', method: 'vault.bootstrap'),
      );
      expect(bootHosted.ok, isTrue);
      expect(
        (bootHosted.result! as Map<String, Object?>)['vaultState'],
        'unlocked',
      );
      expect(
        (bootHosted.result! as Map<String, Object?>)['noPassphraseEnabled'],
        isTrue,
      );

      final BridgeResponse disableNopass = await freshDispatcher.dispatch(
        const BridgeRequest(
          id: 'fresh-disable',
          method: 'vault.disableNoPassphrase',
        ),
      );
      expect(disableNopass.ok, isTrue);
      expect(
        (disableNopass.result! as Map<String, Object?>)['noPassphraseEnabled'],
        isFalse,
      );
    });

    test('backup.*: export exclusion of journals, G1-G5 anomaly serialization + allowAnomalies, and rolling 15 AES-GCM snapshots',
        () async {
      final _Harness h = _createHarness();
      addTearDown(h.dispose);

      await h.setupAndUnlock();
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-11-10',
        'periodEnd': '2026-11-14',
      });
      const String secretJournal = 'SECRET_JOURNAL_NEVER_EXPORTED';
      await h.call('journal.save', <String, Object?>{
        'recordDate': '2026-12-11',
        'note': secretJournal,
      });

      final BridgeResponse expJson = await h.call('backup.exportJson');
      expect(expJson.ok, isTrue);
      final String exportedJsonText =
          (expJson.result! as Map<String, Object?>)['content']! as String;
      expect(exportedJsonText.contains(secretJournal), isFalse);

      final BridgeResponse expCsv = await h.call('backup.exportCsv');
      expect(expCsv.ok, isTrue);
      final String exportedCsvText =
          (expCsv.result! as Map<String, Object?>)['content']! as String;
      expect(exportedCsvText.contains(secretJournal), isFalse);

      // G1-G5 non-overlapping anomaly payload (SEAM2-007):
      // G4 gap (>90d), G1 (>90d & <7d), G3 (deviation), G5 (period_days = 15).
      final String anomalousJson = jsonEncode(<String, Object?>{
        'cycles': <Map<String, Object?>>[
          <String, Object?>{
            'period_start': '2025-01-01',
            'period_end': '2025-01-05',
          },
          <String, Object?>{
            'period_start': '2025-01-29',
            'period_end': '2025-02-02',
          },
          <String, Object?>{
            'period_start': '2025-02-26',
            'period_end': '2025-03-02',
          },
          <String, Object?>{
            // G4 gap (>90d), G1 (>90d), G3 (deviation), G5 (period_days = 15)
            'period_start': '2025-08-01',
            'period_end': '2025-08-15',
          },
          <String, Object?>{
            // Non-overlapping short cycle followed by <7d gap (G1)
            'period_start': '2025-09-01',
            'period_end': '2025-09-02',
          },
          <String, Object?>{
            // Non-overlapping G1 (<7d gap from 2025-09-01)
            'period_start': '2025-09-05',
            'period_end': '2025-09-06',
          },
        ],
        'predictions': <Object?>[],
      });

      final BridgeResponse blockedImport = await h.call(
        'backup.importJson',
        <String, Object?>{'rawJson': anomalousJson},
      );
      expect(blockedImport.ok, isFalse);
      expect(blockedImport.error?.code, BridgeErrorCode.dataAnomaly);
      final List<Object?> details =
          blockedImport.error!.details! as List<Object?>;
      expect(details, isNotEmpty);
      final Set<String> seenAnomalyCodes = details
          .cast<Map<String, Object?>>()
          .map((Map<String, Object?> m) => m['code']! as String)
          .toSet();
      expect(seenAnomalyCodes, containsAll(<String>['G1', 'G3', 'G4', 'G5']));

      // Future cycle date is hard-rejected as INVALID_IMPORT before anomaly gate.
      final BridgeResponse g2Blocked = await h.call(
        'backup.importJson',
        <String, Object?>{
          'rawJson': jsonEncode(<String, Object?>{
            'cycles': <Map<String, Object?>>[
              <String, Object?>{
                'period_start': '2026-12-20',
                'period_end': '2026-12-23',
              },
            ],
            'predictions': <Object?>[],
          }),
        },
      );
      expect(g2Blocked.ok, isFalse);
      expect(g2Blocked.error?.code, BridgeErrorCode.invalidImport);

      // allowAnomalies: true overrides anomaly gate
      final BridgeResponse allowedImport = await h.call(
        'backup.importJson',
        <String, Object?>{
          'rawJson': anomalousJson,
          'allowAnomalies': true,
        },
      );
      expect(allowedImport.ok, isTrue);
      expect(
        (allowedImport.result! as Map<String, Object?>)['cyclesCount'],
        6,
      );

      // CSV import (with G5 anomaly blocked then allowed)
      const String csvWithG5 =
          'period_start,period_end,cycle_length,period_days\n'
          '2026-11-01,2026-11-15,,15\n';
      final BridgeResponse csvBlocked = await h.call(
        'backup.importCsv',
        <String, Object?>{'rawCsv': csvWithG5},
      );
      expect(csvBlocked.ok, isFalse);
      expect(csvBlocked.error?.code, BridgeErrorCode.dataAnomaly);

      final BridgeResponse csvAllowed = await h.call(
        'backup.importCsv',
        <String, Object?>{'rawCsv': csvWithG5, 'allowAnomalies': true},
      );
      expect(csvAllowed.ok, isTrue);

      // Rolling 15 AES-GCM snapshots (run 15 more imports -> total 17 imports, capped at 15)
      for (int i = 0; i < 15; i++) {
        h.setNow(h.getNow().add(const Duration(seconds: 2)));
        final BridgeResponse imp = await h.call(
          'backup.importJson',
          <String, Object?>{'rawJson': exportedJsonText},
        );
        expect(imp.ok, isTrue);
      }

      final BridgeResponse snapListRes = await h.call('backup.listSnapshots');
      expect(snapListRes.ok, isTrue);
      final List<Object?> snapshots =
          (snapListRes.result! as Map<String, Object?>)['snapshots']!
              as List<Object?>;
      expect(snapshots.length, 15);

      // Verify snapshot files on disk are AES-GCM ciphertext (not plaintext JSON)
      final Directory snapDir = Directory(h.storagePaths.locations.snapshotsDirPath);
      final List<File> snapFiles =
          snapDir.listSync().whereType<File>().toList();
      expect(snapFiles.length, 15);
      final Uint8List rawSnapBytes = snapFiles.first.readAsBytesSync();
      expect(() => jsonDecode(utf8.decode(rawSnapBytes)), throwsFormatException);

      // Native FileIo bridges (saveExportFile, shareExportFile, pickBackupFile)
      final BridgeResponse saveFile = await h.call(
        'backup.saveExportFile',
        <String, Object?>{
          'suggestedFileName': 'periodiq_backup.json',
          'format': 'json',
        },
      );
      expect(saveFile.ok, isTrue);
      expect((saveFile.result! as Map<String, Object?>)['status'], 'ok');
      expect(h.fileIoService.savedExports.length, 1);

      final BridgeResponse shareFile = await h.call(
        'backup.shareExportFile',
        <String, Object?>{
          'suggestedFileName': 'periodiq_backup.csv',
          'format': 'csv',
        },
      );
      expect(shareFile.ok, isTrue);
      expect((shareFile.result! as Map<String, Object?>)['status'], 'ok');
      expect(h.fileIoService.sharedExports.length, 1);

      h.fileIoService.nextPickResult = FilePickResult.ok(
        PickedBackupFile(
          fileName: 'picked.json',
          sizeBytes: utf8.encode(exportedJsonText).length,
          bytes: Uint8List.fromList(utf8.encode(exportedJsonText)),
        ),
      );
      final BridgeResponse pickFile = await h.call(
        'backup.pickBackupFile',
        <String, Object?>{'format': 'json'},
      );
      expect(pickFile.ok, isTrue);
      expect(
        (pickFile.result! as Map<String, Object?>)['fileName'],
        'picked.json',
      );
      expect(
        (pickFile.result! as Map<String, Object?>)['content'],
        exportedJsonText,
      );
    });

    test('prefs.*, window.*, app.info: M4 native toggles & Android permission rollback',
        () async {
      // Part A: Granted permission + M4 native controls
      final _Harness h = _createHarness(versionName: '9.9.9-test');
      addTearDown(h.dispose);

      final List<BridgeEvent> events = <BridgeEvent>[];
      final StreamSubscription<BridgeEvent> sub =
          h.dispatcher.events.listen(events.add);
      addTearDown(sub.cancel);

      // app.info (dynamic version, strips +buildMetadata while preserving prerelease)
      final BridgeResponse info = await h.call('app.info');
      expect(info.ok, isTrue);
      final Map<String, Object?> infoMap = info.result! as Map<String, Object?>;
      expect(infoMap['versionName'], '9.9.9-test');
      expect(infoMap['supportsCustomChrome'], isTrue);
      expect(infoMap['supportsTray'], isTrue);
      expect(infoMap['supportsNativePicker'], isTrue);
      expect(infoMap['supportsNativeShare'], isTrue);
      expect(infoMap['supportsReminders'], isTrue);
      expect(infoMap['supportsTiltSensor'], isFalse);

      // Build metadata stripping (+41 -> stripped, prerelease -rc.1+41 -> -rc.1)
      final _Harness hBuild = _createHarness(versionName: '9.9.9+41');
      addTearDown(hBuild.dispose);
      final BridgeResponse infoBuild = await hBuild.call('app.info');
      expect(infoBuild.ok, isTrue);
      expect((infoBuild.result! as Map<String, Object?>)['versionName'], '9.9.9');

      final _Harness hPreBuild = _createHarness(versionName: '9.9.9-rc.1+41');
      addTearDown(hPreBuild.dispose);
      final BridgeResponse infoPreBuild = await hPreBuild.call('app.info');
      expect(infoPreBuild.ok, isTrue);
      expect(
        (infoPreBuild.result! as Map<String, Object?>)['versionName'],
        '9.9.9-rc.1',
      );

      // window.* & window:maximizedChanged stream
      expect((await h.call('window.minimize')).ok, isTrue);
      expect((await h.call('window.startDragging')).ok, isTrue);
      expect((await h.call('window.close')).ok, isTrue);
      final BridgeResponse maxRes = await h.call('window.toggleMaximize');
      expect((maxRes.result! as Map<String, Object?>)['isMaximized'], isTrue);
      expect(
        ((await h.call('window.isMaximized')).result!
            as Map<String, Object?>)['isMaximized'],
        isTrue,
      );
      expect(
        (await h.call('window.setDarkAppearance', <String, Object?>{'isDark': false}))
            .ok,
        isTrue,
      );
      expect(h.windowController.lastDarkAppearance, isFalse);

      h.windowController.emitMaximized(false);
      await pumpEventQueue();
      expect(
        events
            .where((BridgeEvent e) => e.event == 'window:maximizedChanged')
            .single
            .payload['isMaximized'],
        isFalse,
      );

      // prefs.setUi pre-unlock
      final BridgeResponse setUi = await h.call('prefs.setUi', <String, Object?>{
        'themeId': 'astral_day',
        'localeCode': 'es',
      });
      expect(setUi.ok, isTrue);
      expect(
        (setUi.result! as Map<String, Object?>)['resolvedLocale'],
        'es',
      );
      expect(h.windowController.lastTrayLocale, 'es');
      expect(h.reminderService.lastLocale, 'es');

      // Setup & unlock to access prefs.getDevice / prefs.setDevice
      await h.setupAndUnlock();
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-11-15',
        'periodEnd': '2026-11-19',
      });

      final BridgeResponse setDev = await h.call('prefs.setDevice', <String, Object?>{
        'tiltParallaxEnabled': false,
        'windowCloseAction': 'tray',
        'reminders': <String, Object?>{
          'enabled': true,
          'advanceEnabled': true,
          'advanceDays': 3,
          'onDayEnabled': true,
          'overdueEnabled': true,
          'dailyFillEnabled': true,
          'cycleNotifyHour': 8,
          'dailyFillHour': 20,
        },
      });
      expect(setDev.ok, isTrue);
      final Map<String, Object?> devMap = setDev.result! as Map<String, Object?>;
      expect(devMap['tiltParallaxEnabled'], isFalse);
      expect(devMap['windowCloseAction'], 'tray');
      expect(devMap['reminderPermissionGranted'], isTrue);
      final Map<String, Object?> remMap =
          devMap['reminders']! as Map<String, Object?>;
      expect(remMap['enabled'], isTrue);
      expect(remMap['advanceDays'], 3);
      expect(remMap['cycleNotifyHour'], 8);
      expect(remMap['dailyFillHour'], 20);
      expect(h.windowController.lastCloseAction, WindowCloseAction.tray);
      expect(h.reminderService.syncCount, greaterThanOrEqualTo(1));

      final BridgeResponse getDev = await h.call('prefs.getDevice');
      expect(getDev.ok, isTrue);
      expect(
        (getDev.result! as Map<String, Object?>)['windowCloseAction'],
        'tray',
      );

      // Part B: Permission denied auto-rollback
      final _Harness hDenied = _createHarness(
        reminderPermission: ReminderPermissionStatus.denied,
      );
      addTearDown(hDenied.dispose);
      await hDenied.setupAndUnlock();

      final BridgeResponse deniedRes =
          await hDenied.call('prefs.setDevice', <String, Object?>{
        'reminders': <String, Object?>{'enabled': true},
      });
      expect(deniedRes.ok, isTrue);
      final Map<String, Object?> deniedMap =
          deniedRes.result! as Map<String, Object?>;
      expect(deniedMap['reminderPermissionGranted'], isFalse);
      expect(
        (deniedMap['reminders']! as Map<String, Object?>)['enabled'],
        isFalse,
      );
    });

    test('v3 legacy app.db migration: legacyCandidates, wrong passphrase, migrateLegacy, and skipLegacyMigration',
        () async {
      // Case A: Full migration
      final _Harness h = _createHarness();
      addTearDown(h.dispose);

      final File legacyFile = File(h.storagePaths.locations.legacyV3DbPath);
      legacyFile.parent.createSync(recursive: true);
      final Database db = sqlite3.open(legacyFile.path);
      _createLegacyV3Schema(db);

      const String legacyPass = 'legacy-secret-123';
      const String wrongLegacyPass = 'WRONG_LEGACY_SECRET_456';
      final LegacyV3PasswordVerifier verifier = LegacyV3PasswordVerifier(
        pbkdf2Engine: const PureDartPbkdf2Engine(),
      );
      final String hash = await verifier.hashForTesting(
        passphrase: legacyPass,
        iterations: 1000,
      );

      db.execute(
        'INSERT INTO users (id, username, password_hash, nickname) '
        'VALUES (1, ?, ?, ?);',
        <Object?>['v3user', hash, 'V3Luna'],
      );
      db.execute(
        'INSERT INTO cycles (user_id, period_start, period_end, cycle_length, period_days) '
        'VALUES (1, ?, ?, ?, ?);',
        <Object?>['2026-11-10', '2026-11-14', 28, 5],
      );
      db.execute(
        'INSERT INTO daily_journal (user_id, record_date, note) '
        'VALUES (1, ?, ?);',
        <Object?>['2026-12-10', 'migrated v3 journal'],
      );
      db.close();

      final BridgeResponse boot = await h.call('vault.bootstrap');
      expect(boot.ok, isTrue);
      final Map<String, Object?> bootMap = boot.result! as Map<String, Object?>;
      expect(bootMap['vaultState'], 'legacyMigrationRequired');
      final List<Object?> candidates =
          bootMap['legacyCandidates']! as List<Object?>;
      expect(candidates.length, 1);
      expect(
        (candidates.single! as Map<String, Object?>)['nickname'],
        'V3Luna',
      );

      final BridgeResponse listCand = await h.call('vault.legacyCandidates');
      expect(listCand.ok, isTrue);
      expect(
        ((listCand.result! as Map<String, Object?>)['candidates']! as List)
            .length,
        1,
      );

      // Wrong passphrase rejected without echo
      final BridgeResponse badMig = await h.call(
        'vault.migrateLegacy',
        <String, Object?>{
          'userId': 1,
          'passphrase': wrongLegacyPass,
          'cleanupPolicy': 'wipeAfterVerified',
        },
      );
      expect(badMig.ok, isFalse);
      expect(badMig.error?.code, BridgeErrorCode.wrongPassphrase);
      expect(badMig.toJsonString().contains(wrongLegacyPass), isFalse);

      // Valid migration unlocks and wipes legacy app.db
      final BridgeResponse goodMig = await h.call(
        'vault.migrateLegacy',
        <String, Object?>{
          'userId': 1,
          'passphrase': legacyPass,
          'cleanupPolicy': 'wipeAfterVerified',
        },
      );
      expect(goodMig.ok, isTrue);
      final Map<String, Object?> migMap =
          goodMig.result! as Map<String, Object?>;
      final Map<String, Object?> report =
          migMap['report']! as Map<String, Object?>;
      expect(report['migratedNickname'], 'V3Luna');
      expect(report['cyclesCount'], 1);
      expect(report['journalsCount'], 1);
      expect(report['legacyWiped'], isTrue);
      expect(legacyFile.existsSync(), isFalse);
      expect(
        (migMap['status']! as Map<String, Object?>)['vaultState'],
        'unlocked',
      );

      // Case B: skipLegacyMigration transitions to uninitialized setup
      final _Harness hSkip = _createHarness();
      addTearDown(hSkip.dispose);
      final File legacySkipFile =
          File(hSkip.storagePaths.locations.legacyV3DbPath);
      legacySkipFile.parent.createSync(recursive: true);
      final Database skipDb = sqlite3.open(legacySkipFile.path);
      _createLegacyV3Schema(skipDb);
      skipDb.execute(
        'INSERT INTO users (id, username, password_hash, nickname) '
        'VALUES (1, ?, ?, ?);',
        <Object?>['v3skip', hash, 'SkipUser'],
      );
      skipDb.close();

      final BridgeResponse bootSkip = await hSkip.call('vault.bootstrap');
      expect(
        (bootSkip.result! as Map<String, Object?>)['vaultState'],
        'legacyMigrationRequired',
      );

      final BridgeResponse skipped =
          await hSkip.call('vault.skipLegacyMigration');
      expect(skipped.ok, isTrue);
      expect(
        (skipped.result! as Map<String, Object?>)['vaultState'],
        'uninitialized',
      );
      expect(legacySkipFile.existsSync(), isTrue);
    });
  });

  group('PPG live waveform & luma viewfinder bridge events', () {
    test(
        'emits wave, redMean, lumaFrame/lumaSize on ppg:sample, clears wave when !fingerDetected, throttles luma when good, and scrubs RAM on ppg.stop/vault.lock',
        () async {
      final FakePpgCaptureService fakePpg = FakePpgCaptureService(
        isAvailable: true,
        hardwareAvailable: true,
        permissionResult: PpgPermissionStatus.granted,
      );
      final _Harness h = _createHarness(ppgCaptureService: fakePpg);
      addTearDown(h.dispose);

      final List<BridgeEvent> events = <BridgeEvent>[];
      final StreamSubscription<BridgeEvent> sub =
          h.dispatcher.events.listen(events.add);
      addTearDown(sub.cancel);

      await h.setupAndUnlock();
      final BridgeResponse startRes = await h.call('ppg.start', <String, Object?>{
        'durationSec': 15,
      });
      expect(startRes.ok, isTrue);
      expect((startRes.result! as Map<String, Object?>)['started'], isTrue);

      // First sample (< 4 samples): wave is empty, luma forwarded immediately (!good).
      fakePpg.emit(const PpgRawSample(
        timestampMs: 1000,
        redMean: 180.0,
        saturatedRatio: 0.0,
        elapsedMs: 0,
        lumaFrame: 'LUMA0',
        lumaSize: 32,
      ));
      await pumpEventQueue();
      final Map<String, Object?> p0 =
          events.where((e) => e.event == 'ppg:sample').last.payload;
      expect(p0['redMean'], 180.0);
      expect(p0['fingerDetected'], isTrue);
      expect(p0['wave'], isEmpty);
      expect(p0['lumaFrame'], 'LUMA0');
      expect(p0['lumaSize'], 32);

      // Emit enough samples (>= 4) with finger detected at ~90ms cadence -> non-empty detrended wave in [-1, 1].
      for (int i = 1; i <= 6; i++) {
        final int tMs = i * 30;
        fakePpg.emit(PpgRawSample(
          timestampMs: 1000 + tMs,
          redMean: 180.0 + 4.0 * math.sin(i * 0.6),
          saturatedRatio: 0.0,
          elapsedMs: tMs,
          lumaFrame: i == 3 ? 'LUMA90' : null,
          lumaSize: i == 3 ? 32 : 0,
        ));
      }
      await pumpEventQueue();
      final List<BridgeEvent> sampleEvents =
          events.where((e) => e.event == 'ppg:sample').toList();
      expect(sampleEvents.length, greaterThanOrEqualTo(2));
      final Map<String, Object?> pWave = sampleEvents.last.payload;
      expect(pWave['redMean'], isA<double>());
      final List<double> wave = (pWave['wave']! as List<Object?>).cast<double>();
      expect(wave, isNotEmpty);
      expect(wave.length, lessThanOrEqualTo(48));
      for (final double v in wave) {
        expect(v, inInclusiveRange(-1.0, 1.0));
      }
      expect(sampleEvents[1].payload['lumaFrame'], 'LUMA90');
      expect(sampleEvents[1].payload['lumaSize'], 32);

      // Finger removed (!fingerDetected) -> wave must be empty [], luma forwarded immediately.
      fakePpg.emit(const PpgRawSample(
        timestampMs: 1300,
        redMean: 30.0,
        saturatedRatio: 0.0,
        elapsedMs: 300,
        lumaFrame: 'LUMA_NO_FINGER',
        lumaSize: 32,
      ));
      await pumpEventQueue();
      final Map<String, Object?> pNoFinger =
          events.where((e) => e.event == 'ppg:sample').last.payload;
      expect(pNoFinger['fingerDetected'], isFalse);
      expect(pNoFinger['redMean'], 30.0);
      expect(pNoFinger['wave'], isEmpty);
      expect(pNoFinger['lumaFrame'], 'LUMA_NO_FINGER');

      // Stop via ppg.stop -> scrubs RAM; restart and verify clean 170+ sample good-SQI luma throttle (>=300ms).
      await h.call('ppg.stop');
      await pumpEventQueue();
      events.clear();

      await h.call('ppg.start', <String, Object?>{'durationSec': 20});
      const double fs = 30.0;
      const double freqHz = 68.0 / 60.0;
      for (int i = 0; i < 190; i++) {
        final int elapsed = (i * 1000 / fs).round();
        final bool hasLuma = i % 3 == 0;
        fakePpg.emit(PpgRawSample(
          timestampMs: 5000 + elapsed,
          redMean: 185.0 + 4.0 * math.sin(2.0 * math.pi * freqHz * (i / fs)),
          saturatedRatio: 0.0,
          elapsedMs: elapsed,
          lumaFrame: hasLuma ? 'FRAME_$elapsed' : null,
          lumaSize: hasLuma ? 32 : 0,
        ));
      }
      await pumpEventQueue();

      final List<BridgeEvent> goodLumaSamples = events
          .where((e) =>
              e.event == 'ppg:sample' &&
              e.payload['sqiState'] == 'good' &&
              e.payload.containsKey('lumaFrame'))
          .toList();
      expect(goodLumaSamples.length, greaterThanOrEqualTo(2));
      for (int i = 1; i < goodLumaSamples.length; i++) {
        final int prevMs = goodLumaSamples[i - 1].payload['elapsedMs']! as int;
        final int curMs = goodLumaSamples[i].payload['elapsedMs']! as int;
        expect(curMs - prevMs, greaterThanOrEqualTo(300));
      }

      // Lock mid-stream scrubs RAM cleanly and emits vault:locked without ppg:result.
      events.clear();
      await h.call('vault.lock');
      await pumpEventQueue();
      expect(events.any((e) => e.event == 'vault:locked'), isTrue);
      expect(events.any((e) => e.event == 'ppg:result'), isFalse);
    });

    test(
        'two-stage aligning -> measuring skips 4s pre-alignment shock, emits stage/liveBpm/aeLocked, accepts clean 68 BPM signal, and scrubs on lock',
        () async {
      final FakePpgCaptureService fakePpg = FakePpgCaptureService(
        isAvailable: true,
        hardwareAvailable: true,
        permissionResult: PpgPermissionStatus.granted,
      );
      final _Harness h = _createHarness(ppgCaptureService: fakePpg);
      addTearDown(h.dispose);

      final List<BridgeEvent> events = <BridgeEvent>[];
      final StreamSubscription<BridgeEvent> sub =
          h.dispatcher.events.listen(events.add);
      addTearDown(sub.cancel);

      await h.setupAndUnlock();
      final BridgeResponse startRes = await h.call('ppg.start', <String, Object?>{
        'durationSec': 15,
      });
      expect(startRes.ok, isTrue);
      expect(fakePpg.lastMaxDurationSec, 35);

      const double fs = 30.0;
      const double freqHz = 68.0 / 60.0;

      // First 4 seconds (0..4000ms): violent finger-positioning step shocks & open room.
      for (int i = 0; i < 120; i++) {
        final int elapsed = (i * 1000 / fs).round();
        final bool covering = i >= 90; // still settling EV during 3..4s
        fakePpg.emit(PpgRawSample(
          timestampMs: 10000 + elapsed,
          redMean: covering ? 255.0 : 42.0,
          greenMean: covering ? 240.0 : 40.0,
          blueMean: covering ? 190.0 : 38.0,
          saturatedRatio: covering ? 0.96 : 0.0,
          fingerCovered: covering,
          aeLocked: false,
          elapsedMs: elapsed,
          lumaFrame: i % 3 == 0 ? 'ALIGN_$elapsed' : null,
          lumaSize: i % 3 == 0 ? 64 : 0,
        ));
      }
      await pumpEventQueue();

      final List<BridgeEvent> aligningEvents =
          events.where((e) => e.event == 'ppg:sample').toList();
      expect(aligningEvents, isNotEmpty);
      for (final BridgeEvent ev in aligningEvents) {
        expect(ev.payload['stage'], 'aligning');
        expect(ev.payload['elapsedMs'], 0);
        expect(ev.payload['progress'], 0.0);
        expect(ev.payload['liveBpm'], isNull);
        expect(ev.payload['aeLocked'], isFalse);
      }
      expect(
        aligningEvents.any((e) => e.payload['fingerDetected'] == true),
        isTrue,
      );
      expect(
        aligningEvents.any((e) => e.payload['lumaSize'] == 64),
        isTrue,
      );
      expect(events.any((e) => e.event == 'ppg:result'), isFalse);

      // Next 16 seconds (4000..20000ms): finger covered & AE locked, clean 68 BPM signal.
      for (int i = 120; i <= 600; i++) {
        final int elapsed = (i * 1000 / fs).round();
        final double t = i / fs;
        fakePpg.emit(PpgRawSample(
          timestampMs: 10000 + elapsed,
          redMean: 184.0 + 3.8 * math.sin(2.0 * math.pi * freqHz * t),
          greenMean: 122.0 + 2.2 * math.sin(2.0 * math.pi * freqHz * t),
          blueMean: 68.0,
          saturatedRatio: 0.0,
          fingerCovered: true,
          aeLocked: true,
          elapsedMs: elapsed,
        ));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final List<BridgeEvent> measuringEvents = events
          .where((e) =>
              e.event == 'ppg:sample' && e.payload['stage'] == 'measuring')
          .toList();
      expect(measuringEvents, isNotEmpty);
      expect(
        measuringEvents.any((e) =>
            e.payload['aeLocked'] == true &&
            e.payload['liveBpm'] is double &&
            ((e.payload['liveBpm']! as double) - 68.0).abs() < 2.5),
        isTrue,
      );

      final List<BridgeEvent> results =
          events.where((e) => e.event == 'ppg:result').toList();
      expect(results, hasLength(1));
      expect(results.single.payload['accepted'], isTrue);
      final double bpm = results.single.payload['bpm']! as double;
      expect((bpm - 68.0).abs(), lessThan(1.5));

      // Verify lock during measuring clears buffers & emits no ppg:result.
      events.clear();
      await h.call('ppg.start', <String, Object?>{'durationSec': 18});
      for (int i = 0; i < 60; i++) {
        final int elapsed = (i * 1000 / fs).round();
        fakePpg.emit(PpgRawSample(
          timestampMs: 40000 + elapsed,
          redMean: 185.0 + 3.5 * math.sin(i * 0.25),
          greenMean: 120.0 + 2.0 * math.sin(i * 0.25),
          blueMean: 65.0,
          saturatedRatio: 0.0,
          fingerCovered: true,
          aeLocked: true,
          elapsedMs: elapsed,
        ));
      }
      await pumpEventQueue();
      await h.call('vault.lock');
      await pumpEventQueue();
      expect(events.any((e) => e.event == 'vault:locked'), isTrue);
      expect(events.any((e) => e.event == 'ppg:result'), isFalse);
    });
  });
}
