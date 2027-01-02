// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';

/// Immutable local vault profile entity (zero raw secrets or password hashes).
///
/// Optionally carries S1 cold-start self-report priors (`typicalCycleDays`,
/// `selfRegularity`). Never stores body-mass or stature fields.
final class VaultProfile {
  static const double minTypicalCycleDays = 18.0;
  static const double maxTypicalCycleDays = 60.0;
  static const Set<String> allowedRegularities = <String>{
    'regular',
    'moderate',
    'irregular',
  };

  final String nickname;
  final CalendarDate? birthday;
  final double? weightKg;
  final double? typicalCycleDays;
  final String? selfRegularity;
  final String? createdAtUtc;

  const VaultProfile({
    required this.nickname,
    this.birthday,
    this.weightKg,
    this.typicalCycleDays,
    this.selfRegularity,
    this.createdAtUtc,
  })  : assert(
          typicalCycleDays == null ||
              (typicalCycleDays >= minTypicalCycleDays &&
                  typicalCycleDays <= maxTypicalCycleDays),
          'typicalCycleDays must be null or in [18.0, 60.0]',
        ),
        assert(
          selfRegularity == null ||
              selfRegularity == 'regular' ||
              selfRegularity == 'moderate' ||
              selfRegularity == 'irregular',
          'selfRegularity must be null or regular|moderate|irregular',
        );

  /// Returns [typicalCycleDays] if finite and within `[18.0, 60.0]`, else `null`.
  static double? sanitizeTypicalCycleDays(double? typicalCycleDays) {
    if (typicalCycleDays == null ||
        !typicalCycleDays.isFinite ||
        typicalCycleDays < minTypicalCycleDays ||
        typicalCycleDays > maxTypicalCycleDays) {
      return null;
    }
    return typicalCycleDays;
  }

  /// Returns [selfRegularity] if in [allowedRegularities], else `null`.
  static String? sanitizeSelfRegularity(String? selfRegularity) {
    if (selfRegularity == null ||
        !allowedRegularities.contains(selfRegularity)) {
      return null;
    }
    return selfRegularity;
  }

  /// Validates S1 cold-start self-report priors at runtime boundaries.
  static void validatePrior({
    double? typicalCycleDays,
    String? selfRegularity,
  }) {
    if (typicalCycleDays != null &&
        sanitizeTypicalCycleDays(typicalCycleDays) == null) {
      throw ArgumentError.value(
        typicalCycleDays,
        'typicalCycleDays',
        'typicalCycleDays must be finite in [18.0, 60.0] or null',
      );
    }
    if (selfRegularity != null &&
        sanitizeSelfRegularity(selfRegularity) == null) {
      throw ArgumentError.value(
        selfRegularity,
        'selfRegularity',
        'selfRegularity must be regular|moderate|irregular or null',
      );
    }
  }

  /// Point-in-time age in years strictly from `referenceDate - birthday`.
  double? ageYearsAsOf(CalendarDate referenceDate) {
    final b = birthday;
    if (b == null) return null;
    final days = b.daysUntil(referenceDate);
    if (days < 0) return null;
    return days / 365.2425;
  }

  VaultProfile copyWith({
    String? nickname,
    CalendarDate? birthday,
    bool clearBirthday = false,
    double? weightKg,
    bool clearWeightKg = false,
    double? typicalCycleDays,
    bool clearTypicalCycleDays = false,
    String? selfRegularity,
    bool clearSelfRegularity = false,
    String? createdAtUtc,
    bool clearCreatedAtUtc = false,
  }) {
    final nextTypical = clearTypicalCycleDays
        ? null
        : (typicalCycleDays ?? this.typicalCycleDays);
    final nextRegularity =
        clearSelfRegularity ? null : (selfRegularity ?? this.selfRegularity);
    validatePrior(
      typicalCycleDays: nextTypical,
      selfRegularity: nextRegularity,
    );
    return VaultProfile(
      nickname: nickname ?? this.nickname,
      birthday: clearBirthday ? null : (birthday ?? this.birthday),
      weightKg: clearWeightKg ? null : (weightKg ?? this.weightKg),
      typicalCycleDays: nextTypical,
      selfRegularity: nextRegularity,
      createdAtUtc:
          clearCreatedAtUtc ? null : (createdAtUtc ?? this.createdAtUtc),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VaultProfile &&
          nickname == other.nickname &&
          birthday == other.birthday &&
          weightKg == other.weightKg &&
          typicalCycleDays == other.typicalCycleDays &&
          selfRegularity == other.selfRegularity &&
          createdAtUtc == other.createdAtUtc;

  @override
  int get hashCode => Object.hash(
        nickname,
        birthday,
        weightKg,
        typicalCycleDays,
        selfRegularity,
        createdAtUtc,
      );

  @override
  String toString() =>
      'VaultProfile(nickname: $nickname, birthday: $birthday, '
      'weightKg: $weightKg, typicalCycleDays: $typicalCycleDays, '
      'selfRegularity: $selfRegularity, createdAtUtc: $createdAtUtc)';
}
