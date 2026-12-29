// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:typed_data';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/algo/adaptive_v2/adaptive_model_state.dart';
import 'package:periodiq/domain/algo/adaptive_v2/features_v1.dart';
import 'package:periodiq/domain/algo/signal_value.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/entities/weight_log.dart';

// --- #1 Disruptor Flags Bitmask ---
const int kDisruptorNone = 0;
const int kDisruptorIllness = 1 << 0;
const int kDisruptorHormonal = 1 << 1;
const int kDisruptorTravelJetlag = 1 << 2;
const int kDisruptorHighStress = 1 << 3;
const int kDisruptorMedication = 1 << 4;
const int kDisruptorAllValidMask = (1 << 5) - 1;

// --- S1 Self-Reported Regularity ---
const Map<String, double> kRegularityCodes = <String, double>{
  'regular': 0.0,
  'moderate': 1.0,
  'irregular': 2.0,
};

// --- #5 Cervical Mucus 3-Tier Vocabulary ---
const Set<String> kMucusTiers = <String>{'dry', 'sticky', 'eggwhite'};

// --- #6 PPG SQI & Physiological Bounds ---
const double kPpgSqiMinAccepted = 0.75;
const double kPpgBpmMinAccepted = 40.0;
const double kPpgBpmMaxAccepted = 110.0;

// --- Slot 13 Active Modality Bitmask ---
const int kModalityBitS1Onboarding = 1 << 0;
const int kModalityBitDisruptor = 1 << 1;
const int kModalityBitWeightDelta = 1 << 2;
const int kModalityBitTimezone = 1 << 3;
const int kModalityBitMucus = 1 << 4;
const int kModalityBitPpgRhr = 1 << 5;

/// Canonical 14-dim feature keys matching `configs/feature_schema_v2.yaml`.
const List<String> kFeatureKeysV2 = <String>[
  ...kFeatureKeysV1,
  'profile.self_regularity_code',
  'cycle.recent_disruptor_rate',
  'weight.delta_90d_pct',
  'phone.tz_shift_hours',
  'signal.mucus_peak_cd',
  'signal.ppg_rhr_luteal_delta',
  'signal.active_modality_mask',
];

const Map<String, String> kFeatureFamiliesV2 = <String, String>{
  ...kDefaultFeatureFamilies,
  'profile.self_regularity_code': 'onboarding_prior',
  'cycle.recent_disruptor_rate': 'disruptors',
  'weight.delta_90d_pct': 'metabolic_shift',
  'phone.tz_shift_hours': 'timezone_shift',
  'signal.mucus_peak_cd': 'ovulation_mucus',
  'signal.ppg_rhr_luteal_delta': 'ovulation_ppg_rhr',
  'signal.active_modality_mask': 'modality_meta',
};

/// S1: Optional 2-second skippable cold-start self-report prior.
final class OnboardingPrior {
  final double? typicalCycleDays;
  final String? selfRegularity; // 'regular' | 'moderate' | 'irregular' | null

  OnboardingPrior({
    this.typicalCycleDays,
    this.selfRegularity,
  }) {
    final typ = typicalCycleDays;
    if (typ != null && (!typ.isFinite || typ < 18.0 || typ > 60.0)) {
      throw ArgumentError.value(
        typ,
        'typicalCycleDays',
        'Must be finite in [18, 60] or null',
      );
    }
    final reg = selfRegularity;
    if (reg != null && !kRegularityCodes.containsKey(reg)) {
      throw ArgumentError.value(
        reg,
        'selfRegularity',
        'Must be one of regular|moderate|irregular or null',
      );
    }
  }

  bool get isPresent => typicalCycleDays != null || selfRegularity != null;

  double get regularityCode =>
      selfRegularity == null ? double.nan : kRegularityCodes[selfRegularity]!;
}

/// Cycle view with #1 `disruptorFlags` bitmask (default 0 = none).
final class CycleV2 {
  final int? id;
  final CalendarDate periodStart;
  final CalendarDate? periodEnd;
  final double? cycleLength;
  final int? periodDays;
  final bool isAnomalous;
  final int disruptorFlags;

  CycleV2({
    this.id,
    required this.periodStart,
    this.periodEnd,
    this.cycleLength,
    this.periodDays,
    this.isAnomalous = false,
    this.disruptorFlags = kDisruptorNone,
  }) {
    if (disruptorFlags < 0) {
      throw ArgumentError.value(
        disruptorFlags,
        'disruptorFlags',
        'Must be a non-negative bitmask',
      );
    }
    if (periodEnd == null && periodDays != null) {
      throw ArgumentError.value(
        periodDays,
        'periodDays',
        'periodDays must be null when periodEnd is null',
      );
    }
    if (periodEnd != null && periodEnd! < periodStart) {
      throw ArgumentError.value(
        periodEnd,
        'periodEnd',
        'periodEnd cannot precede periodStart',
      );
    }
  }

