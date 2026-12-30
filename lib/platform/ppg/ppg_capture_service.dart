// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Runtime camera permission state for optional `#6` PPG capture.
enum PpgPermissionStatus { granted, denied, unavailable }

/// Scalar-only frame summary emitted at ~30 Hz from RAM ROI computation.
///
/// Zero camera pixels or image frames ever cross the platform boundary.
@immutable
final class PpgRawSample {
  const PpgRawSample({
    required this.timestampMs,
    required this.redMean,
    required this.saturatedRatio,
    required this.elapsedMs,
    this.lumaFrame,
    this.lumaSize = 0,
    this.greenMean,
    this.blueMean,
    this.fingerCovered,
    this.aeLocked = false,
  });

  final int timestampMs;
  final double redMean;
  final double saturatedRatio;
  final int elapsedMs;
  final String? lumaFrame;
  final int lumaSize;
  final double? greenMean;
  final double? blueMean;
  final bool? fingerCovered;
  final bool aeLocked;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PpgRawSample &&
          other.timestampMs == timestampMs &&
          other.redMean == redMean &&
          other.saturatedRatio == saturatedRatio &&
          other.elapsedMs == elapsedMs &&
          other.lumaFrame == lumaFrame &&
          other.lumaSize == lumaSize &&
          other.greenMean == greenMean &&
          other.blueMean == blueMean &&
          other.fingerCovered == fingerCovered &&
          other.aeLocked == aeLocked;

  @override
  int get hashCode => Object.hash(
        timestampMs,
        redMean,
        saturatedRatio,
        elapsedMs,
        lumaFrame,
        lumaSize,
        greenMean,
        blueMean,
        fingerCovered,
        aeLocked,
      );

  @override
  String toString() =>
      'PpgRawSample(timestampMs: $timestampMs, redMean: $redMean, '
      'greenMean: $greenMean, blueMean: $blueMean, '
      'saturatedRatio: $saturatedRatio, elapsedMs: $elapsedMs, '
      'fingerCovered: $fingerCovered, aeLocked: $aeLocked, '
      'lumaSize: $lumaSize, lumaBytes: ${lumaFrame?.length ?? 0})';
}

/// Platform-isolated rear-camera + torch PPG scalar stream contract.
abstract interface class PpgCaptureService {
  /// Synchronous platform capability flag (`false` on Windows/desktop).
  bool get isAvailable;

  /// Queries native hardware capability (rear camera + torch + YUV_420_888).
  Future<bool> checkAvailability();

  /// Requests runtime `CAMERA` permission only after user opt-in.
  Future<PpgPermissionStatus> requestPermission();

  /// Starts streaming scalar ROI samples up to [maxDurationSec] (clamped `<= 35s`).
  Stream<PpgRawSample> startCapture({int maxDurationSec = 30});

  /// Immediately halts capture, releases camera, and turns off torch.
  Future<void> stopCapture();

  /// Releases all resources held by this service.
  Future<void> dispose();
}

/// Android Camera2 PPG capture backed by `periodiq.v4/ppg` MethodChannel and
/// `periodiq.v4/ppg_stream` EventChannel.
final class AndroidPpgCaptureService implements PpgCaptureService {
  AndroidPpgCaptureService({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    this.targetPlatformOverride,
  })  : _methodChannel = methodChannel ?? _defaultMethodChannel,
        _eventChannel = eventChannel ?? _defaultEventChannel;

  static const String methodChannelName = 'periodiq.v4/ppg';
  static const String eventChannelName = 'periodiq.v4/ppg_stream';
  static const int maxThermalDurationSec = 35;

  static const MethodChannel _defaultMethodChannel =
      MethodChannel(methodChannelName);
  static const EventChannel _defaultEventChannel =
      EventChannel(eventChannelName);

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final TargetPlatform? targetPlatformOverride;

  StreamController<PpgRawSample>? _activeController;
  StreamSubscription<dynamic>? _activeEventSubscription;
  void Function()? _markActiveTerminated;
  int _sessionEpoch = 0;
  bool _disposed = false;

  @override
  bool get isAvailable =>
      !kIsWeb &&
      (targetPlatformOverride ?? defaultTargetPlatform) ==
          TargetPlatform.android;

