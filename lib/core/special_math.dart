// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

/// Zero-dependency pure-Dart special functions mirroring Python `adaptive_v2/special_math.py`.
///
/// Precision targets (`03_adaptive_algo_spec.md` §2.3 & §5.2):
/// - `log1p`: rel error <= 1e-15
/// - `logNormalSf(z in [-37, 500])`: rel error <= 1e-12
/// - `lgamma([0.5, 500])`: rel error <= 1e-14
/// - `logStudentTSf(nu in [3, 100], t in [-20, 100])`: rel error <= 1e-13
/// - `normInv(p in [1e-12, 1-1e-12])`: rel error <= 1e-14
/// - `studentTQuantile(p in [0.05, 0.95], nu >= 3)`: abs error <= 1e-10
abstract final class SpecialMath {
  static final double sqrt2 = math.sqrt(2.0);
  static final double sqrtPi = math.sqrt(math.pi);
  static final double log2 = math.log(2.0);
  static final double logPi = math.log(math.pi);
  static final double logSqrt2Pi = 0.5 * math.log(2.0 * math.pi);
  static final double invSqrtPi = 1.0 / sqrtPi;
  static const double _lanczosGPlusHalf = 7.5;

  // Cody (1969) Algorithm 715 rational Chebyshev coefficients
  static const List<double> _codyA = <double>[
    3.16112374387056560e00,
    1.13864154151050156e02,
    3.77485237685302021e02,
    3.20937758913846947e03,
    1.85777706184603153e-01,
  ];
  static const List<double> _codyB = <double>[
    2.36012909523441209e01,
    2.44024637934444173e02,
    1.28261652607737228e03,
    2.84423683343917062e03,
  ];
  static const List<double> _codyC = <double>[
    5.64188496988670089e-01,
    8.88314979438837594e00,
    6.61191906371416295e01,
    2.98635138197400131e02,
    8.81952221241769090e02,
    1.71204761263407058e03,
    2.05107837782607147e03,
    1.23033935479799725e03,
    2.15311535474403846e-08,
  ];
  static const List<double> _codyD = <double>[
    1.57449261107098347e01,
    1.17693950891312499e02,
    5.37181101862009858e02,
    1.62138957456669019e03,
    3.29079923573345963e03,
    4.36261909014324716e03,
    3.43936767414372164e03,
    1.23033935480374942e03,
  ];
  static const List<double> _codyP = <double>[
    3.05326634961232344e-01,
    3.60344899949804439e-01,
    1.25781726111229246e-01,
    1.60837851487422766e-02,
    6.58749161529837803e-04,
    1.63153871373020978e-02,
  ];
  static const List<double> _codyQ = <double>[
    2.56852019228982242e00,
    1.87295284992346047e00,
    5.27905102951428412e-01,
    6.05183413124413191e-02,
    2.33520497626869185e-03,
  ];

  // Lanczos lgamma (g = 7, 9 terms)
  static const List<double> _lanczosP = <double>[
    0.99999999999980993,
    676.5203681218851,
    -1259.1392167224028,
    771.32342877765313,
    -176.61502916214059,
    12.507343278686905,
    -0.13857109526572012,
    9.9843695780195716e-6,
    1.5056327351493116e-7,
  ];

  // Acklam (2003) inverse normal CDF rational coefficients
  static const List<double> _acklamA = <double>[
    -3.969683028665376e01,
    2.209460984245205e02,
    -2.759285104469687e02,
    1.383577518672690e02,
    -3.066479806614716e01,
    2.506628277459239e00,
  ];
  static const List<double> _acklamB = <double>[
    -5.447609879822406e01,
    1.615858368580409e02,
    -1.556989798598866e02,
    6.680131188771972e01,
    -1.328068155288572e01,
  ];
  static const List<double> _acklamC = <double>[
    -7.784894002430293e-03,
    -3.223964580411365e-01,
    -2.400758277161838e00,
    -2.549732539343734e00,
    4.374664141464968e00,
    2.938163982698783e00,
  ];
  static const List<double> _acklamD = <double>[
    7.784695709041462e-03,
    3.224671290700398e-01,
    2.445134137142996e00,
    3.754408661907416e00,
  ];

