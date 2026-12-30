// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/app/kernel_providers.dart';
import 'package:periodiq/bridge/bridge_dispatcher.dart';
import 'package:periodiq/bridge/bridge_protocol.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_model_state.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_v2_engine.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';
import 'package:periodiq/domain/algo/v2/contracts_v2.dart';
import 'package:periodiq/domain/algo/v2/periodiq_v2_engine.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/cycle_signal.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/entities/weight_log.dart';
import 'package:periodiq/platform/app_info/app_info_provider.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/file_io/file_io_service.dart';
import 'package:periodiq/platform/ppg/ppg_capture_service.dart';
import 'package:periodiq/platform/reminder/reminder_service.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/sensor/tilt_sensor_service.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';
import 'package:periodiq/platform/window/noop_window_controller.dart';

void _assertAllNumbersFinite(Object? node, {String path = 'root'}) {
  if (node is num) {
    expect(node.isFinite, isTrue, reason: 'Non-finite number at $path: $node');
    return;
  }
  if (node is Map<Object?, Object?>) {
    for (final entry in node.entries) {
      _assertAllNumbersFinite(entry.value, path: '$path.${entry.key}');
    }
    return;
  }
  if (node is List<Object?>) {
    for (var i = 0; i < node.length; i++) {
      _assertAllNumbersFinite(node[i], path: '$path[$i]');
    }
  }
}

List<Cycle> _buildSyntheticCycleHistory({
  required CalendarDate endDate,
  required List<int> lengths,
  List<int>? disruptorMasks,
}) {
  final List<CalendarDate> starts = <CalendarDate>[endDate];
  for (var i = lengths.length - 1; i >= 0; i--) {
    starts.add(starts.last.minusDays(lengths[i]));
  }
  final List<CalendarDate> ascStarts = starts.reversed.toList(growable: false);
  final List<Cycle> out = <Cycle>[];
  for (var i = 0; i < ascStarts.length; i++) {
    final CalendarDate start = ascStarts[i];
    final int? len = i == 0 ? null : lengths[i - 1];
    final int flags =
        disruptorMasks != null && i < disruptorMasks.length
            ? disruptorMasks[i]
            : kDisruptorNone;
    out.add(
      Cycle(
        id: i + 1,
        periodStart: start,
        periodEnd: start.plusDays(4),
        periodDays: 5,
        cycleLength: len?.toDouble(),
        disruptorFlags: flags,
      ),
    );
  }
  return out;
}

final class _StressHarness {
  _StressHarness({
    required this.tempDir,
    required this.container,
    required this.dispatcher,
    required this.ppgService,
    required this.setNow,
  });

  final Directory tempDir;
  final ProviderContainer container;
  final BridgeDispatcher dispatcher;
  final FakePpgCaptureService ppgService;
  final void Function(DateTime) setNow;
  int _seq = 0;

  Future<BridgeResponse> call(
    String method, [
    Map<String, Object?> params = const <String, Object?>{},
  ]) {
    _seq += 1;
    return dispatcher.dispatch(
      BridgeRequest(id: 'stress-$_seq', method: method, params: params),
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

_StressHarness _createBridgeHarness() {
  final Directory tempDir =
      Directory.systemTemp.createTempSync('periodiq_v41_stress_');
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
    isAvailable: true,
    hardwareAvailable: true,
    permissionResult: PpgPermissionStatus.granted,
  );
  final String calJson =
      File('assets/models/v2.0.0/calibrator_v2.json').readAsStringSync();
  DateTime fakeNow = DateTime(2026, 12, 19, 9, 0, 0);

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
      appInfoProvider.overrideWithValue(const FixedAppInfoProvider('9.9.9+41')),
    ],
  );
  return _StressHarness(
    tempDir: tempDir,
    container: container,
    dispatcher: BridgeDispatcher(container),
    ppgService: ppgService,
    setNow: (DateTime next) => fakeNow = next,
  );
}