  @override
  Future<bool> checkAvailability() async {
    if (_disposed || !isAvailable) {
      return false;
    }
    try {
      final bool? available =
          await _methodChannel.invokeMethod<bool>('checkAvailability');
      return available ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<PpgPermissionStatus> requestPermission() async {
    if (_disposed || !isAvailable) {
      return PpgPermissionStatus.unavailable;
    }
    try {
      final String? status =
          await _methodChannel.invokeMethod<String>('requestPermission');
      return switch (status) {
        'granted' => PpgPermissionStatus.granted,
        'denied' => PpgPermissionStatus.denied,
        _ => PpgPermissionStatus.unavailable,
      };
    } on MissingPluginException {
      return PpgPermissionStatus.unavailable;
    } on PlatformException {
      return PpgPermissionStatus.unavailable;
    }
  }

  @override
  Stream<PpgRawSample> startCapture({int maxDurationSec = 30}) {
    if (_disposed || !isAvailable) {
      return const Stream<PpgRawSample>.empty();
    }
    final int clampedDurationSec =
        maxDurationSec.clamp(1, maxThermalDurationSec);

    bool terminated = false;
    late final StreamController<PpgRawSample> controller;
    StreamSubscription<dynamic>? localSub;
    int? myEpoch;

    void markTerminated() {
      terminated = true;
    }

    void clearIfCurrent() {
      if (identical(_activeController, controller)) {
        _activeController = null;
      }
      if (localSub != null && identical(_activeEventSubscription, localSub)) {
        _activeEventSubscription = null;
      }
      if (identical(_markActiveTerminated, markTerminated)) {
        _markActiveTerminated = null;
      }
    }

    controller = StreamController<PpgRawSample>(
      onListen: () async {
        final int epoch = ++_sessionEpoch;
        myEpoch = epoch;
        if (_activeController != null || _activeEventSubscription != null) {
          await _teardownActiveStream(notifyNativeStop: true);
        }
        // Abort if disposed, cancelled, or superseded during async teardown (`PPG-006`).
        if (_disposed || controller.isClosed || terminated || epoch != _sessionEpoch) {
          return;
        }
        _activeController = controller;
        _markActiveTerminated = markTerminated;
        final StreamSubscription<dynamic> sub =
            _eventChannel.receiveBroadcastStream().listen(
          (dynamic event) {
            if (_disposed ||
                controller.isClosed ||
                terminated ||
                epoch != _sessionEpoch) {
              return;
            }
            final PpgRawSample? sample = _parseSample(event);
            if (sample != null) {
              controller.add(sample);
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            terminated = true;
            clearIfCurrent();
            if (!controller.isClosed) {
              controller.addError(error, stackTrace);
              unawaited(controller.close());
            }
          },
          onDone: () {
            terminated = true;
            clearIfCurrent();
            if (!controller.isClosed) {
              unawaited(controller.close());
            }
          },
          cancelOnError: true,
        );
        localSub = sub;
        _activeEventSubscription = sub;

        try {
          final bool? started = await _methodChannel.invokeMethod<bool>(
            'startCapture',
            <String, Object?>{'maxDurationSec': clampedDurationSec},
          );
          if (_disposed || terminated || controller.isClosed || epoch != _sessionEpoch) {
            final bool needNativeStop = started == true &&
                (_disposed ||
                    ((terminated || controller.isClosed) &&
                        epoch == _sessionEpoch));
            terminated = true;
            await sub.cancel();
            clearIfCurrent();
            if (needNativeStop) {
              await _invokeStopCapture();
            }
            if (!controller.isClosed) {
              await controller.close();
            }
            return;
          }
          if (started != true) {
            terminated = true;
            await sub.cancel();
            clearIfCurrent();
            controller.addError(
              PlatformException(
                code: 'UNAVAILABLE',
                message: 'PPG camera capture could not start.',
              ),
            );
            await controller.close();
          }
        } on PlatformException catch (error, stackTrace) {
          if (!terminated && !controller.isClosed) {
            terminated = true;
            await sub.cancel();
            clearIfCurrent();
            controller.addError(error, stackTrace);
            await controller.close();
          } else {
            clearIfCurrent();
          }
        } on MissingPluginException catch (_, stackTrace) {
          if (!terminated && !controller.isClosed) {
            terminated = true;
            await sub.cancel();
            clearIfCurrent();
            controller.addError(
              PlatformException(
                code: 'UNAVAILABLE',
                message: 'PPG capture channel is not attached.',
              ),
              stackTrace,
            );
            await controller.close();
          } else {
            clearIfCurrent();
          }
        }
      },
      onCancel: () async {
        final bool wasTerminated = terminated;
        terminated = true;
        final StreamSubscription<dynamic>? sub = localSub;
        localSub = null;
        clearIfCurrent();
        if (sub != null) {
          try {
            await sub.cancel();
          } catch (_) {
            // Tolerate teardown race when host detaches.
          }
        }
        if (!wasTerminated && myEpoch != null && myEpoch == _sessionEpoch) {
          await _invokeStopCapture();
        }
        if (!controller.isClosed) {
          await controller.close();
        }
      },
    );

    return controller.stream;
  }

  @override
  Future<void> stopCapture() async {
    await _teardownActiveStream(notifyNativeStop: true);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _sessionEpoch += 1;
    await _teardownActiveStream(notifyNativeStop: true);
  }

  Future<void> _teardownActiveStream({required bool notifyNativeStop}) async {
    final void Function()? markTerminated = _markActiveTerminated;
    final StreamSubscription<dynamic>? sub = _activeEventSubscription;
    final StreamController<PpgRawSample>? controller = _activeController;
    _markActiveTerminated = null;
    _activeEventSubscription = null;
    _activeController = null;
    // Mark old session terminated BEFORE closing controller so a later stale
    // `sub1.cancel()` can never stop a newly started session 2 (`PPG-006`).
    markTerminated?.call();

    if (sub != null) {
      try {
        await sub.cancel();
      } catch (_) {
        // Tolerate teardown race.
      }
    }
    if (notifyNativeStop) {
      await _invokeStopCapture();
    }
    if (controller != null && !controller.isClosed) {
      await controller.close();
    }
  }

  Future<void> _invokeStopCapture() async {
    if (!isAvailable) {
      return;
    }
    try {
      await _methodChannel.invokeMethod<void>('stopCapture');
    } on MissingPluginException {
      // Tolerated when host detaches during teardown.
    } on PlatformException {
      // Tolerated when host detaches during teardown.
    }
  }

  static PpgRawSample? _parseSample(dynamic event) {
    if (event is! Map) {
      return null;
    }
    final Object? rawTimestamp = event['timestampMs'];
    final Object? rawRedMean = event['redMean'];
    final Object? rawSaturatedRatio = event['saturatedRatio'];
    final Object? rawElapsedMs = event['elapsedMs'];
    if (rawTimestamp is! num ||
        rawRedMean is! num ||
        rawSaturatedRatio is! num ||
        rawElapsedMs is! num) {
      return null;
    }
    final double redMean = rawRedMean.toDouble();
    final double saturatedRatio = saturatedRatioFromRaw(rawSaturatedRatio);
    final double timestampVal = rawTimestamp.toDouble();
    final double elapsedVal = rawElapsedMs.toDouble();
    if (!redMean.isFinite ||
        !saturatedRatio.isFinite ||
        !timestampVal.isFinite ||
        !elapsedVal.isFinite) {
      return null;
    }

    String? lumaFrame;
    int lumaSize = 0;
    final Object? rawLumaFrame = event['lumaFrame'];
    final Object? rawLumaSize = event['lumaSize'];
    if (rawLumaFrame is String &&
        rawLumaFrame.isNotEmpty &&
        rawLumaFrame.length <= 8192 &&
        rawLumaSize is int &&
        rawLumaSize >= 1 &&
        rawLumaSize <= 64) {
      lumaFrame = rawLumaFrame;
      lumaSize = rawLumaSize;
    }

    double? parseOptionalChannel(Object? raw) {
      if (raw is! num) return null;
      final double v = raw.toDouble();
      if (!v.isFinite) return null;
      return v.clamp(0.0, 255.0);
    }

    final double? greenMean = parseOptionalChannel(event['greenMean']);
    final double? blueMean = parseOptionalChannel(event['blueMean']);
    final Object? rawFingerCovered = event['fingerCovered'];
    final bool? fingerCovered = rawFingerCovered is bool ? rawFingerCovered : null;
    final bool aeLocked = event['aeLocked'] == true;

    final int timestampMs = timestampVal.toInt();
    final int elapsedMs = elapsedVal.toInt();
    return PpgRawSample(
      timestampMs: timestampMs,
      redMean: redMean.clamp(0.0, 255.0),
      saturatedRatio: saturatedRatio.clamp(0.0, 1.0),
      elapsedMs: elapsedMs < 0 ? 0 : elapsedMs,
      lumaFrame: lumaFrame,
      lumaSize: lumaSize,
      greenMean: greenMean,
      blueMean: blueMean,
      fingerCovered: fingerCovered,
      aeLocked: aeLocked,
    );
  }

  static double saturatedRatioFromRaw(num raw) => raw.toDouble();
}

/// Graceful degradation no-op implementation for Windows/desktop and tests.
final class NoopPpgCaptureService implements PpgCaptureService {
  const NoopPpgCaptureService();

  @override
  bool get isAvailable => false;

  @override
  Future<bool> checkAvailability() async => false;

  @override
  Future<PpgPermissionStatus> requestPermission() async =>
      PpgPermissionStatus.unavailable;

  @override
  Stream<PpgRawSample> startCapture({int maxDurationSec = 30}) =>
      const Stream<PpgRawSample>.empty();

  @override
  Future<void> stopCapture() async {}

  @override
  Future<void> dispose() async {}
}

/// Deterministic controllable [PpgCaptureService] for unit and bridge tests.
final class FakePpgCaptureService implements PpgCaptureService {
  FakePpgCaptureService({
    this.isAvailable = true,
    this.hardwareAvailable = true,
    this.permissionResult = PpgPermissionStatus.granted,
  });

  @override
  final bool isAvailable;

  bool hardwareAvailable;
  PpgPermissionStatus permissionResult;

  int checkAvailabilityCount = 0;
  int requestPermissionCount = 0;
  int startCount = 0;
  int stopCount = 0;
  int disposeCount = 0;
  int? lastMaxDurationSec;
  bool isCapturing = false;

  StreamController<PpgRawSample>? _controller;

  @override
  Future<bool> checkAvailability() async {
    checkAvailabilityCount += 1;
    return isAvailable && hardwareAvailable;
  }

  @override
  Future<PpgPermissionStatus> requestPermission() async {
    requestPermissionCount += 1;
    if (!isAvailable || !hardwareAvailable) {
      return PpgPermissionStatus.unavailable;
    }
    return permissionResult;
  }

  @override
  Stream<PpgRawSample> startCapture({int maxDurationSec = 30}) {
    startCount += 1;
    lastMaxDurationSec = maxDurationSec.clamp(1, 35);
    if (!isAvailable || !hardwareAvailable) {
      isCapturing = false;
      return const Stream<PpgRawSample>.empty();
    }
    unawaited(_closeController());
    isCapturing = true;
    late final StreamController<PpgRawSample> controller;
    controller = StreamController<PpgRawSample>(
      onCancel: () {
        isCapturing = false;
        if (!controller.isClosed) {
          unawaited(controller.close());
        }
      },
    );
    _controller = controller;
    return controller.stream;
  }

  void emit(PpgRawSample sample) {
    final StreamController<PpgRawSample>? c = _controller;
    if (c != null && !c.isClosed) {
      c.add(sample);
    }
  }

  void emitError(Object error, [StackTrace? stackTrace]) {
    final StreamController<PpgRawSample>? c = _controller;
    isCapturing = false;
    if (c != null && !c.isClosed) {
      c.addError(error, stackTrace);
      unawaited(c.close());
    }
  }

  Future<void> completeStream() async {
    isCapturing = false;
    await _closeController();
  }

  @override
  Future<void> stopCapture() async {
    stopCount += 1;
    isCapturing = false;
    await _closeController();
  }

  @override
  Future<void> dispose() async {
    disposeCount += 1;
    isCapturing = false;
    await _closeController();
  }

  Future<void> _closeController() async {
    final StreamController<PpgRawSample>? c = _controller;
    _controller = null;
    if (c != null && !c.isClosed) {
      await c.close();
    }
  }
}
