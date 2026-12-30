// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/app/kernel_providers.dart';
import 'package:periodiq/bridge/bridge_protocol.dart';
import 'package:periodiq/bridge/headless_bridge_host.dart';
import 'package:periodiq/platform/app_info/app_info_provider.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/file_io/file_io_service.dart';
import 'package:periodiq/platform/reminder/reminder_service.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/sensor/tilt_sensor_service.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';
import 'package:periodiq/platform/window/noop_window_controller.dart';

final class _InitializingWindowController extends NoopWindowController {
  _InitializingWindowController({this.throwOnInit = false});

  final bool throwOnInit;
  int initializeCalls = 0;

  @override
  Future<void> initialize() async {
    initializeCalls += 1;
    if (throwOnInit) {
      throw StateError('simulated init failure');
    }
  }
}

final class _HostTestHarness {
  _HostTestHarness({
    required this.tempDir,
    required this.container,
    required this.windowController,
    required this.host,
    required this.outboundCalls,
    required this.getNow,
    required this.setNow,
  });

  final Directory tempDir;
  final ProviderContainer container;
  final _InitializingWindowController windowController;
  final HeadlessBridgeHost host;
  final List<MethodCall> outboundCalls;
  final DateTime Function() getNow;
  final void Function(DateTime next) setNow;

  int _seq = 0;

  Future<Map<String, Object?>> dispatchJsonRpc(
    String method, [
    Map<String, Object?> params = const <String, Object?>{},
  ]) async {
    _seq += 1;
    final String rawRequest = jsonEncode(<String, Object?>{
      'id': 'host-test-$_seq',
      'method': method,
      'params': params,
    });
    final Object? rawResponse = await _invokeNativeToDart(
      host.channel,
      'dispatchJson',
      rawRequest,
    );
    expect(rawResponse, isA<String>());
    return jsonDecode(rawResponse! as String) as Map<String, Object?>;
  }

  Future<Object?> sendHostLifecycle(String state) {
    return _invokeNativeToDart(host.channel, 'hostLifecycle', state);
  }

  Future<void> dispose() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(host.channel, null);
    await host.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}

Future<Object?> _invokeNativeToDart(
  MethodChannel channel,
  String method, [
  Object? arguments,
]) async {
  final ByteData encoded = channel.codec.encodeMethodCall(
    MethodCall(method, arguments),
  );
  final Completer<ByteData?> completer = Completer<ByteData?>();
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
    channel.name,
    encoded,
    completer.complete,
  );
  final ByteData? reply = await completer.future;
  if (reply == null) {
    throw MissingPluginException('No handler for $method on ${channel.name}');
  }
  return channel.codec.decodeEnvelope(reply);
}