void main() {
  group('PeriodIQ v4.1.0 Synthetic Stress & Fault Probe Suite', () {
    test(
      '60-cycle regime matrix, <1KB state bound, zero NaN/Infinity, and p99 inference latency',
      () {
        final String calJson =
            File('assets/models/v2.0.0/calibrator_v2.json').readAsStringSync();
        final String manifestJson =
            File('assets/models/v2.0.0/manifest_v2.json').readAsStringSync();
        final weightsBytes =
            File('assets/models/v2.0.0/weights_v2.piqb').readAsBytesSync();
        final String calCbJson = File('assets/models/v2.0.0/calibrator_catboost_v2.json')
            .readAsStringSync();

        final PeriodiqV2Engine champion =
            PeriodiqV2Engine.fromCalibratorJson(calJson);
        final PeriodiqV2Engine matureMl = PeriodiqV2Engine.withMatureMlAssets(
          manifestJson: manifestJson,
          weightsBytes: weightsBytes,
          fallbackCalibrator: parseCalibratorV2Json(calCbJson),
        );

        final math.Random rng = math.Random(4241);
        final CalendarDate baseRef = CalendarDate(2026, 12, 20);

        // 100 weight logs over 90+ days + 200 multi-signals.
        final List<WeightLog> heavyWeights = <WeightLog>[
          for (var i = 0; i < 100; i++)
            WeightLog(
              recordedDate: baseRef.minusDays(99 - i),
              weightKg: 60.0 - 0.06 * i,
            ),
        ];
        final List<CycleSignal> heavySignals = <CycleSignal>[];
        for (var i = 0; i < 100; i++) {
          heavySignals.add(
            CycleSignal(
              recordedDate: baseRef.minusDays(199 - i * 2),
              signalType: CycleSignal.typeTzOffsetMin,
              valueNum: i < 95 ? 480.0 : -300.0,
              accepted: true,
            ),
          );
        }
        for (var i = 0; i < 50; i++) {
          heavySignals.add(
            CycleSignal(
              recordedDate: baseRef.minusDays(49 - i),
              signalType: CycleSignal.typeCervicalMucus,
              valueText: i == 34 ? 'eggwhite' : (i == 35 ? 'dry' : 'sticky'),
              accepted: true,
            ),
          );
        }
        for (var i = 0; i < 50; i++) {
          final bool good = i % 5 != 0;
          heavySignals.add(
            CycleSignal(
              recordedDate: baseRef.minusDays(49 - i),
              signalType: CycleSignal.typePpgRhr,
              valueNum: i >= 34 ? 66.0 : 61.0,
              sqi: good ? 0.91 : 0.42,
              accepted: good,
            ),
          );
        }

        final Map<String, List<int>> scenarios = <String, List<int>>{
          'regular_60': List<int>.generate(60, (i) => 28 + (i % 3 == 0 ? 1 : 0)),
          'pcos_45_85': List<int>.generate(60, (i) => 45 + (rng.nextInt(41))),
          'irregular_18_75': List<int>.generate(60, (i) => 18 + (rng.nextInt(58))),
          'skipped_log_56d': List<int>.generate(60, (i) => i == 40 ? 56 : 28),
          'cusum_shift_plus12': <int>[
            for (var i = 0; i < 42; i++) 28,
            for (var i = 0; i < 18; i++) 40,
          ],
          'cusum_shift_plus12_clean': <int>[
            for (var i = 0; i < 42; i++) 28,
            for (var i = 0; i < 18; i++) 40,
          ],
          'overdue_plus15': List<int>.filled(60, 28),
        };

        final List<int> allDisruptors = List<int>.generate(61, (i) {
          return switch (i % 7) {
            1 => kDisruptorIllness,
            2 => kDisruptorHormonal,
            3 => kDisruptorTravelJetlag,
            4 => kDisruptorHighStress,
            5 => kDisruptorMedication,
            6 => kDisruptorAllValidMask,
            _ => kDisruptorNone,
          };
        });

        final List<double> latenciesMs = <double>[];
        final Stopwatch sw = Stopwatch();

        for (final entry in scenarios.entries) {
          final bool isOverdue = entry.key == 'overdue_plus15';
          final bool isCleanCusum = entry.key == 'cusum_shift_plus12_clean';
          final CalendarDate lastStart =
              isOverdue ? baseRef.minusDays(42) : baseRef.minusDays(18);
          final List<Cycle> cycles = _buildSyntheticCycleHistory(
            endDate: lastStart,
            lengths: entry.value,
            disruptorMasks: isCleanCusum ? null : allDisruptors,
          );

          // Verify AdaptiveModelState JSON bound < 1 KB after 60 cycles.
          const AdaptiveV2Engine av2 = AdaptiveV2Engine();
          AdaptiveModelState st = AdaptiveModelState.initial(age: 29.0);
          for (var i = 0; i < cycles.length; i++) {
            final c = cycles[i];
            if (c.cycleLength != null) {
              // SEAM2-002: mask interval ending at start[i] by cycle[i-1] flags.
              final prevDisrupted = i > 0 && cycles[i - 1].disruptorFlags != 0;
              st = av2
                  .ingestCycle(
                    st,
                    c.cycleLength!,
                    isAnomalous: prevDisrupted,
                  )
                  .state;
            }
          }
          final int stateJsonBytes = utf8.encode(jsonEncode(st.toJsonMap())).length;
          expect(
            stateJsonBytes,
            lessThan(1024),
            reason: '${entry.key} AdaptiveModelState JSON $stateJsonBytes B >= 1024 B',
          );

          final PredictionContext ctx = PredictionContext(
            referenceDate: baseRef,
            profile: const VaultProfile(
              nickname: 'Luna',
              typicalCycleDays: 29.0,
              selfRegularity: 'moderate',
            ),
            cycles: cycles,
            weightLogs: heavyWeights,
            cycleSignals: heavySignals,
          );

          for (var rep = 0; rep < 10; rep++) {
            sw
              ..reset()
              ..start();
            final PredictionResult? res = champion.predict(ctx);
            sw.stop();
            latenciesMs.add(sw.elapsedMicroseconds / 1000.0);

            expect(res, isNotNull, reason: '${entry.key} returned null');
            final diag = res!.metadata['trace_diagnostics'] as Map<String, Object?>?;
            expect(diag, isNotNull, reason: '${entry.key} missing traceDiagnostics');
            _assertAllNumbersFinite(diag, path: entry.key);

            if (entry.key == 'cusum_shift_plus12' && rep == 0) {
              final cp = diag!['changepoint']! as Map<String, Object?>;
              expect(
                cp['state'],
                isIn(const <String>['stable', 'monitoring', 'soft_reset']),
              );
              expect(cp['resetCount'], isA<int>());
            }
            if (entry.key == 'cusum_shift_plus12_clean' && rep == 0) {
              final cp = diag!['changepoint']! as Map<String, Object?>;
              expect(
                cp['resetCount']! as int,
                greaterThanOrEqualTo(1),
                reason:
                    'Undisrupted +12d sustained shift MUST trigger Hawkins CUSUM reset',
              );
            }
            if (entry.key == 'overdue_plus15' && rep == 0) {
              final skip = diag!['skipTrack']! as Map<String, Object?>;
              expect((skip['pSkipped']! as num).toDouble(), greaterThan(0.05));
            }
          }

          // Also probe mature ML + TreeSHAP zero-NaN guarantee.
          final PredictionResult? mlRes = matureMl.predict(ctx);
          expect(mlRes, isNotNull);
          final mlDiag = mlRes!.metadata['trace_diagnostics'] as Map<String, Object?>?;
          expect(mlDiag, isNotNull);
          _assertAllNumbersFinite(mlDiag, path: '${entry.key}.matureMl');
        }

        latenciesMs.sort();
        final double p50 = latenciesMs[latenciesMs.length ~/ 2];
        final double p99 = latenciesMs[((latenciesMs.length - 1) * 0.99).round()];
        final double maxMs = latenciesMs.last;
        // ignore: avoid_print
        print(
          '[STRESS] 60-cycle matrix (${latenciesMs.length} runs): '
          'p50=${p50.toStringAsFixed(2)}ms | p99=${p99.toStringAsFixed(2)}ms | max=${maxMs.toStringAsFixed(2)}ms',
        );
        // TRD-013 / SEAM5-001: 250ms O(n^2) circuit-breaker avoids flaky cloud
        // runner failures while still catching algorithmic regressions.
        expect(p99, lessThan(250.0));
      },
    );

    test(
      'rapid 50+ call Bridge RPC burst + today-only mucus + PPG + lock/backup/wipe churn',
      () async {
        final h = _createBridgeHarness();
        addTearDown(h.dispose);

        await h.call('vault.bootstrap');
        final setup = await h.call('vault.setup', <String, Object?>{
          'nickname': 'Luna',
          'passphrase': 'synthetic-stress-pass-41',
          'typicalCycleDays': 28.0,
          'selfRegularity': 'regular',
        });
        expect(setup.ok, isTrue);

        // Cold start: 0 cycles -> traceDiagnostics must be null.
        final coldSnap = await h.call('analysis.snapshot');
        expect(coldSnap.ok, isTrue);
        expect((coldSnap.result! as Map)['traceDiagnostics'], isNull);

        // Baseline TZ on 2026-12-19, then advance clock to 2026-12-20 (today).
        expect(
          (await h.call('signals.reportTimezone', <String, Object?>{'utcOffsetMinutes': 480})).ok,
          isTrue,
        );
        h.setNow(DateTime(2026, 12, 20, 9, 0, 0));

        // Burst: 10 cycles + disruptors + weights + today-only mucus + TZ + PPG + snapshots (>55 calls).
        int rpcCount = 0;
        final List<int> cycleIds = <int>[];
        final CalendarDate today = CalendarDate(2026, 12, 20);
        for (var i = 0; i < 10; i++) {
          final CalendarDate start = today.minusDays(28 * (10 - i) - 10);
          final res = await h.call('cycles.add', <String, Object?>{
            'periodStart': start.toIso(),
            'periodEnd': start.plusDays(4).toIso(),
          });
          rpcCount++;
          expect(res.ok, isTrue);
          cycleIds.add(((res.result! as Map)['cycle']! as Map)['id'] as int);
        }

        // Toggle all 5 disruptor bitmasks across cycles.
        for (var i = 0; i < 5; i++) {
          final res = await h.call('cycles.setDisruptors', <String, Object?>{
            'id': cycleIds[i],
            'disruptorFlags': 1 << i,
          });
          rpcCount++;
          expect(res.ok, isTrue);
        }

        // 15 weight logs spanning >90d -> >5% weight delta.
        for (var i = 0; i < 15; i++) {
          final res = await h.call('weights.upsert', <String, Object?>{
            'recordedDate': today.minusDays(84 - i * 6).toIso(),
            'weightKg': 60.0 - 0.35 * i,
          });
          rpcCount++;
          expect(res.ok, isTrue);
        }

        // Today-only mucus burst (today ok, past/future rejected).
        for (final tier in <String?>['dry', 'sticky', 'eggwhite', null, 'sticky']) {
          final res = await h.call('signals.upsertMucus', <String, Object?>{
            'recordedDate': today.toIso(),
            'tier': tier,
          });
          rpcCount++;
          expect(res.ok, isTrue);
        }
        final pastMucus = await h.call('signals.upsertMucus', <String, Object?>{
          'recordedDate': today.minusDays(1).toIso(),
          'tier': 'dry',
        });
        rpcCount++;
        expect(pastMucus.ok, isFalse);
        expect(pastMucus.error?.code, BridgeErrorCode.validationError);

        final futureMucus = await h.call('signals.upsertMucus', <String, Object?>{
          'recordedDate': today.plusDays(1).toIso(),
          'tier': 'dry',
        });
        rpcCount++;
        expect(futureMucus.ok, isFalse);
        expect(futureMucus.error?.code, BridgeErrorCode.validationError);

        // TZ jump on today (2026-12-20 vs 2026-12-19 baseline -> 7.0h) + PPG + app.info + snapshots.
        expect((await h.call('signals.reportTimezone', <String, Object?>{'utcOffsetMinutes': 60})).ok, isTrue);
        rpcCount += 2;

        await h.call('ppg.start', <String, Object?>{'durationSec': 15});
        rpcCount++;
        const double fs = 30.0;
        for (var i = 0; i <= 450; i++) {
          final double t = i / fs;
          h.ppgService.emit(
            PpgRawSample(
              timestampMs: (t * 1000).round(),
              redMean: 180.0 + 4.0 * math.sin(2.0 * math.pi * (70.0 / 60.0) * t),
              saturatedRatio: 0.0,
              elapsedMs: (t * 1000).round(),
            ),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final infoRes = await h.call('app.info');
        rpcCount++;
        expect(infoRes.ok, isTrue);
        expect((infoRes.result! as Map)['versionName'], equals('9.9.9'));

        for (final loc in <String>['zh-CN', 'en', 'es']) {
          final snap = await h.call('analysis.snapshot', <String, Object?>{'locale': loc});
          final tr = await h.call('analysis.trace', <String, Object?>{'locale': loc});
          rpcCount += 2;
          expect(snap.ok, isTrue);
          expect(tr.ok, isTrue);
          final snapMap = snap.result! as Map<String, Object?>;
          final diag = snapMap['traceDiagnostics']! as Map<String, Object?>;
          _assertAllNumbersFinite(diag, path: 'burst.$loc');
          expect((diag['signals']! as Map)['disruptorMaskedCount'], equals(5));
          expect((diag['signals']! as Map)['tzJumpHours'], equals(7.0));
          expect((diag['signals']! as Map)['ppgAcceptedCount'], greaterThanOrEqualTo(1));
        }
        expect(rpcCount, greaterThanOrEqualTo(45));

        // Lock -> UNAUTHORIZED probe -> Unlock -> Backup JSON round-trip -> Wipe churn.
        for (var round = 0; round < 2; round++) {
          expect((await h.call('vault.lock')).ok, isTrue);
          for (final lockedMethod in const <String>[
            'cycles.list',
            'signals.upsertMucus',
            'analysis.snapshot',
            'backup.exportJson',
          ]) {
            final probe = await h.call(lockedMethod);
            expect(probe.ok, isFalse);
            expect(probe.error?.code, BridgeErrorCode.unauthorized);
          }
          expect(
            (await h.call('vault.unlock', <String, Object?>{
              'passphrase': 'synthetic-stress-pass-41',
            }))
                .ok,
            isTrue,
          );
        }

        final exportJson = await h.call('backup.exportJson');
        expect(exportJson.ok, isTrue);
        final String rawJson = (exportJson.result! as Map)['content']! as String;
        final importJson = await h.call('backup.importJson', <String, Object?>{
          'rawJson': rawJson,
          'allowAnomalies': true,
        });
        expect(importJson.ok, isTrue);
        expect((importJson.result! as Map)['cyclesCount'], equals(10));

        final afterImportSnap = await h.call('analysis.snapshot');
        expect(afterImportSnap.ok, isTrue);
        final diagAfterImport =
            (afterImportSnap.result! as Map)['traceDiagnostics']! as Map<String, Object?>;
        _assertAllNumbersFinite(diagAfterImport, path: 'afterImport');

        // Emergency wipe churn + clean recovery.
        expect((await h.call('vault.lock')).ok, isTrue);
        final wipe = await h.call('vault.emergencyWipe', <String, Object?>{
          'confirm': true,
          'confirmSteps': 5,
          'confirmationToken': 'WIPE VAULT',
        });
        expect(wipe.ok, isTrue);
        expect((wipe.result! as Map)['vaultState'], equals('uninitialized'));

        final postWipeProbe = await h.call('analysis.snapshot');
        expect(postWipeProbe.ok, isFalse);
        expect(postWipeProbe.error?.code, BridgeErrorCode.unauthorized);

        await h.call('vault.bootstrap');
        final reSetup = await h.call('vault.setup', <String, Object?>{
          'nickname': 'Luna',
          'passphrase': 'synthetic-stress-pass-41-next',
        });
        expect(reSetup.ok, isTrue);
      },
    );
  });
}
