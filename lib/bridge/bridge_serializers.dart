// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import '../app/i18n/app_locale.dart';
import '../app/state/vault_session_notifier.dart';
import '../core/calendar_date.dart';
import '../core/py_math.dart';
import '../domain/entities/entities.dart';
import '../domain/reminder/reminder_models.dart';
import '../domain/repositories/repositories.dart';
import '../domain/rules/cycle_boundary_planner.dart';
import '../domain/vault/vault_models.dart';
import 'bridge_protocol.dart';

/// Maximum allowed Unicode code points for user-supplied nicknames on write
/// entry points (`BRG-013`, `DEC-06`). Legacy SQLite reads remain lossless.
const int kMaxNicknameCodePoints = 64;

/// Validates [nickname] code-point length strictly on write entry points.
void validateNicknameLength(String nickname) {
  if (PyMath.unicodeCodePointLength(nickname) > kMaxNicknameCodePoints) {
    throw const DomainError(
      code: DomainErrorCode.validationError,
      message: 'Nickname exceeds $kMaxNicknameCodePoints characters.',
      field: 'nickname',
    );
  }
}

/// Parses a strict ISO `YYYY-MM-DD` [CalendarDate], throwing
/// [DomainErrorCode.validationError] on invalid or missing input.
CalendarDate parseRequiredCalendarDate(Object? raw, String field) {
  final CalendarDate? parsed = CalendarDate.tryParseStrictIso(raw);
  if (parsed == null) {
    throw DomainError(
      code: DomainErrorCode.validationError,
      message: 'Expected YYYY-MM-DD calendar date for $field.',
      field: field,
    );
  }
  return parsed;
}

/// Parses an optional strict ISO `YYYY-MM-DD` [CalendarDate] (`null` allowed).
CalendarDate? parseOptionalCalendarDate(Object? raw, String field) {
  if (raw == null) {
    return null;
  }
  return parseRequiredCalendarDate(raw, field);
}

/// Serializes [VaultSessionState] with strict locked-state redaction:
/// `nickname` and `pendingCorruptionNotice` are emitted ONLY when unlocked;
/// `legacyCandidates` is emitted ONLY when `legacyMigrationRequired`.
Map<String, Object?> serializeVaultStatus(VaultSessionState session) =>
    <String, Object?>{
      'vaultState': session.vaultState.name,
      'noPassphraseEnabled': session.noPassphraseEnabled,
      'bootstrapped': session.bootstrapped,
      'lockedByAutoTimeout': session.lockedByAutoTimeout,
      if (session.isUnlocked) 'nickname': session.nickname,
      if (session.isUnlocked && session.pendingCorruptionNotice != null)
        'pendingCorruptionNotice': session.pendingCorruptionNotice,
      if (session.vaultState == VaultState.legacyMigrationRequired)
        'legacyCandidates': session.legacyCandidates
            .map(serializeLegacyUserCandidate)
            .toList(growable: false),
    };

Map<String, Object?> serializeVaultProfile(VaultProfile profile) =>
    <String, Object?>{
      'nickname': profile.nickname,
      'birthday': profile.birthday?.toIso(),
      'weightKg': profile.weightKg,
      'typicalCycleDays': profile.typicalCycleDays,
      'selfRegularity': profile.selfRegularity,
      'createdAtUtc': profile.createdAtUtc,
    };

