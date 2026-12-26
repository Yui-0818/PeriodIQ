// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter/services.dart';

/// Strips `+buildMetadata` from a SemVer string while preserving prerelease
/// suffixes (e.g. `4.1.0+41` -> `4.1.0`, `4.1.0-test+41` -> `4.1.0-test`).
String stripBuildMetadata(String raw) {
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return '';
  }
  final int plusIndex = trimmed.indexOf('+');
  return plusIndex < 0 ? trimmed : trimmed.substring(0, plusIndex).trim();
}

/// Platform-isolated contract exposing the native packaged application version
/// (`V4-I04`: single source of truth from `pubspec.yaml` via native runner).
abstract interface class AppInfoProvider {
  Future<String?> getVersionName();
}

/// Native [AppInfoProvider] backed by a Flutter [MethodChannel].
final class MethodChannelAppInfoProvider implements AppInfoProvider {
  MethodChannelAppInfoProvider({MethodChannel? channel})
      : _channel = channel ?? _defaultChannel;

  static const String channelName = 'io.github.yui0818.periodiq/app_info';

  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;

  @override
  Future<String?> getVersionName() async {
    try {
      final String? version =
          await _channel.invokeMethod<String>('getVersionName');
      if (version == null) {
        return null;
      }
      final String stripped = stripBuildMetadata(version);
      return stripped.isEmpty ? null : stripped;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// Deterministic [AppInfoProvider] for unit and widget tests.
final class FixedAppInfoProvider implements AppInfoProvider {
  const FixedAppInfoProvider(this.versionName);

  final String? versionName;

  @override
  Future<String?> getVersionName() async => versionName;
}
