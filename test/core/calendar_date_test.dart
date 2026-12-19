// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';

void main() {
  group('CalendarDate validation & calendar helpers', () {
    test('accepts valid boundary and leap-year dates', () {
      expect(CalendarDate(1, 1, 1).toIso(), '0001-01-01');
      expect(CalendarDate(9999, 12, 31).toIso(), '9999-12-31');
      expect(CalendarDate(2024, 2, 29).toIso(), '2024-02-29');
      expect(CalendarDate(2000, 2, 29).toIso(), '2000-02-29');
    });

    test('rejects out-of-range years, months, and days', () {
      expect(() => CalendarDate(0, 1, 1), throwsRangeError);
      expect(() => CalendarDate(-1, 1, 1), throwsRangeError);
      expect(() => CalendarDate(10000, 1, 1), throwsRangeError);
      expect(() => CalendarDate(2026, 0, 1), throwsRangeError);
      expect(() => CalendarDate(2026, 13, 1), throwsRangeError);
      expect(() => CalendarDate(2026, 1, 0), throwsRangeError);
      expect(() => CalendarDate(2026, 1, 32), throwsRangeError);
      expect(() => CalendarDate(2026, 4, 31), throwsRangeError);
      expect(() => CalendarDate(2025, 2, 29), throwsRangeError);
      expect(() => CalendarDate(1900, 2, 29), throwsRangeError);
      expect(() => CalendarDate(2100, 2, 29), throwsRangeError);
      expect(() => CalendarDate(2024, 2, 30), throwsRangeError);
    });

    test('isLeapYear and daysInMonth follow Gregorian rules', () {
      expect(CalendarDate.isLeapYear(2000), isTrue);
      expect(CalendarDate.isLeapYear(2024), isTrue);
      expect(CalendarDate.isLeapYear(2400), isTrue);
      expect(CalendarDate.isLeapYear(1900), isFalse);
      expect(CalendarDate.isLeapYear(2100), isFalse);
      expect(CalendarDate.isLeapYear(2025), isFalse);

      expect(CalendarDate.daysInMonth(2024, 2), 29);
      expect(CalendarDate.daysInMonth(2025, 2), 28);
      expect(CalendarDate.daysInMonth(1900, 2), 28);
      expect(CalendarDate.daysInMonth(2000, 2), 29);
      expect(CalendarDate.daysInMonth(2026, 1), 31);
      expect(CalendarDate.daysInMonth(2026, 4), 30);
      expect(() => CalendarDate.daysInMonth(2026, 0), throwsRangeError);
      expect(() => CalendarDate.daysInMonth(2026, 13), throwsRangeError);
    });
  });

  group('CalendarDate DST-free arithmetic & comparisons', () {
    test('plusDays, minusDays, and daysUntil handle leap and month rollovers', () {
      final feb28Leap = CalendarDate(2024, 2, 28);
      expect(feb28Leap.plusDays(1), CalendarDate(2024, 2, 29));
      expect(feb28Leap.plusDays(2), CalendarDate(2024, 3, 1));
      expect(CalendarDate(2024, 3, 1).minusDays(2), feb28Leap);

      final feb28Common = CalendarDate(2025, 2, 28);
      expect(feb28Common.plusDays(1), CalendarDate(2025, 3, 1));

      expect(CalendarDate(2025, 12, 31).plusDays(1), CalendarDate(2026, 1, 1));
      expect(CalendarDate(2026, 1, 1).minusDays(1), CalendarDate(2025, 12, 31));
      expect(feb28Common.plusDays(0), same(feb28Common));
      expect(feb28Common.plusDays(-27), CalendarDate(2025, 2, 1));
      expect(feb28Common.minusDays(-1), CalendarDate(2025, 3, 1));

      // DST transition dates in US & Europe remain exact calendar-day steps.
      expect(
        CalendarDate(2026, 3, 7).daysUntil(CalendarDate(2026, 3, 9)),
        2,
      );
      expect(
        CalendarDate(2026, 10, 31).daysUntil(CalendarDate(2026, 11, 2)),
        2,
      );
      expect(
        CalendarDate(2026, 1, 10).daysUntil(CalendarDate(2026, 1, 1)),
        -9,
      );
      expect(
        CalendarDate(2026, 1, 1).daysUntil(CalendarDate(2026, 1, 1)),
        0,
      );
    });

    test('arithmetic enforces 0001-01-01..9999-12-31 bounds', () {
      expect(() => CalendarDate(1, 1, 1).minusDays(1), throwsRangeError);
      expect(() => CalendarDate(9999, 12, 31).plusDays(1), throwsRangeError);
    });

    test('comparison operators, equality, hashCode, isoWeekday, and toString', () {
      final d1 = CalendarDate(2026, 5, 10);
      final d1Copy = CalendarDate(2026, 5, 10);
      final d2 = CalendarDate(2026, 5, 11);
      final d3 = CalendarDate(2026, 6, 1);

      expect(d1, equals(d1Copy));
      expect(d1.hashCode, equals(d1Copy.hashCode));
      expect(d1 == d2, isFalse);

      expect(d1 < d2, isTrue);
      expect(d1 <= d1Copy, isTrue);
      expect(d1 <= d2, isTrue);
      expect(d2 > d1, isTrue);
      expect(d2 >= d1, isTrue);
      expect(d1 >= d1Copy, isTrue);
      expect(d2.compareTo(d3), lessThan(0));
      expect(d3.compareTo(d1), greaterThan(0));
      expect(d1.compareTo(d1Copy), 0);

      expect(d1.toIso(), '2026-05-10');
      expect(d1.toString(), '2026-05-10');

      expect(CalendarDate(1970, 1, 1).isoWeekday, 4); // Thursday
      expect(CalendarDate(1, 1, 1).isoWeekday, 1); // Monday
      expect(CalendarDate(2020, 12, 28).isoWeekday, 1); // Monday
      expect(CalendarDate(2026, 12, 31).isoWeekday, 4); // Thursday
      expect(CalendarDate(2026, 12, 13).isoWeekday, 7); // Sunday
    });
  });

  group('CalendarDate parsers', () {
    test('tryParseStrictIso accepts only YYYY-MM-DD in 0001..9999', () {
      expect(
        CalendarDate.tryParseStrictIso('2026-09-02'),
        CalendarDate(2026, 9, 2),
      );
      expect(
        CalendarDate.tryParseStrictIso('0001-01-01'),
        CalendarDate(1, 1, 1),
      );
      expect(
        CalendarDate.tryParseStrictIso('9999-12-31'),
        CalendarDate(9999, 12, 31),
      );
      expect(
        CalendarDate.tryParseStrictIso('2024-02-29'),
        CalendarDate(2024, 2, 29),
      );

      expect(CalendarDate.tryParseStrictIso('20260902'), isNull);
      expect(CalendarDate.tryParseStrictIso('2026-W36-3'), isNull);
      expect(CalendarDate.tryParseStrictIso('2026-09-02 10:00:00'), isNull);
      expect(CalendarDate.tryParseStrictIso('2026-09-02ABC'), isNull);
      expect(CalendarDate.tryParseStrictIso('2026-9-2'), isNull);
      expect(CalendarDate.tryParseStrictIso('0000-01-01'), isNull);
      expect(CalendarDate.tryParseStrictIso('10000-01-01'), isNull);
      expect(CalendarDate.tryParseStrictIso('2025-02-29'), isNull);
      expect(CalendarDate.tryParseStrictIso(null), isNull);
      expect(CalendarDate.tryParseStrictIso(20260902), isNull);
    });

    test('tryParseIsoFormat matches Python 3.11+ date.fromisoformat', () {
      expect(
        CalendarDate.tryParseIsoFormat('2026-09-02'),
        CalendarDate(2026, 9, 2),
      );
      expect(
        CalendarDate.tryParseIsoFormat('20260902'),
        CalendarDate(2026, 9, 2),
      );
      expect(
        CalendarDate.tryParseIsoFormat('2024-02-29'),
        CalendarDate(2024, 2, 29),
      );
      expect(
        CalendarDate.tryParseIsoFormat('20240229'),
        CalendarDate(2024, 2, 29),
      );
      expect(
        CalendarDate.tryParseIsoFormat('2020-W53-1'),
        CalendarDate(2020, 12, 28),
      );
      expect(
        CalendarDate.tryParseIsoFormat('2026-W53-4'),
        CalendarDate(2026, 12, 31),
      );
      expect(
        CalendarDate.tryParseIsoFormat('0001-W01-1'),
        CalendarDate(1, 1, 1),
      );
      expect(
        CalendarDate.tryParseIsoFormat('9999-W52-5'),
        CalendarDate(9999, 12, 31),
      );

      expect(CalendarDate.tryParseIsoFormat('2025-W53-1'), isNull);
      expect(CalendarDate.tryParseIsoFormat('2025-W00-1'), isNull);
      expect(CalendarDate.tryParseIsoFormat('2025-W02-8'), isNull);
      expect(CalendarDate.tryParseIsoFormat('2025-W02-0'), isNull);
      expect(CalendarDate.tryParseIsoFormat('2025-w02-1'), isNull);
      expect(CalendarDate.tryParseIsoFormat('0000-01-01'), isNull);
      expect(CalendarDate.tryParseIsoFormat('00000101'), isNull);
      expect(CalendarDate.tryParseIsoFormat('10000-01-01'), isNull);
      expect(CalendarDate.tryParseIsoFormat('2025-02-29'), isNull);
      expect(CalendarDate.tryParseIsoFormat('20250229'), isNull);
      expect(CalendarDate.tryParseIsoFormat('9999-W52-6'), isNull);
      expect(CalendarDate.tryParseIsoFormat('2026-09-02T00:00:00'), isNull);
      expect(CalendarDate.tryParseIsoFormat(null), isNull);
      expect(CalendarDate.tryParseIsoFormat(12345), isNull);
    });

    test('tryParseLenientIso parses first 10 chars of DB timestamps', () {
      expect(
        CalendarDate.tryParseLenientIso('2026-09-02 14:30:00'),
        CalendarDate(2026, 9, 2),
      );
      expect(
        CalendarDate.tryParseLenientIso('2026-09-02T14:30:00Z'),
        CalendarDate(2026, 9, 2),
      );
      expect(
        CalendarDate.tryParseLenientIso('2026-09-02'),
        CalendarDate(2026, 9, 2),
      );

      expect(CalendarDate.tryParseLenientIso(null), isNull);
      expect(CalendarDate.tryParseLenientIso(''), isNull);
      expect(CalendarDate.tryParseLenientIso('2026-09'), isNull);
      expect(CalendarDate.tryParseLenientIso('0000-01-01 00:00:00'), isNull);
      expect(CalendarDate.tryParseLenientIso('2025-02-29 00:00:00'), isNull);
    });

    test('parse returns CalendarDate or throws FormatException', () {
      expect(CalendarDate.parse('2026-12-11'), CalendarDate(2026, 12, 11));
      expect(() => CalendarDate.parse('2025-02-29'), throwsFormatException);
      expect(() => CalendarDate.parse('20261211'), throwsFormatException);
      expect(() => CalendarDate.parse('not-a-date'), throwsFormatException);
    });
  });
}
