// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';

import 'package:periodiq/domain/vault/vault_models.dart';

/// Validated top-level JSON import payload produced by [ImportBodyGate].
final class ParsedImportBody {
  final List<Object?> cycles;
  final List<Object?> predictions;

  /// `null` when `daily_records` key was absent (preserve existing rows);
  /// empty list when `[]` was explicitly supplied (clear existing rows).
  final List<Object?>? dailyRecords;
  final Map<String, Object?>? modelParams;
  final Map<String, Object?>? appSettings;
  final bool allowAnomalies;

  const ParsedImportBody({
    required this.cycles,
    required this.predictions,
    required this.dailyRecords,
    required this.modelParams,
    required this.appSettings,
    required this.allowAnomalies,
  });

  /// Returns `(originalIndex, rowMap)` pairs for each map entry in [cycles],
  /// preserving original indices for G1–G5 anomaly labels.
  List<(int, Map<String, Object?>)> get indexedCycleMaps {
    final out = <(int, Map<String, Object?>)>[];
    for (var i = 0; i < cycles.length; i++) {
      final item = cycles[i];
      if (item is Map<String, Object?>) {
        out.add((i, item));
      }
    }
    return out;
  }
}

/// Entry gate for JSON backup imports (`ImportBodyGate.kt` +
/// `ImportGate.kt:331-391`).
///
/// Enforces in order:
/// 1. Raw UTF-8 byte length `<= 8 MiB` ([maxImportBytes]) BEFORE `jsonDecode`.
/// 2. Strip leading UTF-8 BOM (`\uFEFF`); reject empty/blank input.
/// 3. Reject raw or escaped Unicode replacement character (`U+FFFD`).
/// 4. Strict RFC 8259 JSON decode + top-level object check.
/// 5. Container shape checks (`daily_records` explicit `null` rejected with
///    [DomainErrorCode.validationError], absent -> `null`, `[]` -> empty list).
/// 6. Non-empty `cycles` check ([DomainErrorCode.emptyImport]) and row caps.
abstract final class ImportBodyGate {
  static const int maxImportBytes = 8 * 1024 * 1024;
  static const int maxImportCycles = 1000;
  static const int maxImportPredictions = 2000;
  static const int maxImportDailyRecords = 4000;

  static const String _bom = '\uFEFF';
  static const String _replacementChar = '\uFFFD';

  /// Parses raw UTF-8 encoded backup bytes, enforcing [maxImportBytes] before
  /// decoding.
  static ParsedImportBody parseBytes(List<int> rawBytes) {
    if (rawBytes.length > maxImportBytes) {
      throw const DomainError(
        code: DomainErrorCode.importTooLarge,
        message: 'Import payload exceeds the 8 MiB size limit.',
        field: 'body',
      );
    }
    final decoded = utf8.decode(rawBytes, allowMalformed: true);
    return parse(decoded);
  }

  /// Parses and validates raw JSON text according to import gate rules.
  static ParsedImportBody parse(String? raw) {
    if (raw == null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Import body is empty.',
        field: 'body',
      );
    }

    final byteLength = utf8ByteLength(raw);
    if (byteLength > maxImportBytes) {
      throw DomainError(
        code: DomainErrorCode.importTooLarge,
        message:
            'Import payload ($byteLength bytes) exceeds the 8 MiB limit '
            '($maxImportBytes bytes).',
        field: 'body',
      );
    }

