// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/rules/csv_cycle_codec.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

void main() {
  group('CsvCycleCodec', () {
    test('parses 2-column CSV with BOM, header skip, YYYY/M/D, arbitrary order', () {
      const csv = '\uFEFF'
          '开始日期,结束日期,ignored\r\n'
          '\r\n'
          '2026/3/2,2026-3-6,extra\r\n'
          '"2026-1-1",\r\n'
          '2026/02/01,2026/02/05\r\n';

      final result = CsvCycleCodec.parse(csv);
      expect(result.isSevenColumn, isFalse);
      expect(result.dailyRecords, isEmpty);
      expect(result.cycles.length, 3);

      expect(result.cycles[0].periodStart, CalendarDate(2026, 3, 2));
      expect(result.cycles[0].periodEnd, CalendarDate(2026, 3, 6));
      expect(result.cycles[0].periodDays, 5);

      expect(result.cycles[1].periodStart, CalendarDate(2026, 1, 1));
      expect(result.cycles[1].periodEnd, isNull);
      expect(result.cycles[1].periodDays, isNull);

      expect(result.cycles[2].periodStart, CalendarDate(2026, 2, 1));
      expect(result.cycles[2].periodEnd, CalendarDate(2026, 2, 5));
      expect(result.cycles[2].periodDays, 5);
    });

    test('parses headerless 2-column CSV and rejects invalid dates', () {
      const csv = '2024/2/29,2024/3/3\n';
      final result = CsvCycleCodec.parse(csv);
      expect(result.cycles.single.periodStart, CalendarDate(2024, 2, 29));
      expect(result.cycles.single.periodDays, 4);

      expect(
        () => CsvCycleCodec.parse('start,end\n2026-02-29,2026-03-02\n'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.invalidImport,
          ),
        ),
      );
    });

    test('exports cycles ascending as 7-col CSV and round-trips cleanly', () {
      final today = CalendarDate(2026, 6, 3);
      final cycles = <Cycle>[
        // Intentionally unsorted input
        Cycle(periodStart: CalendarDate(2026, 6, 1), periodEnd: null),
        Cycle(
          periodStart: CalendarDate(2026, 5, 1),
          periodEnd: CalendarDate(2026, 5, 3),
          periodDays: 3,
        ),
      ];
      final daily = <DailyRecord>[
        DailyRecord(
          recordDate: CalendarDate(2026, 5, 1),
          painPresent: true,
          painLevel: 4,
          flowLevel: 5,
          moodLevel: 6,
          moodTags: const <String>['calm'],
        ),
        DailyRecord(
          recordDate: CalendarDate(2026, 6, 2),
          painPresent: false,
          flowLevel: 2,
          moodLevel: 7,
        ),
      ];

      final exported = CsvCycleCodec.exportCycles(
        cycles: cycles,
        dailyRecords: daily,
        today: today,
      );

      expect(exported.startsWith('\uFEFF${CsvCycleCodec.header7Col}\r\n'), isTrue);
      // moodTags must never be present in CSV export.
      expect(exported.contains('calm'), isFalse);

      // Shuffle data rows (keep header first) to verify arbitrary row order on 7-col parse.
      final rawLines = exported.substring(1).split('\r\n');
      final shuffled =
          '\uFEFF${rawLines.first}\r\n${rawLines.sublist(1).reversed.join('\r\n')}';

      final roundTrip = CsvCycleCodec.parse(shuffled);
      expect(roundTrip.isSevenColumn, isTrue);
      expect(roundTrip.cycles.length, 2);
      expect(roundTrip.cycles[0].periodStart, CalendarDate(2026, 5, 1));
      expect(roundTrip.cycles[0].periodEnd, CalendarDate(2026, 5, 3));
      expect(roundTrip.cycles[0].periodDays, 3);

      expect(roundTrip.cycles[1].periodStart, CalendarDate(2026, 6, 1));
      expect(roundTrip.cycles[1].periodEnd, isNull);
      expect(roundTrip.cycles[1].periodDays, isNull);

      expect(roundTrip.dailyRecords.length, 2);
      expect(roundTrip.dailyRecords[0].painPresent, isTrue);
      expect(roundTrip.dailyRecords[0].painLevel, 4);
      expect(roundTrip.dailyRecords[1].painPresent, isFalse);
      expect(roundTrip.dailyRecords[1].painLevel, isNull);
    });

    test('RFC 4180 cell escaping quotes commas, quotes, newlines, and formula prefixes', () {
      expect(CsvCycleCodec.escapeCell('plain'), 'plain');
      expect(CsvCycleCodec.escapeCell('a,b'), '"a,b"');
      expect(CsvCycleCodec.escapeCell('say "hi"'), '"say ""hi"""');
      expect(CsvCycleCodec.escapeCell('line1\nline2'), '"line1\nline2"');
      expect(CsvCycleCodec.escapeCell('=SUM(A1)'), "'=SUM(A1)");
      expect(CsvCycleCodec.escapeCell('+1'), "'+1");
      expect(CsvCycleCodec.escapeCell('-1'), "'-1");
      expect(CsvCycleCodec.escapeCell('@cmd'), "'@cmd");
    });

    test('rejects overflowing pain_level digits and trailing chars after closing quote', () {
      const hugePainCsv =
          'record_date,period_start,period_end,pain_present,pain_level,flow_level,mood_level\n'
          '2026-05-01,1,1,1,99999999999999999999999999,5,5\n';
      expect(
        () => CsvCycleCodec.parse(hugePainCsv),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.invalidImport,
          ),
        ),
      );

      const trailingAfterQuote = 'start,end\n"2026-05-01"junk,2026-05-05\n';
      expect(
        () => CsvCycleCodec.parse(trailingAfterQuote),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.invalidImport,
          ),
        ),
      );
    });

    test('rejects overlapping cycles on export and guards huge open-cycle expansion', () {
      final today = CalendarDate(2026, 6, 3);
      expect(
        () => CsvCycleCodec.exportCycles(
          cycles: <Cycle>[
            Cycle(
              periodStart: CalendarDate(2026, 5, 1),
              periodEnd: CalendarDate(2026, 5, 5),
            ),
            Cycle(
              periodStart: CalendarDate(2026, 5, 4),
              periodEnd: CalendarDate(2026, 5, 8),
            ),
          ],
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.invalidImport,
          ),
        ),
      );

      expect(
        () => CsvCycleCodec.exportCycles(
          cycles: <Cycle>[
            Cycle(periodStart: CalendarDate(2000, 1, 1), periodEnd: null),
          ],
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.invalidImport,
          ),
        ),
      );
    });
  });
}