  /// Cancellation-free `exp(x) - 1`.
  static double expm1(double x) {
    if (x.isNaN) return double.nan;
    if (x.isInfinite) return x > 0.0 ? double.infinity : -1.0;
    final ax = x.abs();
    if (ax < 1e-8) {
      return x * (1.0 + x * (0.5 + x / 6.0));
    }
    if (ax < 0.7) {
      final u = math.exp(x);
      if (u == 1.0) return x;
      if (u - 1.0 == -1.0) return -1.0;
      return (u - 1.0) * (x / math.log(u));
    }
    return math.exp(x) - 1.0;
  }

  /// Goldberg/Sterbenz cancellation-free `log(1 + x)`.
  static double log1p(double x) {
    if (x.isNaN) return double.nan;
    if (x < -1.0) {
      throw ArgumentError.value(x, 'x', 'log1p domain error: x < -1');
    }
    if (x == -1.0) return double.negativeInfinity;
    if (x.isInfinite) return double.infinity;
    final ax = x.abs();
    if (ax < 1e-16) {
      return x;
    }
    if (ax < 0.5) {
      final u = 1.0 + x;
      if (u == 1.0) return x;
      return math.log(u) * (x / (u - 1.0));
    }
    return math.log(1.0 + x);
  }

  /// Cody (1969) Algorithm 715 evaluator: jint=0 -> erf, 1 -> erfc, 2 -> erfcx.
  static double calerf(double x, int jint) {
    if (x.isNaN) return double.nan;
    final y = x.abs();
    double result;
    if (y <= 0.46875) {
      final ysq = y > 1.11e-16 ? y * y : 0.0;
      var xnum = _codyA[4] * ysq;
      var xden = ysq;
      for (var i = 0; i < 3; i++) {
        xnum = (xnum + _codyA[i]) * ysq;
        xden = (xden + _codyB[i]) * ysq;
      }
      result = x * (xnum + _codyA[3]) / (xden + _codyB[3]);
      if (jint != 0) {
        result = 1.0 - result;
      }
      if (jint == 2) {
        result = math.exp(ysq) * result;
      }
      return result;
    }

    if (y <= 4.0) {
      var xnum = _codyC[8] * y;
      var xden = y;
      for (var i = 0; i < 7; i++) {
        xnum = (xnum + _codyC[i]) * y;
        xden = (xden + _codyD[i]) * y;
      }
      result = (xnum + _codyC[7]) / (xden + _codyD[7]);
      if (jint != 2) {
        final ysq = (y * 16.0).floorToDouble() / 16.0;
        final delta = (y - ysq) * (y + ysq);
        result = math.exp(-ysq * ysq) * math.exp(-delta) * result;
      }
    } else {
      if (y.isInfinite) {
        if (jint == 0) return x > 0.0 ? 1.0 : -1.0;
        if (x > 0.0) return 0.0;
        return jint == 2 ? double.infinity : 2.0;
      }
      if (y > 1e150) {
        result = invSqrtPi / y;
      } else {
        final ysq = 1.0 / (y * y);
        var xnum = _codyP[5] * ysq;
        var xden = ysq;
        for (var i = 0; i < 4; i++) {
          xnum = (xnum + _codyP[i]) * ysq;
          xden = (xden + _codyQ[i]) * ysq;
        }
        result = ysq * (xnum + _codyP[4]) / (xden + _codyQ[4]);
        result = (invSqrtPi - result) / y;
      }
      if (jint != 2) {
        if (y > 26.628) {
          result = 0.0;
        } else {
          final ysq = (y * 16.0).floorToDouble() / 16.0;
          final delta = (y - ysq) * (y + ysq);
          result = math.exp(-ysq * ysq) * math.exp(-delta) * result;
        }
      }
    }

    if (jint == 0) {
      result = (0.5 - result) + 0.5;
      if (x < 0.0) result = -result;
    } else if (jint == 1) {
      if (x < 0.0) result = 2.0 - result;
    } else {
      if (x < 0.0) {
        if (x < -26.628) {
          result = double.infinity;
        } else {
          final ysq = (y * 16.0).floorToDouble() / 16.0;
          final delta = (y - ysq) * (y + ysq);
          result = 2.0 * math.exp(ysq * ysq) * math.exp(delta) - result;
        }
      }
    }
    return result;
  }

