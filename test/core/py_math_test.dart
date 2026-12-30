// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';

void main() {
  group('PyMath.roundTo', () {
    test('matches Python exact binary HALF_EVEN boundaries', () {
      expect(PyMath.roundTo(2.675, 2), 2.67);
      expect(PyMath.roundTo(2.345, 2), 2.35);
      expect(PyMath.roundTo(4.125, 2), 4.12);
      expect(PyMath.roundTo(0.625, 2), 0.62);
      expect(PyMath.roundTo(-2.675, 2), -2.67);
      expect(PyMath.roundTo(-2.345, 2), -2.35);
      expect(PyMath.roundTo(-4.125, 2), -4.12);
      expect(PyMath.roundTo(-0.625, 2), -0.62);

      expect(PyMath.roundTo(2.5, 0), 2.0);
      expect(PyMath.roundTo(3.5, 0), 4.0);
      expect(PyMath.roundTo(-2.5, 0), -2.0);
      expect(PyMath.roundTo(-3.5, 0), -4.0);
    });

    test('supports negative digits', () {
      expect(PyMath.roundTo(1250.0, -2), 1200.0);
      expect(PyMath.roundTo(1350.0, -2), 1400.0);
      expect(PyMath.roundTo(-1250.0, -2), -1200.0);
      expect(PyMath.roundTo(1234.56, -1), 1230.0);
      expect(PyMath.roundTo(1.5, -500), 0.0);
    });

    test('preserves IEEE-754 +0.0 and -0.0 sign bit matching Python 3.14 (AL1-011)', () {
      final posZero = PyMath.roundTo(0.0, 2);
      final negZero = PyMath.roundTo(-0.0, 2);
      final negTiny = PyMath.roundTo(-0.001, 2);
      final negHalf = PyMath.roundTo(-0.5, 0);

      expect(posZero, 0.0);
      expect(posZero.isNegative, isFalse);
      expect(negZero, 0.0);
      expect(negZero.isNegative, isTrue);
      expect(negTiny, 0.0);
      expect(negTiny.isNegative, isTrue);
      expect(negHalf, 0.0);
      expect(negHalf.isNegative, isTrue);
    });

    test('handles subnormals, overflow, and rejects non-finite doubles', () {
      final minPos = PyMath.roundTo(double.minPositive, 2);
      final negMinPos = PyMath.roundTo(-double.minPositive, 2);
      expect(minPos, 0.0);
      expect(minPos.isNegative, isFalse);
      expect(negMinPos, 0.0);
      expect(negMinPos.isNegative, isTrue);
      expect(PyMath.roundTo(double.minPositive, 324), 5e-324);
      expect(PyMath.roundTo(-double.minPositive, 324), -5e-324);

      expect(
        () => PyMath.roundTo(double.maxFinite, -308),
        throwsRangeError,
      );
      expect(
        () => PyMath.roundTo(-double.maxFinite, -308),
        throwsRangeError,
      );
      expect(PyMath.roundTo(double.maxFinite, -309), 0.0);
      expect(PyMath.roundTo(-double.maxFinite, -309).isNegative, isTrue);

      expect(() => PyMath.roundTo(double.nan, 2), throwsArgumentError);
      expect(() => PyMath.roundTo(double.infinity, 2), throwsArgumentError);
      expect(
        () => PyMath.roundTo(double.negativeInfinity, 2),
        throwsArgumentError,
      );
    });
  });

  group('PyMath.fixedFormat', () {
    test('formats HALF_EVEN fixed-point strings matching Python', () {
      expect(PyMath.fixedFormat(0.625, 2), '0.62');
      expect(PyMath.fixedFormat(2.675, 2), '2.67');
      expect(PyMath.fixedFormat(2.345, 2), '2.35');
      expect(PyMath.fixedFormat(4.125, 2), '4.12');
      expect(PyMath.fixedFormat(-2.675, 2), '-2.67');
      expect(PyMath.fixedFormat(-2.345, 2), '-2.35');

      expect(PyMath.fixedFormat(5.0, 0), '5');
      expect(PyMath.fixedFormat(2.5, 0), '2');
      expect(PyMath.fixedFormat(3.5, 0), '4');
      expect(PyMath.fixedFormat(-2.5, 0), '-2');
      expect(PyMath.fixedFormat(-3.5, 0), '-4');
      expect(PyMath.fixedFormat(0.05, 3), '0.050');
    });

    test('preserves negative zero matching Python 3.14 and handles subnormals & invalid args', () {
      expect(PyMath.fixedFormat(0.0, 2), '0.00');
      expect(PyMath.fixedFormat(-0.0, 2), '-0.00');
      expect(PyMath.fixedFormat(-0.001, 2), '-0.00');
      expect(PyMath.fixedFormat(-0.5, 0), '-0');
      expect(PyMath.fixedFormat(double.minPositive, 2), '0.00');
      expect(PyMath.fixedFormat(-double.minPositive, 2), '-0.00');

      expect(() => PyMath.fixedFormat(1.0, -1), throwsRangeError);
      expect(() => PyMath.fixedFormat(double.nan, 2), throwsArgumentError);
      expect(() => PyMath.fixedFormat(double.infinity, 2), throwsArgumentError);
    });
  });

  group('PyMath.generalFormat', () {
    test('matches %.6g thresholds, trailing-zero stripping, and scientific', () {
      expect(PyMath.generalFormat(1e-5), '1e-05');
      expect(PyMath.generalFormat(1e-4), '0.0001');
      expect(PyMath.generalFormat(999999.0), '999999');
      expect(PyMath.generalFormat(1000000.0), '1e+06');
      expect(PyMath.generalFormat(29.0), '29');
      expect(PyMath.generalFormat(5.26), '5.26');
      expect(PyMath.generalFormat(-5.26), '-5.26');
      expect(PyMath.generalFormat(0.0), '0');
      expect(PyMath.generalFormat(-0.0), '-0');
      expect(PyMath.generalFormat(999999.6), '1e+06');
      expect(PyMath.generalFormat(0.00009999999), '0.0001');
      expect(PyMath.generalFormat(100.0, sigDigits: 2), '1e+02');
      expect(PyMath.generalFormat(123.456, sigDigits: 4), '123.5');
    });

    test('handles subnormals and rejects non-finite doubles', () {
      expect(PyMath.generalFormat(double.minPositive), '4.94066e-324');
      expect(PyMath.generalFormat(-double.minPositive), '-4.94066e-324');

      expect(() => PyMath.generalFormat(double.nan), throwsArgumentError);
      expect(() => PyMath.generalFormat(double.infinity), throwsArgumentError);
      expect(
        () => PyMath.generalFormat(double.negativeInfinity),
        throwsArgumentError,
      );
      expect(
        () => PyMath.generalFormat(1.0, sigDigits: 0),
        throwsRangeError,
      );
    });
  });

  group('PyMath.roundHalfEven & intRound', () {
    test('rounds ties to even and handles zero/non-finite/overflow', () {
      expect(PyMath.roundHalfEven(2.5), 2);
      expect(PyMath.roundHalfEven(3.5), 4);
      expect(PyMath.roundHalfEven(-2.5), -2);
      expect(PyMath.roundHalfEven(-3.5), -4);
      expect(PyMath.roundHalfEven(-0.5), 0);
      expect(PyMath.roundHalfEven(0.0), 0);
      expect(PyMath.roundHalfEven(-0.0), 0);

      expect(PyMath.intRound(2.5), 2);
      expect(PyMath.intRound(3.5), 4);
      expect(PyMath.intRound(-3.5), -4);

      expect(() => PyMath.roundHalfEven(double.nan), throwsArgumentError);
      expect(() => PyMath.roundHalfEven(double.infinity), throwsArgumentError);
      expect(() => PyMath.roundHalfEven(1e25), throwsRangeError);
    });
  });

  group('PyMath.median', () {
    test('handles empty, odd, even, and preserves caller list order', () {
      expect(PyMath.median(const <double>[]), isNaN);
      expect(PyMath.median(const <double>[7.0]), 7.0);
      expect(PyMath.median(const <double>[5.0, 1.0, 3.0]), 3.0);
      expect(PyMath.median(const <double>[10.0, 2.0, 4.0, 6.0]), 5.0);

      final input = <double>[9.0, 1.0, 5.0, 3.0];
      expect(PyMath.median(input), 4.0);
      expect(input, <double>[9.0, 1.0, 5.0, 3.0]);
    });
  });

  group('PyMath text, calendar, and SQLite UTC helpers', () {
    test('unicodeCodePointLength counts Unicode scalar values, not UTF-16 units', () {
      expect(PyMath.unicodeCodePointLength(''), 0);
      expect(PyMath.unicodeCodePointLength('PeriodIQ'), 8);
      expect(PyMath.unicodeCodePointLength('你好世界'), 4);

      const emoji = '🌸';
      expect(emoji.length, 2); // UTF-16 surrogate pair
      expect(PyMath.unicodeCodePointLength(emoji), 1);

      const mixed = 'a🌸中';
      expect(mixed.length, 4);
      expect(PyMath.unicodeCodePointLength(mixed), 3);
    });

    test('daysBetween and date parser delegates match CalendarDate', () {
      final a = CalendarDate(2026, 1, 29);
      final b = CalendarDate(2026, 1, 1);
      expect(PyMath.daysBetween(b, a), 28);
      expect(PyMath.daysBetween(a, b), -28);

      expect(
        PyMath.parseIsoDate('2026-09-02 12:34:56'),
        CalendarDate(2026, 9, 2),
      );
      expect(
        PyMath.parseDateStrictIso('2026-09-02'),
        CalendarDate(2026, 9, 2),
      );
      expect(PyMath.parseDateStrictIso('20260902'), isNull);
      expect(
        PyMath.parseDateFromIsoFormat('2020-W53-1'),
        CalendarDate(2020, 12, 28),
      );
    });

    test('formatSqliteUtc converts to UTC and formats YYYY-MM-DD HH:MM:SS', () {
      expect(
        PyMath.formatSqliteUtc(DateTime.utc(2026, 9, 2, 5, 4, 3)),
        '2026-09-02 05:04:03',
      );
      final parsedWithOffset = DateTime.parse('2026-09-02T01:04:03+08:00');
      expect(
        PyMath.formatSqliteUtc(parsedWithOffset),
        '2026-09-01 17:04:03',
      );
      final local = DateTime(2026, 5, 10, 14, 20, 30);
      final expectedUtc = local.toUtc();
      final expectedStr =
          '${expectedUtc.year.toString().padLeft(4, '0')}-'
          '${expectedUtc.month.toString().padLeft(2, '0')}-'
          '${expectedUtc.day.toString().padLeft(2, '0')} '
          '${expectedUtc.hour.toString().padLeft(2, '0')}:'
          '${expectedUtc.minute.toString().padLeft(2, '0')}:'
          '${expectedUtc.second.toString().padLeft(2, '0')}';
      expect(PyMath.formatSqliteUtc(local), expectedStr);
    });
  });
}
