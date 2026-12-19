// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';

/// Immutable persisted cycle prediction record.
final class Prediction {
  final int? id;
  final CalendarDate predictedDate;
  final CalendarDate predictedStartLower;
  final CalendarDate predictedStartUpper;
  final double confidence;
  final String modelVersion;
  final String modelParamsJson;
  final CalendarDate? actualDate;
  final int? errorDays;
  final String? createdAtUtc;

  const Prediction({
    this.id,
    required this.predictedDate,
    required this.predictedStartLower,
    required this.predictedStartUpper,
    required this.confidence,
    required this.modelVersion,
    required this.modelParamsJson,
    this.actualDate,
    this.errorDays,
    this.createdAtUtc,
  });

  Prediction copyWith({
    int? id,
    bool clearId = false,
    CalendarDate? predictedDate,
    CalendarDate? predictedStartLower,
    CalendarDate? predictedStartUpper,
    double? confidence,
    String? modelVersion,
    String? modelParamsJson,
    CalendarDate? actualDate,
    bool clearActualDate = false,
    int? errorDays,
    bool clearErrorDays = false,
    String? createdAtUtc,
    bool clearCreatedAtUtc = false,
  }) {
    return Prediction(
      id: clearId ? null : (id ?? this.id),
      predictedDate: predictedDate ?? this.predictedDate,
      predictedStartLower: predictedStartLower ?? this.predictedStartLower,
      predictedStartUpper: predictedStartUpper ?? this.predictedStartUpper,
      confidence: confidence ?? this.confidence,
      modelVersion: modelVersion ?? this.modelVersion,
      modelParamsJson: modelParamsJson ?? this.modelParamsJson,
      actualDate: clearActualDate ? null : (actualDate ?? this.actualDate),
      errorDays: clearErrorDays ? null : (errorDays ?? this.errorDays),
      createdAtUtc:
          clearCreatedAtUtc ? null : (createdAtUtc ?? this.createdAtUtc),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Prediction &&
          id == other.id &&
          predictedDate == other.predictedDate &&
          predictedStartLower == other.predictedStartLower &&
          predictedStartUpper == other.predictedStartUpper &&
          confidence == other.confidence &&
          modelVersion == other.modelVersion &&
          modelParamsJson == other.modelParamsJson &&
          actualDate == other.actualDate &&
          errorDays == other.errorDays &&
          createdAtUtc == other.createdAtUtc;

  @override
  int get hashCode => Object.hash(
        id,
        predictedDate,
        predictedStartLower,
        predictedStartUpper,
        confidence,
        modelVersion,
        modelParamsJson,
        actualDate,
        errorDays,
        createdAtUtc,
      );

  @override
  String toString() =>
      'Prediction(id: $id, predictedDate: $predictedDate, '
      'window: [$predictedStartLower..$predictedStartUpper], '
      'confidence: $confidence, modelVersion: $modelVersion, '
      'actualDate: $actualDate, errorDays: $errorDays)';
}