  factory CycleV2.fromV1(Cycle c, {int? disruptorFlags}) => CycleV2(
        id: c.id,
        periodStart: c.periodStart,
        periodEnd: c.periodEnd,
        cycleLength: c.cycleLength,
        periodDays: c.periodDays,
        isAnomalous: c.isAnomalous,
        disruptorFlags: disruptorFlags ?? c.disruptorFlags,
      );

  Cycle toV1() => Cycle(
        id: id,
        periodStart: periodStart,
        periodEnd: periodEnd,
        cycleLength: cycleLength,
        periodDays: periodDays,
        isAnomalous: isAnomalous,
        disruptorFlags: disruptorFlags,
      );

  CycleV2 copyWith({
    int? id,
    CalendarDate? periodStart,
    CalendarDate? periodEnd,
    bool clearPeriodEnd = false,
    double? cycleLength,
    bool clearCycleLength = false,
    int? periodDays,
    bool clearPeriodDays = false,
    bool? isAnomalous,
    int? disruptorFlags,
  }) =>
      CycleV2(
        id: id ?? this.id,
        periodStart: periodStart ?? this.periodStart,
        periodEnd: clearPeriodEnd ? null : (periodEnd ?? this.periodEnd),
        cycleLength: clearCycleLength ? null : (cycleLength ?? this.cycleLength),
        periodDays: clearPeriodDays ? null : (periodDays ?? this.periodDays),
        isAnomalous: isAnomalous ?? this.isAnomalous,
        disruptorFlags: disruptorFlags ?? this.disruptorFlags,
      );
}

/// #4: Passive local timezone UTC offset observation (0 perms, 0 GPS, 0 network).
final class TimezoneObservation {
  final CalendarDate observedDate;
  final int utcOffsetMinutes;

  TimezoneObservation({
    required this.observedDate,
    required this.utcOffsetMinutes,
  }) {
    if (utcOffsetMinutes < -720 || utcOffsetMinutes > 840) {
      throw ArgumentError.value(
        utcOffsetMinutes,
        'utcOffsetMinutes',
        'Must be in [-720, 840]',
      );
    }
  }

  double get utcOffsetHours => utcOffsetMinutes / 60.0;
}

/// #5: Default-OFF opt-in 3-tier cervical mucus observation (`dry|sticky|eggwhite`).
final class CervicalMucusLog {
  final CalendarDate recordedDate;
  final String tier;

  CervicalMucusLog({
    required this.recordedDate,
    required this.tier,
  }) {
    if (!kMucusTiers.contains(tier)) {
      throw ArgumentError.value(
        tier,
        'tier',
        'Must be one of dry|sticky|eggwhite',
      );
    }
  }
}

/// #6: Default-OFF opt-in rear camera + flash morning PPG resting heart rate reading.
final class PpgRhrReading {
  final CalendarDate recordedDate;
  final double bpm;
  final double sqi;
  final bool accepted;

  PpgRhrReading._({
    required this.recordedDate,
    required this.bpm,
    required this.sqi,
    required this.accepted,
  });

  factory PpgRhrReading({
    required CalendarDate recordedDate,
    required double bpm,
    required double sqi,
    bool? accepted,
  }) {
    if (!sqi.isFinite || sqi < 0.0 || sqi > 1.0) {
      throw ArgumentError.value(sqi, 'sqi', 'Must be in [0.0, 1.0]');
    }
    if (!bpm.isFinite) {
      throw ArgumentError.value(bpm, 'bpm', 'Must be finite');
    }
    final expectedOk = sqi >= kPpgSqiMinAccepted &&
        bpm >= kPpgBpmMinAccepted &&
        bpm <= kPpgBpmMaxAccepted;
    if (accepted != null && accepted && !expectedOk) {
      throw ArgumentError(
        'Fail-Closed violation: accepted=true with sqi=$sqi, bpm=$bpm',
      );
    }
    return PpgRhrReading._(
      recordedDate: recordedDate,
      bpm: bpm,
      sqi: sqi,
      accepted: accepted ?? expectedOk,
    );
  }
}

/// Point-in-time multi-signal prediction context with zero-boilerplate defaults.
///
/// Callers may pass only [referenceDate] and [cycles]; every optional signal
/// defaults to empty/null and cleanly falls back to exact `statistical_adaptive_v2`.
final class MultiModalPredictionContext {
  final CalendarDate referenceDate;
  final List<CycleV2> cycles;
  final List<DailyRecord> dailyRecords;
  final VaultProfile? profile;
  final OnboardingPrior? onboardingPrior;
  final List<WeightLog> weightLogs;
  final List<TimezoneObservation> timezoneObservations;
  final List<CervicalMucusLog> mucusLogs;
  final List<PpgRhrReading> ppgReadings;
  final AdaptiveModelState? adaptiveState;
  final Map<String, List<TimedSignal>>? extraSignals;

