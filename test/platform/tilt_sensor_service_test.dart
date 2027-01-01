// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/platform/sensor/tilt_sensor_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TiltSensorService platform contracts', () {
    const String channelName = AndroidTiltSensorService.defaultChannelName;
    const MethodChannel methodChannel = MethodChannel(channelName);
    const StandardMethodCodec codec = StandardMethodCodec();

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
    });

    test('AndroidTiltSensorService isSupported checks TargetPlatform.android', () {
      expect(
        AndroidTiltSensorService(
          targetPlatformOverride: TargetPlatform.android,
        ).isSupported,
        isTrue,
      );
      expect(
        AndroidTiltSensorService(
          targetPlatformOverride: TargetPlatform.windows,
        ).isSupported,
        isFalse,
      );
    });

    test('AndroidTiltSensorService sends listen/cancel and clamps frames to [-1, 1]',
        () async {
      final List<String> methodCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (MethodCall call) async {
        methodCalls.add(call.method);
        return null;
      });

      final AndroidTiltSensorService service = AndroidTiltSensorService(
        targetPlatformOverride: TargetPlatform.android,
      );
      final List<TiltSample> samples = <TiltSample>[];
      final StreamSubscription<TiltSample> sub =
          service.stream.listen(samples.add);

      await pumpEventQueue();
      expect(methodCalls, equals(<String>['listen']));

      // Normal frame, out-of-range frame (must clamp), and malformed frame.
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        channelName,
        codec.encodeSuccessEnvelope(<double>[0.42, -0.35]),
        (_) {},
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        channelName,
        codec.encodeSuccessEnvelope(<double>[2.5, -3.0]),
        (_) {},
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        channelName,
        codec.encodeSuccessEnvelope('malformed'),
        (_) {},
      );

      await pumpEventQueue();
      expect(
        samples,
        equals(const <TiltSample>[
          TiltSample(0.42, -0.35),
          TiltSample(1.0, -1.0),
        ]),
      );

      await sub.cancel();
      expect(methodCalls, equals(<String>['listen', 'cancel']));
    });

    test('AndroidTiltSensorService tolerates MissingPluginException on listen and cancel',
        () async {
      final AndroidTiltSensorService service = AndroidTiltSensorService(
        targetPlatformOverride: TargetPlatform.android,
      );

      final StreamSubscription<TiltSample> sub = service.stream.listen((_) {});
      await pumpEventQueue();
      await sub.cancel();
    });

    test('NoopTiltSensorService reports unsupported and emits empty stream',
        () async {
      const NoopTiltSensorService noop = NoopTiltSensorService();
      expect(noop.isSupported, isFalse);
      expect(await noop.stream.toList(), isEmpty);
    });

    test('FakeTiltSensorService tracks active listeners and emits samples',
        () async {
      final FakeTiltSensorService fake = FakeTiltSensorService();
      addTearDown(fake.dispose);

      expect(fake.isSupported, isTrue);
      expect(fake.activeListenerCount, 0);
      expect(fake.totalSubscriptions, 0);

      final List<TiltSample> received = <TiltSample>[];
      final StreamSubscription<TiltSample> sub =
          fake.stream.listen(received.add);
      expect(fake.activeListenerCount, 1);
      expect(fake.totalSubscriptions, 1);

      fake.emit(const TiltSample(0.6, -0.4));
      await pumpEventQueue();
      expect(received, equals(const <TiltSample>[TiltSample(0.6, -0.4)]));

      await sub.cancel();
      expect(fake.activeListenerCount, 0);
    });

    test('AND-003: cancel during awaited listen immediately sends cancel',
        () async {
      final List<String> calls = <String>[];
      final Completer<void> listenGate = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (MethodCall call) async {
        calls.add(call.method);
        if (call.method == 'listen') {
          await listenGate.future;
        }
        return null;
      });

      final AndroidTiltSensorService service = AndroidTiltSensorService(
        targetPlatformOverride: TargetPlatform.android,
      );
      final StreamSubscription<TiltSample> sub = service.stream.listen((_) {});
      await Future<void>.delayed(Duration.zero);
      expect(calls, equals(<String>['listen']));

      final Future<void> cancelFut = sub.cancel();
      listenGate.complete();
      await cancelFut;
      await pumpEventQueue();

      expect(calls, equals(<String>['listen', 'cancel']));
    });

    test('checkAvailability queries bridge hasAnyTiltSensor with safe fallbacks',
        () async {
      const MethodChannel bridgeChannel =
          MethodChannel(AndroidTiltSensorService.defaultBridgeChannelName);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(bridgeChannel, null);
      });

      final AndroidTiltSensorService androidService = AndroidTiltSensorService(
        targetPlatformOverride: TargetPlatform.android,
      );
      final AndroidTiltSensorService windowsService = AndroidTiltSensorService(
        targetPlatformOverride: TargetPlatform.windows,
      );

      // Non-Android never invokes bridge.
      expect(await windowsService.checkAvailability(), isFalse);
      // MissingPluginException falls back to platform support (true on Android).
      expect(await androidService.checkAvailability(), isTrue);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bridgeChannel, (MethodCall call) async {
        expect(call.method, equals('hasAnyTiltSensor'));
        return false;
      });
      expect(await androidService.checkAvailability(), isFalse);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bridgeChannel, (MethodCall call) async {
        return true;
      });
      expect(await androidService.checkAvailability(), isTrue);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bridgeChannel, (MethodCall call) async {
        throw PlatformException(code: 'SENSOR_ERROR');
      });
      expect(await androidService.checkAvailability(), isFalse);

      expect(await const NoopTiltSensorService().checkAvailability(), isFalse);
      final FakeTiltSensorService fake = FakeTiltSensorService(isSupported: true);
      addTearDown(fake.dispose);
      expect(await fake.checkAvailability(), isTrue);
    });
  });
}