  static double erf(double x) => calerf(x, 0);
  static double erfc(double x) => calerf(x, 1);
  static double erfcx(double x) => calerf(x, 2);

  /// Log standard normal survival function `ln(1 - Phi(z))`, accurate on `[-37, 500]`.
  static double logNormalSf(double z) {
    if (z.isNaN) return double.nan;
    if (z >= 0.0) {
      if (z.isInfinite) return double.negativeInfinity;
      return -0.5 * z * z - log2 + math.log(erfcx(z / sqrt2));
    }
    if (z > -37.0) {
      final tail = 0.5 * math.exp(-0.5 * z * z) * erfcx(-z / sqrt2);
      return log1p(-tail);
    }
    if (z >= -38.5) {
      return -0.5 * math.exp(-0.5 * z * z) * erfcx(-z / sqrt2);
    }
    return 0.0;
  }

  /// Standard normal CDF `Phi(z)` without cancellation in the left tail.
  static double normCdf(double z) {
    if (z >= 0.0) {
      return 0.5 * (1.0 + erf(z / sqrt2));
    }
    return math.exp(logNormalSf(-z));
  }

  /// Lanczos approximation (g=7, 9 terms) for `ln(Gamma(z))`.
  static double lgamma(double z) {
    if (z.isNaN) return double.nan;
    if (z.isInfinite) return double.infinity;
    if (z <= 0.0 && z == z.truncateToDouble()) {
      return double.infinity;
    }
    if (z >= 1e306) {
      return double.infinity;
    }
    if (z < 0.5) {
      final frac = z - z.floorToDouble();
      final sinPz = math.sin(math.pi * frac);
      if (sinPz == 0.0) return double.infinity;
      return logPi - math.log(sinPz.abs()) - lgamma(1.0 - z);
    }
    final zm1 = z - 1.0;
    var x = _lanczosP[0];
    for (var i = 1; i < _lanczosP.length; i++) {
      x += _lanczosP[i] / (zm1 + i);
    }
    final t = zm1 + _lanczosGPlusHalf;
    return logSqrt2Pi + (zm1 + 0.5) * math.log(t) - t + math.log(x);
  }

