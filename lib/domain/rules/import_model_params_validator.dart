// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

/// Strict validator for `predictions[].model_params_json` and
/// `predictions[].model_version` (`ImportModelParams.kt` + `settings.py:146-157`).
abstract final class ImportModelParamsValidator {
  static const String emptyJson = '{}';
  static const int maxModelVersionLen = 32;

  static const List<String> numericFields = <String>[
    'mean_cycle',
    'std_cycle',
    'ema_cycle',
    'prior_mean',
    'prior_std',
  ];

  /// Whitelist of model versions permitted in imported `predictions[]` rows.
  static const Set<String> allowedModelVersions = <String>{
    AlgoConfig.modelVersionNone,
    AlgoConfig.modelVersionCold1,
    AlgoConfig.modelVersionCold2,
    AlgoConfig.modelVersionBayesian,
    'v2_layer12_cqr',
    'hybrid_mq_v2_signal_aware',
    'adaptive-v2.0.0',
    'adaptive-v2-coldstart',
    'adaptive-v2-fallback',
    'stat-v1-emergency',
    'hybrid-mq-v1.0.0',
    'unknown',
  };

  /// Normalizes and validates `predictions[].model_params_json`:
  /// - `null` -> `'{}'`
  /// - `Map<String, Object?>` -> validates known fields, serializes to JSON
  ///   (rejecting non-finite numbers in unknown fields)
  /// - `String` -> `''` becomes `'{}'`; non-empty must be strict JSON object
  ///   passing field checks and is returned **verbatim** without re-encoding
  /// - anything else -> throws [DomainErrorCode.invalidImport].
  static String normalize(Object? raw, CalendarDate predictedDate) {
    if (raw == null) {
      return emptyJson;
    }
    if (raw is Map<Object?, Object?>) {
      final map = _asStringKeyedMap(raw, predictedDate);
      _checkObject(map, predictedDate);
      try {
        return jsonEncode(map);
      } on JsonUnsupportedObjectError {
        throw _reject(
          predictedDate,
          null,
          'contains non-serializable values',
        );
      }
    }
    if (raw is String) {
      return _normalizeText(raw, predictedDate);
    }
    throw _reject(
      predictedDate,
      null,
      'must be an object, JSON text, or null',
    );
  }

  /// Validates and normalizes `predictions[].model_version` against
  /// [allowedModelVersions].
  ///
  /// Missing key falls back to `'unknown'`; explicit `null`, empty string,
  /// non-string, or unrecognized version throws [DomainErrorCode.invalidImport].
  static String validateModelVersion(
    Map<String, Object?> predictionRow,
    CalendarDate predictedDate,
  ) {
    if (!predictionRow.containsKey('model_version')) {
      return 'unknown';
    }
    final raw = predictionRow['model_version'];
    if (raw is! String ||
        raw.length > maxModelVersionLen ||
        !allowedModelVersions.contains(raw)) {
      throw DomainError(
        code: DomainErrorCode.invalidImport,
        message:
            'Prediction ${predictedDate.toIso()} has invalid model_version: '
            '$raw',
        field: 'model_version',
      );
    }
    return raw;
  }

  static String _normalizeText(String text, CalendarDate predictedDate) {
    if (text.isEmpty) {
      return emptyJson;
    }
    final Object? parsed;
    try {
      parsed = jsonDecode(text);
    } on FormatException {
      throw _rejectNotJsonText(predictedDate);
    }
    if (parsed is! Map<String, Object?>) {
      throw _reject(
        predictedDate,
        null,
        'JSON text must represent an object',
      );
    }
    _checkObject(parsed, predictedDate);
    // Preserve valid JSON string verbatim so export/import round-trips
    // byte-for-byte.
    return text;
  }

  static Map<String, Object?> _asStringKeyedMap(
    Map<Object?, Object?> raw,
    CalendarDate predictedDate,
  ) {
    if (raw is Map<String, Object?>) {
      return raw;
    }
    final out = <String, Object?>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (key is! String) {
        throw _reject(
          predictedDate,
          null,
          'object keys must be strings',
        );
      }
      out[key] = entry.value;
    }
    return out;
  }

  static void _checkObject(
    Map<String, Object?> obj,
    CalendarDate predictedDate,
  ) {
    for (final field in numericFields) {
      if (!obj.containsKey(field)) {
        continue;
      }
      final value = obj[field];
      if (value is! num || !value.isFinite) {
        throw _reject(predictedDate, field, 'must be a finite number');
      }
    }

    if (obj.containsKey('prior_weight') && obj['prior_weight'] != null) {
      final value = obj['prior_weight'];
      if (value is! num ||
          !value.isFinite ||
          value.toDouble() < 0.0 ||
          value.toDouble() > 1.0) {
        throw _reject(
          predictedDate,
          'prior_weight',
          'must be a finite number in [0, 1]',
        );
      }
    }

    if (obj.containsKey('n_records') && obj['n_records'] != null) {
      final value = obj['n_records'];
      if (value is! int || value < 0) {
        throw _reject(
          predictedDate,
          'n_records',
          'must be a non-negative integer',
        );
      }
    }
  }

  static DomainError _reject(
    CalendarDate predictedDate,
    String? field,
    String reason,
  ) {
    final subject =
        field == null ? 'model_params_json' : 'model_params_json.$field';
    return DomainError(
      code: DomainErrorCode.invalidImport,
      message:
          'Prediction ${predictedDate.toIso()} has invalid $subject ($reason).',
      field: subject,
    );
  }

  static DomainError _rejectNotJsonText(CalendarDate predictedDate) {
    return DomainError(
      code: DomainErrorCode.invalidImport,
      message:
          'Prediction ${predictedDate.toIso()} has invalid model_params_json '
          '(not valid JSON text).',
      field: 'model_params_json',
    );
  }
}
