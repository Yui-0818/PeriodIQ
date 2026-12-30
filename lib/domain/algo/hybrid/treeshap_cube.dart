// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:typed_data';

import 'package:periodiq/domain/algo/hybrid/piqb_v1_reader.dart';

/// Output of Oblivious Cube-Fold exact multi-head TreeSHAP.
final class CubeFoldShapResult {
  /// Flat row-major array of shape `(F, K)`: `phi[f * K + k]`.
  final Float64List phi;
  final int numFeatures;
  final int numHeads;
  final Float64List baseValue;
  final Float64List prediction;
  final double additivityError;

  const CubeFoldShapResult({
    required this.phi,
    required this.numFeatures,
    required this.numHeads,
    required this.baseValue,
    required this.prediction,
    required this.additivityError,
  });

  double phiAt(int feat, int head) => phi[feat * numHeads + head];
}

/// Closed-form dual-channel attribution for point offset and 80% window width.
final class DualChannelAttribution {
  final double pointBase;
  final Float64List pointPhi;
  final double pointTotal;
  final double pointClosureErr;
  final double widthBaseStat;
  final double widthBaseTree;
  final double widthCqrMargin;
  final Float64List widthPhi;
  final double widthTotal;
  final double widthClosureErr;

  const DualChannelAttribution({
    required this.pointBase,
    required this.pointPhi,
    required this.pointTotal,
    required this.pointClosureErr,
    required this.widthBaseStat,
    required this.widthBaseTree,
    required this.widthCqrMargin,
    required this.widthPhi,
    required this.widthTotal,
    required this.widthClosureErr,
  });
}

/// Exact 1:1 port of Python `models/treeshap_cube.py`.
abstract final class TreeShapCube {
  static int _bitCount(int v) {
    var x = v;
    var c = 0;
    while (x != 0) {
      x &= x - 1;
      c++;
    }
    return c;
  }

  static Float64List _shapleyCoeffTable(int m) {
    final fact = List<double>.filled(m + 1, 1.0);
    for (var i = 2; i <= m; i++) {
      fact[i] = fact[i - 1] * i;
    }
    final denom = fact[m];
    final out = Float64List(m);
    for (var s = 0; s < m; s++) {
      out[s] = (fact[s] * fact[m - s - 1]) / denom;
    }
    return out;
  }

