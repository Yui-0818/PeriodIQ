// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/domain/algo/feature_requirement.dart';
import 'package:periodiq/domain/algo/prediction_context.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';

/// Strategy contract decoupling upper presentation/app layers from specific
/// cycle prediction implementations (statistical v1 vs future edge-AI).
abstract interface class CyclePredictionEngine {
  /// Stable identifier for the prediction engine implementation.
  String get engineId;

  /// Set of input capabilities consumed by this engine.
  Set<FeatureRequirement> get requiredFeatures;

  /// Computes a cycle prediction for [context], or `null` when insufficient
  /// history is available (e.g. empty cycles).
  PredictionResult? predict(PredictionContext context);

  /// Computes a human-auditable explanation trace for [context], or `null`
  /// when unavailable.
  PredictionTrace? explain(PredictionContext context);
}
