// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:periodiq/domain/reminder/reminder_models.dart';

import 'window_controller.dart';

/// Native Windows Win32/DWM [WindowController] backed by a MethodChannel.
class WindowsWindowController implements WindowController {
  WindowsWindowController({MethodChannel? channel})
      : _channel = channel ?? _defaultChannel;

  static const MethodChannel _defaultChannel = MethodChannel(
    'io.github.yui0818.periodiq/window',
  );

  final MethodChannel _channel;
  final StreamController<bool> _maximizedController =
      StreamController<bool>.broadcast();
  final StreamController<bool> _trayHiddenController =
      StreamController<bool>.broadcast();
  final StreamController<void> _trayLockController =
      StreamController<void>.broadcast();
  final StreamController<void> _systemResumeController =
      StreamController<void>.broadcast();

  bool _initialized = false;
  bool _disposed = false;

  @override
  bool get supportsCustomChrome => true;

  @override
  bool get supportsTray => true;

  @override
  Stream<bool> get maximizedChanges => _maximizedController.stream;

  @override
  Stream<bool> get trayHiddenChanges => _trayHiddenController.stream;

  @override
  Stream<void> get trayLockRequests => _trayLockController.stream;

  @override
  Stream<void> get systemResumes => _systemResumeController.stream;

  @override
  Future<void> initialize() async {
    if (_initialized || _disposed) {
      return;
    }
    _initialized = true;
    _channel.setMethodCallHandler(_handleNativeMethodCall);
  }

  Future<void> _handleNativeMethodCall(MethodCall call) async {
    if (_disposed) {
      return;
    }
    switch (call.method) {
      case 'onMaximizedChanged':
        final Object? arg = call.arguments;
        if (arg is bool) {
          _maximizedController.add(arg);
        }
      case 'onTrayHiddenChanged':
        final Object? arg = call.arguments;
        if (arg is bool) {
          _trayHiddenController.add(arg);
        }
      case 'onTrayLockRequested':
        _trayLockController.add(null);
      case 'onSystemResumed':
        _systemResumeController.add(null);
    }
  }

  @override
  Future<void> startDragging() => _invokeVoid('startDragging');

  @override
  Future<void> minimize() => _invokeVoid('minimize');

  @override
  Future<void> toggleMaximize() => _invokeVoid('toggleMaximize');

  @override
  Future<bool> isMaximized() async {
    if (_disposed) {
      return false;
    }
    try {
      final bool? result = await _channel.invokeMethod<bool>('isMaximized');
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> close() => _invokeVoid('close');

  @override
  Future<void> setDarkAppearance(bool isDark) =>
      _invokeVoid('setDarkAppearance', isDark);

  @override
  Future<void> setBackInterceptEnabled(bool enabled) =>
      _invokeVoid('setBackInterceptEnabled', enabled);

  @override
  Future<void> setCloseAction(WindowCloseAction action) =>
      _invokeVoid('setCloseAction', action.wireValue);

  @override
  Future<void> setTrayLocale(String localeCode) =>
      _invokeVoid('setTrayLocale', localeCode);

  @override
  Future<void> showNotification({
    required String title,
    required String body,
  }) =>
      _invokeVoid(
        'showNotification',
        <String, Object?>{'title': title, 'body': body},
      );

  @override
  Future<void> exitApp() => _invokeVoid('exitApp');

  Future<void> _invokeVoid(String method, [Object? arguments]) async {
    if (_disposed) {
      return;
    }
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Tolerated in headless/unit test environments without native runner.
    } on PlatformException {
      // Tolerated if window is already tearing down.
    }
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _channel.setMethodCallHandler(null);
    unawaited(_maximizedController.close());
    unawaited(_trayHiddenController.close());
    unawaited(_trayLockController.close());
    unawaited(_systemResumeController.close());
  }
}
