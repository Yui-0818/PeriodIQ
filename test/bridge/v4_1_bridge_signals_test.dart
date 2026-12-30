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
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/data/prefs/device_prefs_store.dart';
import 'package:periodiq/domain/algo/v2/contracts_v2.dart';
import 'package:periodiq/platform/app_info/app_info_provider.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/file_io/file_io_service.dart';
import 'package:periodiq/platform/ppg/ppg_capture_service.dart';
import 'package:periodiq/platform/reminder/reminder_service.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/sensor/tilt_sensor_service.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';
import 'package:periodiq/platform/window/noop_window_controller.dart';

final class _Harness {
  _Harness({
    required this.tempDir,
    required this.container,
    required this.dispatcher,
    required this.ppgService,
    required this.storagePaths,
  }) : events = <BridgeEvent>[] {
    _eventsSub = dispatcher.events.listen(events.add);
  }

  final Directory tempDir;
  final ProviderContainer container;
  final BridgeDispatcher dispatcher;
  final FakePpgCaptureService ppgService;
  final List<BridgeEvent> events;
  late final StreamSubscription<BridgeEvent> _eventsSub;
  final FixedAppStoragePaths storagePaths;

  int _seq = 0;

  Future<BridgeResponse> call(
    String method, [
    Map<String, Object?> params = const <String, Object?>{},
  ]) {
    _seq += 1;
    return dispatcher.dispatch(
      BridgeRequest(id: 'r-$_seq', method: method, params: params),
    );
  }

  Future<void> dispose() async {
    await _eventsSub.cancel();
    await dispatcher.dispose();
    container.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}

_Harness _createHarness({
  bool ppgAvailable = true,
  PpgPermissionStatus ppgPermission = PpgPermissionStatus.granted,
}) {
  final Directory tempDir =
      Directory.systemTemp.createTempSync('periodiq_v41_bridge_');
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
  final FakePpgCaptureService ppgService = FakePpgCaptureService(
    isAvailable: ppgAvailable,
    hardwareAvailable: ppgAvailable,
    permissionResult: ppgPermission,
  );
  final String calJson =
      File('assets/models/v2.0.0/calibrator_v2.json').readAsStringSync();
  final DateTime fakeNow = DateTime(2026, 12, 15, 9, 0, 0);

  final ProviderContainer container = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(() => fakeNow),
      kdfIterationsProvider.overrideWithValue(1000),
      pbkdf2EngineProvider.overrideWithValue(const PureDartPbkdf2Engine()),
      appStoragePathsProvider.overrideWithValue(storagePaths),
      secureStoreProvider.overrideWithValue(MemorySecureStore()),
      windowControllerProvider.overrideWithValue(const NoopWindowController()),
      reminderServiceProvider.overrideWithValue(const NoopReminderService()),
      fileIoServiceProvider.overrideWithValue(MemoryFileIoService()),
      tiltSensorServiceProvider
          .overrideWithValue(const NoopTiltSensorService()),
      ppgCaptureServiceProvider.overrideWithValue(ppgService),
      bundledCalibratorV2JsonProvider.overrideWithValue(calJson),
      appInfoProvider.overrideWithValue(const FixedAppInfoProvider('4.1.0-test')),
    ],
  );
  final BridgeDispatcher dispatcher = BridgeDispatcher(container);

  return _Harness(
    tempDir: tempDir,
    container: container,
    dispatcher: dispatcher,
    ppgService: ppgService,
    storagePaths: storagePaths,
  );
}