  /// Computes exact multi-head TreeSHAP via Oblivious Cube-Fold subset expectation.
  static CubeFoldShapResult compute(
    FrozenResidualBundle bundle,
    Float32List xF32,
  ) {
    final weights = bundle.leafWeights;
    if (weights == null) {
      throw StateError('Cube-Fold TreeSHAP requires bundle.leafWeights');
    }
    final tCount = bundle.numTrees;
    final dCount = bundle.depth;
    final kCount = bundle.numHeads;
    final fCount = bundle.numFeatures;
    if (xF32.length != fCount) {
      throw ArgumentError('Expected xF32 length $fCount, got ${xF32.length}');
    }

    final leavesPerTree = 1 << dCount;
    final phi = Float64List(fCount * kCount);
    final baseVal = Float64List(kCount);
    final pred = Float64List(kCount);

    // Reusable per-tree buffers
    final bits = Int32List(dCount);
    final depthToUf = Int32List(dCount);
    final wCube = Float64List(leavesPerTree);
    final valCube = Float64List(leavesPerTree * kCount);
    final nextW = Float64List(leavesPerTree);
    final nextVal = Float64List(leavesPerTree * kCount);
    final contrib = Float64List(kCount);

    for (var t = 0; t < tCount; t++) {
      final splitBase = t * dCount;
      final wTreeBase = t * leavesPerTree;
      final vTreeBase = wTreeBase * kCount;

      var totalW = 0.0;
      for (var l = 0; l < leavesPerTree; l++) {
        totalW += weights[wTreeBase + l];
      }
      if (totalW <= 0.0) continue;

      var activeLeaf = 0;
      final uniqFeats = <int>[];
      final featPos = <int, int>{};
      for (var d = 0; d < dCount; d++) {
        final f = bundle.splitFeatures[splitBase + d];
        final xv = xF32[f];
        final thr = bundle.splitThresholds[splitBase + d];
        final cond =
            bundle.featNanModes[f] == 2 ? !(xv <= thr) : (xv > thr);
        final bit = cond ? 1 : 0;
        bits[d] = bit;
        if (bit == 1) activeLeaf |= 1 << d;
        var pos = featPos[f];
        if (pos == null) {
          pos = uniqFeats.length;
          featPos[f] = pos;
          uniqFeats.add(f);
        }
        depthToUf[d] = pos;
      }

      final activeOffset = vTreeBase + activeLeaf * kCount;
      for (var k = 0; k < kCount; k++) {
        pred[k] += bundle.leavesF64[activeOffset + k];
      }

      final m = uniqFeats.length;
      final nSubsets = 1 << m;
      final condExp = Float64List(nSubsets * kCount);

      for (var smask = 0; smask < nSubsets; smask++) {
        for (var l = 0; l < leavesPerTree; l++) {
          wCube[l] = weights[wTreeBase + l].toDouble();
        }
        for (var idx = 0; idx < leavesPerTree * kCount; idx++) {
          valCube[idx] = bundle.leavesF64[vTreeBase + idx];
        }

        for (var d = dCount - 1; d >= 0; d--) {
          final ufIdx = depthToUf[d];
          final half = 1 << d;
          final inSet = (smask & (1 << ufIdx)) != 0;
          final takeHigh = bits[d] != 0;

          for (var i = 0; i < half; i++) {
            final w0 = wCube[i];
            final w1 = wCube[i + half];
            final ws = w0 + w1;
            nextW[i] = ws;
            final dstOff = i * kCount;
            if (inSet) {
              final srcOff = (takeHigh ? (i + half) : i) * kCount;
              for (var k = 0; k < kCount; k++) {
                nextVal[dstOff + k] = valCube[srcOff + k];
              }
            } else if (ws > 0.0) {
              final off0 = i * kCount;
              final off1 = (i + half) * kCount;
              for (var k = 0; k < kCount; k++) {
                nextVal[dstOff + k] =
                    (w0 * valCube[off0 + k] + w1 * valCube[off1 + k]) / ws;
              }
            } else {
              for (var k = 0; k < kCount; k++) {
                nextVal[dstOff + k] = 0.0;
              }
            }
          }
          for (var i = 0; i < half; i++) {
            wCube[i] = nextW[i];
            final off = i * kCount;
            for (var k = 0; k < kCount; k++) {
              valCube[off + k] = nextVal[off + k];
            }
          }
        }

        final ceOff = smask * kCount;
        for (var k = 0; k < kCount; k++) {
          condExp[ceOff + k] = valCube[k];
        }
      }

      for (var k = 0; k < kCount; k++) {
        baseVal[k] += condExp[k];
      }

      final coeffs = _shapleyCoeffTable(m);
      for (var j = 0; j < m; j++) {
        final f = uniqFeats[j];
        final jBit = 1 << j;
        for (var k = 0; k < kCount; k++) {
          contrib[k] = 0.0;
        }
        for (var smask = 0; smask < nSubsets; smask++) {
          if ((smask & jBit) != 0) continue;
          final c = coeffs[_bitCount(smask)];
          final offWith = (smask | jBit) * kCount;
          final offWithout = smask * kCount;
          for (var k = 0; k < kCount; k++) {
            contrib[k] += c * (condExp[offWith + k] - condExp[offWithout + k]);
          }
        }
        final phiOff = f * kCount;
        for (var k = 0; k < kCount; k++) {
          phi[phiOff + k] += contrib[k];
        }
      }
    }

    final scale = bundle.scale;
    for (var i = 0; i < phi.length; i++) {
      phi[i] *= scale;
    }
    var maxErr = 0.0;
    for (var k = 0; k < kCount; k++) {
      baseVal[k] = scale * baseVal[k] + bundle.biases[k];
      pred[k] = scale * pred[k] + bundle.biases[k];
      var sumPhi = 0.0;
      for (var f = 0; f < fCount; f++) {
        sumPhi += phi[f * kCount + k];
      }
      final err = (baseVal[k] + sumPhi - pred[k]).abs();
      if (err > maxErr) maxErr = err;
    }

    return CubeFoldShapResult(
      phi: phi,
      numFeatures: fCount,
      numHeads: kCount,
      baseValue: baseVal,
      prediction: pred,
      additivityError: maxErr,
    );
  }

