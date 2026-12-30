// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

/// Pure-Dart validation gate and mood-tag codec for daily cycle records.
///
/// Validation order matches `DailyPutGate.kt` / `routes/daily.py` strictly:
/// 1. Field types, ranges (`1..10`), bidirectional pain invariant, and `moodTags`,
///    else [DomainErrorCode.validationError].
/// 2. `day <= today`, else [DomainErrorCode.validationError].
/// 3. `today - 1 <= day <= today`, else [DomainErrorCode.dailyWindow].
/// 4. `isPeriodDay(day)`, else [DomainErrorCode.notPeriodDay] (never invoked if
///    steps 1–3 fail).
abstract final class DailyRecordGate {
  static const int dailyBackfillWindowDays = 2;
  static const int maxMoodTagsCount = 8;
  static const int moodTagIdMaxChars = 24;

  static const List<String> moodTagIdsMood = <String>[
    'calm',
    'happy',
    'energetic',
    'steady',
    'irritable',
    'anxious',
    'sad',
    'sensitive',
  ];

  static const List<String> moodTagIdsBody = <String>[
    'cramps',
    'headache',
    'bloating',
    'back_ache',
    'tender_breasts',
    'fatigue',
    'nausea',
    'cravings',
    'acne',
    'insomnia',
  ];

  /// Medically curated body tags displayed in the interactive star chart
  /// (excludes low-specificity cosmetic tags like `acne` while [allowedMoodTagIds]
  /// preserves all 18 schema IDs for backward-compatible backup/v3 imports).
  static const List<String> curatedMoodTagIdsBody = <String>[
    'cramps',
    'headache',
    'bloating',
    'back_ache',
    'tender_breasts',
    'fatigue',
    'nausea',
    'cravings',
    'insomnia',
  ];

  static final List<String> curatedDisplayMoodTagIds =
      List<String>.unmodifiable(<String>[
    ...moodTagIdsMood,
    ...curatedMoodTagIdsBody,
  ]);

  static final Set<String> allowedMoodTagIds = Set<String>.unmodifiable(
    <String>{...moodTagIdsMood, ...moodTagIdsBody},
  );

  /// Validates and constructs a [DailyRecord] in strict 4-step short-circuit
  /// order.
  static DailyRecord validate({
    required Object? painPresent,
    Object? painLevel,
    required Object? flowLevel,
    required Object? moodLevel,
    Object? moodTags = const <String>[],
    required CalendarDate day,
    required CalendarDate today,
    required bool Function(CalendarDate day) isPeriodDay,
    String? createdAtUtc,
    String? updatedAtUtc,
  }) {
    // 1. Field types, bidirectional pain invariant, and controlled mood tags.
    if (painPresent is! bool) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'pain_present must be a boolean.',
        field: 'pain_present',
      );
    }
    final parsedPainLevel = _optionalLevelOrThrow(painLevel, 'pain_level');
    if (painPresent && parsedPainLevel == null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'pain_level (1-10) is required when pain_present is true.',
        field: 'pain_level',
      );
    }
    if (!painPresent && parsedPainLevel != null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'pain_level must be null when pain_present is false.',
        field: 'pain_level',
      );
    }
    final parsedFlowLevel = _optionalLevelOrThrow(flowLevel, 'flow_level');
    if (parsedFlowLevel == null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'flow_level must be an integer in 1..10.',
        field: 'flow_level',
      );
    }
    final parsedMoodLevel = _optionalLevelOrThrow(moodLevel, 'mood_level');
    if (parsedMoodLevel == null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'mood_level must be an integer in 1..10.',
        field: 'mood_level',
      );
    }
    final validatedTags = validateMoodTags(moodTags);

    // 2. Date cannot be in the future.
    if (day > today) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: 'Daily record date cannot be after today (${today.toIso()}).',
        field: 'record_date',
      );
    }

    // 3. Backfill window: today and yesterday only.
    final earliest = today.minusDays(dailyBackfillWindowDays - 1);
    if (day < earliest) {
      throw DomainError(
        code: DomainErrorCode.dailyWindow,
        message:
            'Only today and yesterday ($dailyBackfillWindowDays-day window) '
            'can be recorded; ${day.toIso()} is outside the window.',
        field: 'record_date',
      );
    }

    // 4. Period-day check (only invoked after steps 1–3 pass).
    if (!isPeriodDay(day)) {
      throw DomainError(
        code: DomainErrorCode.notPeriodDay,
        message: '${day.toIso()} is not a period day.',
        field: 'record_date',
      );
    }

    return DailyRecord(
      recordDate: day,
      painPresent: painPresent,
      painLevel: parsedPainLevel,
      flowLevel: parsedFlowLevel,
      moodLevel: parsedMoodLevel,
      moodTags: validatedTags,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
    );
  }

  /// Validates an input mood-tag list against the 18 controlled IDs, max 8
  /// unique tags, and max 24 code points per ID.
  static List<String> validateMoodTags(Object? raw) {
    if (raw is! List<Object?>) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'mood_tags must be a list of strings.',
        field: 'mood_tags',
      );
    }
    if (raw.length > maxMoodTagsCount) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'At most $maxMoodTagsCount mood tags are allowed.',
        field: 'mood_tags',
      );
    }
    final seen = <String>{};
    final out = <String>[];
    for (final item in raw) {
      if (item is! String) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'Each mood tag must be a string.',
          field: 'mood_tags',
        );
      }
      if (PyMath.unicodeCodePointLength(item) > moodTagIdMaxChars) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'Mood tag exceeds $moodTagIdMaxChars characters.',
          field: 'mood_tags',
        );
      }
      if (!allowedMoodTagIds.contains(item)) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message: 'Unknown mood tag: $item',
          field: 'mood_tags',
        );
      }
      if (!seen.add(item)) {
        throw DomainError(
          code: DomainErrorCode.validationError,
          message: 'Duplicate mood tag: $item',
          field: 'mood_tags',
        );
      }
      out.add(item);
    }
    return List<String>.unmodifiable(out);
  }

  /// Encodes validated mood tags as a JSON array string for persistence.
  static String encodeMoodTags(List<String> tags) => jsonEncode(tags);

  /// Safely decodes persisted `mood_tags` JSON text, falling back to `const []`
  /// on malformed or non-string-list input.
  static List<String> decodeMoodTags(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const <String>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<Object?>) {
        return const <String>[];
      }
      final out = <String>[];
      for (final item in decoded) {
        if (item is! String) {
          return const <String>[];
        }
        out.add(item);
      }
      return List<String>.unmodifiable(out);
    } on FormatException {
      return const <String>[];
    }
  }

  static int? _optionalLevelOrThrow(Object? raw, String field) {
    if (raw == null) {
      return null;
    }
    if (raw is! int || raw < 1 || raw > 10) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: '$field must be an integer in 1..10.',
        field: field,
      );
    }
    return raw;
  }
}
