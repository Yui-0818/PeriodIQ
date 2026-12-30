// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/platform/ppg/ppg_capture_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PpgCaptureService platform contracts', () {
    const String methodChannelName = AndroidPpgCaptureService.methodChannelName;
    const String eventChannelName = AndroidPpgCaptureService.eventChannelName;
    const MethodChannel methodChannel = MethodChannel(methodChannelName);
    const MethodChannel eventControlChannel = MethodChannel(eventChannelName);
    const StandardMethodCodec codec = StandardMethodCodec();

    tearDown(() {
      final TestDefaultBinaryMessenger messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(methodChannel, null);
      messenger.setMockMethodCallHandler(eventControlChannel, null);
    });

    test('AndroidPpgCaptureService isAvailable checks TargetPlatform.android',
        () {
      expect(
        AndroidPpgCaptureService(
          targetPlatformOverride: TargetPlatform.android,
        ).isAvailable,
        isTrue,
      );
      expect(
        AndroidPpgCaptureService(
          targetPlatformOverride: TargetPlatform.windows,
        ).isAvailable,
        isFalse,
      );
    });

    test('checkAvailability and requestPermission map wire contracts safely',
        () async {
      final List<String> calls = <String>[];
      String permissionReply = 'granted';
      bool availReply = true;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (MethodCall call) async {
        calls.add(call.method);
        return switch (call.method) {
          'checkAvailability' => availReply,
          'requestPermission' => permissionReply,
          _ => null,
        };
      });

      final AndroidPpgCaptureService android = AndroidPpgCaptureService(
        targetPlatformOverride: TargetPlatform.android,
      );
      expect(await android.checkAvailability(), isTrue);
      availReply = false;
      expect(await android.checkAvailability(), isFalse);

      expect(await android.requestPermission(), PpgPermissionStatus.granted);
      permissionReply = 'denied';
      expect(await android.requestPermission(), PpgPermissionStatus.denied);
      permissionReply = 'unavailable';
      expect(
          await android.requestPermission(), PpgPermissionStatus.unavailable);

      final AndroidPpgCaptureService windows = AndroidPpgCaptureService(
        targetPlatformOverride: TargetPlatform.windows,
      );
      expect(await windows.checkAvailability(), isFalse);
      expect(
          await windows.requestPermission(), PpgPermissionStatus.unavailable);
      expect(
        calls,
        equals(const <String>[
          'checkAvailability',
          'checkAvailability',
          'requestPermission',
          'requestPermission',
          'requestPermission',
        ]),
      );
    });

    test(
        'MissingPluginException degrades gracefully for checkAvailability, requestPermission, and stopCapture',
        () async {
      final AndroidPpgCaptureService android = AndroidPpgCaptureService(
        targetPlatformOverride: TargetPlatform.android,
      );

      expect(await android.checkAvailability(), isFalse);
      expect(
          await android.requestPermission(), PpgPermissionStatus.unavailable);
      await android.stopCapture();
      await android.dispose();
    });

    test(
        'startCapture clamps maxDurationSec <= 35, streams scalar samples, and stops on cancel',
        () async {
      final List<MethodCall> methodCalls = <MethodCall>[];
      final List<String> eventCtrlCalls = <String>[];
      final TestDefaultBinaryMessenger messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      messenger.setMockMethodCallHandler(methodChannel, (MethodCall call) async {
        methodCalls.add(call);
        if (call.method == 'startCapture') {
          return true;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(eventControlChannel,
          (MethodCall call) async {
        eventCtrlCalls.add(call.method);
        return null;
      });

      final AndroidPpgCaptureService service = AndroidPpgCaptureService(
        targetPlatformOverride: TargetPlatform.android,
      );

      final List<PpgRawSample> samples = <PpgRawSample>[];
      final StreamSubscription<PpgRawSample> sub =
          service.startCapture(maxDurationSec: 60).listen(samples.add);

      await pumpEventQueue();
      expect(eventCtrlCalls, equals(const <String>['listen']));
      expect(methodCalls.map((MethodCall c) => c.method),
          equals(const <String>['startCapture']));
      expect(
        methodCalls.first.arguments,
        equals(const <String, Object?>{'maxDurationSec': 35}),
      );

      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeSuccessEnvelope(const <String, Object?>{
          'timestampMs': 1000,
          'redMean': 198.5,
          'saturatedRatio': 0.02,
          'elapsedMs': 33,
        }),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeSuccessEnvelope(const <String, Object?>{
          'timestampMs': 1033,
          'redMean': 300.0,
          'saturatedRatio': 1.5,
          'elapsedMs': -5,
        }),
        (_) {},
      );
      // Malformed event must be ignored without crashing the stream.
      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeSuccessEnvelope('invalid_frame'),
        (_) {},
      );

      await pumpEventQueue();
      expect(
        samples,
        equals(const <PpgRawSample>[
          PpgRawSample(
            timestampMs: 1000,
            redMean: 198.5,
            saturatedRatio: 0.02,
            elapsedMs: 33,
          ),
          PpgRawSample(
            timestampMs: 1033,
            redMean: 255.0,
            saturatedRatio: 1.0,
            elapsedMs: 0,
          ),
        ]),
      );

      await sub.cancel();
      await pumpEventQueue();
      expect(eventCtrlCalls, equals(const <String>['listen', 'cancel']));
      expect(
        methodCalls.map((MethodCall c) => c.method),
        equals(const <String>['startCapture', 'stopCapture']),
      );
    });

    test('startCapture forwards THERMAL_CUTOFF event error and closes stream',
        () async {
      final TestDefaultBinaryMessenger messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      messenger.setMockMethodCallHandler(methodChannel, (MethodCall call) async {
        if (call.method == 'startCapture') {
          return true;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(eventControlChannel,
          (MethodCall call) async => null);

      final AndroidPpgCaptureService service = AndroidPpgCaptureService(
        targetPlatformOverride: TargetPlatform.android,
      );

      final List<Object> errors = <Object>[];
      final Completer<void> done = Completer<void>();
      final StreamSubscription<PpgRawSample> sub =
          service.startCapture(maxDurationSec: 30).listen(
        (_) {},
        onError: errors.add,
        onDone: done.complete,
      );

      await pumpEventQueue();
      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeErrorEnvelope(
          code: 'THERMAL_CUTOFF',
          message: 'Torch reached 35s thermal safety cutoff.',
          details: null,
        ),
        (_) {},
      );

      await done.future.timeout(const Duration(seconds: 2));
      await sub.cancel();
      expect(errors, hasLength(1));
      expect(errors.first, isA<PlatformException>());
      expect((errors.first as PlatformException).code, 'THERMAL_CUTOFF');
    });

    test('NoopPpgCaptureService degrades cleanly on Windows/desktop', () async {
      const NoopPpgCaptureService noop = NoopPpgCaptureService();
      expect(noop.isAvailable, isFalse);
      expect(await noop.checkAvailability(), isFalse);
      expect(await noop.requestPermission(), PpgPermissionStatus.unavailable);
      expect(await noop.startCapture().toList(), isEmpty);
      await noop.stopCapture();
      await noop.dispose();
    });

    test('FakePpgCaptureService simulates samples, errors, and stop counts',
        () async {
      final FakePpgCaptureService fake = FakePpgCaptureService();
      addTearDown(fake.dispose);

      expect(fake.isAvailable, isTrue);
      expect(await fake.checkAvailability(), isTrue);
      expect(await fake.requestPermission(), PpgPermissionStatus.granted);

      final List<PpgRawSample> samples = <PpgRawSample>[];
      final StreamSubscription<PpgRawSample> sub =
          fake.startCapture(maxDurationSec: 45).listen(samples.add);
      expect(fake.isCapturing, isTrue);
      expect(fake.lastMaxDurationSec, 35);

      fake.emit(const PpgRawSample(
        timestampMs: 500,
        redMean: 210.0,
        saturatedRatio: 0.0,
        elapsedMs: 0,
      ));
      await pumpEventQueue();
      expect(samples, hasLength(1));

      await fake.stopCapture();
      expect(fake.isCapturing, isFalse);
      expect(fake.stopCount, 1);
      await sub.cancel();
    });

    test('parses optional lumaFrame/lumaSize safely and rejects oversized or invalid values',
        () async {
      final TestDefaultBinaryMessenger messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(methodChannel, (MethodCall call) async {
        if (call.method == 'startCapture') return true;
        return null;
      });
      messenger.setMockMethodCallHandler(
        eventControlChannel,
        (MethodCall call) async => null,
      );

      final AndroidPpgCaptureService service = AndroidPpgCaptureService(
        targetPlatformOverride: TargetPlatform.android,
      );

      final List<PpgRawSample> samples = <PpgRawSample>[];
      final StreamSubscription<PpgRawSample> sub =
          service.startCapture(maxDurationSec: 20).listen(samples.add);
      await pumpEventQueue();

      const String validLuma = 'AQIDBAUGBwg=';
      final String validLuma64 = 'A' * 5464;
      // 1. Valid 64x64 Base64 lumaFrame (5464 chars) + lumaSize=64 + RGB/AE fields
      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeSuccessEnvelope(<String, Object?>{
          'timestampMs': 100,
          'redMean': 190.0,
          'greenMean': 95.5,
          'blueMean': 62.25,
          'saturatedRatio': 0.01,
          'fingerCovered': true,
          'aeLocked': true,
          'elapsedMs': 0,
          'lumaFrame': validLuma64,
          'lumaSize': 64,
        }),
        (_) {},
      );
      // 2. Oversized lumaFrame (> 8192 chars) -> dropped cleanly
      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeSuccessEnvelope(<String, Object?>{
          'timestampMs': 190,
          'redMean': 191.0,
          'saturatedRatio': 0.01,
          'elapsedMs': 90,
          'lumaFrame': 'A' * 8193,
          'lumaSize': 64,
        }),
        (_) {},
      );
      // 3. Invalid lumaSize (out of 1..64) -> dropped cleanly
      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeSuccessEnvelope(const <String, Object?>{
          'timestampMs': 280,
          'redMean': 192.0,
          'saturatedRatio': 0.01,
          'elapsedMs': 180,
          'lumaFrame': validLuma,
          'lumaSize': 65,
        }),
        (_) {},
      );
      // 4. Mismatched pair (lumaFrame missing when lumaSize set) -> dropped cleanly
      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeSuccessEnvelope(const <String, Object?>{
          'timestampMs': 370,
          'redMean': 193.0,
          'saturatedRatio': 0.01,
          'elapsedMs': 270,
          'lumaSize': 32,
        }),
        (_) {},
      );
      // 5. Empty lumaFrame -> dropped cleanly
      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeSuccessEnvelope(const <String, Object?>{
          'timestampMs': 460,
          'redMean': 194.0,
          'saturatedRatio': 0.01,
          'elapsedMs': 360,
          'lumaFrame': '',
          'lumaSize': 32,
        }),
        (_) {},
      );

      await pumpEventQueue();
      expect(samples, hasLength(5));
      expect(samples[0].lumaFrame, validLuma64);
      expect(samples[0].lumaSize, 64);
      expect(samples[0].greenMean, 95.5);
      expect(samples[0].blueMean, 62.25);
      expect(samples[0].fingerCovered, isTrue);
      expect(samples[0].aeLocked, isTrue);
      expect(samples[0].toString(), isNot(contains(validLuma64)));
      for (int i = 1; i < 5; i++) {
        expect(samples[i].lumaFrame, isNull);
        expect(samples[i].lumaSize, 0);
        expect(samples[i].greenMean, isNull);
        expect(samples[i].blueMean, isNull);
        expect(samples[i].fingerCovered, isNull);
        expect(samples[i].aeLocked, isFalse);
      }

      await sub.cancel();
    });

    test('PPG-006: stale sub1.cancel() does not stop session 2, and dispose during teardown prevents startCapture',
        () async {
      final TestDefaultBinaryMessenger messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final List<String> calls = <String>[];
      Completer<void>? stopGate;

      messenger.setMockMethodCallHandler(methodChannel, (MethodCall call) async {
        calls.add(call.method);
        if (call.method == 'startCapture') {
          return true;
        }
        if (call.method == 'stopCapture' && stopGate != null) {
          final Completer<void> g = stopGate!;
          stopGate = null;
          await g.future;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(
        eventControlChannel,
        (MethodCall call) async => null,
      );

      // Part A: session 2 replaces session 1; later sub1.cancel() must NOT send stopCapture.
      final AndroidPpgCaptureService svcA = AndroidPpgCaptureService(
        targetPlatformOverride: TargetPlatform.android,
      );
      final StreamSubscription<PpgRawSample> sub1 =
          svcA.startCapture(maxDurationSec: 20).listen((_) {});
      await pumpEventQueue();
      expect(calls, equals(<String>['startCapture']));

      final StreamSubscription<PpgRawSample> sub2 =
          svcA.startCapture(maxDurationSec: 20).listen((_) {});
      await pumpEventQueue();
      expect(calls, equals(<String>['startCapture', 'stopCapture', 'startCapture']));

      await sub1.cancel();
      await pumpEventQueue();
      expect(calls, equals(<String>['startCapture', 'stopCapture', 'startCapture']));

      await sub2.cancel();
      await pumpEventQueue();
      expect(
        calls,
        equals(<String>['startCapture', 'stopCapture', 'startCapture', 'stopCapture']),
      );

      // Part B: dispose() while second stream awaits teardown must never call startCapture again.
      calls.clear();
      final AndroidPpgCaptureService svcB = AndroidPpgCaptureService(
        targetPlatformOverride: TargetPlatform.android,
      );
      final StreamSubscription<PpgRawSample> s1 =
          svcB.startCapture(maxDurationSec: 20).listen((_) {});
      await pumpEventQueue();
      calls.clear();

      stopGate = Completer<void>();
      final StreamSubscription<PpgRawSample> s2 =
          svcB.startCapture(maxDurationSec: 20).listen((_) {});
      await Future<void>.delayed(Duration.zero);
      final Future<void> disposeFut = svcB.dispose();
      stopGate = null;
      await pumpEventQueue();
      await disposeFut;
      expect(calls.contains('startCapture'), isFalse);

      await s1.cancel();
      await s2.cancel();
    });

    test('PPG-016: ignores non-finite timestampMs/elapsedMs without throwing',
        () async {
      final TestDefaultBinaryMessenger messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(methodChannel, (MethodCall call) async {
        if (call.method == 'startCapture') return true;
        return null;
      });
      messenger.setMockMethodCallHandler(
        eventControlChannel,
        (MethodCall call) async => null,
      );

      final AndroidPpgCaptureService service = AndroidPpgCaptureService(
        targetPlatformOverride: TargetPlatform.android,
      );
      final List<PpgRawSample> samples = <PpgRawSample>[];
      final StreamSubscription<PpgRawSample> sub =
          service.startCapture(maxDurationSec: 20).listen(samples.add);
      await pumpEventQueue();

      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeSuccessEnvelope(<String, Object?>{
          'timestampMs': double.nan,
          'redMean': 180.0,
          'saturatedRatio': 0.0,
          'elapsedMs': 100,
        }),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        eventChannelName,
        codec.encodeSuccessEnvelope(<String, Object?>{
          'timestampMs': 100,
          'redMean': 180.0,
          'saturatedRatio': 0.0,
          'elapsedMs': double.infinity,
        }),
        (_) {},
      );
      await pumpEventQueue();
      expect(samples, isEmpty);
      await sub.cancel();
    });
  });
}