VaultProfile parseVaultProfileUpdate(
  Map<String, Object?> params, {
  required VaultProfile current,
}) {
  final String nickname;
  if (params.containsKey('nickname')) {
    final Object? rawNick = params['nickname'];
    if (rawNick is! String) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'nickname must be a string.',
        field: 'nickname',
      );
    }
    nickname = rawNick;
    validateNicknameLength(nickname);
  } else {
    nickname = current.nickname;
  }

  final CalendarDate? birthday;
  if (params.containsKey('birthday')) {
    birthday = parseOptionalCalendarDate(params['birthday'], 'birthday');
  } else {
    birthday = current.birthday;
  }

  final double? weightKg;
  if (params.containsKey('weightKg')) {
    final Object? rawWeight = params['weightKg'];
    if (rawWeight == null) {
      weightKg = null;
    } else if (rawWeight is num && rawWeight.isFinite && rawWeight > 0) {
      weightKg = rawWeight.toDouble();
    } else {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'weightKg must be a positive finite number or null.',
        field: 'weight_kg',
      );
    }
  } else {
    weightKg = current.weightKg;
  }

  final double? typicalCycleDays;
  if (params.containsKey('typicalCycleDays')) {
    final Object? rawTyp = params['typicalCycleDays'];
    if (rawTyp == null) {
      typicalCycleDays = null;
    } else if (rawTyp is num &&
        rawTyp.isFinite &&
        rawTyp >= VaultProfile.minTypicalCycleDays &&
        rawTyp <= VaultProfile.maxTypicalCycleDays) {
      typicalCycleDays = rawTyp.toDouble();
    } else {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'typicalCycleDays must be in [18, 60] or null.',
        field: 'typical_cycle_days',
      );
    }
  } else {
    typicalCycleDays = current.typicalCycleDays;
  }

  final String? selfRegularity;
  if (params.containsKey('selfRegularity')) {
    final Object? rawReg = params['selfRegularity'];
    if (rawReg == null) {
      selfRegularity = null;
    } else if (rawReg is String &&
        VaultProfile.allowedRegularities.contains(rawReg)) {
      selfRegularity = rawReg;
    } else {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message:
            "selfRegularity must be 'regular', 'moderate', 'irregular', or null.",
        field: 'self_regularity',
      );
    }
  } else {
    selfRegularity = current.selfRegularity;
  }

  return VaultProfile(
    nickname: nickname,
    birthday: birthday,
    weightKg: weightKg,
    typicalCycleDays: typicalCycleDays,
    selfRegularity: selfRegularity,
    createdAtUtc: current.createdAtUtc,
  );
}

Map<String, Object?> serializeCycle(Cycle cycle) => <String, Object?>{
      'id': cycle.id,
      'periodStart': cycle.periodStart.toIso(),
      'periodEnd': cycle.periodEnd?.toIso(),
      'cycleLength': cycle.cycleLength,
      'periodDays': cycle.periodDays,
      'isAnomalous': cycle.isAnomalous,
      'disruptorFlags': cycle.disruptorFlags,
      'note': cycle.note,
      'createdAtUtc': cycle.createdAtUtc,
    };

Map<String, Object?> serializeWeightLog(WeightLog log) => <String, Object?>{
      'id': log.id,
      'recordedDate': log.recordedDate.toIso(),
      'weightKg': log.weightKg,
      'createdAtUtc': log.createdAtUtc,
    };

Map<String, Object?> serializeCycleSignal(CycleSignal signal) =>
    <String, Object?>{
      'id': signal.id,
      'recordedDate': signal.recordedDate.toIso(),
      'signalType': signal.signalType,
      'valueNum': signal.valueNum,
      'valueText': signal.valueText,
      'sqi': signal.sqi,
      'accepted': signal.accepted,
      'createdAtUtc': signal.createdAtUtc,
    };

Map<String, Object?> serializePrediction(Prediction prediction) =>
    <String, Object?>{
      'id': prediction.id,
      'predictedDate': prediction.predictedDate.toIso(),
      'predictedStartLower': prediction.predictedStartLower.toIso(),
      'predictedStartUpper': prediction.predictedStartUpper.toIso(),
      'confidence': prediction.confidence,
      'modelVersion': prediction.modelVersion,
      'modelParamsJson': prediction.modelParamsJson,
      'actualDate': prediction.actualDate?.toIso(),
      'errorDays': prediction.errorDays,
      'createdAtUtc': prediction.createdAtUtc,
    };

Map<String, Object?> serializeDateRange(DateRange range) => <String, Object?>{
      'start': range.start.toIso(),
      'end': range.end.toIso(),
    };

Map<String, Object?> serializeCyclePhaseSpan(CyclePhaseSpan span) =>
    <String, Object?>{
      'phase': span.phase.name,
      'basis': span.basis?.name,
      'range': serializeDateRange(span.range),
    };