Future<_HostTestHarness> _createHostHarness({
  DateTime? initialNow,
  String versionName = '9.9.9-test',
  bool mockOutboundChannel = true,
  bool throwOnWindowInit = false,
}) async {
  final Directory tempDir =
      Directory.systemTemp.createTempSync('periodiq_bridge_host_test_');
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
  final _InitializingWindowController windowCtrl =
      _InitializingWindowController(throwOnInit: throwOnWindowInit);
  DateTime fakeNow = initialNow ?? DateTime(2026, 12, 17, 10, 0, 0);

  const MethodChannel channel = MethodChannel(HeadlessBridgeHost.channelName);
  final List<MethodCall> outboundCalls = <MethodCall>[];
  if (mockOutboundChannel) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      outboundCalls.add(call);
      return null;
    });
  } else {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  }

  final ProviderContainer container = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(() => fakeNow),
      kdfIterationsProvider.overrideWithValue(1000),
      pbkdf2EngineProvider.overrideWithValue(const PureDartPbkdf2Engine()),
      appStoragePathsProvider.overrideWithValue(storagePaths),
      secureStoreProvider.overrideWithValue(MemorySecureStore()),
      windowControllerProvider.overrideWithValue(windowCtrl),
      reminderServiceProvider.overrideWithValue(MemoryReminderService()),
      fileIoServiceProvider.overrideWithValue(MemoryFileIoService()),
      tiltSensorServiceProvider.overrideWithValue(const NoopTiltSensorService()),
      appInfoProvider.overrideWithValue(FixedAppInfoProvider(versionName)),
    ],
  );

  final HeadlessBridgeHost host = await HeadlessBridgeHost.start(
    container: container,
    ownsContainer: true,
    channel: channel,
  );

  return _HostTestHarness(
    tempDir: tempDir,
    container: container,
    windowController: windowCtrl,
    host: host,
    outboundCalls: outboundCalls,
    getNow: () => fakeNow,
    setNow: (DateTime next) => fakeNow = next,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HeadlessBridgeHost', () {
    test('initializes window controller and emits bridgeReady WITHOUT blind setTiltEnabled(true)',
        () async {
      final _HostTestHarness h = await _createHostHarness(
        initialNow: DateTime(2026, 12, 17, 10, 30, 0),
      );
      addTearDown(h.dispose);

      expect(h.windowController.initializeCalls, 1);
      expect(
        h.outboundCalls.map((MethodCall c) => c.method).toList(),
        equals(<String>['bridgeReady']),
      );

      final Map<Object?, Object?> readyPayload =
          h.outboundCalls[0].arguments! as Map<Object?, Object?>;
      expect(readyPayload['pid'], equals(pid));
      expect(readyPayload['platform'], equals(Platform.operatingSystem));
      expect(
        readyPayload['tsMs'],
        equals(DateTime(2026, 12, 17, 10, 30, 0).millisecondsSinceEpoch),
      );
    });

    test('BRG-014: windowController.initialize() failure emits recoverable bridgeReady with windowInitError',
        () async {
      final _HostTestHarness h = await _createHostHarness(
        throwOnWindowInit: true,
      );
      addTearDown(h.dispose);

      expect(h.windowController.initializeCalls, 1);
      expect(
        h.outboundCalls.map((MethodCall c) => c.method).toList(),
        equals(<String>['bridgeReady']),
      );
      final Map<Object?, Object?> readyPayload =
          h.outboundCalls[0].arguments! as Map<Object?, Object?>;
      expect(readyPayload['windowInitError'], isTrue);
      final Map<String, Object?> info = await h.dispatchJsonRpc('app.info');
      expect(info['ok'], isTrue);
    });

    test('SEAM3-002: 5-gate tilt hibernation enables only when unlocked+astral+foreground+!reducedMotion+userEnabled',
        () async {
      final _HostTestHarness h = await _createHostHarness();
      addTearDown(h.dispose);

      await h.dispatchJsonRpc('vault.bootstrap');
      expect(
        h.outboundCalls.where((MethodCall c) => c.method == 'setTiltEnabled'),
        isEmpty,
      );

      // Unlock -> all 5 gates satisfied -> emits true.
      await h.dispatchJsonRpc(
        'vault.setup',
        <String, Object?>{
          'nickname': 'Luna',
          'passphrase': 'correct-horse-battery',
        },
      );
      await pumpEventQueue();
      expect(
        h.outboundCalls
            .where((MethodCall c) => c.method == 'setTiltEnabled')
            .map((MethodCall c) => c.arguments)
            .toList(),
        equals(<Object?>[true]),
      );

      // Background pause -> emits false.
      await h.sendHostLifecycle('paused');
      await pumpEventQueue();
      expect(
        h.outboundCalls
            .where((MethodCall c) => c.method == 'setTiltEnabled')
            .map((MethodCall c) => c.arguments)
            .toList(),
        equals(<Object?>[true, false]),
      );

      // Resume -> emits true.
      await h.sendHostLifecycle('resumed');
      await pumpEventQueue();
      expect(
        h.outboundCalls
            .where((MethodCall c) => c.method == 'setTiltEnabled')
            .last
            .arguments,
        isTrue,
      );

      // reducedMotion -> emits false.
      await h.dispatchJsonRpc(
        'prefs.setDevice',
        <String, Object?>{'reducedMotion': true},
      );
      await pumpEventQueue();
      expect(
        h.outboundCalls
            .where((MethodCall c) => c.method == 'setTiltEnabled')
            .last
            .arguments,
        isFalse,
      );
      await h.dispatchJsonRpc(
        'prefs.setDevice',
        <String, Object?>{'reducedMotion': false},
      );
      await pumpEventQueue();
      expect(
        h.outboundCalls
            .where((MethodCall c) => c.method == 'setTiltEnabled')
            .last
            .arguments,
        isTrue,
      );

      // Non-astral theme -> emits false.
      await h.dispatchJsonRpc(
        'prefs.setUi',
        <String, Object?>{'themeId': 'warm_paper'},
      );
      await pumpEventQueue();
      expect(
        h.outboundCalls
            .where((MethodCall c) => c.method == 'setTiltEnabled')
            .last
            .arguments,
        isFalse,
      );
      await h.dispatchJsonRpc(
        'prefs.setUi',
        <String, Object?>{'themeId': 'astral_night'},
      );
      await pumpEventQueue();
      expect(
        h.outboundCalls
            .where((MethodCall c) => c.method == 'setTiltEnabled')
            .last
            .arguments,
        isTrue,
      );

      // Vault lock -> synchronously emits false.
      await h.dispatchJsonRpc('vault.lock');
      await pumpEventQueue();
      expect(
        h.outboundCalls
            .where((MethodCall c) => c.method == 'setTiltEnabled')
            .last
            .arguments,
        isFalse,
      );
    });

    test('tolerates MissingPluginException when native outbound handler is absent',
        () async {
      final _HostTestHarness h = await _createHostHarness(
        mockOutboundChannel: false,
      );
      addTearDown(h.dispose);

      final Map<String, Object?> info = await h.dispatchJsonRpc('app.info');
      expect(info['ok'], isTrue);
      expect(
        (info['result']! as Map<String, Object?>)['versionName'],
        '9.9.9-test',
      );
    });

    test('handles dispatchJson round-trip for app.info and fail-closed UNAUTHORIZED',
        () async {
      final _HostTestHarness h = await _createHostHarness(
        versionName: '0.0.1-rc1',
      );
      addTearDown(h.dispose);

      final Map<String, Object?> appInfoRes =
          await h.dispatchJsonRpc('app.info');
      expect(appInfoRes['ok'], isTrue);
      final Map<String, Object?> result =
          appInfoRes['result']! as Map<String, Object?>;
      expect(result['versionName'], '0.0.1-rc1');
      expect(result['supportsCustomChrome'], isFalse);

      final Map<String, Object?> lockedRes =
          await h.dispatchJsonRpc('cycles.list');
      expect(lockedRes['ok'], isFalse);
      final Map<String, Object?> err =
          lockedRes['error']! as Map<String, Object?>;
      expect(err['code'], BridgeErrorCode.unauthorized);
    });

    test('hostLifecycle paused/resumed triggers 300s auto_timeout vault:locked onEvent',
        () async {
      final _HostTestHarness h = await _createHostHarness();
      addTearDown(h.dispose);

      await h.dispatchJsonRpc('vault.bootstrap');
      final Map<String, Object?> setupRes = await h.dispatchJsonRpc(
        'vault.setup',
        <String, Object?>{
          'nickname': 'Luna',
          'passphrase': 'correct-horse-battery',
        },
      );
      expect(setupRes['ok'], isTrue);
      h.outboundCalls.clear();

      // Pause then resume after 299s -> remains unlocked, no vault:locked.
      expect(await h.sendHostLifecycle('paused'), isTrue);
      h.setNow(h.getNow().add(const Duration(seconds: 299)));
      expect(await h.sendHostLifecycle('resumed'), isTrue);
      await pumpEventQueue();
      expect(
        h.outboundCalls.where((MethodCall c) => c.method == 'onEvent'),
        isEmpty,
      );

      // Pause then resume after 300s -> locks vault and pushes onEvent(vault:locked).
      expect(await h.sendHostLifecycle('paused'), isTrue);
      h.setNow(h.getNow().add(const Duration(seconds: 300)));
      expect(await h.sendHostLifecycle('resumed'), isTrue);
      await pumpEventQueue();

      final List<MethodCall> eventCalls = h.outboundCalls
          .where((MethodCall c) => c.method == 'onEvent')
          .toList();
      expect(eventCalls.length, 1);
      final Map<String, Object?> decoded = jsonDecode(
        eventCalls.single.arguments! as String,
      ) as Map<String, Object?>;
      expect(decoded['event'], 'vault:locked');
      final Map<String, Object?> payload =
          decoded['payload']! as Map<String, Object?>;
      expect(payload['reason'], 'auto_timeout');
      expect(payload['tsMs'], equals(h.getNow().millisecondsSinceEpoch));
    });

    test('pushes setTiltEnabled(false) when prefs.setDevice disables tiltParallaxEnabled',
        () async {
      final _HostTestHarness h = await _createHostHarness();
      addTearDown(h.dispose);

      await h.dispatchJsonRpc('vault.bootstrap');
      await h.dispatchJsonRpc(
        'vault.setup',
        <String, Object?>{
          'nickname': 'Luna',
          'passphrase': 'correct-horse-battery',
        },
      );
      h.outboundCalls.clear();

      final Map<String, Object?> setDeviceRes = await h.dispatchJsonRpc(
        'prefs.setDevice',
        <String, Object?>{'tiltParallaxEnabled': false},
      );
      expect(setDeviceRes['ok'], isTrue);
      await pumpEventQueue();

      final List<MethodCall> tiltCalls = h.outboundCalls
          .where((MethodCall c) => c.method == 'setTiltEnabled')
          .toList();
      expect(tiltCalls.length, 1);
      expect(tiltCalls.single.arguments, isFalse);
    });
  });
}
