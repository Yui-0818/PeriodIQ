// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';

import '../domain/rules/import_anomaly_gate.dart';
import '../domain/vault/vault_models.dart';

/// Stable wire error codes returned by [BridgeDispatcher].
abstract final class BridgeErrorCode {
  static const String badRequest = 'BAD_REQUEST';
  static const String unauthorized = 'UNAUTHORIZED';
  static const String methodNotFound = 'METHOD_NOT_FOUND';
  static const String internalError = 'INTERNAL_ERROR';
  static const String fileIoFailed = 'FILE_IO_FAILED';
  static const String permissionDenied = 'PERMISSION_DENIED';

  static const String wrongPassphrase = 'WRONG_PASSPHRASE';
  static const String invalidPassphrase = 'INVALID_PASSPHRASE';
  static const String riskAckRequired = 'RISK_ACK_REQUIRED';
  static const String vaultLocked = 'VAULT_LOCKED';
  static const String vaultAlreadyInitialized = 'VAULT_ALREADY_INITIALIZED';
  static const String journalReadonly = 'JOURNAL_READONLY';
  static const String dailyWindow = 'DAILY_WINDOW';
  static const String notPeriodDay = 'NOT_PERIOD_DAY';
  static const String invalidDaily = 'INVALID_DAILY';
  static const String importTooLarge = 'IMPORT_TOO_LARGE';
  static const String emptyImport = 'EMPTY_IMPORT';
  static const String invalidImport = 'INVALID_IMPORT';
  static const String dataAnomaly = 'DATA_ANOMALY';
  static const String validationError = 'VALIDATION_ERROR';
  static const String corruptionRecovered = 'CORRUPTION_RECOVERED';
  static const String legacyMigrationFailed = 'LEGACY_MIGRATION_FAILED';

  /// Exhaustive 1:1 mapping from [DomainErrorCode] to stable wire codes.
  static String fromDomainErrorCode(DomainErrorCode code) => switch (code) {
        DomainErrorCode.wrongPassphrase => wrongPassphrase,
        DomainErrorCode.invalidPassphrase => invalidPassphrase,
        DomainErrorCode.riskAckRequired => riskAckRequired,
        DomainErrorCode.vaultLocked => vaultLocked,
        DomainErrorCode.vaultAlreadyInitialized => vaultAlreadyInitialized,
        DomainErrorCode.journalReadonly => journalReadonly,
        DomainErrorCode.dailyWindow => dailyWindow,
        DomainErrorCode.notPeriodDay => notPeriodDay,
        DomainErrorCode.invalidDaily => invalidDaily,
        DomainErrorCode.importTooLarge => importTooLarge,
        DomainErrorCode.emptyImport => emptyImport,
        DomainErrorCode.invalidImport => invalidImport,
        DomainErrorCode.dataAnomaly => dataAnomaly,
        DomainErrorCode.validationError => validationError,
        DomainErrorCode.corruptionRecovered => corruptionRecovered,
        DomainErrorCode.legacyMigrationFailed => legacyMigrationFailed,
      };
}

/// Exception thrown when an inbound RPC envelope or parameter fails wire
/// validation before domain execution.
final class BridgeProtocolException implements Exception {
  const BridgeProtocolException({
    required this.message,
    this.field,
    this.requestId = '',
  });

  final String message;
  final String? field;
  final String requestId;
}

/// Inbound in-memory JSON-RPC request envelope.
final class BridgeRequest {
  const BridgeRequest({
    required this.id,
    required this.method,
    this.params = const <String, Object?>{},
  });

  final String id;
  final String method;
  final Map<String, Object?> params;

  static const int maxIdLength = 128;
  static final RegExp _invalidIdCharPattern =
      RegExp(r'[\x00-\x1f\x7f\u2028\u2029]');

  /// Validates an inbound RPC request id without echoing untrusted text.
  static bool isValidId(Object? rawId) =>
      rawId is String &&
      rawId.isNotEmpty &&
      rawId.length <= maxIdLength &&
      !_invalidIdCharPattern.hasMatch(rawId);

  /// Parses an inbound map into a validated [BridgeRequest].
  ///
  /// Throws [BridgeProtocolException] with a sanitized static message (never
  /// echoing raw user payload content) when required fields are invalid.
  factory BridgeRequest.fromJsonMap(Map<Object?, Object?> json) {
    final Object? rawId = json['id'];
    if (!isValidId(rawId)) {
      throw const BridgeProtocolException(
        message: 'Request id must be a valid non-empty string.',
        field: 'id',
      );
    }
    final String safeId = rawId! as String;

    final Object? rawMethod = json['method'];
    if (rawMethod is! String || rawMethod.trim().isEmpty) {
      throw BridgeProtocolException(
        message: 'Request method must be a non-empty string.',
        field: 'method',
        requestId: safeId,
      );
    }

    final Object? rawParams = json['params'];
    final Map<String, Object?> parsedParams;
    if (rawParams == null) {
      parsedParams = const <String, Object?>{};
    } else if (rawParams is Map<Object?, Object?>) {
      final Map<String, Object?> normalized = <String, Object?>{};
      for (final MapEntry<Object?, Object?> entry in rawParams.entries) {
        if (entry.key is! String) {
          throw BridgeProtocolException(
            message: 'Request params keys must be strings.',
            field: 'params',
            requestId: safeId,
          );
        }
        normalized[entry.key! as String] = entry.value;
      }
      parsedParams = Map<String, Object?>.unmodifiable(normalized);
    } else {
      throw BridgeProtocolException(
        message: 'Request params must be a JSON object.',
        field: 'params',
        requestId: safeId,
      );
    }

    return BridgeRequest(
      id: safeId,
      method: rawMethod.trim(),
      params: parsedParams,
    );
  }

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'id': id,
        'method': method,
        'params': params,
      };
}

