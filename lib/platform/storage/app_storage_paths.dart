// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter/services.dart';

/// Resolved platform filesystem directories for encrypted vault storage,
/// automatic snapshots, and optional legacy v3 `app.db` migration.
final class AppStorageLocations {
  const AppStorageLocations({
    required this.dataDirPath,
    required this.legacyV3DbPath,
    required this.snapshotsDirPath,
  });

  final String dataDirPath;
  final String legacyV3DbPath;
  final String snapshotsDirPath;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppStorageLocations &&
          dataDirPath == other.dataDirPath &&
          legacyV3DbPath == other.legacyV3DbPath &&
          snapshotsDirPath == other.snapshotsDirPath;

  @override
  int get hashCode =>
      Object.hash(dataDirPath, legacyV3DbPath, snapshotsDirPath);

  @override
  String toString() =>
      'AppStorageLocations(dataDirPath: $dataDirPath, '
      'legacyV3DbPath: $legacyV3DbPath, '
      'snapshotsDirPath: $snapshotsDirPath)';
}

/// Platform-isolated resolver for PeriodIQ application data directories.
abstract interface class AppStoragePaths {
  Future<AppStorageLocations> resolve();
}

/// Native [AppStoragePaths] backed by a Flutter [MethodChannel].
final class MethodChannelAppStoragePaths implements AppStoragePaths {
  MethodChannelAppStoragePaths({MethodChannel? channel})
      : _channel = channel ?? _defaultChannel;

  static const String channelName = 'io.github.yui0818.periodiq/storage';

  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;

  @override
  Future<AppStorageLocations> resolve() async {
    final Map<Object?, Object?>? raw =
        await _channel.invokeMethod<Map<Object?, Object?>>('resolveLocations');
    if (raw == null) {
      throw StateError('Storage channel returned null locations.');
    }
    final String dataDirPath = _requireNonEmptyString(raw, 'dataDirPath');
    final String legacyV3DbPath = _requireNonEmptyString(raw, 'legacyV3DbPath');
    final String snapshotsDirPath =
        _requireNonEmptyString(raw, 'snapshotsDirPath');
    return AppStorageLocations(
      dataDirPath: dataDirPath,
      legacyV3DbPath: legacyV3DbPath,
      snapshotsDirPath: snapshotsDirPath,
    );
  }

  static String _requireNonEmptyString(
    Map<Object?, Object?> raw,
    String key,
  ) {
    final Object? value = raw[key];
    if (value is! String || value.trim().isEmpty) {
      throw StateError('Missing or invalid storage location field: $key');
    }
    return value;
  }
}

/// Deterministic [AppStoragePaths] implementation for temporary test directories.
final class FixedAppStoragePaths implements AppStoragePaths {
  const FixedAppStoragePaths(this.locations);

  final AppStorageLocations locations;

  @override
  Future<AppStorageLocations> resolve() async => locations;
}
