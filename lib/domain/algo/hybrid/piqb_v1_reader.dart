// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:typed_data';

import 'package:periodiq/core/sha256_pure.dart';
import 'package:periodiq/domain/algo/hybrid/cqr_mondrian.dart';
import 'package:periodiq/domain/algo/hybrid/oblivious_tree_eval.dart';

const int kPiqbMagic = 0x42514950; // 'PIQB' Little-Endian
const int kPiqbFormatVersion = 1;
const int kPiqbHeaderSize = 64;
const int kSupportedBundleMajor = 1;
const int kDefaultMaxBundleBytes = 204800; // 200 KB

const int kFlagHasLeafWeights = 1 << 0;
const int kFlagHasShapLut = 1 << 1;

const int kTreeTypeCatBoostOblivious = 0;
const int kTreeTypeXgboostMultiOutput = 1;

const int kLeafDtypeFp16 = 0;
const int kLeafDtypeInt16Head = 1;
const int kLeafDtypeFp32 = 2;

const int kNanModeAsIs = 0;
const int kNanModeAsFalse = 1;
const int kNanModeAsTrue = 2;

/// Exception raised when any of the 5 Fail-Closed bundle gates rejects a bundle.
final class PiqbVerificationException implements Exception {
  final String reasonCode;
  final String message;

  const PiqbVerificationException(this.reasonCode, this.message);

  @override
  String toString() => 'PiqbVerificationException([$reasonCode] $message)';
}

final class FeatureMeta {
  final int featSlot;
  final int nanMode;
  final int signalKind;
  final int flags;
  final double validMin;
  final double validMax;
  final double fallbackVal;

  const FeatureMeta({
    required this.featSlot,
    required this.nanMode,
    required this.signalKind,
    required this.flags,
    required this.validMin,
    required this.validMax,
    required this.fallbackVal,
  });
}

final class FeatureSchemaEntry {
  final int slot;
  final String key;
  final String source;
  final String signalKind;
  final bool required;
  final String nanTreatment;
  final String missingEncoding;
  final String family;
  final double? fallbackValue;

  const FeatureSchemaEntry({
    required this.slot,
    required this.key,
    required this.source,
    required this.signalKind,
    required this.required,
    required this.nanTreatment,
    required this.missingEncoding,
    required this.family,
    this.fallbackValue,
  });

  factory FeatureSchemaEntry.fromJson(Map<String, Object?> d) =>
      FeatureSchemaEntry(
        slot: (d['slot'] as num?)?.toInt() ?? -1,
        key: d['key'] as String,
        source: d['source'] as String? ?? 'extra_signals',
        signalKind: d['signal_kind'] as String? ?? 'numeric',
        required: d['required'] as bool? ?? false,
        nanTreatment: d['nan_treatment'] as String? ?? 'AsFalse',
        missingEncoding: d['missing_encoding'] as String? ?? 'nan',
        family: d['family'] as String? ?? 'other',
        fallbackValue: (d['fallback_value'] as num?)?.toDouble(),
      );
}

final class CanarySelfTest {
  final List<double> inputF32;
  final List<double> expectedRawQ;
  final double tolerance;

  CanarySelfTest({
    required List<double> inputF32,
    required List<double> expectedRawQ,
    this.tolerance = 1e-12,
  })  : inputF32 = List<double>.unmodifiable(inputF32),
        expectedRawQ = List<double>.unmodifiable(expectedRawQ);

  factory CanarySelfTest.fromJson(Map<String, Object?> d) => CanarySelfTest(
        inputF32: (d['input_f32'] as List<Object?>)
            .map((Object? v) => (v as num).toDouble())
            .toList(growable: false),
        expectedRawQ: (d['expected_raw_q'] as List<Object?>)
            .map((Object? v) => (v as num).toDouble())
            .toList(growable: false),
        tolerance: (d['tolerance'] as num?)?.toDouble() ?? 1e-12,
      );
}

final class BundleManifest {
  final String bundleSchemaVersion;
  final String modelId;
  final String modelVersion;
  final String engineId;
  final String baseEngineId;
  final String minHostDomainSemver;
  final int maxHostDomainMajor;
  final Map<String, Object?> treeSpec;
  final List<FeatureSchemaEntry> featureSchema;
  final List<FeatureSchemaEntry> optionalV41Signals;
  final Map<String, Object?> calibrationSummary;
  final Map<String, Object?> artifacts;
  final CanarySelfTest canarySelfTest;
  final Map<String, Object?> provenance;

