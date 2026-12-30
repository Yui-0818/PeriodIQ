// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/kernel_providers.dart';
import 'bridge_dispatcher.dart';
import 'bridge_protocol.dart';

/// Minimal headless Flutter binding registering only [SchedulerBinding] and
/// [ServicesBinding] without initializing a widget tree or raster view.
final class HeadlessKernelBinding extends BindingBase
    with SchedulerBinding, ServicesBinding {
  HeadlessKernelBinding._();

  static HeadlessKernelBinding? _instance;

  /// Ensures [HeadlessKernelBinding] is initialized for headless execution.
  static HeadlessKernelBinding ensureInitialized() {
    if (BindingBase.debugBindingType() != HeadlessKernelBinding &&
        _instance == null) {
      HeadlessKernelBinding._();
    }
    return BindingBase.checkInstance<HeadlessKernelBinding>(_instance);
  }

  @override
  void initInstances() {
    super.initInstances();
    _instance = this;
  }
}

/// Hosts [BridgeDispatcher] over the native `io.github.yui0818.periodiq/bridge`
/// [MethodChannel] inside the headless Dart isolate.
final class HeadlessBridgeHost {
  HeadlessBridgeHost._({
    required this.container,
    required this.dispatcher,
    required this.channel,
  });

  /// Canonical MethodChannel shared by Android and Windows native hosts.
  static const String channelName = 'io.github.yui0818.periodiq/bridge';

  final ProviderContainer container;
  final BridgeDispatcher dispatcher;
  final MethodChannel channel;

  StreamSubscription<BridgeEvent>? _eventsSub;
  final List<ProviderSubscription<Object?>> _tiltSubs =
      <ProviderSubscription<Object?>>[];
  bool _lastSentTiltEnabled = false;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  /// Initializes the headless binding, window controller, [BridgeDispatcher],
  /// MethodChannel handlers, event/tilt forwarding, and emits `bridgeReady`.
  static Future<HeadlessBridgeHost> start({
    ProviderContainer? container,
    bool? ownsContainer,
    MethodChannel channel = const MethodChannel(channelName),
    bool ensureBinding = true,
  }) async {
    if (ensureBinding && BindingBase.debugBindingType() == null) {
      HeadlessKernelBinding.ensureInitialized();
    }

    String? bundledCalibratorJson;
    if (container == null) {
      try {
        bundledCalibratorJson =
            await rootBundle.loadString('assets/models/v2.0.0/calibrator_v2.json');
      } catch (_) {
        // Fail-Closed: falls back cleanly to uncalibrated PeriodiqV2Engine().
        bundledCalibratorJson = null;
      }
    }

    final ProviderContainer resolvedContainer = container ??
        ProviderContainer(
          overrides: [
            if (bundledCalibratorJson != null)
              bundledCalibratorV2JsonProvider.overrideWithValue(
                bundledCalibratorJson,
              ),
          ],
        );
    final bool resolvedOwnsContainer = ownsContainer ?? (container == null);

    // BRG-014: Keep headless host alive and emit a recoverable `bridgeReady`
    // error status instead of aborting `main()` silently on init failures.
    bool windowInitFailed = false;
    try {
      await resolvedContainer.read(windowControllerProvider).initialize();
    } catch (_) {
      windowInitFailed = true;
    }

    final BridgeDispatcher dispatcher = BridgeDispatcher(
      resolvedContainer,
      ownsContainer: resolvedOwnsContainer,
    );

    final HeadlessBridgeHost host = HeadlessBridgeHost._(
      container: resolvedContainer,
      dispatcher: dispatcher,
      channel: channel,
    );

    await host._attach(windowInitFailed: windowInitFailed);
    return host;
  }

