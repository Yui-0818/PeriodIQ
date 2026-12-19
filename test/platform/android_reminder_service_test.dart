// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:periodiq/domain/reminder/reminder_models.dart';
import 'package:periodiq/platform/reminder/reminder_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AndroidReminderService MethodChannel bridge', () {
    const MethodChannel channel = MethodChannel(
      AndroidReminderService.channelName,
    );

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('sends permission request, opaque neutral slots, locale update, and cancelAll',
        () async {
      final List<MethodCall> recorded = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        recorded.add(call);
        if (call.method == 'requestPermission') {
          return 'granted';
        }
        return null;
      });

      final AndroidReminderService service = AndroidReminderService(
        channel: channel,
        targetPlatformOverride: TargetPlatform.android,
      );
      expect(service.isSupported, isTrue);

      final ReminderPermissionStatus perm = await service.requestPermission();
      expect(perm, equals(ReminderPermissionStatus.granted));

      await service.syncSlots(
        slots: const <NeutralReminderSlot>[
          NeutralReminderSlot(
            kind: ReminderKind.upcoming,
            triggerEpochMillis: 1780000000000,
          ),
        ],
        localeCode: 'zh-CN',
      );
      await service.updateLocale('es');
      await service.cancelAll();

      expect(
        recorded.map((MethodCall c) => c.method).toList(),
        equals(<String>[
          'requestPermission',
          'syncSlots',
          'updateLocale',
          'cancelAll',
        ]),
      );

      final Map<Object?, Object?> syncArgs =
          recorded[1].arguments as Map<Object?, Object?>;
      expect(syncArgs['locale'], equals('zh-CN'));
      final List<Object?> wireSlots = syncArgs['slots'] as List<Object?>;
      expect(wireSlots.length, equals(1));
      expect(
        wireSlots.single,
        equals(<String, Object?>{
          'id': 's1',
          'k': 'a',
          'rc': 4201,
          't': 1780000000000,
        }),
      );
    });
  });
}
