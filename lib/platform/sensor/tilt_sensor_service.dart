// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Normalized tilt parallax deflection in `[-1.0, 1.0]` along X and Y axes.
@immutable
final class TiltSample {
  const TiltSample(this.dx, this.dy);

  static const TiltSample zero = TiltSample(0.0, 0.0);

  final double dx;
  final double dy;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TiltSample && other.dx == dx && other.dy == dy;

  @override
  int get hashCode => Object.hash(dx, dy);
}

/// Platform-isolated zero-permission tilt parallax stream contract.
abstract interface class TiltSensorService {
  /// Whether the active platform provides hardware tilt parallax input.
  bool get isSupported;

  /// Probes actual hardware sensor availability on supported platforms.
  Future<bool> checkAvailability();

  /// Broadcast or single-subscription tilt sample stream.
  ///
  /// Cancelling the active subscription MUST immediately release the native
  /// hardware sensor listener (`V4-D12` zero background power draw).
  Stream<TiltSample> get stream;
}

/// Android tilt parallax backed by the `io.github.yui0818.periodiq/tilt_sensor`
/// EventChannel wire protocol (`listen` / `cancel` + standard envelope frames),
/// degrading silently without `FlutterError` when no native host is attached.
final class AndroidTiltSensorService implements TiltSensorService {
  AndroidTiltSensorService({
    String channelName = defaultChannelName,
    String bridgeChannelName = defaultBridgeChannelName,
    this.targetPlatformOverride,
  })  : _channelName = channelName,
        _methodChannel = MethodChannel(channelName),
        _bridgeChannel = MethodChannel(bridgeChannelName);

  static const String defaultChannelName =
      'io.github.yui0818.periodiq/tilt_sensor';
  static const String defaultBridgeChannelName =
      'io.github.yui0818.periodiq/bridge';

  final String _channelName;
  final MethodChannel _methodChannel;
  final MethodChannel _bridgeChannel;
  final TargetPlatform? targetPlatformOverride;

  @override
  bool get isSupported =>
      !kIsWeb &&
      (targetPlatformOverride ?? defaultTargetPlatform) ==
          TargetPlatform.android;

  @override
  Future<bool> checkAvailability() async {
    if (!isSupported) {
      return false;
    }
    try {
      final bool? available =
          await _bridgeChannel.invokeMethod<bool>('hasAnyTiltSensor');
      return available ?? true;
    } on MissingPluginException {
      // Older/test hosts without `hasAnyTiltSensor` fall back to platform flag.
      return true;
    } on PlatformException {
      return false;
    }
  }

  @override
  Stream<TiltSample> get stream {
    if (!isSupported) {
      return const Stream<TiltSample>.empty();
    }
    const StandardMethodCodec codec = StandardMethodCodec();
    late final StreamController<TiltSample> controller;
    bool nativeListening = false;
    bool cancelled = false;

    Future<void> invokeNativeCancel() async {
      try {
        await _methodChannel.invokeMethod<void>('cancel');
      } on MissingPluginException {
        // Tolerated when host detaches during teardown.
      } on PlatformException {
        // Tolerated when host detaches during teardown.
      }
    }

    controller = StreamController<TiltSample>(
      onListen: () async {
        if (cancelled || controller.isClosed) {
          return;
        }
        final BinaryMessenger messenger =
            ServicesBinding.instance.defaultBinaryMessenger;
        messenger.setMessageHandler(_channelName, (ByteData? reply) async {
          if (reply == null || cancelled || controller.isClosed) {
            return null;
          }
          try {
            final Object? decoded = codec.decodeEnvelope(reply);
            if (decoded is List && decoded.length >= 2) {
              final double rawX = (decoded[0] as num?)?.toDouble() ?? 0.0;
              final double rawY = (decoded[1] as num?)?.toDouble() ?? 0.0;
              if (rawX.isFinite && rawY.isFinite) {
                controller.add(
                  TiltSample(rawX.clamp(-1.0, 1.0), rawY.clamp(-1.0, 1.0)),
                );
              }
            }
          } on PlatformException catch (error, stackTrace) {
            // Stop streaming and release hardware listener on native error envelope (`AND-003`).
            cancelled = true;
            messenger.setMessageHandler(_channelName, null);
            if (nativeListening) {
              nativeListening = false;
              unawaited(invokeNativeCancel());
            }
            if (!controller.isClosed) {
              controller.addError(error, stackTrace);
              unawaited(controller.close());
            }
          } catch (_) {
            // Malformed sensor frame is ignored safely.
          }
          return null;
        });
        try {
          await _methodChannel.invokeMethod<void>('listen');
          if (cancelled || controller.isClosed) {
            // Cancelled while `listen` was in flight: immediately release sensor (`AND-003`).
            messenger.setMessageHandler(_channelName, null);
            await invokeNativeCancel();
            return;
          }
          nativeListening = true;
        } on MissingPluginException {
          messenger.setMessageHandler(_channelName, null);
        } on PlatformException {
          messenger.setMessageHandler(_channelName, null);
        }
      },
      onCancel: () async {
        cancelled = true;
        final BinaryMessenger messenger =
            ServicesBinding.instance.defaultBinaryMessenger;
        messenger.setMessageHandler(_channelName, null);
        if (nativeListening) {
          nativeListening = false;
          await invokeNativeCancel();
        }
        if (!controller.isClosed) {
          await controller.close();
        }
      },
    );
    return controller.stream;
  }
}

/// Zero-overhead no-op implementation for Windows desktop and tests.
final class NoopTiltSensorService implements TiltSensorService {
  const NoopTiltSensorService();

  @override
  bool get isSupported => false;

  @override
  Future<bool> checkAvailability() async => false;

  @override
  Stream<TiltSample> get stream => const Stream<TiltSample>.empty();
}

/// Deterministic controllable [TiltSensorService] for `V4-D12` hibernation tests.
final class FakeTiltSensorService implements TiltSensorService {
  FakeTiltSensorService({this.isSupported = true}) {
    _controller = StreamController<TiltSample>.broadcast(
      onListen: () {
        _activeListeners += 1;
        _totalSubscriptions += 1;
      },
      onCancel: () {
        _activeListeners = (_activeListeners - 1).clamp(0, 1 << 20);
      },
    );
  }

  late final StreamController<TiltSample> _controller;

  @override
  final bool isSupported;

  @override
  Future<bool> checkAvailability() async => isSupported;

  int _activeListeners = 0;
  int _totalSubscriptions = 0;

  int get activeListenerCount => _activeListeners;
  int get totalSubscriptions => _totalSubscriptions;

  @override
  Stream<TiltSample> get stream => _controller.stream;

  void emit(TiltSample sample) {
    if (!_controller.isClosed) {
      _controller.add(sample);
    }
  }

  Future<void> dispose() => _controller.close();
}