/// Structured wire error payload inside [BridgeResponse].
final class BridgeError {
  const BridgeError({
    required this.code,
    required this.message,
    this.field,
    this.details,
  });

  final String code;
  final String message;
  final String? field;
  final Object? details;

  /// Converts a [DomainError] into a [BridgeError], serializing G1–G5
  /// [ImportAnomaly] lists into [details] and redacting sensitive paths so raw
  /// passphrases or private journal text are never echoed.
  factory BridgeError.fromDomainError(
    DomainError error, {
    bool redactSensitiveInput = false,
  }) {
    final String wireCode = BridgeErrorCode.fromDomainErrorCode(error.code);
    Object? serializedDetails;
    if (!redactSensitiveInput &&
        error.code == DomainErrorCode.dataAnomaly &&
        error.details is List) {
      final List<ImportAnomaly> anomalies =
          (error.details! as List).whereType<ImportAnomaly>().toList();
      if (anomalies.isNotEmpty) {
        serializedDetails = serializeImportAnomalies(anomalies);
      }
    }

    final String safeMessage = redactSensitiveInput
        ? sanitizedMessageForDomainError(error.code)
        : error.message;

    return BridgeError(
      code: wireCode,
      message: safeMessage,
      field: error.field,
      details: serializedDetails,
    );
  }

  /// Returns a static, non-echoing message for [code] on sensitive routes.
  static String sanitizedMessageForDomainError(DomainErrorCode code) =>
      switch (code) {
        DomainErrorCode.wrongPassphrase => 'Incorrect passphrase.',
        DomainErrorCode.invalidPassphrase =>
          'Passphrase does not meet policy requirements.',
        DomainErrorCode.riskAckRequired =>
          'Explicit risk acknowledgement is required.',
        DomainErrorCode.vaultLocked => 'Vault is locked.',
        DomainErrorCode.vaultAlreadyInitialized =>
          'Vault is already initialized.',
        DomainErrorCode.journalReadonly =>
          'Only today\'s journal can be edited.',
        DomainErrorCode.dailyWindow =>
          'Daily record is outside the allowed recording window.',
        DomainErrorCode.notPeriodDay => 'Selected date is not a period day.',
        DomainErrorCode.invalidDaily => 'Invalid daily record data.',
        DomainErrorCode.importTooLarge =>
          'Import payload exceeds the 8 MiB limit.',
        DomainErrorCode.emptyImport => 'Import payload is empty.',
        DomainErrorCode.invalidImport => 'Invalid import payload.',
        DomainErrorCode.dataAnomaly => 'Import data contains anomaly warnings.',
        DomainErrorCode.validationError => 'Validation failed.',
        DomainErrorCode.corruptionRecovered =>
          'Corrupted vault database was quarantined and recovered.',
        DomainErrorCode.legacyMigrationFailed =>
          'Legacy v3 vault migration failed.',
      };

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'code': code,
        'message': message,
        if (field != null) 'field': field,
        if (details != null) 'details': details,
      };
}

/// Outbound JSON-RPC response envelope.
final class BridgeResponse {
  const BridgeResponse.ok({
    required this.id,
    this.result,
  })  : ok = true,
        error = null;

  const BridgeResponse.err({
    required this.id,
    required BridgeError this.error,
  })  : ok = false,
        result = null;

  final String id;
  final bool ok;
  final Object? result;
  final BridgeError? error;

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'id': id,
        'ok': ok,
        if (ok) 'result': result else 'error': error!.toJsonMap(),
      };

  String toJsonString() => _escapeJsonLineSeparators(jsonEncode(toJsonMap()));
}

/// Unsolicited push event emitted by [BridgeDispatcher.events].
final class BridgeEvent {
  const BridgeEvent({
    required this.event,
    this.payload = const <String, Object?>{},
  });

  final String event;
  final Map<String, Object?> payload;

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'event': event,
        'payload': payload,
      };

  String toJsonString() => _escapeJsonLineSeparators(jsonEncode(toJsonMap()));
}

String _escapeJsonLineSeparators(String json) => json
    .replaceAll('\u2028', r'\u2028')
    .replaceAll('\u2029', r'\u2029');

/// Serializes an [ImportAnomaly] warning (`G1`–`G5`) into a JSON-safe map.
Map<String, Object?> serializeImportAnomaly(ImportAnomaly anomaly) =>
    <String, Object?>{
      'code': anomaly.code,
      'field': anomaly.field,
      'value': anomaly.value,
      'expected': anomaly.expected,
      'expectedEn': anomaly.expectedEn,
      'message': anomaly.message,
      'messageEn': anomaly.messageEn,
      'messageEs': anomaly.messageEs,
    };

/// Serializes a list of [ImportAnomaly] warnings into JSON-safe maps.
List<Map<String, Object?>> serializeImportAnomalies(
  Iterable<ImportAnomaly> anomalies,
) =>
    anomalies.map(serializeImportAnomaly).toList(growable: false);