  BundleManifest({
    required this.bundleSchemaVersion,
    required this.modelId,
    required this.modelVersion,
    required this.engineId,
    required this.baseEngineId,
    required this.minHostDomainSemver,
    required this.maxHostDomainMajor,
    required Map<String, Object?> treeSpec,
    required List<FeatureSchemaEntry> featureSchema,
    List<FeatureSchemaEntry> optionalV41Signals = const <FeatureSchemaEntry>[],
    required Map<String, Object?> calibrationSummary,
    required Map<String, Object?> artifacts,
    required this.canarySelfTest,
    required Map<String, Object?> provenance,
  })  : treeSpec = Map<String, Object?>.unmodifiable(treeSpec),
        featureSchema = List<FeatureSchemaEntry>.unmodifiable(featureSchema),
        optionalV41Signals =
            List<FeatureSchemaEntry>.unmodifiable(optionalV41Signals),
        calibrationSummary =
            Map<String, Object?>.unmodifiable(calibrationSummary),
        artifacts = Map<String, Object?>.unmodifiable(artifacts),
        provenance = Map<String, Object?>.unmodifiable(provenance);

  factory BundleManifest.fromJsonString(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (e) {
      throw PiqbVerificationException('manifest_json_invalid', e.message);
    }
    if (decoded is! Map<String, Object?>) {
      throw const PiqbVerificationException(
        'manifest_json_invalid',
        'Top-level manifest JSON must be an object',
      );
    }
    try {
      final fsRaw = decoded['feature_schema'] as List<Object?>;
      final optRaw = decoded['optional_v4_1_signals'] as List<Object?>? ??
          const <Object?>[];
      return BundleManifest(
        bundleSchemaVersion: decoded['bundle_schema_version'] as String,
        modelId: decoded['model_id'] as String,
        modelVersion: decoded['model_version'] as String,
        engineId: decoded['engine_id'] as String,
        baseEngineId: decoded['base_engine_id'] as String,
        minHostDomainSemver: decoded['min_host_domain_semver'] as String,
        maxHostDomainMajor: (decoded['max_host_domain_major'] as num).toInt(),
        treeSpec: decoded['tree_spec'] as Map<String, Object?>,
        featureSchema: fsRaw
            .map(
              (Object? item) =>
                  FeatureSchemaEntry.fromJson(item as Map<String, Object?>),
            )
            .toList(growable: false),
        optionalV41Signals: optRaw
            .map(
              (Object? item) =>
                  FeatureSchemaEntry.fromJson(item as Map<String, Object?>),
            )
            .toList(growable: false),
        calibrationSummary:
            decoded['calibration_summary'] as Map<String, Object?>,
        artifacts: decoded['artifacts'] as Map<String, Object?>,
        canarySelfTest: CanarySelfTest.fromJson(
          decoded['canary_self_test'] as Map<String, Object?>,
        ),
        provenance: decoded['provenance'] as Map<String, Object?>,
      );
    } on Object catch (e) {
      throw PiqbVerificationException(
        'manifest_schema_invalid',
        'Malformed manifest fields: $e',
      );
    }
  }
}

/// Immutable verified in-memory PIQB v1 model bundle.
final class FrozenResidualBundle {
  final int numTrees;
  final int depth;
  final int numHeads;
  final int numFeatures;
  final int treeType;
  final int leafDtype;
  final double scale;
  final Float64List biases;
  final Float64List baseExpectation;
  final List<FeatureMeta> featureMeta;
  final Uint8List featNanModes;
  final CalibrationCqr calibration;
  final Float32List splitThresholds;
  final Float64List leavesF64;
  final Float32List? leavesF32View;
  final Uint16List? leafWeights;
  final Uint8List splitFeatures;
  final String weightsSha256;
  final BundleManifest? manifest;

  FrozenResidualBundle({
    required this.numTrees,
    required this.depth,
    required this.numHeads,
    required this.numFeatures,
    required this.treeType,
    required this.leafDtype,
    required this.scale,
    required this.biases,
    required this.baseExpectation,
    required List<FeatureMeta> featureMeta,
    required this.featNanModes,
    required this.calibration,
    required this.splitThresholds,
    required this.leavesF64,
    this.leavesF32View,
    this.leafWeights,
    required this.splitFeatures,
    required this.weightsSha256,
    this.manifest,
  }) : featureMeta = List<FeatureMeta>.unmodifiable(featureMeta);