  const MultiModalPredictionContext({
    required this.referenceDate,
    this.cycles = const <CycleV2>[],
    this.dailyRecords = const <DailyRecord>[],
    this.profile,
    this.onboardingPrior,
    this.weightLogs = const <WeightLog>[],
    this.timezoneObservations = const <TimezoneObservation>[],
    this.mucusLogs = const <CervicalMucusLog>[],
    this.ppgReadings = const <PpgRhrReading>[],
    this.adaptiveState,
    this.extraSignals,
  });

  bool _cycleLengthCrossesReferenceDate(CycleV2 c) {
    final len = c.cycleLength;
    if (len == null) return false;
    return c.periodStart.plusDays(PyMath.roundHalfEven(len)) > referenceDate;
  }

  /// Returns `true` if ANY cycle or optional signal contains data strictly after [referenceDate].
  bool get hasFutureLeakage {
    for (final c in cycles) {
      if (c.periodStart > referenceDate) return true;
      if (c.periodEnd != null && c.periodEnd! > referenceDate) return true;
      if (_cycleLengthCrossesReferenceDate(c)) return true;
    }
    for (final r in dailyRecords) {
      if (r.recordDate > referenceDate) return true;
    }
    for (final w in weightLogs) {
      if (w.recordedDate > referenceDate) return true;
    }
    for (final tz in timezoneObservations) {
      if (tz.observedDate > referenceDate) return true;
    }
    for (final m in mucusLogs) {
      if (m.recordedDate > referenceDate) return true;
    }
    for (final p in ppgReadings) {
      if (p.recordedDate > referenceDate) return true;
    }
    final sigs = extraSignals;
    if (sigs != null) {
      for (final list in sigs.values) {
        for (final s in list) {
          if (s.date > referenceDate) return true;
        }
      }
    }
    return false;
  }

  /// Returns a strictly causal copy truncating EVERY cycle and signal to `<= referenceDate`.
  MultiModalPredictionContext asOfReferenceDate() {
    final keptCycles = <CycleV2>[];
    for (final c in cycles) {
      if (c.periodStart > referenceDate) continue;
      final clearEnd = c.periodEnd != null && c.periodEnd! > referenceDate;
      final clearLen = _cycleLengthCrossesReferenceDate(c);
      if (!clearEnd && !clearLen) {
        keptCycles.add(c);
      } else {
        keptCycles.add(
          c.copyWith(
            clearPeriodEnd: clearEnd,
            clearPeriodDays: clearEnd,
            clearCycleLength: clearLen,
            isAnomalous: clearLen ? false : c.isAnomalous,
          ),
        );
      }
    }

    Map<String, List<TimedSignal>>? safeSignals;
    if (extraSignals != null) {
      final filtered = <String, List<TimedSignal>>{};
      for (final entry in extraSignals!.entries) {
        final kept = entry.value
            .where((TimedSignal s) => s.date <= referenceDate)
            .toList(growable: false);
        if (kept.isNotEmpty) {
          filtered[entry.key] = List<TimedSignal>.unmodifiable(kept);
        }
      }
      safeSignals = Map<String, List<TimedSignal>>.unmodifiable(filtered);
    }

    return MultiModalPredictionContext(
      referenceDate: referenceDate,
      cycles: List<CycleV2>.unmodifiable(keptCycles),
      dailyRecords: List<DailyRecord>.unmodifiable(
        dailyRecords.where((DailyRecord r) => r.recordDate <= referenceDate),
      ),
      profile: profile,
      onboardingPrior: onboardingPrior,
      weightLogs: List<WeightLog>.unmodifiable(
        weightLogs.where((WeightLog w) => w.recordedDate <= referenceDate),
      ),
      timezoneObservations: List<TimezoneObservation>.unmodifiable(
        timezoneObservations
            .where((TimezoneObservation t) => t.observedDate <= referenceDate),
      ),
      mucusLogs: List<CervicalMucusLog>.unmodifiable(
        mucusLogs.where((CervicalMucusLog m) => m.recordedDate <= referenceDate),
      ),
      ppgReadings: List<PpgRhrReading>.unmodifiable(
        ppgReadings.where((PpgRhrReading p) => p.recordedDate <= referenceDate),
      ),
      adaptiveState: adaptiveState,
      extraSignals: safeSignals,
    );
  }
}

/// Canonical 14-dimensional causal feature vector (`feature_schema_v2.yaml`).
final class FeatureVectorV2 {
  final Float32List values;

  FeatureVectorV2(this.values) {
    if (values.length != 14) {
      throw ArgumentError(
        'FeatureVectorV2 requires length 14, got ${values.length}',
      );
    }
  }

  factory FeatureVectorV2.fromMap(Map<String, double> map) {
    final arr = Float32List(14);
    for (var i = 0; i < 14; i++) {
      arr[i] = map[kFeatureKeysV2[i]] ?? double.nan;
    }
    return FeatureVectorV2(arr);
  }

  int get activeModalityMask =>
      values[13].isFinite ? values[13].toInt() : 0;
}