  static (double, bool) _betacf(
    double a,
    double b,
    double x, {
    int maxIter = 300,
    double eps = 1e-15,
  }) {
    const fpmin = 1e-300;
    final qab = a + b;
    final qap = a + 1.0;
    final qam = a - 1.0;
    var c = 1.0;
    var d = 1.0 - qab * x / qap;
    if (d.abs() < fpmin) d = fpmin;
    d = 1.0 / d;
    var h = d;
    var converged = false;
    for (var m = 1; m <= maxIter; m++) {
      final m2 = 2 * m;
      var aa = m * (b - m) * x / ((qam + m2) * (a + m2));
      d = 1.0 + aa * d;
      if (d.abs() < fpmin) d = fpmin;
      c = 1.0 + aa / c;
      if (c.abs() < fpmin) c = fpmin;
      d = 1.0 / d;
      h *= d * c;
      aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2));
      d = 1.0 + aa * d;
      if (d.abs() < fpmin) d = fpmin;
      c = 1.0 + aa / c;
      if (c.abs() < fpmin) c = fpmin;
      d = 1.0 / d;
      final delta = d * c;
      h *= delta;
      if (!h.isFinite) {
        return (h, false);
      }
      if ((delta - 1.0).abs() <= eps) {
        converged = true;
        break;
      }
    }
    return (h, converged);
  }

  /// Cancellation-free `t - ln(1 + t)` for `t > -1`.
  static double _xMinusLog1p(double t) {
    if (t.abs() < 0.25) {
      var s = 0.0;
      var p = t * t;
      for (var k = 2; k < 40; k++) {
        final term = p / k;
        s += k.isEven ? term : -term;
        p *= t;
        if (term.abs() <= 1e-17 * math.max(s.abs(), 1e-30)) {
          break;
        }
      }
      return s;
    }
    return t - log1p(t);
  }

  /// Cancellation-free deviance/normal asymptotic for `ln(I_x(a, b))` at huge `a, b`.
  ///
  /// Scales `(a, b)` by `max(a, b)` so `a + b` never overflows to `Infinity`
  /// (e.g. `(1e308, 1e308, 0.5)`), and propagates `NaN` explicitly (`AL1-002`).
  static double _logBetaincLargeAsymptotic(double a, double b, double x) {
    final scale = math.max(a, b);
    final aNorm = a / scale;
    final bNorm = b / scale;
    final abNorm = aNorm + bNorm;
    final mu = aNorm / abNorm;
    final muQ = bNorm / abNorm;
    final delta = x > 0.5 ? (muQ - (1.0 - x)) : (x - mu);
    if (delta.isNaN) return double.nan;
    if (delta == 0.0) return -log2;
    final u = delta / mu;
    final v = -delta / muQ;
    if (u <= -1.0 || v <= -1.0) {
      return delta < 0.0 ? double.negativeInfinity : 0.0;
    }
    final klUnit = aNorm * _xMinusLog1p(u) + bNorm * _xMinusLog1p(v);
    if (klUnit.isNaN) return double.nan;
    if (klUnit < 0.0) return delta < 0.0 ? double.negativeInfinity : 0.0;
    final kl = scale * klUnit;
    if (kl.isNaN) return double.nan;
    if (kl.isInfinite) {
      return delta < 0.0 ? double.negativeInfinity : 0.0;
    }
    final z = delta < 0.0 ? -math.sqrt(2.0 * kl) : math.sqrt(2.0 * kl);
    return logNormalSf(-z);
  }

  /// Log regularized incomplete beta function `ln(I_x(a, b))`.
  static double logBetainc(double a, double b, double x) {
    if (a.isNaN || b.isNaN || x.isNaN) return double.nan;
    if (a <= 0.0 || b <= 0.0) {
      throw ArgumentError('logBetainc requires a>0, b>0; got a=$a, b=$b');
    }
    if (x < 0.0 || x > 1.0) return double.nan;
    if (x == 0.0) return double.negativeInfinity;
    if (x == 1.0) return 0.0;
    if (a.isInfinite && b.isInfinite) return double.nan;
    if (a.isInfinite) return double.negativeInfinity;
    if (b.isInfinite) return 0.0;

    // For extreme a and b, lgamma(a+b) - lgamma(a) - lgamma(b) suffers severe
    // cancellation and _betacf may not converge; use deviance normal asymptotic.
    if (a >= 1e5 && b >= 1e5) {
      return _logBetaincLargeAsymptotic(a, b, x);
    }

    final logBt = lgamma(a + b) -
        lgamma(a) -
        lgamma(b) +
        a * math.log(x) +
        b * log1p(-x);
    if (!logBt.isFinite) {
      if (a >= 1e3 && b >= 1e3) {
        return _logBetaincLargeAsymptotic(a, b, x);
      }
      final scale = math.max(a, b);
      final aNorm = a / scale;
      final bNorm = b / scale;
      final mu = aNorm / (aNorm + bNorm);
      if (x < mu) return double.negativeInfinity;
      if (x > mu) return 0.0;
      return -log2;
    }

    if (x < (a + 1.0) / (a + b + 2.0)) {
      final (cf, converged) = _betacf(a, b, x);
      if ((!converged || !cf.isFinite || cf <= 0.0) && a >= 1e3 && b >= 1e3) {
        return _logBetaincLargeAsymptotic(a, b, x);
      }
      final res = logBt + math.log(cf / a);
      if (res.isNaN || res > 0.0) {
        return (a >= 1e3 && b >= 1e3) ? _logBetaincLargeAsymptotic(a, b, x) : 0.0;
      }
      return res;
    }

    final (cf, converged) = _betacf(b, a, 1.0 - x);
    if (!converged || !cf.isFinite || cf <= 0.0) {
      if (a >= 1e3 && b >= 1e3) {
        return _logBetaincLargeAsymptotic(a, b, x);
      }
      return 0.0;
    }
    final logComp = logBt + math.log(cf / b);
    if (!logComp.isFinite || logComp >= 0.0) {
      if (logComp.isInfinite && logComp < 0.0) {
        return 0.0;
      }
      if (a >= 1e3 && b >= 1e3) {
        return _logBetaincLargeAsymptotic(a, b, x);
      }
      return double.negativeInfinity;
    }
    if (logComp > -37.0) {
      return log1p(-math.exp(logComp));
    }
    if (logComp >= -700.0) {
      return -math.exp(logComp);
    }
    return 0.0;
  }

  /// Log Student-t survival function `ln(P(T >= t))` for `T ~ t_nu`.
  static double logStudentTSf(double t, double nu) {
    if (t.isNaN || nu.isNaN || nu <= 0.0) return double.nan;
    if (t == 0.0) return -log2;
    if (t.isInfinite) return t > 0.0 ? double.negativeInfinity : 0.0;
    if (nu.isInfinite) return logNormalSf(t);

    // Large-nu Peizer-Pratt normal limit (rel err <= 1e-15 for nu >= 1e7).
    if (nu >= 1e7) {
      final at = t.abs();
      double logTerm;
      if (at > 1e150) {
        logTerm = 2.0 * math.log(at) - math.log(nu);
      } else {
        logTerm = log1p((at * at) / nu);
      }
      final z = math.sqrt(nu * logTerm * (1.0 - 0.5 / nu));
      return logNormalSf(t > 0.0 ? z : -z);
    }

    final at = t.abs();
    // Cancellation-free power series around t = 0 for small t^2 / nu.
    final bool safeForT2 = at <= 1e150;
    if (safeForT2 && at <= 0.05 && (at * at) / nu <= 1e-3) {
      final logC = lgamma(0.5 * (nu + 1.0)) -
          lgamma(0.5 * nu) -
          0.5 * math.log(nu * math.pi);
      final u = (at * at) / nu;
      final halfNup1 = 0.5 * (nu + 1.0);
      var pTerm = 1.0;
      var s = 1.0;
      for (var k = 1; k < 60; k++) {
        pTerm *= -u * (halfNup1 + (k - 1)) / k;
        final add = pTerm / (2 * k + 1);
        s += add;
        if (add.abs() <= 1e-17 * s.abs()) {
          break;
        }
      }
      final pCenter = math.exp(logC) * at * s;
      final arg = t > 0.0 ? -2.0 * pCenter : 2.0 * pCenter;
      if (arg > -1.0) {
        return -log2 + log1p(arg);
      }
    }

    // Overflow-safe extreme-tail log-scaling when t^2 would overflow or x underflows.
    if (!safeForT2 || (2.0 * math.log(at) - math.log(nu)) > 50.0) {
      final logRatio = 2.0 * math.log(at) - math.log(nu);
      final negRatio = -logRatio;
      final logX = negRatio < -700.0
          ? negRatio
          : negRatio - log1p(math.exp(negRatio));
      final x = negRatio < -700.0 ? 0.0 : math.exp(logX);
      final a = 0.5 * nu;
      const b = 0.5;
      final logBt = lgamma(a + b) -
          lgamma(a) -
          lgamma(b) +
          a * logX +
          b * log1p(-x);
      final double cf = x == 0.0 ? 1.0 : _betacf(a, b, x).$1;
      final logTail = -log2 + logBt + math.log(cf / a);
      if (t > 0.0) return logTail;
      if (logTail > -37.0 && logTail < 0.0) return log1p(-math.exp(logTail));
      if (logTail >= -700.0 && logTail < 0.0) return -math.exp(logTail);
      return 0.0;
    }

    final t2 = t * t;
    final x = nu / (nu + t2);
    final logTail = -log2 + logBetainc(0.5 * nu, 0.5, x);
    if (t > 0.0) return logTail;
    if (logTail > -37.0 && logTail < 0.0) return log1p(-math.exp(logTail));
    if (logTail >= -700.0 && logTail < 0.0) return -math.exp(logTail);
    return 0.0;
  }

  /// Student-t CDF `P(T <= t)`.
  static double studentTCdf(double t, double nu) =>
      math.exp(logStudentTSf(-t, nu));

  static double _normInvLowerTail(double p) {
    const pLow = 0.02425;
    double z;
    if (p < pLow) {
      final q = math.sqrt(-2.0 * math.log(p));
      final num = (((((_acklamC[0] * q + _acklamC[1]) * q + _acklamC[2]) * q +
                          _acklamC[3]) *
                      q +
                  _acklamC[4]) *
              q) +
          _acklamC[5];
      final den = ((((_acklamD[0] * q + _acklamD[1]) * q + _acklamD[2]) * q +
                  _acklamD[3]) *
              q) +
          1.0;
      z = num / den;
    } else {
      final q = p - 0.5;
      final r = q * q;
      final num = (((((_acklamA[0] * r + _acklamA[1]) * r + _acklamA[2]) * r +
                          _acklamA[3]) *
                      r +
                  _acklamA[4]) *
              r +
          _acklamA[5]) *
          q;
      final den = (((((_acklamB[0] * r + _acklamB[1]) * r + _acklamB[2]) * r +
                          _acklamB[3]) *
                      r +
                  _acklamB[4]) *
              r) +
          1.0;
      z = num / den;
    }

    if (z <= 0.0) {
      final logPhiZ = -0.5 * z * z - log2 + math.log(erfcx(-z / sqrt2));
      final logPdf = -0.5 * z * z - logSqrt2Pi;
      final err = (logPhiZ > -700.0 && p > 0.0)
          ? (math.exp(logPhiZ) - p) / math.exp(logPdf)
          : 0.0;
      z = z - err / (1.0 + 0.5 * z * err);
    } else {
      final err = 0.5 * erfc(-z / sqrt2) - p;
      final u = err * math.sqrt(2.0 * math.pi) * math.exp(0.5 * z * z);
      z = z - u / (1.0 + 0.5 * z * u);
    }
    return z;
  }

  /// Inverse standard normal CDF `Phi^{-1}(p)`, symmetric Acklam + erfcx-Halley.
  static double normInv(double p) {
    if (p.isNaN) return double.nan;
    if (p <= 0.0) return double.negativeInfinity;
    if (p >= 1.0) return double.infinity;
    if (p == 0.5) return 0.0;
    if (p < 0.5) return _normInvLowerTail(p);
    return -_normInvLowerTail(1.0 - p);
  }

  static double _normInvFromLogTail(double logQ) {
    if (logQ.isNaN) return double.nan;
    if (logQ.isInfinite) {
      return logQ < 0.0 ? double.infinity : double.negativeInfinity;
    }
    if (logQ >= -log2) return -normInv(math.exp(logQ));
    if (logQ > -700.0) return -_normInvLowerTail(math.exp(logQ));
    final w = -2.0 * logQ - math.log(2.0 * math.pi);
    var z = math.sqrt(math.max(w - math.log(math.max(w, 1.0)), 1.0));
    for (var i = 0; i < 3; i++) {
      final f = logNormalSf(z) - logQ;
      final denom = -math.max(z, 1.0);
      z = math.max(0.0, z - f / denom);
    }
    return z;
  }

  /// Exact Hawkins (1987) pivot: `Phi^{-1}(F_{t_nu}(t))`.
  static double tToNormalScore(double t, double nu) {
    if (t.isNaN || nu.isNaN || nu <= 0.0) return double.nan;
    if (t == 0.0) return 0.0;
    if (t.isInfinite) return t;
    if (nu.isInfinite) return t;
    if (t > 0.0) return _normInvFromLogTail(logStudentTSf(t, nu));
    return -_normInvFromLogTail(logStudentTSf(-t, nu));
  }

  static double _studentTLogPdf(double t, double nu) =>
      lgamma(0.5 * (nu + 1.0)) -
      lgamma(0.5 * nu) -
      0.5 * math.log(nu * math.pi) -
      0.5 * (nu + 1.0) * log1p((t * t) / nu);

  static double _cornishFisherTInit(double qUpper, double nu) {
    final z = -_normInvLowerTail(qUpper);
    final z2 = z * z;
    final g1 = 0.25 * (z2 + 1.0) * z;
    final g2 = ((5.0 * z2 + 16.0) * z2 + 3.0) * z / 96.0;
    final g3 = (((3.0 * z2 + 19.0) * z2 + 17.0) * z2 - 15.0) * z / 384.0;
    final g4 =
        ((((79.0 * z2 + 776.0) * z2 + 1482.0) * z2 - 1920.0) * z2 - 945.0) *
            z /
            92160.0;
    final invNu = 1.0 / nu;
    return z + invNu * (g1 + invNu * (g2 + invNu * (g3 + invNu * g4)));
  }

  /// Student-t quantile via Hill (1970) Cornish-Fisher + safeguarded Newton iteration.
  static double studentTQuantile(double p, double nu) {
    if (p.isNaN || nu.isNaN || nu <= 0.0) return double.nan;
    if (p <= 0.0) return double.negativeInfinity;
    if (p >= 1.0) return double.infinity;
    if (p == 0.5) return 0.0;
    if (nu.isInfinite) return normInv(p);

    final negate = p < 0.5;
    final q = negate ? p : 1.0 - p;
    final logQ = math.log(q);

    // High-nu Cornish-Fisher limit (rel err <= 1e-15 for nu >= 1e7, moderate z).
    if (nu >= 1e7) {
      final tCf = _cornishFisherTInit(q, nu);
      if (tCf.isFinite && tCf >= 0.0) {
        return negate ? -tCf : tCf;
      }
      final z = -_normInvLowerTail(q);
      return negate ? -z : z;
    }

    var t = nu >= 2.0
        ? _cornishFisherTInit(q, nu)
        : math.max(0.0, -_normInvLowerTail(q));
    if (!t.isFinite || t < 0.0) {
      t = math.max(0.0, -_normInvLowerTail(q));
    }

    var lo = 0.0;
    var hi = math.max(t * 2.0, 2.0);
    while (logStudentTSf(hi, nu) > logQ) {
      hi *= 2.0;
      if (!hi.isFinite) break;
    }
    if (t < lo) t = lo;
    if (t > hi) t = hi;

    for (var i = 0; i < 30; i++) {
      final logSf = logStudentTSf(t, nu);
      final diff = logSf - logQ;
      if (diff.abs() <= 1e-13) {
        break;
      }
      if (diff > 0.0) {
        lo = t;
      } else {
        hi = t;
      }
      final logPdf = _studentTLogPdf(t, nu);
      final logRatio = logSf - logPdf;
      double cand;
      if (logRatio < 50.0) {
        cand = t + diff * math.exp(logRatio);
      } else {
        cand = 0.5 * (lo + hi);
      }
      if (!(lo < cand && cand < hi)) {
        cand = 0.5 * (lo + hi);
      }
      if ((cand - t).abs() <= 1e-13 * math.max(1.0, cand.abs())) {
        t = cand;
        break;
      }
      t = cand;
    }

    return negate ? -t : t;
  }

  /// Numerically stable log-sum-exp with strict NaN propagation (`AL1-014`).
  static double logsumexp(List<double> values) {
    if (values.isEmpty) return double.negativeInfinity;
    var m = values[0];
    if (m.isNaN) return double.nan;
    for (var i = 1; i < values.length; i++) {
      final v = values[i];
      if (v.isNaN) return double.nan;
      if (v > m) m = v;
    }
    if (m.isInfinite) return m;
    var total = 0.0;
    for (var i = 0; i < values.length; i++) {
      total += math.exp(values[i] - m);
    }
    return m + math.log(total);
  }

  /// `C^1` cubic Hermite smoothstep gating `g(n_eff) = 3u^2 - 2u^3` (Conflict #5).
  static double hermiteSmoothstep(
    double nEff, {
    double low = 2.0,
    double high = 7.0,
  }) {
    if (nEff.isNaN || low.isNaN || high.isNaN) return double.nan;
    if (high <= low) {
      return nEff >= high ? 1.0 : 0.0;
    }
    final u = (nEff - low) / (high - low);
    if (u <= 0.0) return 0.0;
    if (u >= 1.0) return 1.0;
    return u * u * (3.0 - 2.0 * u);
  }
}
