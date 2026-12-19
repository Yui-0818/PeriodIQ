// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';

/// Immutable local vault profile entity (zero raw secrets or password hashes).
final class VaultProfile {
  final String nickname;
  final CalendarDate? birthday;
  final double? weightKg;
  final String? createdAtUtc;

  const VaultProfile({
    required this.nickname,
    this.birthday,
    this.weightKg,
    this.createdAtUtc,
  });

  VaultProfile copyWith({
    String? nickname,
    CalendarDate? birthday,
    bool clearBirthday = false,
    double? weightKg,
    bool clearWeightKg = false,
    String? createdAtUtc,
    bool clearCreatedAtUtc = false,
  }) {
    return VaultProfile(
      nickname: nickname ?? this.nickname,
      birthday: clearBirthday ? null : (birthday ?? this.birthday),
      weightKg: clearWeightKg ? null : (weightKg ?? this.weightKg),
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
          createdAtUtc == other.createdAtUtc;

  @override
  int get hashCode =>
      Object.hash(nickname, birthday, weightKg, createdAtUtc);

  @override
  String toString() =>
      'VaultProfile(nickname: $nickname, birthday: $birthday, '
      'weightKg: $weightKg, createdAtUtc: $createdAtUtc)';
}