  /// Evaluates the oblivious tree ensemble using exact binary32 narrowing.
  void evalRaw(Float32List xF32, Float64List outRawQ) {
    if (xF32.length != numFeatures) {
      throw ArgumentError(
        'Expected xF32 length $numFeatures, got ${xF32.length}',
      );
    }
    evalCatBoostOblivious(
      xF32: xF32,
      splitFeats: splitFeatures,
      splitThrs: splitThresholds,
      featNanModes: featNanModes,
      leavesF64: leavesF64,
      biases: biases,
      scale: scale,
      numTrees: numTrees,
      depth: depth,
      dimK: numHeads,
      outRawQ: outRawQ,
    );
  }
}

/// Pure-Dart PIQB v1 parser and 5-gate Fail-Closed validator (Blueprint §3.2).
abstract final class PiqbV1Reader {
  /// Parses a PIQB v1 byte buffer strictly verifying alignment, bounds,
  /// finiteness, feature slot ranges, and bucket monotonicity (Gate 4).
  static FrozenResidualBundle parseBytes(
    Uint8List bytes, {
    String? precomputedSha256,
    BundleManifest? manifest,
  }) {
    if (bytes.length < kPiqbHeaderSize) {
      throw PiqbVerificationException(
        'size_out_of_bounds',
        'Buffer too small (${bytes.length} B < $kPiqbHeaderSize B)',
      );
    }
    // Create an aligned copy only if incoming sublistView is unaligned.
    final alignedBytes = (bytes.offsetInBytes % 8 == 0)
        ? bytes
        : Uint8List.fromList(bytes);
    final bd = ByteData.sublistView(alignedBytes);

    final magic = bd.getUint32(0, Endian.little);
    if (magic != kPiqbMagic) {
      throw PiqbVerificationException(
        'piqb_format_invalid',
        'Invalid magic: 0x${magic.toRadixString(16)}',
      );
    }
    final formatVer = bd.getUint16(4, Endian.little);
    if (formatVer != kPiqbFormatVersion) {
      throw PiqbVerificationException(
        'piqb_format_invalid',
        'Unsupported PIQB format_ver=$formatVer',
      );
    }
    final flags = bd.getUint16(6, Endian.little);
    final t = bd.getUint16(8, Endian.little);
    final d = bd.getUint8(10);
    final k = bd.getUint8(11);
    final f = bd.getUint8(12);
    final treeType = bd.getUint8(13);
    final leafDtype = bd.getUint8(14);
    final b = bd.getUint8(15);

    final off1 = bd.getUint32(16, Endian.little);
    final off2 = bd.getUint32(20, Endian.little);
    final off3 = bd.getUint32(24, Endian.little);
    final off4 = bd.getUint32(28, Endian.little);
    final off5 = bd.getUint32(32, Endian.little);
    final off6 = bd.getUint32(36, Endian.little);
    final off7 = bd.getUint32(40, Endian.little);
    final totalBytes = bd.getUint32(44, Endian.little);

    if (totalBytes != alignedBytes.length) {
      throw PiqbVerificationException(
        'piqb_format_invalid',
        'Length mismatch: header total_bytes=$totalBytes, actual=${alignedBytes.length}',
      );
    }
    if (totalBytes % 8 != 0) {
      throw PiqbVerificationException(
        'piqb_alignment_invalid',
        'total_bytes=$totalBytes is not 8-byte aligned',
      );
    }
    if (t <= 0 || d <= 0 || d > 12 || k <= 0 || f <= 0 || b <= 0) {
      throw PiqbVerificationException(
        'piqb_format_invalid',
        'Invalid dimensions T=$t D=$d K=$k F=$f B=$b',
      );
    }
    if (treeType != kTreeTypeCatBoostOblivious &&
        treeType != kTreeTypeXgboostMultiOutput) {
      throw PiqbVerificationException(
        'piqb_format_invalid',
        'Unsupported tree_type=$treeType',
      );
    }
    if (leafDtype != kLeafDtypeFp16 &&
        leafDtype != kLeafDtypeInt16Head &&
        leafDtype != kLeafDtypeFp32) {
      throw PiqbVerificationException(
        'piqb_format_invalid',
        'Unsupported leaf_dtype=$leafDtype',
      );
    }

    final hasWeights = (flags & kFlagHasLeafWeights) != 0;
    final leavesPerTree = 1 << d;

    // Alignment gates matching Dart TypedData view invariants
    if (off1 < kPiqbHeaderSize || off1 % 8 != 0) {
      throw PiqbVerificationException(
        'piqb_alignment_invalid',
        'off1=$off1 violates 8-byte alignment',
      );
    }
    if (off2 % 4 != 0) {
      throw PiqbVerificationException(
        'piqb_alignment_invalid',
        'off2=$off2 violates 4-byte alignment',
      );
    }
    if (off3 % 8 != 0) {
      throw PiqbVerificationException(
        'piqb_alignment_invalid',
        'off3=$off3 violates 8-byte alignment',
      );
    }
    if (off4 % 4 != 0) {
      throw PiqbVerificationException(
        'piqb_alignment_invalid',
        'off4=$off4 violates 4-byte alignment',
      );
    }
    if (off5 % 8 != 0) {
      throw PiqbVerificationException(
        'piqb_alignment_invalid',
        'off5=$off5 violates 8-byte alignment',
      );
    }
    if (hasWeights && off6 % 2 != 0) {
      throw PiqbVerificationException(
        'piqb_alignment_invalid',
        'off6=$off6 violates 2-byte alignment',
      );
    }

    final len1 = (1 + 2 * k) * 8;
    final len2 = f * 16;
    final len3 = (4 * b + 8) * 8;
    final len4 = t * d * 4;
    final len5 = switch (leafDtype) {
      kLeafDtypeFp32 => t * leavesPerTree * k * 4,
      kLeafDtypeFp16 => t * leavesPerTree * k * 2,
      kLeafDtypeInt16Head => k * 8 + t * leavesPerTree * k * 2,
      _ => throw const PiqbVerificationException(
          'piqb_format_invalid',
          'Unsupported leaf_dtype',
        ),
    };
    final len6 = hasWeights ? (t * leavesPerTree * 2) : 0;
    final len7 = t * d;

    if (off1 + len1 > off2 ||
        off2 + len2 > off3 ||
        off3 + len3 > off4 ||
        off4 + len4 > off5 ||
        (hasWeights ? (off5 + len5 > off6 || off6 + len6 > off7) : (off5 + len5 > off7)) ||
        off7 + len7 > totalBytes) {
      throw const PiqbVerificationException(
        'piqb_format_invalid',
        'Segment overlap or out-of-bounds offset detected',
      );
    }

    // Segment 1: GlobalAffine
    final scale = bd.getFloat64(off1, Endian.little);
    if (!scale.isFinite) {
      throw const PiqbVerificationException(
        'piqb_non_finite',
        'Non-finite scale',
      );
    }
    final biases = Float64List(k);
    final baseExpectation = Float64List(k);
    for (var i = 0; i < k; i++) {
      final bi = bd.getFloat64(off1 + (1 + i) * 8, Endian.little);
      final be = bd.getFloat64(off1 + (1 + k + i) * 8, Endian.little);
      if (!bi.isFinite || !be.isFinite) {
        throw const PiqbVerificationException(
          'piqb_non_finite',
          'Non-finite bias or base_expectation',
        );
      }
      biases[i] = bi;
      baseExpectation[i] = be;
    }

    // Segment 2: FeatureMeta
    final featureMeta = <FeatureMeta>[];
    final featNanModes = Uint8List(f);
    for (var i = 0; i < f; i++) {
      final base = off2 + i * 16;
      final slot = bd.getUint8(base);
      final nanMode = bd.getUint8(base + 1);
      final sigKind = bd.getUint8(base + 2);
      final fFlags = bd.getUint8(base + 3);
      final vmin = bd.getFloat32(base + 4, Endian.little);
      final vmax = bd.getFloat32(base + 8, Endian.little);
      final fback = bd.getFloat32(base + 12, Endian.little);
      if (slot != i) {
        throw PiqbVerificationException(
          'piqb_format_invalid',
          'feature_meta[$i].feat_slot=$slot != $i',
        );
      }
      if (nanMode != kNanModeAsIs &&
          nanMode != kNanModeAsFalse &&
          nanMode != kNanModeAsTrue) {
        throw PiqbVerificationException(
          'piqb_format_invalid',
          'Invalid nan_mode=$nanMode at slot $i',
        );
      }
      if (!vmin.isFinite || !vmax.isFinite) {
        throw PiqbVerificationException(
          'piqb_non_finite',
          'Non-finite valid range at slot $i',
        );
      }
      featureMeta.add(
        FeatureMeta(
          featSlot: slot,
          nanMode: nanMode,
          signalKind: sigKind,
          flags: fFlags,
          validMin: vmin,
          validMax: vmax,
          fallbackVal: fback,
        ),
      );
      featNanModes[i] = nanMode;
    }

    // Segment 3: CalibrationCQR (strict bucket center monotonicity)
    final buckets = <CalibrationBucket>[];
    var prevCenter = double.negativeInfinity;
    for (var bi = 0; bi < b; bi++) {
      final base = off3 + bi * 32;
      final center = bd.getFloat64(base, Endian.little);
      final cScale = bd.getFloat64(base + 8, Endian.little);
      final qLo = bd.getFloat64(base + 16, Endian.little);
      final qHi = bd.getFloat64(base + 24, Endian.little);
      if (!center.isFinite ||
          !cScale.isFinite ||
          !qLo.isFinite ||
          !qHi.isFinite) {
        throw PiqbVerificationException(
          'piqb_non_finite',
          'Non-finite calibration bucket $bi',
        );
      }
      if (center <= prevCenter) {
        throw PiqbVerificationException(
          'piqb_bucket_non_monotonic',
          'Bucket centers must be strictly increasing at index $bi',
        );
      }
      prevCenter = center;
      buckets.add(
        CalibrationBucket(
          center: center,
          cScale: cScale,
          qLo: qLo,
          qHi: qHi,
        ),
      );
    }
    final gBase = off3 + b * 32;
    final lambdaVar = bd.getFloat64(gBase, Endian.little);
    final sigmaFloorRatio = bd.getFloat64(gBase + 8, Endian.little);
    final clampSigmaMult = bd.getFloat64(gBase + 16, Endian.little);
    final nLow = bd.getFloat64(gBase + 24, Endian.little);
    final nHigh = bd.getFloat64(gBase + 32, Endian.little);
    final zAlpha = bd.getFloat64(gBase + 40, Endian.little);
    final gatingMode = bd.getFloat64(gBase + 48, Endian.little);
    final reserved = bd.getFloat64(gBase + 56, Endian.little);
    if (!lambdaVar.isFinite ||
        !sigmaFloorRatio.isFinite ||
        !clampSigmaMult.isFinite ||
        !nLow.isFinite ||
        !nHigh.isFinite ||
        !zAlpha.isFinite ||
        !gatingMode.isFinite ||
        !reserved.isFinite) {
      throw const PiqbVerificationException(
        'piqb_non_finite',
        'Non-finite global calibration hyperparameters',
      );
    }
    final calibration = CalibrationCqr(
      buckets: buckets,
      lambdaVar: lambdaVar,
      sigmaFloorRatio: sigmaFloorRatio,
      clampSigmaMult: clampSigmaMult,
      nLow: nLow,
      nHigh: nHigh,
      zAlpha: zAlpha,
      gatingMode: gatingMode,
      reserved: reserved,
    );

    // Segment 4: SplitThresholds (zero-copy Float32List view, Endian.little check)
    final splitThresholds = Float32List.sublistView(alignedBytes, off4, off4 + len4);
    for (var i = 0; i < splitThresholds.length; i++) {
      if (!splitThresholds[i].isFinite) {
        throw const PiqbVerificationException(
          'piqb_non_finite',
          'Non-finite split threshold',
        );
      }
    }

    // Segment 5: LeafValues
    final nLeavesTotal = t * leavesPerTree * k;
    final leavesF64 = Float64List(nLeavesTotal);
    Float32List? leavesF32View;
    if (leafDtype == kLeafDtypeFp32) {
      leavesF32View = Float32List.sublistView(alignedBytes, off5, off5 + len5);
      for (var i = 0; i < nLeavesTotal; i++) {
        final v = leavesF32View[i].toDouble();
        if (!v.isFinite) {
          throw const PiqbVerificationException(
            'piqb_non_finite',
            'Non-finite FP32 leaf value',
          );
        }
        leavesF64[i] = v;
      }
    } else if (leafDtype == kLeafDtypeFp16) {
      final raw = Uint16List.sublistView(alignedBytes, off5, off5 + len5);
      for (var i = 0; i < nLeavesTotal; i++) {
        final v = decodeFp16(raw[i]);
        if (!v.isFinite) {
          throw const PiqbVerificationException(
            'piqb_non_finite',
            'Non-finite FP16 leaf value',
          );
        }
        leavesF64[i] = v;
      }
    } else {
      final scales = Float64List.sublistView(alignedBytes, off5, off5 + k * 8);
      for (var i = 0; i < k; i++) {
        if (!scales[i].isFinite) {
          throw const PiqbVerificationException(
            'piqb_non_finite',
            'Non-finite INT16 head scale',
          );
        }
      }
      final raw = Int16List.sublistView(alignedBytes, off5 + k * 8, off5 + len5);
      for (var i = 0; i < nLeavesTotal; i++) {
        leavesF64[i] = raw[i] * scales[i % k];
      }
    }

    // Segment 6: LeafWeights (optional uint16)
    Uint16List? leafWeights;
    if (hasWeights) {
      leafWeights = Uint16List.sublistView(alignedBytes, off6, off6 + len6);
    }

    // Segment 7: SplitFeatures (uint8)
    final splitFeatures = Uint8List.sublistView(alignedBytes, off7, off7 + len7);
    for (var i = 0; i < splitFeatures.length; i++) {
      if (splitFeatures[i] >= f) {
        throw PiqbVerificationException(
          'piqb_format_invalid',
          'split_features[$i]=${splitFeatures[i]} >= F=$f',
        );
      }
    }

    return FrozenResidualBundle(
      numTrees: t,
      depth: d,
      numHeads: k,
      numFeatures: f,
      treeType: treeType,
      leafDtype: leafDtype,
      scale: scale,
      biases: biases,
      baseExpectation: baseExpectation,
      featureMeta: featureMeta,
      featNanModes: featNanModes,
      calibration: calibration,
      splitThresholds: splitThresholds,
      leavesF64: leavesF64,
      leavesF32View: leavesF32View,
      leafWeights: leafWeights,
      splitFeatures: splitFeatures,
      weightsSha256: precomputedSha256 ?? Sha256Pure.digestHex(alignedBytes),
      manifest: manifest,
    );
  }