  Future<void> _attach({required bool windowInitFailed}) async {
    channel.setMethodCallHandler(_handleMethodCall);

    _eventsSub = dispatcher.events.listen((BridgeEvent event) {
      if (_disposed) {
        return;
      }
      // SEAM3-002: synchronously disable hardware tilt immediately on lock/wipe.
      if (event.event == 'vault:locked' && _lastSentTiltEnabled) {
        _lastSentTiltEnabled = false;
        unawaited(_invokeHostVoid('setTiltEnabled', false));
      }
      unawaited(_invokeHostVoid('onEvent', event.toJsonString()));
    });

    // SEAM3-002: never blind-emit `setTiltEnabled(true)` at startup before
    // vault unlock & prefs hydration; read all 5 NotifierProviders directly so
    // transitions are 100% synchronous with zero Riverpod lazy-Provider staleness.
    void syncTilt([Object? _, Object? _]) {
      if (_disposed) {
        return;
      }
      final bool next = computeEffectiveTiltEnabled(
        userEnabled: container.read(tiltParallaxEnabledProvider),
        isUnlocked: container.read(vaultSessionProvider).isUnlocked,
        reducedMotion: container.read(reducedMotionProvider),
        themeId: container.read(themeIdProvider),
        isForeground: container.read(appForegroundProvider),
      );
      if (_lastSentTiltEnabled == next) {
        return;
      }
      _lastSentTiltEnabled = next;
      unawaited(_invokeHostVoid('setTiltEnabled', next));
    }

    _tiltSubs
      ..add(container.listen<bool>(tiltParallaxEnabledProvider, syncTilt))
      ..add(container.listen<Object?>(vaultSessionProvider, syncTilt))
      ..add(container.listen<bool>(reducedMotionProvider, syncTilt))
      ..add(container.listen<String>(themeIdProvider, syncTilt))
      ..add(container.listen<bool>(appForegroundProvider, syncTilt));

    await _invokeHostVoid('bridgeReady', <String, Object?>{
      'pid': pid,
      'platform': Platform.operatingSystem,
      'tsMs': container.read(clockProvider)().millisecondsSinceEpoch,
      if (windowInitFailed) 'windowInitError': true,
    });
  }

  Future<Object?> _handleMethodCall(MethodCall call) async {
    if (_disposed) {
      throw PlatformException(
        code: 'DISPOSED',
        message: 'HeadlessBridgeHost has been disposed.',
      );
    }

    switch (call.method) {
      case 'dispatchJson':
        final Object? rawArgs = call.arguments;
        if (rawArgs is! String) {
          return const BridgeResponse.err(
            id: '',
            error: BridgeError(
              code: BridgeErrorCode.badRequest,
              message: 'Request payload must be a JSON string.',
            ),
          ).toJsonString();
        }
        return dispatcher.dispatchJson(rawArgs);

      case 'hostLifecycle':
        final Object? rawState = call.arguments;
        if (rawState == 'paused') {
          final BridgeResponse response = await dispatcher.dispatch(
            const BridgeRequest(
              id: 'host_pause',
              method: 'vault.onAppPaused',
            ),
          );
          return response.ok;
        }
        if (rawState == 'resumed') {
          final BridgeResponse response = await dispatcher.dispatch(
            const BridgeRequest(
              id: 'host_resume',
              method: 'vault.onAppResumed',
            ),
          );
          return response.ok;
        }
        throw PlatformException(
          code: 'INVALID_ARGUMENT',
          message: 'hostLifecycle expects "paused" or "resumed".',
        );

      default:
        throw MissingPluginException(
          'Unsupported bridge host method: ${call.method}',
        );
    }
  }

  Future<void> _invokeHostVoid(String method, [Object? arguments]) async {
    if (_disposed) {
      return;
    }
    try {
      await channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Tolerated in unit tests without a native host MethodChannel handler.
    } on PlatformException {
      // Tolerated during native host teardown.
    }
  }

  /// Cancels subscriptions, clears the channel handler, and disposes the
  /// underlying [BridgeDispatcher] (and owned [ProviderContainer]).
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    channel.setMethodCallHandler(null);
    for (final ProviderSubscription<Object?> sub in _tiltSubs) {
      sub.close();
    }
    _tiltSubs.clear();
    await _eventsSub?.cancel();
    _eventsSub = null;
    await dispatcher.dispose();
  }
}
