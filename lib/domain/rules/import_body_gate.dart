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
  static const int maxImportWeightLogs = 4000;
  static const int maxImportCycleSignals = 8000;
  static const int maxNestingDepth = 64;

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

    if (text.contains(_replacementChar) || containsLoneSurrogate(text)) {
      throw const DomainError(
        code: DomainErrorCode.invalidImport,
        message:
            'Import text contains U+FFFD replacement characters or lone '
            'UTF-16 surrogates; save as valid UTF-8.',
        field: 'body',
      );
    }

    enforceJsonNestingDepth(text, maxNestingDepth);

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

    _validateDecodedTree(decoded, maxNestingDepth);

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
      // Never honor untrusted allow_anomalies flags inside imported JSON (BKR-008).
      allowAnomalies: false,
    );
  }

  /// Returns `true` if [text] contains any unpaired UTF-16 surrogate code unit.
  static bool containsLoneSurrogate(String text) {
    for (var i = 0; i < text.length; i++) {
      final cu = text.codeUnitAt(i);
      if (cu >= 0xD800 && cu <= 0xDBFF) {
        if (i + 1 >= text.length) {
          return true;
        }
        final next = text.codeUnitAt(i + 1);
        if (next < 0xDC00 || next > 0xDFFF) {
          return true;
        }
        i++;
      } else if (cu >= 0xDC00 && cu <= 0xDFFF) {
        return true;
      }
    }
    return false;
  }

  /// Fast O(n) pre-`jsonDecode` nesting-depth guard preventing call-stack
  /// exhaustion on deeply nested arrays/objects (`BKR-004`).
  static void enforceJsonNestingDepth(
    String text,
    int maxDepth, {
    String field = 'body',
  }) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = 0; i < text.length; i++) {
      final cu = text.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (cu == 0x5C) {
          escaped = true;
        } else if (cu == 0x22) {
          inString = false;
        }
        continue;
      }
      if (cu == 0x22) {
        inString = true;
      } else if (cu == 0x7B || cu == 0x5B) {
        depth++;
        if (depth > maxDepth) {
          throw DomainError(
            code: DomainErrorCode.validationError,
            message:
                'Import JSON exceeds maximum nesting depth ($maxDepth).',
            field: field,
          );
        }
      } else if (cu == 0x7D || cu == 0x5D) {
        if (depth > 0) {
          depth--;
        }
      }
    }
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

  /// Iterative DFS validating nesting depth (`<= maxDepth`), U+FFFD, and lone
  /// UTF-16 surrogates without recursive call-stack frames (`BKR-004`, `BKR-018`).
  static void _validateDecodedTree(Object? root, int maxDepth) {
    final stack = <(Object?, int)>[(root, 0)];
    while (stack.isNotEmpty) {
      final (node, depth) = stack.removeLast();
      if (node is String) {
        if (node.contains(_replacementChar) || containsLoneSurrogate(node)) {
          throw const DomainError(
            code: DomainErrorCode.invalidImport,
            message:
                'Import JSON contains U+FFFD replacement characters or lone '
                'UTF-16 surrogates; save as valid UTF-8.',
            field: 'body',
          );
        }
      } else if (node is List<Object?>) {
        if (depth >= maxDepth) {
          throw DomainError(
            code: DomainErrorCode.validationError,
            message: 'Import JSON exceeds maximum nesting depth ($maxDepth).',
            field: 'body',
          );
        }
        for (var i = node.length - 1; i >= 0; i--) {
          stack.add((node[i], depth + 1));
        }
      } else if (node is Map<String, Object?>) {
        if (depth >= maxDepth) {
          throw DomainError(
            code: DomainErrorCode.validationError,
            message: 'Import JSON exceeds maximum nesting depth ($maxDepth).',
            field: 'body',
          );
        }
        for (final entry in node.entries) {
          if (entry.key.contains(_replacementChar) ||
              containsLoneSurrogate(entry.key)) {
            throw const DomainError(
              code: DomainErrorCode.invalidImport,
              message:
                  'Import JSON contains U+FFFD replacement characters or lone '
                  'UTF-16 surrogates; save as valid UTF-8.',
              field: 'body',
            );
          }
          stack.add((entry.value, depth + 1));
        }
      }
    }
  }
}