Map<String, Object?> serializeOvulationWindow(OvulationWindow window) =>
    <String, Object?>{
      'ovulationDay': window.ovulationDay.toIso(),
      'windowStart': window.windowStart.toIso(),
      'windowEnd': window.windowEnd.toIso(),
      'sigmaDays': window.sigmaDays,
      'confidence': window.confidence,
    };

Map<String, Object?> serializeOvulationEstimate(OvulationEstimate estimate) =>
    <String, Object?>{
      'available': estimate.available,
      'ovulationWindow': estimate.ovulationWindow == null
          ? null
          : serializeOvulationWindow(estimate.ovulationWindow!),
      'sigmaDays': estimate.sigmaDays,
      'phaseSpans': estimate.phaseSpans
          .map(serializeCyclePhaseSpan)
          .toList(growable: false),
      'predictedPeriodDays': estimate.predictedPeriodDays,
      'currentPeriodPredictedEnd':
          estimate.currentPeriodPredictedEnd?.toIso(),
      'nextPeriodPredictedEnd': estimate.nextPeriodPredictedEnd?.toIso(),
      'predictedPeriodWindows': estimate.predictedPeriodWindows
          .map(serializeDateRange)
          .toList(growable: false),
      'basis': estimate.basis,
    };

Map<String, Object?> serializeDailyRecord(DailyRecord record) =>
    <String, Object?>{
      'recordDate': record.recordDate.toIso(),
      'painPresent': record.painPresent,
      'painLevel': record.painLevel,
      'flowLevel': record.flowLevel,
      'moodLevel': record.moodLevel,
      'moodTags': record.moodTags,
      'createdAtUtc': record.createdAtUtc,
      'updatedAtUtc': record.updatedAtUtc,
    };

/// Parses a [DailyRecord] payload for `daily.upsert`, validating field bounds
/// with [DomainErrorCode.validationError] before constructing [DailyRecord].
DailyRecord parseDailyRecordInput(Map<String, Object?> params) {
  final CalendarDate recordDate = parseRequiredCalendarDate(
    params['recordDate'] ?? params['date'],
    'record_date',
  );

  final Object? rawPainPresent = params['painPresent'];
  if (rawPainPresent is! bool) {
    throw const DomainError(
      code: DomainErrorCode.validationError,
      message: 'painPresent must be a boolean.',
      field: 'pain_present',
    );
  }

  final Object? rawPainLevel = params['painLevel'];
  final int? painLevel;
  if (rawPainLevel == null) {
    painLevel = null;
  } else if (rawPainLevel is int && rawPainLevel >= 1 && rawPainLevel <= 10) {
    painLevel = rawPainLevel;
  } else {
    throw const DomainError(
      code: DomainErrorCode.validationError,
      message: 'painLevel must be an integer in 1..10.',
      field: 'pain_level',
    );
  }

  if (rawPainPresent && painLevel == null) {
    throw const DomainError(
      code: DomainErrorCode.validationError,
      message: 'painLevel (1-10) is required when painPresent is true.',
      field: 'pain_level',
    );
  }
  if (!rawPainPresent && painLevel != null) {
    throw const DomainError(
      code: DomainErrorCode.validationError,
      message: 'painLevel must be null when painPresent is false.',
      field: 'pain_level',
    );
  }

  final Object? rawFlow = params['flowLevel'];
  if (rawFlow is! int || rawFlow < 1 || rawFlow > 10) {
    throw const DomainError(
      code: DomainErrorCode.validationError,
      message: 'flowLevel must be an integer in 1..10.',
      field: 'flow_level',
    );
  }

  final Object? rawMood = params['moodLevel'];
  if (rawMood is! int || rawMood < 1 || rawMood > 10) {
    throw const DomainError(
      code: DomainErrorCode.validationError,
      message: 'moodLevel must be an integer in 1..10.',
      field: 'mood_level',
    );
  }

  final Object? rawTags = params['moodTags'];
  final List<String> moodTags;
  if (rawTags == null) {
    moodTags = const <String>[];
  } else if (rawTags is List<Object?>) {
    final List<String> out = <String>[];
    for (final Object? item in rawTags) {
      if (item is! String) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'Each mood tag must be a string.',
          field: 'mood_tags',
        );
      }
      out.add(item);
    }
    moodTags = out;
  } else {
    throw const DomainError(
      code: DomainErrorCode.validationError,
      message: 'moodTags must be a list of strings.',
      field: 'mood_tags',
    );
  }

  return DailyRecord(
    recordDate: recordDate,
    painPresent: rawPainPresent,
    painLevel: painLevel,
    flowLevel: rawFlow,
    moodLevel: rawMood,
    moodTags: moodTags,
  );
}