  static int _parseSemverMajor(String version) {
    final parts = version.trim().split('.');
    if (parts.length != 3) {
      throw PiqbVerificationException(
        'invalid_semver',
        'Invalid SemVer: "$version"',
      );
    }
    final major = int.tryParse(parts[0]);
    final minor = int.tryParse(parts[1]);
    final patch = int.tryParse(parts[2]);
    if (major == null || minor == null || patch == null || major < 0) {
      throw PiqbVerificationException(
        'invalid_semver',
        'Invalid SemVer: "$version"',
      );
    }
    return major;
  }

  /// Executes ALL 5 Fail-Closed verification gates (Blueprint §3.2):
  /// 1. Size bounds (`64 <= len <= maxBundleBytes`)
  /// 2. SemVer major compatibility & required feature registration
  /// 3. Pure-Dart FIPS 180-4 SHA-256 constant-time verification
  /// 4. Structural alignment, finiteness, slot bounds, bucket monotonicity, manifest match
  /// 5. Canary self-test within `tolerance` (default `<= 1e-12`)
  static FrozenResidualBundle verifyAndLoad({
    required String manifestJson,
    required Uint8List weightsBytes,
    Set<String>? registeredFeatureKeys,
    int maxBundleBytes = kDefaultMaxBundleBytes,
  }) {
    // Gate 1: Size gate
    final nBytes = weightsBytes.length;
    if (nBytes < kPiqbHeaderSize || nBytes > maxBundleBytes) {
      throw PiqbVerificationException(
        'size_out_of_bounds',
        'weights size $nBytes B outside [$kPiqbHeaderSize, $maxBundleBytes]',
      );
    }

    final manifest = BundleManifest.fromJsonString(manifestJson);
    final expectedSize = (manifest.artifacts['weights_size_bytes'] as num?)?.toInt();
    if (expectedSize != null && expectedSize != nBytes) {
      throw PiqbVerificationException(
        'size_mismatch',
        'manifest weights_size_bytes=$expectedSize != actual=$nBytes',
      );
    }

    // Gate 2: SemVer & required feature contract gate
    final major = _parseSemverMajor(manifest.bundleSchemaVersion);
    if (major != kSupportedBundleMajor) {
      throw PiqbVerificationException(
        'unsupported_schema_major',
        'bundle_schema_version major=$major != supported $kSupportedBundleMajor',
      );
    }
    if (registeredFeatureKeys != null) {
      for (final entry in manifest.featureSchema) {
        if (entry.required && !registeredFeatureKeys.contains(entry.key)) {
          throw PiqbVerificationException(
            'missing_required_feature',
            'Required feature "${entry.key}" (slot ${entry.slot}) not registered',
          );
        }
      }
      for (final opt in manifest.optionalV41Signals) {
        if (opt.required && !registeredFeatureKeys.contains(opt.key)) {
          throw PiqbVerificationException(
            'missing_required_feature',
            'Required signal "${opt.key}" not registered',
          );
        }
      }
    }

    // Gate 3: Pure-Dart FIPS 180-4 SHA-256 gate (constant-time)
    final expectedSha = (manifest.artifacts['weights_sha256'] as String?) ?? '';
    final actualSha = Sha256Pure.digestHex(weightsBytes);
    if (expectedSha.trim().length != 64 ||
        !Sha256Pure.constantTimeHexEquals(actualSha, expectedSha)) {
      throw const PiqbVerificationException(
        'sha256_mismatch',
        'weights.piqb SHA-256 verification failed',
      );
    }

    // Gate 4: Structural & numerical PIQB gate + manifest cross-check
    final bundle = parseBytes(
      weightsBytes,
      precomputedSha256: actualSha,
      manifest: manifest,
    );

    if (manifest.featureSchema.length < bundle.numFeatures) {
      throw PiqbVerificationException(
        'feature_count_mismatch',
        'manifest has ${manifest.featureSchema.length} features < PIQB ${bundle.numFeatures}',
      );
    }
    // Any extra feature entries beyond bundle.numFeatures must be optional (forward compat).
    for (var i = bundle.numFeatures; i < manifest.featureSchema.length; i++) {
      if (manifest.featureSchema[i].required) {
        throw PiqbVerificationException(
          'feature_count_mismatch',
          'Extra feature "${manifest.featureSchema[i].key}" beyond PIQB F=${bundle.numFeatures} is marked required',
        );
      }
    }

    final ts = manifest.treeSpec;
    final expectedTrees = (ts['num_trees'] as num?)?.toInt();
    final expectedDepth = (ts['depth'] as num?)?.toInt();
    final expectedQ = ts['quantiles'] as List<Object?>?;
    if (expectedTrees != null && expectedTrees != bundle.numTrees) {
      throw const PiqbVerificationException(
        'tree_count_mismatch',
        'manifest num_trees != PIQB T',
      );
    }
    if (expectedDepth != null && expectedDepth != bundle.depth) {
      throw const PiqbVerificationException(
        'depth_mismatch',
        'manifest depth != PIQB D',
      );
    }
    if (expectedQ != null && expectedQ.length != bundle.numHeads) {
      throw const PiqbVerificationException(
        'head_count_mismatch',
        'manifest quantiles len != PIQB K',
      );
    }

    // Gate 5: Canary self-test (<= 1e-12)
    final canary = manifest.canarySelfTest;
    if (canary.inputF32.length != bundle.numFeatures) {
      throw PiqbVerificationException(
        'canary_shape_mismatch',
        'canary input length ${canary.inputF32.length} != F=${bundle.numFeatures}',
      );
    }
    if (canary.expectedRawQ.length != bundle.numHeads) {
      throw PiqbVerificationException(
        'canary_shape_mismatch',
        'canary output length ${canary.expectedRawQ.length} != K=${bundle.numHeads}',
      );
    }
    final canaryInput = Float32List.fromList(canary.inputF32);
    final actualQ = Float64List(bundle.numHeads);
    bundle.evalRaw(canaryInput, actualQ);

    var maxErr = 0.0;
    for (var k = 0; k < bundle.numHeads; k++) {
      final err = (actualQ[k] - canary.expectedRawQ[k]).abs();
      if (!err.isFinite) {
        throw const PiqbVerificationException(
          'canary_failed',
          'Non-finite canary output',
        );
      }
      if (err > maxErr) maxErr = err;
    }
    if (maxErr > canary.tolerance) {
      throw PiqbVerificationException(
        'canary_failed',
        'canary max_abs_err=$maxErr > tolerance=${canary.tolerance}',
      );
    }

    return bundle;
  }
}
