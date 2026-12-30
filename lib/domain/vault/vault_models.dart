// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

/// Lifecycle state of the single-user local encrypted vault.
enum VaultState {
  uninitialized,
  legacyMigrationRequired,
  locked,
  unlocked,
}

/// Legacy v3 `app.db` cleanup strategy after migration verification.
enum LegacyCleanupPolicy {
  wipeAfterVerified,
  deferCleanup,
}

/// Pre-unlock non-sensitive UI theme polarity preference (`V4-D11`).
enum UiThemePreference {
  system,
  light,
  dark,
}

/// Canonical open theme identifiers (`V4-D12`) with legacy `themeMode`
/// normalization (`dark`/`light`/`system`).
abstract final class ThemeIds {
  static const String astralNight = 'astral_night';
  static const String astralDay = 'astral_day';
  static const String system = 'system';

  static final RegExp validSlugPattern = RegExp(r'^[a-z0-9_-]{1,32}$');

  static const Set<String> _reservedObjectKeys = <String>{
    '__proto__',
    'constructor',
    'prototype',
    'tostring',
    'valueof',
    'hasownproperty',
    'isprototypeof',
    'propertyisenumerable',
    'tolocalestring',
    'toprimitive',
  };

  /// Normalizes legacy (`'dark'`, `'light'`, `'system'`) or open lowercase slug
  /// theme IDs (`^[a-z0-9_-]{1,32}$`), rejecting reserved JS prototype keys
  /// (`CRV-012`), and returning `null` if [raw] is null, empty, or invalid.
  static String? tryNormalizeThemeId(String? raw) {
    if (raw == null) {
      return null;
    }
    final String trimmed = raw.trim();
    if (trimmed.isEmpty || _reservedObjectKeys.contains(trimmed.toLowerCase())) {
      return null;
    }
    return switch (trimmed) {
      'dark' || astralNight => astralNight,
      'light' || astralDay => astralDay,
      system => system,
      _ => validSlugPattern.hasMatch(trimmed) ? trimmed : null,
    };
  }

  /// Normalizes [raw] to a valid theme ID, falling back to [astralNight] when
  /// [raw] is null, empty, or invalid.
  static String normalizeThemeId(String? raw) =>
      tryNormalizeThemeId(raw) ?? astralNight;
}

/// Immutable pre-unlock UI preferences (`V4-D11`, `V4-D12`) storing only open
/// [themeId] and optional explicit locale override (`'zh-CN'`, `'en'`, `'es'`).
final class UiPrefs {
  final String themeId;
  final String? localeCode;

  const UiPrefs({
    String? themeId,
    UiThemePreference? themeMode,
    this.localeCode,
  }) : themeId = themeId == 'dark'
            ? ThemeIds.astralNight
            : themeId == 'light'
                ? ThemeIds.astralDay
                : (themeId ??
                    (themeMode == UiThemePreference.light
                        ? ThemeIds.astralDay
                        : themeMode == UiThemePreference.system
                            ? ThemeIds.system
                            : ThemeIds.astralNight));

  /// Legacy polarity view mapped from [themeId].
  UiThemePreference get themeMode => switch (themeId) {
        ThemeIds.astralDay => UiThemePreference.light,
        ThemeIds.system => UiThemePreference.system,
        _ => UiThemePreference.dark,
      };