  /// Closed-form dual-channel decomposition of point offset and 80% interval width.
  ///
  /// [applyGateFactor] defaults to `true` (`ML2-010`) so residual attribution
  /// matches the actual gated point shift `gGate * rhoClamp50 * wMl`. Pass
  /// `false` only when replaying legacy v1.0.0 smooth-gate golden fixtures (`ERR-08`).
  static DualChannelAttribution dualChannelDecomposition(
    CubeFoldShapResult shap, {
    required double gGate,
    required double wMl,
    required double rhoClamp50,
    required double wStat,
    required double cScale,
    required double qLoCqrFactor,
    required double qHiCqrFactor,
    required double wPreWidth,
    (int, int, int) permRaw = const (0, 1, 2),
    bool applyGateFactor = true,
  }) {
    final (loIdx, midIdx, hiIdx) = permRaw;
    final fCount = shap.numFeatures;
    final gammaPt = (applyGateFactor ? gGate : 1.0) * rhoClamp50 * wMl;

    final pointBase = gammaPt * shap.baseValue[midIdx];
    final pointPhi = Float64List(fCount);
    var sumPtPhi = 0.0;
    for (var f = 0; f < fCount; f++) {
      final v = gammaPt * shap.phiAt(f, midIdx);
      pointPhi[f] = v;
      sumPtPhi += v;
    }
    final pointTotal = gammaPt * shap.prediction[midIdx];
    final pointErr = ((pointBase + sumPtPhi) - pointTotal).abs();

    final baseTreeW = shap.baseValue[hiIdx] - shap.baseValue[loIdx];
    final predTreeW = shap.prediction[hiIdx] - shap.prediction[loIdx];
    final widthBaseStat = (1.0 - gGate) * wStat;
    final widthBaseTree = gGate * cScale * baseTreeW;
    final widthCqrMargin = gGate * (qLoCqrFactor + qHiCqrFactor) * wPreWidth;
    final widthPhi = Float64List(fCount);
    var sumWPhi = 0.0;
    for (var f = 0; f < fCount; f++) {
      final v =
          gGate * cScale * (shap.phiAt(f, hiIdx) - shap.phiAt(f, loIdx));
      widthPhi[f] = v;
      sumWPhi += v;
    }
    final widthTotal =
        widthBaseStat + gGate * cScale * predTreeW + widthCqrMargin;
    final widthErr =
        ((widthBaseStat + widthBaseTree + widthCqrMargin + sumWPhi) -
                widthTotal)
            .abs();

    return DualChannelAttribution(
      pointBase: pointBase,
      pointPhi: pointPhi,
      pointTotal: pointTotal,
      pointClosureErr: pointErr,
      widthBaseStat: widthBaseStat,
      widthBaseTree: widthBaseTree,
      widthCqrMargin: widthCqrMargin,
      widthPhi: widthPhi,
      widthTotal: widthTotal,
      widthClosureErr: widthErr,
    );
  }

  /// Sums per-feature SHAP values into semantic feature families.
  static Map<String, double> aggregateByFamily(
    Float64List values,
    List<String> featureKeys, {
    required Map<String, String> familyMap,
  }) {
    final out = <String, double>{};
    for (var i = 0; i < featureKeys.length && i < values.length; i++) {
      final fam = familyMap[featureKeys[i]] ?? 'other';
      out[fam] = (out[fam] ?? 0.0) + values[i];
    }
    return out;
  }
}
