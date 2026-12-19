// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/entities/daily_journal.dart';
import 'package:periodiq/domain/rules/daily_journal_gate.dart';
import 'package:periodiq/domain/rules/daily_record_gate.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

void main() {
  final today = CalendarDate(2026, 12, 11);
  final yesterday = CalendarDate(2026, 12, 10);
  final twoDaysAgo = CalendarDate(2026, 12, 9);
  final tomorrow = CalendarDate(2026, 12, 12);

  group('DailyRecordGate', () {
    test('short-circuits in exact 4-step order without calling isPeriodDay', () {
      var periodCheckCalled = false;
      bool failIfCalled(CalendarDate d) {
        periodCheckCalled = true;
        return true;
      }

      // Step 1: invalid field (bidirectional pain violation)
      expect(
        () => DailyRecordGate.validate(
          painPresent: false,
          painLevel: 3,
          flowLevel: 5,
          moodLevel: 5,
          day: twoDaysAgo, // even though step 3 would also fail
          today: today,
          isPeriodDay: failIfCalled,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );
      expect(periodCheckCalled, isFalse);

      // Step 1: painPresent=true with null painLevel
      expect(
        () => DailyRecordGate.validate(
          painPresent: true,
          painLevel: null,
          flowLevel: 5,
          moodLevel: 5,
          day: today,
          today: today,
          isPeriodDay: failIfCalled,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );
      expect(periodCheckCalled, isFalse);

      // Step 2: future date -> validationError before dailyWindow/isPeriodDay
      expect(
        () => DailyRecordGate.validate(
          painPresent: false,
          painLevel: null,
          flowLevel: 4,
          moodLevel: 6,
          day: tomorrow,
          today: today,
          isPeriodDay: failIfCalled,
        ),
        throwsA(
          isA<DomainError>()
              .having(
                (DomainError e) => e.code,
                'code',
                DomainErrorCode.validationError,
              )
              .having((DomainError e) => e.field, 'field', 'record_date'),
        ),
      );
      expect(periodCheckCalled, isFalse);

      // Step 3: outside 2-day window -> dailyWindow before isPeriodDay
      expect(
        () => DailyRecordGate.validate(
          painPresent: false,
          painLevel: null,
          flowLevel: 4,
          moodLevel: 6,
          day: twoDaysAgo,
          today: today,
          isPeriodDay: failIfCalled,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.dailyWindow,
          ),
        ),
      );
      expect(periodCheckCalled, isFalse);

      // Step 4: non-period day -> notPeriodDay (now isPeriodDay IS invoked)
      expect(
        () => DailyRecordGate.validate(
          painPresent: false,
          painLevel: null,
          flowLevel: 4,
          moodLevel: 6,
          day: yesterday,
          today: today,
          isPeriodDay: (CalendarDate d) {
            periodCheckCalled = true;
            return false;
          },
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.notPeriodDay,
          ),
        ),
      );
      expect(periodCheckCalled, isTrue);
    });

    test('accepts today and yesterday when valid and isPeriodDay is true', () {
      final rec = DailyRecordGate.validate(
        painPresent: true,
        painLevel: 7,
        flowLevel: 6,
        moodLevel: 4,
        moodTags: const <String>['calm', 'cramps'],
        day: yesterday,
        today: today,
        isPeriodDay: (CalendarDate d) => d == yesterday,
      );
      expect(rec.recordDate, yesterday);
      expect(rec.painPresent, isTrue);
      expect(rec.painLevel, 7);
      expect(rec.flowLevel, 6);
      expect(rec.moodLevel, 4);
      expect(rec.moodTags, const <String>['calm', 'cramps']);
    });

    test('validates all 18 controlled mood tags, max 8 unique, dirty decode', () {
      expect(DailyRecordGate.allowedMoodTagIds.length, 18);

      final all18 = DailyRecordGate.allowedMoodTagIds.toList();
      expect(
        DailyRecordGate.validateMoodTags(all18.take(8).toList()).length,
        8,
      );
      expect(
        DailyRecordGate.validateMoodTags(all18.skip(8).take(8).toList()).length,
        8,
      );
      expect(
        DailyRecordGate.validateMoodTags(all18.skip(16).toList()).length,
        2,
      );

      // > 8 rejected
      expect(
        () => DailyRecordGate.validateMoodTags(all18.take(9).toList()),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      // Duplicate rejected
      expect(
        () => DailyRecordGate.validateMoodTags(const <String>['calm', 'calm']),
        throwsA(isA<DomainError>()),
      );

      // Unknown rejected
      expect(
        () => DailyRecordGate.validateMoodTags(const <String>['unknown_tag']),
        throwsA(isA<DomainError>()),
      );

      // Encode & decode round-trip + dirty JSON fallback
      final encoded =
          DailyRecordGate.encodeMoodTags(const <String>['happy', 'fatigue']);
      expect(
        DailyRecordGate.decodeMoodTags(encoded),
        const <String>['happy', 'fatigue'],
      );
      expect(DailyRecordGate.decodeMoodTags(null), isEmpty);
      expect(DailyRecordGate.decodeMoodTags(''), isEmpty);
      expect(DailyRecordGate.decodeMoodTags('not-json'), isEmpty);
      expect(DailyRecordGate.decodeMoodTags('{"a":1}'), isEmpty);
      expect(DailyRecordGate.decodeMoodTags('["calm", 42]'), isEmpty);
    });
  });

  group('DailyJournalGate', () {
    test('allows 1000 emoji code points and rejects 1001', () {
      final emoji1000 = List<String>.filled(1000, '\u{1F319}').join();
      final emoji1001 = '$emoji1000\u{1F319}';

      final ok = DailyJournalGate.validate(
        note: emoji1000,
        day: today,
        today: today,
      );
      expect(ok, isNotNull);
      expect(ok!.codePointLength, DailyJournal.maxCodePoints);

      expect(
        () => DailyJournalGate.validate(
          note: emoji1001,
          day: today,
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );
    });

    test('enforces today-only write, future validation, blank=null, verbatim', () {
      // Yesterday is readonly
      expect(
        () => DailyJournalGate.validate(
          note: 'yesterday entry',
          day: yesterday,
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.journalReadonly,
          ),
        ),
      );

      // Tomorrow is validationError
      expect(
        () => DailyJournalGate.validate(
          note: 'future entry',
          day: tomorrow,
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      // Over-limit on yesterday fails step 1 (validationError) before step 3
      final emoji1001 = List<String>.filled(1001, '\u{1F319}').join();
      expect(
        () => DailyJournalGate.validate(
          note: emoji1001,
          day: yesterday,
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      // Null or whitespace-only returns null
      expect(
        DailyJournalGate.validate(note: null, day: today, today: today),
        isNull,
      );
      expect(
        DailyJournalGate.validate(note: '   \n\t ', day: today, today: today),
        isNull,
      );

      // Non-blank preserved verbatim without trimming
      const rawNote = '  quiet evening  ';
      final saved = DailyJournalGate.validate(
        note: rawNote,
        day: today,
        today: today,
      );
      expect(saved, isNotNull);
      expect(saved!.note, rawNote);
    });
  });
}