  UiPrefs copyWith({
    String? themeId,
    UiThemePreference? themeMode,
    String? localeCode,
    bool clearLocaleCode = false,
  }) {
    final String nextThemeId = themeId != null
        ? ThemeIds.normalizeThemeId(themeId)
        : (themeMode != null
            ? switch (themeMode) {
                UiThemePreference.dark => ThemeIds.astralNight,
                UiThemePreference.light => ThemeIds.astralDay,
                UiThemePreference.system => ThemeIds.system,
              }
            : this.themeId);
    return UiPrefs(
      themeId: nextThemeId,
      localeCode: clearLocaleCode ? null : (localeCode ?? this.localeCode),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UiPrefs &&
          themeId == other.themeId &&
          localeCode == other.localeCode;

  @override
  int get hashCode => Object.hash(themeId, localeCode);

  @override
  String toString() =>
      'UiPrefs(themeId: $themeId, localeCode: $localeCode)';
}

/// Stable domain-level error codes across vault, daily, and backup boundaries.
enum DomainErrorCode {
  wrongPassphrase,
  invalidPassphrase,
  riskAckRequired,
  vaultLocked,
  vaultAlreadyInitialized,
  journalReadonly,
  dailyWindow,
  notPeriodDay,
  invalidDaily,
  importTooLarge,
  emptyImport,
  invalidImport,
  dataAnomaly,
  validationError,
  corruptionRecovered,
  legacyMigrationFailed,
}

/// Pure-Dart domain exception carrying a stable [code] and optional context.
final class DomainError implements Exception {
  final DomainErrorCode code;
  final String message;
  final String? field;
  final Object? details;

  const DomainError({
    required this.code,
    required this.message,
    this.field,
    this.details,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DomainError &&
          code == other.code &&
          message == other.message &&
          field == other.field &&
          details == other.details;

  @override
  int get hashCode => Object.hash(code, message, field, details);

  @override
  String toString() =>
      'DomainError(code: ${code.name}, field: $field, message: $message)';
}

/// Explicit risk acknowledgement credential required before enabling
/// no-passphrase view (`V4-D03`), preventing accidental toggles without
/// deliberate UI confirmation.
final class NoPassphraseRiskAck {
  static const String requiredConfirmationPhrase =
      'ENABLE NO-PASSPHRASE VIEW';

  static const String zhCnConfirmationPhrase = '我已知晓免密保查看的隐私风险并自愿开启';
  static const String enConfirmationPhrase =
      'I understand the privacy risk of disabling passphrase lock';
  static const String esConfirmationPhrase =
      'Entiendo el riesgo de privacidad al desactivar el bloqueo';

  static const Map<String, String> localizedConfirmationPhrases =
      <String, String>{
    'zh-CN': zhCnConfirmationPhrase,
    'en': enConfirmationPhrase,
    'es': esConfirmationPhrase,
  };

  static final RegExp _multiWhitespacePattern = RegExp(r'\s+');

  final bool understoodLocalDiskExposure;
  final String acknowledgedPhrase;

  const NoPassphraseRiskAck({
    this.understoodLocalDiskExposure = false,
    this.acknowledgedPhrase = '',
  });

  /// Returns the canonical v1 confirmation phrase for [localeCode],
  /// defaulting to `'en'` when [localeCode] is unknown.
  static String canonicalPhraseForLocale(String localeCode) =>
      localizedConfirmationPhrases[localeCode] ?? enConfirmationPhrase;

  /// Returns `true` when [input] matches the canonical phrase for
  /// [localeCode].
  ///
  /// `'zh-CN'` requires an exact match; Latin locales trim leading/trailing
  /// whitespace, collapse consecutive whitespace, and compare case-insensitively.
  /// Always returns `false` for [requiredConfirmationPhrase].
  static bool matchesLocalizedPhrase({
    required String input,
    required String localeCode,
  }) {
    final canonical = canonicalPhraseForLocale(localeCode);
    if (localeCode == 'zh-CN') {
      return input == canonical;
    }
    final normalized =
        input.trim().replaceAll(_multiWhitespacePattern, ' ').toLowerCase();
    return normalized == canonical.toLowerCase();
  }

  /// Returns `true` when BOTH [understoodLocalDiskExposure] is `true` AND
  /// [acknowledgedPhrase] matches a canonical localized confirmation phrase
  /// (`CRV-005`). Blank-phrase bypass and legacy English fallback token are
  /// rejected.
  bool get isValid {
    if (!understoodLocalDiskExposure) {
      return false;
    }
    if (acknowledgedPhrase.trim().isEmpty) {
      return false;
    }
    return localizedConfirmationPhrases.keys.any(
      (String localeCode) => matchesLocalizedPhrase(
        input: acknowledgedPhrase,
        localeCode: localeCode,
      ),
    );
  }

  /// Strict single-locale dual-factor validation (`CRV-005`): requires BOTH
  /// [understoodLocalDiskExposure] == `true` AND exact match against
  /// [localeCode]'s canonical phrase (no cross-locale fallback).
  bool isValidForLocale(String localeCode) {
    if (!understoodLocalDiskExposure) {
      return false;
    }
    return matchesLocalizedPhrase(
      input: acknowledgedPhrase,
      localeCode: localeCode,
    );
  }

  /// Throws [DomainErrorCode.riskAckRequired] if dual-factor acknowledgement
  /// is incomplete or mismatched (scoped to [localeCode] when provided).
  void ensureValid({String? localeCode}) {
    final bool valid =
        localeCode != null ? isValidForLocale(localeCode) : isValid;
    if (!valid) {
      throw const DomainError(
        code: DomainErrorCode.riskAckRequired,
        message:
            'Explicit dual-factor risk acknowledgement is required before '
            'enabling no-passphrase view.',
        field: 'risk_ack',
      );
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NoPassphraseRiskAck &&
          understoodLocalDiskExposure == other.understoodLocalDiskExposure &&
          acknowledgedPhrase == other.acknowledgedPhrase;

  @override
  int get hashCode =>
      Object.hash(understoodLocalDiskExposure, acknowledgedPhrase);

  @override
  String toString() =>
      'NoPassphraseRiskAck(understoodLocalDiskExposure: '
      '$understoodLocalDiskExposure, acknowledgedPhrase: '
      '${acknowledgedPhrase.isEmpty ? '<empty>' : '<set>'})';
}

/// Read-only summary of a historical v3 user account candidate discovered in
/// `app.db` during migration inspection (`V4-D10`).
final class LegacyUserCandidate {
  final int id;
  final String username;
  final String? nickname;
  final int cycleCount;
  final int journalCount;
  final String? createdAtUtc;

  const LegacyUserCandidate({
    required this.id,
    required this.username,
    this.nickname,
    required this.cycleCount,
    required this.journalCount,
    this.createdAtUtc,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LegacyUserCandidate &&
          id == other.id &&
          username == other.username &&
          nickname == other.nickname &&
          cycleCount == other.cycleCount &&
          journalCount == other.journalCount &&
          createdAtUtc == other.createdAtUtc;

  @override
  int get hashCode => Object.hash(
        id,
        username,
        nickname,
        cycleCount,
        journalCount,
        createdAtUtc,
      );

  @override
  String toString() =>
      'LegacyUserCandidate(id: $id, username: <redacted>, nickname: <redacted>, '
      'cycleCount: <redacted>, journalCount: <redacted>)';
}

/// Snapshot of the local vault's current lock, migration, and recovery status.
final class VaultStatusSnapshot {
  final VaultState state;
  final bool noPassphraseEnabled;
  final String? nickname;
  final String? pendingCorruptionNotice;
  final List<LegacyUserCandidate> legacyCandidates;

  VaultStatusSnapshot({
    required this.state,
    required this.noPassphraseEnabled,
    this.nickname,
    this.pendingCorruptionNotice,
    List<LegacyUserCandidate> legacyCandidates = const <LegacyUserCandidate>[],
  }) : legacyCandidates = List<LegacyUserCandidate>.unmodifiable(legacyCandidates);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VaultStatusSnapshot &&
          state == other.state &&
          noPassphraseEnabled == other.noPassphraseEnabled &&
          nickname == other.nickname &&
          pendingCorruptionNotice == other.pendingCorruptionNotice &&
          _listEquals(legacyCandidates, other.legacyCandidates);

  @override
  int get hashCode => Object.hash(
        state,
        noPassphraseEnabled,
        nickname,
        pendingCorruptionNotice,
        Object.hashAll(legacyCandidates),
      );

  @override
  String toString() =>
      'VaultStatusSnapshot(state: ${state.name}, '
      'noPassphraseEnabled: $noPassphraseEnabled, '
      'nickname: ${nickname == null ? '<none>' : '<redacted>'}, '
      'hasCorruptionNotice: ${pendingCorruptionNotice != null}, '
      'legacyCandidateCount: ${legacyCandidates.length})';
}

/// Verification summary returned after migrating a v3 account to v4.
final class LegacyMigrationReport {
  final String migratedNickname;
  final int cyclesCount;
  final int predictionsCount;
  final int dailyRecordsCount;
  final int journalsCount;
  final bool legacyWiped;
  final int truncatedJournalCount;

  const LegacyMigrationReport({
    required this.migratedNickname,
    required this.cyclesCount,
    required this.predictionsCount,
    required this.dailyRecordsCount,
    required this.journalsCount,
    required this.legacyWiped,
    this.truncatedJournalCount = 0,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LegacyMigrationReport &&
          migratedNickname == other.migratedNickname &&
          cyclesCount == other.cyclesCount &&
          predictionsCount == other.predictionsCount &&
          dailyRecordsCount == other.dailyRecordsCount &&
          journalsCount == other.journalsCount &&
          legacyWiped == other.legacyWiped &&
          truncatedJournalCount == other.truncatedJournalCount;

  @override
  int get hashCode => Object.hash(
        migratedNickname,
        cyclesCount,
        predictionsCount,
        dailyRecordsCount,
        journalsCount,
        legacyWiped,
        truncatedJournalCount,
      );

  @override
  String toString() =>
      'LegacyMigrationReport(migratedNickname: <redacted>, '
      'cyclesCount: <redacted>, predictionsCount: <redacted>, '
      'dailyRecordsCount: <redacted>, journalsCount: <redacted>, '
      'legacyWiped: $legacyWiped, '
      'truncatedJournalCount: $truncatedJournalCount)';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