Map<String, Object?> serializeDailyJournal(DailyJournal journal) =>
    <String, Object?>{
      'recordDate': journal.recordDate.toIso(),
      'note': journal.note,
      'codePointLength': journal.codePointLength,
    };

Map<String, Object?> serializeBackupSnapshotInfo(BackupSnapshotInfo info) =>
    <String, Object?>{
      'snapshotId': info.snapshotId,
      'createdAtUtc': info.createdAtUtc,
      'sizeBytes': info.sizeBytes,
    };

Map<String, Object?> serializeBackupImportSummary(BackupImportSummary s) =>
    <String, Object?>{
      'cyclesCount': s.cyclesCount,
      'predictionsCount': s.predictionsCount,
      'dailyRecordsCount': s.dailyRecordsCount,
      'weightLogsCount': s.weightLogsCount,
      'cycleSignalsCount': s.cycleSignalsCount,
      'snapshotId': s.snapshotId,
    };

Map<String, Object?> serializeLegacyUserCandidate(LegacyUserCandidate c) =>
    <String, Object?>{
      'id': c.id,
      'username': c.username,
      'nickname': c.nickname,
      'cycleCount': c.cycleCount,
      'journalCount': c.journalCount,
      'createdAtUtc': c.createdAtUtc,
    };

Map<String, Object?> serializeLegacyMigrationReport(LegacyMigrationReport r) =>
    <String, Object?>{
      'migratedNickname': r.migratedNickname,
      'cyclesCount': r.cyclesCount,
      'predictionsCount': r.predictionsCount,
      'dailyRecordsCount': r.dailyRecordsCount,
      'journalsCount': r.journalsCount,
      'legacyWiped': r.legacyWiped,
    };

Map<String, Object?> serializeUiPrefs(
  UiPrefs prefs, {
  required AppLocale resolvedLocale,
}) =>
    <String, Object?>{
      'themeId': prefs.themeId,
      'localeCode': prefs.localeCode,
      'resolvedLocale': resolvedLocale.code,
    };

Map<String, Object?> serializeReminderSettings(ReminderSettings r) =>
    <String, Object?>{
      'enabled': r.enabled,
      'advanceEnabled': r.advanceEnabled,
      'advanceDays': r.clampedAdvanceDays,
      'onDayEnabled': r.onDayEnabled,
      'overdueEnabled': r.overdueEnabled,
      'dailyFillEnabled': r.dailyFillEnabled,
      'cycleNotifyHour': r.clampedCycleNotifyHour,
      'dailyFillHour': r.clampedDailyFillHour,
    };

Map<String, Object?> serializeDevicePrefs(DevicePrefs p) => <String, Object?>{
      'tiltParallaxEnabled': p.tiltParallaxEnabled,
      'windowCloseAction': p.windowCloseAction.wireValue,
      'reminders': serializeReminderSettings(p.reminders),
      'cervicalMucusEnabled': p.cervicalMucusEnabled,
      'ppgEnabled': p.ppgEnabled,
      'lastTzOffsetMin': p.lastTzOffsetMin,
      'dismissedTzPromptCycleStart': p.dismissedTzPromptCycleStart,
    };

Map<String, Object?> serializeCycleBoundaryResult(CycleBoundaryResult r) =>
    <String, Object?>{
      'kind': r.kind?.name,
      'applied': r.applied,
      'noopErrorCode': r.noopErrorCode == null
          ? null
          : BridgeErrorCode.fromDomainErrorCode(r.noopErrorCode!),
      'noopKey': r.noopKey,
    };
