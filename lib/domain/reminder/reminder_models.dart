// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

/// Windows desktop close-button behavior (`exit` default, or minimize to `tray`).
enum WindowCloseAction {
  exit('exit'),
  tray('tray');

  const WindowCloseAction(this.wireValue);

  final String wireValue;

  static WindowCloseAction parse(Object? raw) {
    if (raw == 'tray') {
      return WindowCloseAction.tray;
    }
    return WindowCloseAction.exit;
  }
}

/// Five independent offline reminder legs with opaque wire identifiers so
/// encrypted/in-memory scheduling slots carry zero health semantics.
enum ReminderKind {
  upcoming(wireCode: 'a', slotId: 's1', requestCode: 4201),
  onDay(wireCode: 'b', slotId: 's2', requestCode: 4202),
  overdue1(wireCode: 'c', slotId: 's3', requestCode: 4203),
  overdue3(wireCode: 'd', slotId: 's4', requestCode: 4204),
  dailyFill(wireCode: 'e', slotId: 's5', requestCode: 4205);

  const ReminderKind({
    required this.wireCode,
    required this.slotId,
    required this.requestCode,
  });

  final String wireCode;
  final String slotId;
  final int requestCode;

  static ReminderKind? fromWireCode(String? code) {
    for (final ReminderKind kind in ReminderKind.values) {
      if (kind.wireCode == code) {
        return kind;
      }
    }
    return null;
  }
}

/// Non-sensitive offline reminder toggles and clock-hour preferences.
///
/// Contains strictly booleans and hour integers (zero health dates, zero cycle
/// history, zero user identifiers).
final class ReminderSettings {
  static const int minAdvanceDays = 1;
  static const int maxAdvanceDays = 7;
  static const int minHour = 0;
  static const int maxHour = 23;

  final bool enabled;
  final bool advanceEnabled;
  final int advanceDays;
  final bool onDayEnabled;
  final bool overdueEnabled;
  final bool dailyFillEnabled;
  final int cycleNotifyHour;
  final int dailyFillHour;

  const ReminderSettings({
    this.enabled = false,
    this.advanceEnabled = true,
    this.advanceDays = 2,
    this.onDayEnabled = true,
    this.overdueEnabled = true,
    this.dailyFillEnabled = false,
    this.cycleNotifyHour = 9,
    this.dailyFillHour = 21,
  });

  int get clampedAdvanceDays =>
      advanceDays.clamp(minAdvanceDays, maxAdvanceDays);

  int get clampedCycleNotifyHour => cycleNotifyHour.clamp(minHour, maxHour);

  int get clampedDailyFillHour => dailyFillHour.clamp(minHour, maxHour);