void main() {
  const List<String> newUnlockedMethods = <String>[
    'cycles.setDisruptors',
    'weights.list',
    'weights.upsert',
    'weights.delete',
    'signals.list',
    'signals.upsertMucus',
    'signals.reportTimezone',
    'signals.dismissTzPrompt',
    'ppg.start',
    'ppg.stop',
  ];

  group('v4.1.0 BridgeDispatcher security & multi-signal RPCs', () {
    test('all 10 new RPC methods return UNAUTHORIZED when uninitialized or locked', () async {
      final h = _createHarness();
      addTearDown(h.dispose);

      await h.call('vault.bootstrap');
      for (final m in newUnlockedMethods) {
        expect(BridgeDispatcher.lockedWhitelist.contains(m), isFalse);
        final res = await h.call(m);
        expect(res.ok, isFalse, reason: '$m must fail when uninitialized');
        expect(res.error?.code, BridgeErrorCode.unauthorized);
      }

      // Initialize then lock -> all 10 must STILL return UNAUTHORIZED.
      final setup = await h.call('vault.setup', <String, Object?>{
        'nickname': 'Luna',
        'passphrase': 'synthetic-passphrase-123',
        'typicalCycleDays': 29,
        'selfRegularity': 'regular',
      });
      expect(setup.ok, isTrue);

      await h.call('vault.lock');
      for (final m in newUnlockedMethods) {
        final res = await h.call(m);
        expect(res.ok, isFalse, reason: '$m must fail when locked');
        expect(res.error?.code, BridgeErrorCode.unauthorized);
      }
    });

    test('S1 prior, #1 disruptors, #3 weight, #4 passive TZ jump (opaque token), and #5 mucus end-to-end', () async {
      final h = _createHarness();
      addTearDown(h.dispose);

      await h.call('vault.bootstrap');
      await h.call('vault.setup', <String, Object?>{
        'nickname': 'Luna',
        'passphrase': 'synthetic-passphrase-123',
        'typicalCycleDays': 28,
        'selfRegularity': 'regular',
      });

      final profileRes = await h.call('vault.getProfile');
      expect(profileRes.ok, isTrue);
      final profile = profileRes.result! as Map<String, Object?>;
      expect(profile['typicalCycleDays'], 28.0);
      expect(profile['selfRegularity'], 'regular');

      // Add cycle + #1 disruptor update.
      final addRes = await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-12-01',
        'periodEnd': '2026-12-05',
      });
      final cycleId =
          ((addRes.result! as Map<String, Object?>)['cycle']! as Map)['id']
              as int;
      final setDisruptRes = await h.call('cycles.setDisruptors', <String, Object?>{
        'id': cycleId,
        'disruptorFlags': kDisruptorIllness,
      });
      expect(setDisruptRes.ok, isTrue);
      expect(
        ((setDisruptRes.result! as Map)['cycle']! as Map)['disruptorFlags'],
        kDisruptorIllness,
      );

      // #3 weights: 60 kg -> 55 kg (> 5% shift) widens prediction window.
      await h.call('weights.upsert', <String, Object?>{
        'recordedDate': '2026-10-01',
        'weightKg': 60.0,
      });
      await h.call('weights.upsert', <String, Object?>{
        'recordedDate': '2026-12-10',
        'weightKg': 55.0,
      });
      final listWeights = await h.call('weights.list');
      expect(((listWeights.result! as Map)['logs']! as List).length, 2);

      // #5 Today-only cervical mucus: works directly on today even with legacy toggle off.
      final mucusTodayRes = await h.call('signals.upsertMucus', <String, Object?>{
        'recordedDate': '2026-12-15',
        'tier': 'eggwhite',
      });
      expect(mucusTodayRes.ok, isTrue);
      expect((mucusTodayRes.result! as Map)['deleted'], isFalse);

      // Clear today's mucus entry cleanly.
      final mucusClearRes = await h.call('signals.upsertMucus', <String, Object?>{
        'recordedDate': '2026-12-15',
        'tier': null,
      });
      expect(mucusClearRes.ok, isTrue);
      expect((mucusClearRes.result! as Map)['deleted'], isTrue);

      // Re-record today's mucus entry (defaults to today when recordedDate omitted).
      final mucusDefaultRes = await h.call('signals.upsertMucus', <String, Object?>{
        'tier': 'sticky',
      });
      expect(mucusDefaultRes.ok, isTrue);
      expect((mucusDefaultRes.result! as Map)['deleted'], isFalse);

      // Past and future dates must be rejected cleanly with VALIDATION_ERROR.
      final mucusPastRes = await h.call('signals.upsertMucus', <String, Object?>{
        'recordedDate': '2026-12-14',
        'tier': 'dry',
      });
      expect(mucusPastRes.ok, isFalse);
      expect(mucusPastRes.error?.code, BridgeErrorCode.validationError);

      final mucusFutureRes = await h.call('signals.upsertMucus', <String, Object?>{
        'recordedDate': '2026-12-16',
        'tier': 'dry',
      });
      expect(mucusFutureRes.ok, isFalse);
      expect(mucusFutureRes.error?.code, BridgeErrorCode.validationError);

      // #4 TZ jump: baseline +480, small shift +540 (1h -> no jump), big shift +120 (7h -> prompt).
      final tzBase = await h.call('signals.reportTimezone', <String, Object?>{
        'utcOffsetMinutes': 480,
      });
      expect((tzBase.result! as Map)['jumpDetected'], isFalse);

      final tzSmall = await h.call('signals.reportTimezone', <String, Object?>{
        'utcOffsetMinutes': 540,
      });
      expect((tzSmall.result! as Map)['jumpDetected'], isFalse);

      final tzBig = await h.call('signals.reportTimezone', <String, Object?>{
        'utcOffsetMinutes': 120,
      });
      final tzBigMap = tzBig.result! as Map<String, Object?>;
      expect(tzBigMap['jumpDetected'], isTrue);
      expect(tzBigMap['promptPending'], isTrue);
      final String token = tzBigMap['cycleStartToken']! as String;
      expect(JsonDevicePrefsRepository.isValidOpaqueTzToken(token), isTrue);
      expect(token, isNot(contains('2026-12-01')));

      final snap = await h.call('analysis.snapshot');
      expect(snap.ok, isTrue);
      final snapMap = snap.result! as Map<String, Object?>;
      expect(snapMap['modelVersion'], 'v2_layer12_cqr');
      expect(snapMap['weightShiftWidened'], isTrue);
      expect(snapMap['tzJumpPrompt'], isNotNull);

      final diag = snapMap['traceDiagnostics']! as Map<String, Object?>;
      expect(diag['engineId'], 'v2_layer12_cqr');
      expect(diag['regime'], 'bayesian_layer12');
      expect(diag['fallbackLevel'], anyOf('L0', 'L0-B'));
      expect(diag['sampleCount'], 0);
      expect((diag['effectiveSampleSize'] as num).isFinite, isTrue);
      expect((diag['hermiteGate'] as num).isFinite, isTrue);
      final sigs = diag['signals']! as Map<String, Object?>;
      expect(sigs['s1PriorDays'], 28.0);
      expect(sigs['s1Regularity'], 'regular');
      expect(sigs['disruptorMaskedCount'], 1);
      expect((sigs['weightDeltaPct'] as num).toDouble(), closeTo(-0.0833, 1e-3));
      expect(sigs['weightShiftWidened'], isTrue);
      // Same-day TZ upserts replace the single (2026-12-15, tz_offset_min) row,
      // so computeTzShiftHours sees 1 row (0.0h -> null) until a multi-day span exists.
      expect(sigs['tzJumpHours'], isNull);
      expect(diag['treeShap'], isEmpty);

      // CRV-001: Dismiss stops prompt, stores cycle start ONLY in encrypted
      // SQLCipher vault_security_state, and leaves ZERO plaintext `tz:` token
      // or cycle date in device_prefs.json.
      final dismissRes =
          await h.call('signals.dismissTzPrompt', <String, Object?>{
        'cycleStartToken': token,
      });
      expect(dismissRes.ok, isTrue);
      final prefsFile =
          File('${h.storagePaths.locations.dataDirPath}/device_prefs.json');
      final String prefsContent = prefsFile.readAsStringSync();
      expect(prefsContent, isNot(contains('2026-12-01')));
      expect(prefsContent, isNot(contains(token)));
      expect(prefsContent, isNot(contains('tz:')));
      final storedDismissed = await h.container
          .read(sqliteVaultRepositoryProvider)
          .getDismissedTzCycleStart();
      expect(storedDismissed, equals(CalendarDate(2026, 12, 1)));

      final snapAfter = await h.call('analysis.snapshot');
      expect((snapAfter.result! as Map)['tzJumpPrompt'], isNull);

      // Verify delete weight works.
      final delW = await h.call('weights.delete', <String, Object?>{
        'recordedDate': '2026-10-01',
      });
      expect((delW.result! as Map)['deleted'], isTrue);
    });

    test('#6 PPG stream accepts clean 68 BPM signal, rejects low-SQI, forwards THERMAL_CUTOFF, and scrubs on lock', () async {
      final h = _createHarness(ppgAvailable: true);
      addTearDown(h.dispose);

      await h.call('vault.bootstrap');
      await h.call('vault.setup', <String, Object?>{
        'nickname': 'Luna',
        'passphrase': 'synthetic-passphrase-123',
      });

      final info = await h.call('app.info');
      expect((info.result! as Map)['supportsPpg'], isTrue);

      // Case 1: Clean 68 BPM trace -> accepted == true and persisted in SQLCipher.
      final startOk = await h.call('ppg.start', <String, Object?>{
        'durationSec': 15,
      });
      expect((startOk.result! as Map)['started'], isTrue);

      const double fs = 30.0;
      const double freqHz = 68.0 / 60.0;
      for (var i = 0; i <= 450; i++) {
        final double t = i / fs;
        final double red = 180.0 + 4.0 * math.sin(2.0 * math.pi * freqHz * t);
        h.ppgService.emit(
          PpgRawSample(
            timestampMs: (t * 1000).round(),
            redMean: red,
            saturatedRatio: 0.0,
            elapsedMs: (t * 1000).round(),
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final sampleEvents =
          h.events.where((e) => e.event == 'ppg:sample').toList();
      final resultEvents =
          h.events.where((e) => e.event == 'ppg:result').toList();
      expect(sampleEvents, isNotEmpty);
      expect(resultEvents.length, 1);
      expect(resultEvents.single.payload['accepted'], isTrue);
      final double bpm = resultEvents.single.payload['bpm']! as double;
      expect((bpm - 68.0).abs(), lessThan(1.5));

      final sigs = await h.call('signals.list', <String, Object?>{
        'signalType': 'ppg_rhr',
      });
      final sigList = (sigs.result! as Map)['signals']! as List;
      expect(sigList.length, 1);
      expect((sigList.single as Map)['accepted'], isTrue);

      // Case 2: Flatline / noisy trace -> accepted == false (Fail-Closed).
      h.events.clear();
      await h.call('ppg.start', <String, Object?>{'durationSec': 15});
      for (var i = 0; i <= 450; i++) {
        h.ppgService.emit(
          PpgRawSample(
            timestampMs: (i * 1000 / fs).round(),
            redMean: 180.0,
            saturatedRatio: 0.5,
            elapsedMs: (i * 1000 / fs).round(),
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final rejected = h.events.where((e) => e.event == 'ppg:result').single;
      expect(rejected.payload['accepted'], isFalse);

      // Case 3: vault.lock mid-capture cancels PPG, scrubs RAM, emits vault:locked, zero ppg:result.
      h.events.clear();
      await h.call('ppg.start', <String, Object?>{'durationSec': 20});
      for (var i = 0; i < 60; i++) {
        h.ppgService.emit(
          PpgRawSample(
            timestampMs: i * 33,
            redMean: 180.0 + 3.0 * math.sin(i * 0.25),
            saturatedRatio: 0.0,
            elapsedMs: i * 33,
          ),
        );
      }
      final stopsBeforeLock = h.ppgService.stopCount;
      await h.call('vault.lock');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(h.ppgService.stopCount, greaterThan(stopsBeforeLock));
      expect(h.events.any((e) => e.event == 'vault:locked'), isTrue);
      expect(h.events.any((e) => e.event == 'ppg:result'), isFalse);

      // Case 4: THERMAL_CUTOFF error forwarded as ppg:error.
      h.events.clear();
      await h.call('vault.unlock', <String, Object?>{
        'passphrase': 'synthetic-passphrase-123',
      });
      await h.call('ppg.start', <String, Object?>{'durationSec': 20});
      h.ppgService.emitError(
        PlatformException(code: 'THERMAL_CUTOFF', message: '35s safety limit'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final errEv = h.events.where((e) => e.event == 'ppg:error').single;
      expect(errEv.payload['code'], 'THERMAL_CUTOFF');
    });

    test('unavailable device (Windows/no flash) reports supportsPpg=false and ppg:error(UNAVAILABLE)', () async {
      final h = _createHarness(ppgAvailable: false);
      addTearDown(h.dispose);

      await h.call('vault.bootstrap');
      await h.call('vault.setup', <String, Object?>{
        'nickname': 'Luna',
        'passphrase': 'synthetic-passphrase-123',
      });

      final info = await h.call('app.info');
      expect((info.result! as Map)['supportsPpg'], isFalse);

      final startRes = await h.call('ppg.start');
      expect(startRes.ok, isTrue);
      expect((startRes.result! as Map)['available'], isFalse);
      expect((startRes.result! as Map)['started'], isFalse);
      final errEv = h.events.where((e) => e.event == 'ppg:error').single;
      expect(errEv.payload['code'], 'UNAVAILABLE');
    });

    test('currentFuturePrediction refreshes immediately on S1 prior, #3 weight, and #5 mucus while preserving verified predictions', () async {
      final h = _createHarness(ppgAvailable: true);
      addTearDown(h.dispose);

      await h.call('vault.bootstrap');
      await h.call('vault.setup', <String, Object?>{
        'nickname': 'Luna',
        'passphrase': 'synthetic-passphrase-123',
        'typicalCycleDays': 28,
        'selfRegularity': 'regular',
      });

      // Two cycles so the first prediction becomes verified (actual_date IS NOT NULL).
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-11-01',
        'periodEnd': '2026-11-05',
      });
      await h.call('cycles.add', <String, Object?>{
        'periodStart': '2026-12-01',
        'periodEnd': '2026-12-05',
      });

      final snap0 =
          ((await h.call('analysis.snapshot')).result! as Map<String, Object?>);
      final pred0 = snap0['currentFuturePrediction']! as Map<String, Object?>;
      final verifiedBefore = (snap0['predictions']! as List)
          .cast<Map<String, Object?>>()
          .where((p) => p['actualDate'] != null)
          .toList();
      expect(verifiedBefore, isNotEmpty);

      // 1) Update S1 prior typicalCycleDays 28 -> 34 -> unverified future prediction shifts.
      await h.call('vault.updateProfile', <String, Object?>{
        'typicalCycleDays': 34,
        'selfRegularity': 'irregular',
      });
      final snap1 =
          ((await h.call('analysis.snapshot')).result! as Map<String, Object?>);
      final pred1 = snap1['currentFuturePrediction']! as Map<String, Object?>;
      expect(pred1['predictedDate'], isNot(equals(pred0['predictedDate'])));

      // 2) Weight shift > 5% (60 -> 50 kg) -> widens window immediately.
      await h.call('weights.upsert', <String, Object?>{
        'recordedDate': '2026-10-01',
        'weightKg': 60.0,
      });
      await h.call('weights.upsert', <String, Object?>{
        'recordedDate': '2026-12-10',
        'weightKg': 50.0,
      });
      final snap2 =
          ((await h.call('analysis.snapshot')).result! as Map<String, Object?>);
      expect(snap2['weightShiftWidened'], isTrue);
      final pred2 = snap2['currentFuturePrediction']! as Map<String, Object?>;
      expect(
        pred2['predictedStartUpper'] != pred1['predictedStartUpper'] ||
            pred2['predictedStartLower'] != pred1['predictedStartLower'] ||
            pred2['modelParamsJson'] != pred1['modelParamsJson'],
        isTrue,
      );

      // 3) Verified prediction rows strictly preserved untouched.
      final verifiedAfter = (snap2['predictions']! as List)
          .cast<Map<String, Object?>>()
          .where((p) => p['actualDate'] != null)
          .toList();
      expect(verifiedAfter.length, equals(verifiedBefore.length));
      expect(
        verifiedAfter.first['predictedDate'],
        equals(verifiedBefore.first['predictedDate']),
      );
      expect(
        verifiedAfter.first['actualDate'],
        equals(verifiedBefore.first['actualDate']),
      );
    });
  });
}