    final text = raw.startsWith(_bom) ? raw.substring(1) : raw;
    if (text.trim().isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Import body is empty.',
        field: 'body',
      );
    }

    if (text.contains(_replacementChar)) {
      throw const DomainError(
        code: DomainErrorCode.invalidImport,
        message:
            'Import text contains U+FFFD replacement characters; save as UTF-8.',
        field: 'body',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (e) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: 'Import body is not valid JSON: ${e.message}',
        field: 'body',
      );
    }

    if (decoded is! Map<String, Object?>) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Import JSON top-level value must be an object.',
        field: 'body',
      );
    }

    final cycles = _listOrAbsent(decoded, 'cycles') ?? const <Object?>[];
    final predictions =
        _listOrAbsent(decoded, 'predictions') ?? const <Object?>[];

    if (decoded.containsKey('daily_records') &&
        decoded['daily_records'] == null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'daily_records should be a list, not null.',
        field: 'daily_records',
      );
    }
    final dailyRecords = _listOrAbsent(decoded, 'daily_records');
    final modelParams = _mapOrAbsent(decoded, 'model_params');
    final appSettings = _mapOrAbsent(decoded, 'app_settings');

    if (_containsReplacementChar(decoded)) {
      throw const DomainError(
        code: DomainErrorCode.invalidImport,
        message:
            'Import JSON contains U+FFFD replacement characters; save as UTF-8.',
        field: 'body',
      );
    }

    if (cycles.isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.emptyImport,
        message: 'Import payload must contain at least one cycle record.',
        field: 'cycles',
      );
    }

    if (cycles.length > maxImportCycles) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'cycles exceeds maximum import count ($maxImportCycles).',
        field: 'cycles',
      );
    }
    if (predictions.length > maxImportPredictions) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message:
            'predictions exceeds maximum import count '
            '($maxImportPredictions).',
        field: 'predictions',
      );
    }
    if (dailyRecords != null && dailyRecords.length > maxImportDailyRecords) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message:
            'daily_records exceeds maximum import count '
            '($maxImportDailyRecords).',
        field: 'daily_records',
      );
    }

    return ParsedImportBody(
      cycles: List<Object?>.unmodifiable(cycles),
      predictions: List<Object?>.unmodifiable(predictions),
      dailyRecords: dailyRecords == null
          ? null
          : List<Object?>.unmodifiable(dailyRecords),
      modelParams: modelParams == null
          ? null
          : Map<String, Object?>.unmodifiable(modelParams),
      appSettings: appSettings == null
          ? null
          : Map<String, Object?>.unmodifiable(appSettings),
      allowAnomalies: decoded['allow_anomalies'] == true,
    );
  }

  /// Computes exact UTF-8 byte length of [text] without allocating a buffer.
  static int utf8ByteLength(String text) {
    var total = 0;
    for (var i = 0; i < text.length; i++) {
      final codeUnit = text.codeUnitAt(i);
      if (codeUnit < 0x80) {
        total += 1;
      } else if (codeUnit < 0x800) {
        total += 2;
      } else if (codeUnit >= 0xD800 &&
          codeUnit <= 0xDBFF &&
          i + 1 < text.length) {
        final next = text.codeUnitAt(i + 1);
        if (next >= 0xDC00 && next <= 0xDFFF) {
          total += 4;
          i++;
        } else {
          total += 3;
        }
      } else {
        total += 3;
      }
    }
    return total;
  }

  static List<Object?>? _listOrAbsent(
    Map<String, Object?> body,
    String key,
  ) {
    if (!body.containsKey(key) || body[key] == null) {
      return null;
    }
    final value = body[key];
    if (value is! List<Object?>) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$key should be a list.',
        field: key,
      );
    }
    return value;
  }

  static Map<String, Object?>? _mapOrAbsent(
    Map<String, Object?> body,
    String key,
  ) {
    if (!body.containsKey(key) || body[key] == null) {
      return null;
    }
    final value = body[key];
    if (value is! Map<String, Object?>) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$key should be an object.',
        field: key,
      );
    }
    return value;
  }

  static bool _containsReplacementChar(Object? node) {
    if (node is String) {
      return node.contains(_replacementChar);
    }
    if (node is List<Object?>) {
      for (final item in node) {
        if (_containsReplacementChar(item)) return true;
      }
      return false;
    }
    if (node is Map<String, Object?>) {
      for (final entry in node.entries) {
        if (entry.key.contains(_replacementChar) ||
            _containsReplacementChar(entry.value)) {
          return true;
        }
      }
      return false;
    }
    return false;
  }
}
