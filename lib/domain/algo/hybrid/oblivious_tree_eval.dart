// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:typed_data';

/// Exact IEEE-754 binary16 -> binary64 decoder (65,536 states, 0 error).
final Float64List _kFp16Pow2 = Float64List.fromList(
  List<double>.generate(32, (int e) {
    var v = 1.0;
    final shift = e - 25;
    if (shift >= 0) {
      for (var i = 0; i < shift; i++) {
        v *= 2.0;
      }
    } else {
      for (var i = 0; i < -shift; i++) {
        v *= 0.5;
      }
    }
    return v;
  }),
);

const double _kFp16SubnormalScale = 1.0 / 16777216.0; // 2^-24

double decodeFp16(int h) {
  final isNeg = (h & 0x8000) != 0;
  final exp = (h >> 10) & 0x1F;
  final mant = h & 0x03FF;
  if (exp == 0) {
    if (mant == 0) return isNeg ? -0.0 : 0.0;
    return (isNeg ? -mant : mant) * _kFp16SubnormalScale;
  }
  if (exp == 31) {
    if (mant == 0) return isNeg ? double.negativeInfinity : double.infinity;
    return double.nan;
  }
  final mag = (1024 + mant) * _kFp16Pow2[exp];
  return isNeg ? -mag : mag;
}

/// Branchless pure-Dart CatBoost oblivious tree evaluator.
///
/// Mirrors Python `eval_oblivious_tree_f32` bit-for-bit:
/// - Input features MUST be pre-narrowed into [Float32List] (binary32).
/// - Depth `d` maps to bit `1 << d` (LSB depth 0).
/// - `AsTrue` (2): `!(xv <= thr)` routes NaN -> 1.
/// - `AsFalse` (1) / `AsIs` (0): `xv > thr` routes NaN -> 0.
/// - Sequential float64 accumulation across trees, then `scale * sum + biases`.
void evalCatBoostOblivious({
  required Float32List xF32,
  required Uint8List splitFeats,
  required Float32List splitThrs,
  required Uint8List featNanModes,
  required Float64List leavesF64,
  required Float64List biases,
  required double scale,
  required int numTrees,
  required int depth,
  required int dimK,
  required Float64List outRawQ,
}) {
  if (outRawQ.length < dimK) {
    throw ArgumentError(
      'outRawQ length ${outRawQ.length} < dimK $dimK',
    );
  }
  for (var k = 0; k < outRawQ.length; k++) {
    outRawQ[k] = 0.0;
  }
  final leavesPerTree = 1 << depth;
  var splitBase = 0;
  var leafTreeBase = 0;
  for (var t = 0; t < numTrees; t++) {
    var leafIdx = 0;
    for (var d = 0; d < depth; d++) {
      final f = splitFeats[splitBase + d];
      final xv = xF32[f];
      final thr = splitThrs[splitBase + d];
      final cond = featNanModes[f] == 2 ? !(xv <= thr) : (xv > thr);
      if (cond) {
        leafIdx |= 1 << d;
      }
    }
    final offset = (leafTreeBase + leafIdx) * dimK;
    for (var k = 0; k < dimK; k++) {
      outRawQ[k] += leavesF64[offset + k];
    }
    splitBase += depth;
    leafTreeBase += leavesPerTree;
  }
  for (var k = 0; k < dimK; k++) {
    outRawQ[k] = scale * outRawQ[k] + biases[k];
  }
}

/// Evaluates directly from a [Float32List] leaf view without unpacking to float64.
void evalCatBoostObliviousDirectF32({
  required Float32List xF32,
  required Uint8List splitFeats,
  required Float32List splitThrs,
  required Uint8List featNanModes,
  required Float32List leavesF32,
  required Float64List biases,
  required double scale,
  required int numTrees,
  required int depth,
  required int dimK,
  required Float64List outRawQ,
}) {
  if (outRawQ.length < dimK) {
    throw ArgumentError(
      'outRawQ length ${outRawQ.length} < dimK $dimK',
    );
  }
  for (var k = 0; k < outRawQ.length; k++) {
    outRawQ[k] = 0.0;
  }
  final leavesPerTree = 1 << depth;
  var splitBase = 0;
  var leafTreeBase = 0;
  for (var t = 0; t < numTrees; t++) {
    var leafIdx = 0;
    for (var d = 0; d < depth; d++) {
      final f = splitFeats[splitBase + d];
      final xv = xF32[f];
      final thr = splitThrs[splitBase + d];
      final cond = featNanModes[f] == 2 ? !(xv <= thr) : (xv > thr);
      if (cond) {
        leafIdx |= 1 << d;
      }
    }
    final offset = (leafTreeBase + leafIdx) * dimK;
    for (var k = 0; k < dimK; k++) {
      outRawQ[k] += leavesF32[offset + k];
    }
    splitBase += depth;
    leafTreeBase += leavesPerTree;
  }
  for (var k = 0; k < dimK; k++) {
    outRawQ[k] = scale * outRawQ[k] + biases[k];
  }
}
