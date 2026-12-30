// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/domain/vault/passphrase_policy.dart';
import 'package:periodiq/domain/vault/vault_lock_controller.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

void main() {
  group('VaultLockController', () {
    test('cold launch defaults to locked when noPassphraseEnabled is false', () {
      final controller = VaultLockController(
        noPassphraseEnabled: false,
      );
      expect(controller.state, VaultState.locked);
      expect(controller.noPassphraseEnabled, isFalse);
    });

    test('stays unlocked at 299s and locks at 300s with callback', () {
      var now = DateTime.utc(2026, 12, 11, 10, 0, 0);
      var lockCalls = 0;

      final controller = VaultLockController(
        clock: () => now,
        onLockCallback: () => lockCalls++,
        noPassphraseEnabled: false,
      );

      controller.onUnlocked();
      expect(controller.state, VaultState.unlocked);

      controller.onAppPaused();
      now = now.add(const Duration(seconds: 299));
      controller.onAppResumed();
      expect(controller.state, VaultState.unlocked);
      expect(lockCalls, 0);

      controller.onAppPaused();
      now = now.add(const Duration(seconds: 300));
      controller.onAppResumed();
      expect(controller.state, VaultState.locked);
      expect(lockCalls, 1);

      // Subsequent lockNow when already locked does not fire callback again.
      controller.lockNow();
      expect(lockCalls, 1);
    });

    test('locks when elapsed exceeds 300s', () {
      var now = DateTime.utc(2026, 12, 11, 10, 0, 0);
      var lockCalls = 0;
      final controller = VaultLockController(
        clock: () => now,
        onLockCallback: () => lockCalls++,
      );
      controller.onUnlocked();
      controller.onAppPaused();
      now = now.add(const Duration(seconds: 450));
      controller.onAppResumed();

      expect(controller.state, VaultState.locked);
      expect(lockCalls, 1);
    });

    test('stays unlocked after >= 300s when noPassphraseEnabled is true', () {
      var now = DateTime.utc(2026, 12, 11, 10, 0, 0);
      var lockCalls = 0;

      final controller = VaultLockController(
        clock: () => now,
        onLockCallback: () => lockCalls++,
        noPassphraseEnabled: false,
      );
      controller.onUnlocked();
      controller.setNoPassphraseEnabled(true);
      expect(controller.noPassphraseEnabled, isTrue);

      controller.onAppPaused();
      now = now.add(const Duration(seconds: 600));
      controller.onAppResumed();

      expect(controller.state, VaultState.unlocked);
      expect(lockCalls, 0);

      // Disabling resumes 300s auto-lock protection.
      controller.setNoPassphraseEnabled(false);
      controller.onAppPaused();
      now = now.add(const Duration(seconds: 300));
      controller.onAppResumed();

      expect(controller.state, VaultState.locked);
      expect(lockCalls, 1);
    });

    test('fails closed on wall-clock rollback and supports monotonic clock (CRV-004)', () {
      var now = DateTime.utc(2026, 12, 11, 10, 0, 0);
      var lockCalls = 0;
      final wallController = VaultLockController(
        clock: () => now,
        onLockCallback: () => lockCalls++,
      );
      wallController.onUnlocked();
      wallController.onAppPaused();
      now = now.subtract(const Duration(seconds: 10));
      wallController.onAppResumed();
      expect(wallController.state, VaultState.locked);
      expect(lockCalls, 1);

      var mono = const Duration(seconds: 100);
      var monoLocks = 0;
      final monoController = VaultLockController(
        monotonicClock: () => mono,
        onLockCallback: () => monoLocks++,
      );
      monoController.onUnlocked();
      monoController.onAppPaused();
      mono = const Duration(seconds: 399);
      monoController.onAppResumed();
      expect(monoController.state, VaultState.unlocked);
      expect(monoLocks, 0);
      monoController.onAppPaused();
      mono = const Duration(seconds: 699);
      monoController.onAppResumed();
      expect(monoController.state, VaultState.locked);
      expect(monoLocks, 1);
    });

    test('resetToUninitialized resets state, mode, pausedAt and notifies callback if unlocked', () {
      final now = DateTime.utc(2026, 12, 11, 10, 0, 0);
      var lockCalls = 0;
      final controller = VaultLockController(
        clock: () => now,
        onLockCallback: () => lockCalls++,
        noPassphraseEnabled: false,
      );

      controller.onUnlocked();
      controller.setNoPassphraseEnabled(true);
      controller.onAppPaused();
      expect(controller.state, VaultState.unlocked);
      expect(controller.noPassphraseEnabled, isTrue);
      expect(controller.pausedAt, now);

      controller.resetToUninitialized();
      expect(controller.state, VaultState.uninitialized);
      expect(controller.noPassphraseEnabled, isFalse);
      expect(controller.pausedAt, isNull);
      expect(lockCalls, 1);

      // Resetting while already locked does not fire a redundant callback.
      controller.resetToUninitialized();
      expect(lockCalls, 1);
    });
  });

  group('NoPassphraseRiskAck', () {
    test('rejects default/unconfirmed and single-factor acks with riskAckRequired (CRV-005)', () {
      const emptyAck = NoPassphraseRiskAck();
      expect(emptyAck.isValid, isFalse);
      expect(
        emptyAck.ensureValid,
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.riskAckRequired,
          ),
        ),
      );

      const boolOnlyAck = NoPassphraseRiskAck(
        understoodLocalDiskExposure: true,
      );
      expect(boolOnlyAck.isValid, isFalse);

      const phraseOnlyAck = NoPassphraseRiskAck(
        acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
      );
      expect(phraseOnlyAck.isValid, isFalse);

      const legacyTokenAck = NoPassphraseRiskAck(
        understoodLocalDiskExposure: true,
        acknowledgedPhrase: NoPassphraseRiskAck.requiredConfirmationPhrase,
      );
      expect(legacyTokenAck.isValid, isFalse);

      const wrongPhraseAck = NoPassphraseRiskAck(
        understoodLocalDiskExposure: true,
        acknowledgedPhrase: 'wrong phrase',
      );
      expect(wrongPhraseAck.isValid, isFalse);
    });

    test('accepts dual-factor ack and rejects cross-locale mismatch', () {
      const dualEn = NoPassphraseRiskAck(
        understoodLocalDiskExposure: true,
        acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
      );
      expect(dualEn.isValid, isTrue);
      expect(() => dualEn.ensureValid(localeCode: 'en'), returnsNormally);
      expect(
        () => dualEn.ensureValid(localeCode: 'zh-CN'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.riskAckRequired,
          ),
        ),
      );

      const dualZh = NoPassphraseRiskAck(
        understoodLocalDiskExposure: true,
        acknowledgedPhrase: NoPassphraseRiskAck.zhCnConfirmationPhrase,
      );
      expect(dualZh.isValid, isTrue);
      expect(() => dualZh.ensureValid(localeCode: 'zh-CN'), returnsNormally);
    });

    test('matchesLocalizedPhrase enforces zh-CN exact match and Latin normalization', () {
      expect(
        NoPassphraseRiskAck.canonicalPhraseForLocale('zh-CN'),
        '我已知晓免密保查看的隐私风险并自愿开启',
      );
      expect(
        NoPassphraseRiskAck.canonicalPhraseForLocale('en'),
        'I understand the privacy risk of disabling passphrase lock',
      );
      expect(
        NoPassphraseRiskAck.canonicalPhraseForLocale('es'),
        'Entiendo el riesgo de privacidad al desactivar el bloqueo',
      );
      expect(
        NoPassphraseRiskAck.canonicalPhraseForLocale('fr-FR'),
        NoPassphraseRiskAck.enConfirmationPhrase,
      );

      // zh-CN: exact match only.
      expect(
        NoPassphraseRiskAck.matchesLocalizedPhrase(
          input: '我已知晓免密保查看的隐私风险并自愿开启',
          localeCode: 'zh-CN',
        ),
        isTrue,
      );
      for (final badZh in <String>[
        ' 我已知晓免密保查看的隐私风险并自愿开启',
        '我已知晓免密保查看的隐私风险并自愿开启 ',
        '我已知晓免密保查看的隐私风险并自愿开启。',
        '我已知晓 免密保查看的隐私风险并自愿开启',
        NoPassphraseRiskAck.requiredConfirmationPhrase,
      ]) {
        expect(
          NoPassphraseRiskAck.matchesLocalizedPhrase(
            input: badZh,
            localeCode: 'zh-CN',
          ),
          isFalse,
          reason: 'badZh="$badZh"',
        );
      }

      // en & es: case-insensitive, trimmed, collapsed multi-spaces.
      expect(
        NoPassphraseRiskAck.matchesLocalizedPhrase(
          input: '  i   UNDERSTAND  the privacy risk\tof disabling passphrase lock ',
          localeCode: 'en',
        ),
        isTrue,
      );
      expect(
        NoPassphraseRiskAck.matchesLocalizedPhrase(
          input: '  entiendo  EL RIESGO   de privacidad al desactivar el bloqueo ',
          localeCode: 'es',
        ),
        isTrue,
      );

      // Legacy English token and wrong-locale phrases MUST be rejected.
      for (final locale in <String>['zh-CN', 'en', 'es']) {
        expect(
          NoPassphraseRiskAck.matchesLocalizedPhrase(
            input: NoPassphraseRiskAck.requiredConfirmationPhrase,
            localeCode: locale,
          ),
          isFalse,
          reason: 'locale=$locale should reject legacy token',
        );
      }
      expect(
        NoPassphraseRiskAck.matchesLocalizedPhrase(
          input: NoPassphraseRiskAck.esConfirmationPhrase,
          localeCode: 'en',
        ),
        isFalse,
      );
      expect(
        NoPassphraseRiskAck.matchesLocalizedPhrase(
          input: NoPassphraseRiskAck.enConfirmationPhrase,
          localeCode: 'es',
        ),
        isFalse,
      );
    });

    test('isValid requires understoodLocalDiskExposure and canonical localized phrase', () {
      for (final phrase in <String>[
        NoPassphraseRiskAck.zhCnConfirmationPhrase,
        '  i   understand the PRIVACY risk of disabling passphrase lock ',
        '  ENTIENDO el riesgo de privacidad al desactivar el bloqueo  ',
      ]) {
        final ack = NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: phrase,
        );
        expect(ack.isValid, isTrue, reason: 'phrase="$phrase"');
        expect(ack.ensureValid, returnsNormally);
      }

      // Non-empty invalid phrases must fail even with understoodLocalDiskExposure: true.
      for (final badPhrase in <String>[
        '我已知晓免密保查看的隐私风险并自愿开启 ',
        '我已知晓免密保查看的隐私风险并自愿开启。',
        'I understand the privacy risk',
      ]) {
        final ack = NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: badPhrase,
        );
        expect(ack.isValid, isFalse, reason: 'badPhrase="$badPhrase"');
      }
    });
  });

  group('PassphrasePolicy', () {
    test('enforces length, non-blank, trim, invisible chars, and weak-pattern rules (CRV-010)', () {
      expect(PassphrasePolicy.minChars, 6);
      expect(PassphrasePolicy.maxChars, 128);

      // Invalid cases
      for (final bad in <String>[
        '',
        '      ',
        '\t\n  \r',
        '12345',
        '123456',
        '654321',
        'abcdef',
        'qwerty',
        'password',
        '     a',
        'a     ',
        '  goodpass',
        'goodpass  ',
        'a\u200B\u200B\u200B\u200B\u200B',
        'good\u200Bpass',
        'good\u0000pass',
        'aaaaaa',
        '🌙🌙🌙🌙🌙🌙',
        '${'a' * 128}b', // 129 chars
        '🌙' * 5, // 5 code points (10 UTF-16 code units)
      ]) {
        expect(PassphrasePolicy.isValid(bad), isFalse, reason: 'bad="$bad"');
        expect(
          () => PassphrasePolicy.validate(bad),
          throwsA(
            isA<DomainError>().having(
              (DomainError e) => e.code,
              'code',
              DomainErrorCode.invalidPassphrase,
            ),
          ),
        );
      }

      // Valid cases
      for (final good in <String>[
        'alpha-passphrase',
        'ab1234',
        '🌙⭐1234', // 6 code points
        '${'a' * 127}b', // 128 code points
      ]) {
        expect(PassphrasePolicy.isValid(good), isTrue, reason: 'good="$good"');
        expect(() => PassphrasePolicy.validate(good), returnsNormally);
      }
    });
  });
}
