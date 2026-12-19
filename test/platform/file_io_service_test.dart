// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:periodiq/platform/file_io/file_io_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MethodChannelFileIoService (Android SAF + Windows COM)', () {
    const MethodChannel channel = MethodChannel(
      MethodChannelFileIoService.channelName,
    );

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('enables native picker and share on Android, picker-only on Windows',
        () {
      final MethodChannelFileIoService android = MethodChannelFileIoService(
        channel: channel,
        targetPlatformOverride: TargetPlatform.android,
      );
      final MethodChannelFileIoService windows = MethodChannelFileIoService(
        channel: channel,
        targetPlatformOverride: TargetPlatform.windows,
      );

      expect(android.supportsNativePicker, isTrue);
      expect(android.supportsNativeShare, isTrue);
      expect(windows.supportsNativePicker, isTrue);
      expect(windows.supportsNativeShare, isFalse);
    });

    test('dispatches Android SAF pick, tooLarge, save, share, and clearCache',
        () async {
      final List<String> calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'pickBackupFile':
            final Map<Object?, Object?> args =
                call.arguments as Map<Object?, Object?>;
            if ((args['maxBytes'] as int) < 100) {
              return <String, Object?>{
                'status': 'tooLarge',
                'sizeBytes': 512,
              };
            }
            final Uint8List data =
                Uint8List.fromList(utf8.encode('{"schema":"v4"}'));
            return <String, Object?>{
              'status': 'ok',
              'fileName': 'backup.json',
              'sizeBytes': data.length,
              'bytes': data,
            };
          case 'saveExportFile':
            return <String, Object?>{
              'status': 'ok',
              'savedPath': 'periodiq_backup_2026-04-01.json',
            };
          case 'shareExportFile':
            return <String, Object?>{
              'status': 'ok',
              'savedPath': 'periodiq_backup_2026-04-01.json',
            };
          case 'clearShareCache':
            return null;
          default:
            return null;
        }
      });

      final MethodChannelFileIoService service = MethodChannelFileIoService(
        channel: channel,
        targetPlatformOverride: TargetPlatform.android,
      );

      final FilePickResult okPick = await service.pickBackupFile(
        format: BackupFileFormat.json,
      );
      expect(okPick.status, equals(FileIoStatus.ok));
      expect(okPick.file?.fileName, equals('backup.json'));
      expect(okPick.file?.decodeUtf8(), equals('{"schema":"v4"}'));

      final FilePickResult tooLargePick = await service.pickBackupFile(
        format: BackupFileFormat.json,
        maxBytes: 16,
      );
      expect(tooLargePick.status, equals(FileIoStatus.tooLarge));
      expect(tooLargePick.sizeBytes, equals(512));

      final FileSaveResult saved = await service.saveExportFile(
        suggestedFileName: 'periodiq_backup_2026-04-01.json',
        content: '{"schema":"v4"}',
        format: BackupFileFormat.json,
      );
      expect(saved.status, equals(FileIoStatus.ok));
      expect(saved.savedPath, equals('periodiq_backup_2026-04-01.json'));

      final FileSaveResult shared = await service.shareExportFile(
        suggestedFileName: 'periodiq_backup_2026-04-01.json',
        content: '{"schema":"v4"}',
        format: BackupFileFormat.json,
      );
      expect(shared.status, equals(FileIoStatus.ok));
      expect(shared.savedPath, equals('periodiq_backup_2026-04-01.json'));

      await service.clearShareCache();

      expect(
        calls,
        equals(<String>[
          'pickBackupFile',
          'pickBackupFile',
          'saveExportFile',
          'shareExportFile',
          'clearShareCache',
        ]),
      );
    });
  });
}
