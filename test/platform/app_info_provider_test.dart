// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/platform/app_info/app_info_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('stripBuildMetadata & AppInfoProvider', () {
    test('stripBuildMetadata removes +buildMetadata and preserves prerelease suffixes', () {
      expect(stripBuildMetadata('1.2.3+45'), equals('1.2.3'));
      expect(stripBuildMetadata('1.2.3-rc.1+45'), equals('1.2.3-rc.1'));
      expect(stripBuildMetadata('1.2.3-test'), equals('1.2.3-test'));
      expect(stripBuildMetadata('  1.2.3+45  '), equals('1.2.3'));
      expect(stripBuildMetadata('+45'), equals(''));
      expect(stripBuildMetadata('   '), equals(''));
    });

    test('pubspec.yaml version strips cleanly without build metadata', () {
      final String pubspec = File('pubspec.yaml').readAsStringSync();
      final RegExpMatch? match =
          RegExp(r'^version:\s*([^\s#]+)', multiLine: true).firstMatch(pubspec);
      expect(match, isNotNull);
      final String rawVersion = match!.group(1)!;
      final String clean = stripBuildMetadata(rawVersion);
      expect(clean, isNotEmpty);
      expect(clean.contains('+'), isFalse);
      expect(RegExp(r'^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$').hasMatch(clean), isTrue);
    });

    test('MethodChannelAppInfoProvider strips +buildMetadata and handles errors', () async {
      const MethodChannel channel =
          MethodChannel(MethodChannelAppInfoProvider.channelName);
      String? mockVersion = '2.5.0+99';

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        expect(call.method, equals('getVersionName'));
        if (mockVersion == '__missing__') {
          throw MissingPluginException();
        }
        return mockVersion;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final provider = MethodChannelAppInfoProvider(channel: channel);
      expect(await provider.getVersionName(), equals('2.5.0'));

      mockVersion = '2.5.0-beta.2+108';
      expect(await provider.getVersionName(), equals('2.5.0-beta.2'));

      mockVersion = '2.5.0-test';
      expect(await provider.getVersionName(), equals('2.5.0-test'));

      mockVersion = '   ';
      expect(await provider.getVersionName(), isNull);

      mockVersion = null;
      expect(await provider.getVersionName(), isNull);

      mockVersion = '__missing__';
      expect(await provider.getVersionName(), isNull);
    });
  });
}
