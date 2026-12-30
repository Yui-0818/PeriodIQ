// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/core/sha256_pure.dart';
import 'package:periodiq/core/special_math.dart';

void main() {
  group('SpecialMath AL1-002 / AL1-003 / AL1-004 / AL1-014', () {
    test('AL1-002: logBetainc handles extreme a, b without log1p domain crash', () {
      final v1 = SpecialMath.logBetainc(1e12, 1e12, 0.5);
      expect(v1.isFinite, isTrue);
      expect(v1, closeTo(-math.log(2.0), 1e-12));

      final v2 = SpecialMath.logBetainc(1e12, 1e12, 0.499999);
      expect(v2.isFinite, isTrue);
      expect(v2, lessThan(0.0));
      expect((v2 - (-6.0582110732878105)).abs() / 6.0582110732878105, lessThan(1e-4));

      final v3 = SpecialMath.logBetainc(1e12, 1e12, 0.500001);
      expect(v3.isFinite, isTrue);
      expect(v3, lessThan(0.0));
      expect((v3 - (-0.0023416069119750332)).abs() / 0.0023416069119750332, lessThan(1e-4));

      final v4 = SpecialMath.logBetainc(1e20, 1e8, 0.999999999999);
      expect(v4.isFinite, isTrue);
      expect(v4, lessThanOrEqualTo(0.0));
      expect((v4 - (-0.5318347850091206)).abs() / 0.5318347850091206, lessThan(1e-3));

      expect(SpecialMath.logBetainc(1e308, 1e308, 0.5), closeTo(-math.log(2.0), 1e-12));
      final vExtremeLo = SpecialMath.logBetainc(1e308, 1e308, 0.4);
      final expectedExtremeLo = -1e308 * math.log(0.25 / 0.24);
      expect(vExtremeLo.isFinite, isTrue);
      expect((vExtremeLo - expectedExtremeLo).abs() / expectedExtremeLo.abs(), lessThan(1e-12));
      expect(SpecialMath.logBetainc(1e308, 1e308, 0.6), equals(0.0));
      expect(SpecialMath.logBetainc(double.maxFinite, 10.0, 0.5), equals(double.negativeInfinity));
      expect(SpecialMath.logBetainc(10.0, double.maxFinite, 0.5), equals(0.0));

      expect(SpecialMath.logBetainc(double.nan, 2.0, 0.5).isNaN, isTrue);
      expect(SpecialMath.logBetainc(double.infinity, 2.0, 0.5), double.negativeInfinity);
      expect(SpecialMath.logBetainc(2.0, double.infinity, 0.5), 0.0);
    });

    test('AL1-003: lgamma returns +Infinity at non-positive integer poles and ±Infinity', () {
      for (final z in const <double>[0.0, -1.0, -2.0, -10.0, -100.0]) {
        expect(SpecialMath.lgamma(z), equals(double.infinity), reason: 'z=$z');
      }
      expect(SpecialMath.lgamma(double.infinity), equals(double.infinity));
      expect(SpecialMath.lgamma(double.negativeInfinity), equals(double.infinity));
      expect(SpecialMath.lgamma(double.nan).isNaN, isTrue);
    });

    test('AL1-004: logStudentTSf small-|t| accuracy matches SciPy <= 1e-13', () {
      const cases = <(double t, double nu, double expected)>[
        (-0.01, 100.0, -0.6852198949155839),
        (0.01, 100.0, -0.7011378105450498),
        (-1e-4, 100.0, -0.6930675944897474),
        (1e-4, 100.0, -0.6932267729645899),
        (-1e-8, 100.0, -0.6931471726010215),
        (1e-8, 100.0, -0.693147188518869),
      ];
      for (final (t, nu, expVal) in cases) {
        final got = SpecialMath.logStudentTSf(t, nu);
        final relErr = (got - expVal).abs() / expVal.abs();
        expect(relErr, lessThanOrEqualTo(1e-13), reason: 't=$t, nu=$nu, got=$got, exp=$expVal');
      }
    });

    test('AL1-004: large-nu normal limit, infinite nu, and |t| > 1.34e154 log-scaling', () {
      const z95 = 1.6448536269514722;
      expect(
        (SpecialMath.logStudentTSf(z95, 1e8) - (-2.9957322421230086)).abs() / 2.9957322421230086,
        lessThanOrEqualTo(1e-13),
      );
      expect(
        (SpecialMath.logStudentTSf(z95, 1e16) - (-2.99573227355399)).abs() / 2.99573227355399,
        lessThanOrEqualTo(1e-13),
      );
      expect(
        (SpecialMath.logStudentTSf(z95, double.infinity) - (-2.99573227355399)).abs() / 2.99573227355399,
        lessThanOrEqualTo(1e-13),
      );

      expect(SpecialMath.studentTQuantile(0.95, 1e8), closeTo(1.6448536421891637, 1e-12));
      expect(SpecialMath.studentTQuantile(0.95, 1e16), closeTo(z95, 1e-12));
      expect(SpecialMath.studentTQuantile(0.95, 1e20), closeTo(z95, 1e-12));
      expect(SpecialMath.studentTQuantile(0.95, double.infinity), closeTo(z95, 1e-12));
      expect(SpecialMath.studentTQuantile(0.05, 1e20), closeTo(-z95, 1e-12));

      final logTailHuge = SpecialMath.logStudentTSf(1e155, 5.0);
      expect(logTailHuge.isFinite, isTrue);
      expect(logTailHuge, lessThan(-700.0));

      expect(SpecialMath.tToNormalScore(double.infinity, 5.0), equals(double.infinity));
      expect(SpecialMath.tToNormalScore(double.negativeInfinity, 5.0), equals(double.negativeInfinity));
      final scoreHuge = SpecialMath.tToNormalScore(1e155, 5.0);
      expect(scoreHuge.isFinite, isTrue);
      expect(scoreHuge, greaterThan(50.0));
      expect(SpecialMath.tToNormalScore(-1e155, 5.0), closeTo(-scoreHuge, 1e-12));
      expect(SpecialMath.tToNormalScore(1.5, -1.0).isNaN, isTrue);
      expect(SpecialMath.tToNormalScore(z95, double.infinity), equals(z95));
    });

    test('AL1-014: NaN propagation and median overflow safety', () {
      expect(SpecialMath.logsumexp(const <double>[double.infinity, double.nan]).isNaN, isTrue);
      expect(SpecialMath.logsumexp(const <double>[double.negativeInfinity, double.nan]).isNaN, isTrue);
      expect(SpecialMath.logsumexp(const <double>[double.nan, 1.0]).isNaN, isTrue);
      expect(SpecialMath.logsumexp(const <double>[double.infinity, double.negativeInfinity]), equals(double.infinity));

      expect(SpecialMath.hermiteSmoothstep(double.nan, low: 5.0, high: 5.0).isNaN, isTrue);
      expect(SpecialMath.hermiteSmoothstep(double.nan).isNaN, isTrue);
      expect(SpecialMath.hermiteSmoothstep(3.0, low: double.nan, high: 5.0).isNaN, isTrue);

      expect(PyMath.median(const <double>[double.maxFinite, double.maxFinite]), equals(double.maxFinite));
      expect(PyMath.median(const <double>[-double.maxFinite, double.maxFinite]), equals(0.0));
      expect(PyMath.median(const <double>[1.0, double.nan, 3.0]).isNaN, isTrue);
    });
  });

  group('Sha256Pure CRV-015 streaming block boundary parity', () {
    test('matches exact FIPS 180-4 vectors across 55/56/63/64/65/119/120/128-byte boundaries', () {
      // Reference digests from Python hashlib.sha256 for repeated 0x61 ('a') bytes.
      const expected = <int, String>{
        55: '9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318',
        56: 'b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a',
        63: '7d3e74a05d7db15bce4ad9ec0658ea98e3f06eeecf16b4c6fff2da457ddc2f34',
        64: 'ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb',
        65: '635361c48bb9eab14198e76ea8ab7f1a41685d6ad62aa9146d301d4f17eb0ae0',
        119: '31eba51c313a5c08226adf18d4a359cfdfd8d2e816b13f4af952f7ea6584dcfb',
        120: '2f3d335432c70b580af0e8e1b3674a7c020d683aa5f73aaaedfdc55af904c21c',
        128: '6836cf13bac400e9105071cd6af47084dfacad4e5e302c94bfed24e013afb73e',
      };
      for (final entry in expected.entries) {
        final input = Uint8List.fromList(List<int>.filled(entry.key, 0x61));
        expect(
          Sha256Pure.digestHex(input),
          equals(entry.value),
          reason: 'length=${entry.key}',
        );
      }
    });
  });
}