  ReminderSettings copyWith({
    bool? enabled,
    bool? advanceEnabled,
    int? advanceDays,
    bool? onDayEnabled,
    bool? overdueEnabled,
    bool? dailyFillEnabled,
    int? cycleNotifyHour,
    int? dailyFillHour,
  }) {
    return ReminderSettings(
      enabled: enabled ?? this.enabled,
      advanceEnabled: advanceEnabled ?? this.advanceEnabled,
      advanceDays: (advanceDays ?? this.advanceDays)
          .clamp(minAdvanceDays, maxAdvanceDays),
      onDayEnabled: onDayEnabled ?? this.onDayEnabled,
      overdueEnabled: overdueEnabled ?? this.overdueEnabled,
      dailyFillEnabled: dailyFillEnabled ?? this.dailyFillEnabled,
      cycleNotifyHour:
          (cycleNotifyHour ?? this.cycleNotifyHour).clamp(minHour, maxHour),
      dailyFillHour:
          (dailyFillHour ?? this.dailyFillHour).clamp(minHour, maxHour),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReminderSettings &&
          enabled == other.enabled &&
          advanceEnabled == other.advanceEnabled &&
          clampedAdvanceDays == other.clampedAdvanceDays &&
          onDayEnabled == other.onDayEnabled &&
          overdueEnabled == other.overdueEnabled &&
          dailyFillEnabled == other.dailyFillEnabled &&
          clampedCycleNotifyHour == other.clampedCycleNotifyHour &&
          clampedDailyFillHour == other.clampedDailyFillHour;

  @override
  int get hashCode => Object.hash(
        enabled,
        advanceEnabled,
        clampedAdvanceDays,
        onDayEnabled,
        overdueEnabled,
        dailyFillEnabled,
        clampedCycleNotifyHour,
        clampedDailyFillHour,
      );
}

/// Non-sensitive device-level interaction preferences persisted independently of
/// `ui_prefs.json` at `<dataDirPath>/device_prefs.json`.
final class DevicePrefs {
  final bool tiltParallaxEnabled;
  final WindowCloseAction windowCloseAction;
  final ReminderSettings reminders;
  final bool cervicalMucusEnabled;
  final bool ppgEnabled;
  final int? lastTzOffsetMin;
  final String? dismissedTzPromptCycleStart;

  const DevicePrefs({
    this.tiltParallaxEnabled = true,
    this.windowCloseAction = WindowCloseAction.exit,
    this.reminders = const ReminderSettings(),
    this.cervicalMucusEnabled = false,
    this.ppgEnabled = false,
    this.lastTzOffsetMin,
    this.dismissedTzPromptCycleStart,
  });

  DevicePrefs copyWith({
    bool? tiltParallaxEnabled,
    WindowCloseAction? windowCloseAction,
    ReminderSettings? reminders,
    bool? cervicalMucusEnabled,
    bool? ppgEnabled,
    int? lastTzOffsetMin,
    bool clearLastTzOffsetMin = false,
    String? dismissedTzPromptCycleStart,
    bool clearDismissedTzPromptCycleStart = false,
  }) {
    return DevicePrefs(
      tiltParallaxEnabled: tiltParallaxEnabled ?? this.tiltParallaxEnabled,
      windowCloseAction: windowCloseAction ?? this.windowCloseAction,
      reminders: reminders ?? this.reminders,
      cervicalMucusEnabled: cervicalMucusEnabled ?? this.cervicalMucusEnabled,
      ppgEnabled: ppgEnabled ?? this.ppgEnabled,
      lastTzOffsetMin: clearLastTzOffsetMin
          ? null
          : (lastTzOffsetMin ?? this.lastTzOffsetMin),
      dismissedTzPromptCycleStart: clearDismissedTzPromptCycleStart
          ? null
          : (dismissedTzPromptCycleStart ?? this.dismissedTzPromptCycleStart),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DevicePrefs &&
          tiltParallaxEnabled == other.tiltParallaxEnabled &&
          windowCloseAction == other.windowCloseAction &&
          reminders == other.reminders &&
          cervicalMucusEnabled == other.cervicalMucusEnabled &&
          ppgEnabled == other.ppgEnabled &&
          lastTzOffsetMin == other.lastTzOffsetMin &&
          dismissedTzPromptCycleStart == other.dismissedTzPromptCycleStart;

  @override
  int get hashCode => Object.hash(
        tiltParallaxEnabled,
        windowCloseAction,
        reminders,
        cervicalMucusEnabled,
        ppgEnabled,
        lastTzOffsetMin,
        dismissedTzPromptCycleStart,
      );
}

/// One privacy-neutral scheduled notification slot carrying only an opaque
/// kind identifier and an epoch millisecond wall-clock trigger timestamp.
final class NeutralReminderSlot {
  final ReminderKind kind;
  final int triggerEpochMillis;

  const NeutralReminderSlot({
    required this.kind,
    required this.triggerEpochMillis,
  });

  String get slotId => kind.slotId;
  String get wireCode => kind.wireCode;
  int get requestCode => kind.requestCode;

  Map<String, Object?> toWireMap() => <String, Object?>{
        'id': slotId,
        'k': wireCode,
        'rc': requestCode,
        't': triggerEpochMillis,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NeutralReminderSlot &&
          kind == other.kind &&
          triggerEpochMillis == other.triggerEpochMillis;

  @override
  int get hashCode => Object.hash(kind, triggerEpochMillis);
}

/// 100% privacy-neutral notification title and body copy across `zh-CN`, `en`,
/// and `es`. Contains zero physiological, menstrual, or medical vocabulary.
final class NeutralReminderCopy {
  final String title;
  final String body;

  const NeutralReminderCopy({
    required this.title,
    required this.body,
  });

  /// Returns a fully neutral lock-screen title containing zero app-name clues
  /// (aligned with M7 `AND-010` / `ReminderStrings.neutralTitle`).
  static String neutralTitleForLocale(String localeCode) {
    final String normalized = localeCode.trim().toLowerCase();
    if (normalized.startsWith('zh')) {
      return '日常提醒';
    }
    if (normalized.startsWith('es')) {
      return 'Recordatorio diario';
    }
    return 'Daily reminder';
  }

  static NeutralReminderCopy forLocale(
    String localeCode,
    ReminderKind kind, {
    bool neutralTitle = false,
  }) {
    final String normalized = localeCode.trim().toLowerCase();
    final String resolvedTitle =
        neutralTitle ? neutralTitleForLocale(localeCode) : 'PeriodIQ';
    if (normalized.startsWith('zh')) {
      return NeutralReminderCopy(
        title: resolvedTitle,
        body: switch (kind) {
          ReminderKind.upcoming => '有新的日常计划即将到来',
          ReminderKind.onDay => '今天有一条待确认记录',
          ReminderKind.overdue1 => '有一条计划待更新状态',
          ReminderKind.overdue3 => '有一条计划仍待更新',
          ReminderKind.dailyFill => '记得完成今日简短记录',
        },
      );
    }
    if (normalized.startsWith('es')) {
      return NeutralReminderCopy(
        title: resolvedTitle,
        body: switch (kind) {
          ReminderKind.upcoming => 'Se acerca un registro programado',
          ReminderKind.onDay => 'Tienes una revisión programada hoy',
          ReminderKind.overdue1 => 'Un registro programado espera actualización',
          ReminderKind.overdue3 => 'Una entrada personal sigue pendiente',
          ReminderKind.dailyFill => 'Tómate un momento para tu registro diario',
        },
      );
    }
    return NeutralReminderCopy(
      title: resolvedTitle,
      body: switch (kind) {
        ReminderKind.upcoming => 'An upcoming personal note is near',
        ReminderKind.onDay => 'You have a scheduled check-in today',
        ReminderKind.overdue1 => 'A scheduled check-in is awaiting update',
        ReminderKind.overdue3 => 'A personal entry is still awaiting update',
        ReminderKind.dailyFill => 'Take a moment for today\u2019s brief entry',
      },
    );
  }
}
