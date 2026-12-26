// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/core/sha256_pure.dart';
import 'package:periodiq/core/special_math.dart';

void main() {
  group('Sha256Pure NIST FIPS 180-4 vectors', () {
    test('empty string', () {
      expect(
        Sha256Pure.digestHex(Uint8List(0)),
        equals(
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        ),
      );
    });

    test('abc', () {
      expect(
        Sha256Pure.digestHex(Uint8List.fromList(utf8.encode('abc'))),
        equals(
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
        ),
      );
    });

    test('448-bit message (2-block padding boundary)', () {
      const msg =
          'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq';
      expect(
        Sha256Pure.digestHex(Uint8List.fromList(utf8.encode(msg))),
        equals(
          '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
        ),
      );
    });

    test('896-bit message (multi-block)', () {
      const msg =
          'abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu';
      expect(
        Sha256Pure.digestHex(Uint8List.fromList(utf8.encode(msg))),
        equals(
          'cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1',
        ),
      );
    });

    test('constantTimeHexEquals handles case and mismatches', () {
      const a =
          'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD';
      const b =
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
      const c =
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ae';
      expect(Sha256Pure.constantTimeHexEquals(a, b), isTrue);
      expect(Sha256Pure.constantTimeHexEquals(a, c), isFalse);
      expect(Sha256Pure.constantTimeHexEquals(a, 'short'), isFalse);
    });
  });

  group('PyMath & CalendarDate parity', () {
    test('roundHalfEven banker rounding cliffs', () {
      expect(PyMath.roundHalfEven(26.5), equals(26));
      expect(PyMath.roundHalfEven(27.5), equals(28));
      expect(PyMath.roundHalfEven(28.5), equals(28));
      expect(PyMath.roundHalfEven(29.5), equals(30));
      expect(PyMath.roundHalfEven(-2.5), equals(-2));
      expect(PyMath.roundHalfEven(-3.5), equals(-4));
    });

    test('leap year Feb 29 arithmetic', () {
      final feb29 = CalendarDate(2024, 2, 29);
      expect(feb29.plusDays(1), equals(CalendarDate(2024, 3, 1)));
      expect(feb29.minusDays(1), equals(CalendarDate(2024, 2, 28)));
      expect(
        CalendarDate(2024, 2, 1).daysUntil(CalendarDate(2024, 3, 1)),
        equals(29),
      );
      expect(
        CalendarDate(2025, 2, 1).daysUntil(CalendarDate(2025, 3, 1)),
        equals(28),
      );
    });
  });

  group('SpecialMath sanity & numerical stability', () {
    test('expm1 and log1p round-trip across scales', () {
      for (final x in <double>[
        -1e-12,
        -1e-7,
        -0.1,
        0.0,
        1e-15,
        1e-12,
        1e-7,
        0.1,
        1.0,
        5.0,
      ]) {
        final rt = SpecialMath.log1p(SpecialMath.expm1(x));
        expect(
          (rt - x).abs(),
          lessThanOrEqualTo(1e-14 * math.max(1.0, x.abs())),
          reason: 'x=$x rt=$rt',
        );
      }
    });

    test('logNormalSf stays finite on [-37, 500]', () {
      for (final z in <double>[
        -37.0,
        -10.0,
        -1.0,
        0.0,
        1.0,
        10.0,
        100.0,
        500.0,
      ]) {
        final v = SpecialMath.logNormalSf(z);
        expect(v.isFinite, isTrue, reason: 'z=$z');
        expect(v, lessThanOrEqualTo(0.0));
      }
      expect(SpecialMath.logNormalSf(-40.0), equals(0.0));
    });

    test('lgamma known analytical values', () {
      expect(SpecialMath.lgamma(1.0), closeTo(0.0, 1e-14));
      expect(SpecialMath.lgamma(2.0), closeTo(0.0, 1e-14));
      expect(
        SpecialMath.lgamma(0.5),
        closeTo(0.5 * math.log(math.pi), 1e-14),
      );
      expect(SpecialMath.lgamma(6.0), closeTo(math.log(120.0), 1e-14));
    });

    test('normInv & studentTQuantile symmetry and round-trip', () {
      expect(SpecialMath.normInv(0.5), equals(0.0));
      for (final p in <double>[
        1e-8,
        1e-4,
        0.05,
        0.12,
        0.25,
        0.75,
        0.88,
        0.95,
      ]) {
        final z = SpecialMath.normInv(p);
        final back = SpecialMath.normCdf(z);
        expect((back - p).abs(), lessThanOrEqualTo(1e-13));
      }
      for (final nu in <double>[3.0, 5.0, 12.0, 50.0]) {
        for (final p in <double>[
          0.05,
          0.10,
          0.12,
          0.15,
          0.85,
          0.88,
          0.90,
          0.95,
        ]) {
          final t = SpecialMath.studentTQuantile(p, nu);
          final back = SpecialMath.studentTCdf(t, nu);
          expect((back - p).abs(), lessThanOrEqualTo(1e-10));
        }
      }
    });

    test('hermiteSmoothstep boundary conditions', () {
      expect(SpecialMath.hermiteSmoothstep(0.0), equals(0.0));
      expect(SpecialMath.hermiteSmoothstep(2.0), equals(0.0));
      expect(SpecialMath.hermiteSmoothstep(4.5), closeTo(0.5, 1e-12));
      expect(SpecialMath.hermiteSmoothstep(7.0), equals(1.0));
      expect(SpecialMath.hermiteSmoothstep(15.0), equals(1.0));
    });
  });
}
