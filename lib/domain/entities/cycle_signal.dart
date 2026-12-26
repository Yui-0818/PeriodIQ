// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';

/// Immutable persisted multi-signal observation (`#4 tz_offset_min`,
/// `#5 cervical_mucus`, `#6 ppg_rhr`).
final class CycleSignal {
  static const String typeTzOffsetMin = 'tz_offset_min';
  static const String typeCervicalMucus = 'cervical_mucus';
  static const String typePpgRhr = 'ppg_rhr';

  static const Set<String> allowedSignalTypes = <String>{
    typeTzOffsetMin,
    typeCervicalMucus,
    typePpgRhr,
  };

  static const Set<String> allowedMucusTiers = <String>{
    'dry',
    'sticky',
    'eggwhite',
  };

  static const double ppgSqiMinAccepted = 0.75;
  static const double ppgBpmMinAccepted = 40.0;
  static const double ppgBpmMaxAccepted = 110.0;

  final int? id;
  final CalendarDate recordedDate;
  final String signalType;
  final double? valueNum;
  final String? valueText;
  final double? sqi;
  final bool accepted;
  final String? createdAtUtc;

  CycleSignal({
    this.id,
    required this.recordedDate,
    required this.signalType,
    this.valueNum,
    this.valueText,
    this.sqi,
    this.accepted = true,
    this.createdAtUtc,
  }) {
    if (!allowedSignalTypes.contains(signalType)) {
      throw ArgumentError.value(
        signalType,
        'signalType',
        'signalType must be one of $allowedSignalTypes',
      );
    }
    final numVal = valueNum;
    if (numVal != null && !numVal.isFinite) {
      throw ArgumentError.value(valueNum, 'valueNum', 'must be finite');
    }
    final sqiVal = sqi;
    if (sqiVal != null && (!sqiVal.isFinite || sqiVal < 0.0 || sqiVal > 1.0)) {
      throw ArgumentError.value(sqi, 'sqi', 'sqi must be in [0.0, 1.0]');
    }
    if (signalType == typeTzOffsetMin) {
      if (numVal == null || numVal < -720.0 || numVal > 840.0) {
        throw ArgumentError.value(
          valueNum,
          'valueNum',
          'tz_offset_min valueNum must be in [-720, 840]',
        );
      }
    } else if (signalType == typeCervicalMucus) {
      if (valueText == null || !allowedMucusTiers.contains(valueText)) {
        throw ArgumentError.value(
          valueText,
          'valueText',
          'cervical_mucus valueText must be one of $allowedMucusTiers',
        );
      }
    } else if (signalType == typePpgRhr) {
      if (accepted) {
        if (sqiVal == null ||
            sqiVal < ppgSqiMinAccepted ||
            numVal == null ||
            numVal < ppgBpmMinAccepted ||
            numVal > ppgBpmMaxAccepted) {
          throw ArgumentError(
            'Fail-Closed violation: ppg_rhr accepted=true requires '
            'sqi >= $ppgSqiMinAccepted and bpm in [$ppgBpmMinAccepted, $ppgBpmMaxAccepted]',
          );
        }
      }
    }
  }

  CycleSignal copyWith({
    int? id,
    bool clearId = false,
    CalendarDate? recordedDate,
    String? signalType,
    double? valueNum,
    bool clearValueNum = false,
    String? valueText,
    bool clearValueText = false,
    double? sqi,
    bool clearSqi = false,
    bool? accepted,
    String? createdAtUtc,
    bool clearCreatedAtUtc = false,
  }) {
    return CycleSignal(
      id: clearId ? null : (id ?? this.id),
      recordedDate: recordedDate ?? this.recordedDate,
      signalType: signalType ?? this.signalType,
      valueNum: clearValueNum ? null : (valueNum ?? this.valueNum),
      valueText: clearValueText ? null : (valueText ?? this.valueText),
      sqi: clearSqi ? null : (sqi ?? this.sqi),
      accepted: accepted ?? this.accepted,
      createdAtUtc:
          clearCreatedAtUtc ? null : (createdAtUtc ?? this.createdAtUtc),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CycleSignal &&
          id == other.id &&
          recordedDate == other.recordedDate &&
          signalType == other.signalType &&
          valueNum == other.valueNum &&
          valueText == other.valueText &&
          sqi == other.sqi &&
          accepted == other.accepted &&
          createdAtUtc == other.createdAtUtc;

  @override
  int get hashCode => Object.hash(
        id,
        recordedDate,
        signalType,
        valueNum,
        valueText,
        sqi,
        accepted,
        createdAtUtc,
      );

  @override
  String toString() =>
      'CycleSignal(id: $id, recordedDate: $recordedDate, '
      'signalType: $signalType, valueNum: $valueNum, valueText: $valueText, '
      'sqi: $sqi, accepted: $accepted, createdAtUtc: $createdAtUtc)';
}
