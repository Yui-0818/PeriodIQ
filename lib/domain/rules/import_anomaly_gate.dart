// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';

/// Structured anomaly warning emitted by [ImportAnomalyGate] (`G1`–`G5`).
final class ImportAnomaly {
  final String code;
  final String field;
  final Object? value;
  final String expected;
  final String expectedEn;
  final String message;
  final String messageEn;
  final String messageEs;

  const ImportAnomaly({
    required this.code,
    required this.field,
    required this.value,
    required this.expected,
    required this.expectedEn,
    required this.message,
    required this.messageEn,
    required this.messageEs,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ImportAnomaly &&
          code == other.code &&
          field == other.field &&
          value == other.value &&
          expected == other.expected &&
          expectedEn == other.expectedEn &&
          message == other.message &&
          messageEn == other.messageEn &&
          messageEs == other.messageEs;

  @override
  int get hashCode => Object.hash(
        code,
        field,
        value,
        expected,
        expectedEn,
        message,
        messageEn,
        messageEs,
      );

  @override
  String toString() =>
      'ImportAnomaly(code: $code, field: $field, value: $value, '
      'messageEn: $messageEn)';
}

/// Pure-Dart port of G1–G5 import anomaly evaluation (`ImportGate.kt:133-296`).
///
/// Derives the G3/G4 baseline strictly from the incoming cycles sorted
/// chronologically by `period_start` (never from existing database rows).
abstract final class ImportAnomalyGate {
  static const int gateCycleMinDays = 7;
  static const int gateCycleMaxDays = 90;
  static const int gatePeriodMinDays = 2;
  static const int gatePeriodMaxDays = 10;
  static const double gateHistoryDeviationDays = 14.0;
  static const int gateGapMaxDays = 90;

  static const String _g1 = 'G1';
  static const String _g2 = 'G2';
  static const String _g3 = 'G3';
  static const String _g4 = 'G4';
  static const String _g5 = 'G5';

  static const Map<String, String> _expected = <String, String>{
    _g1: '$gateCycleMinDays–$gateCycleMaxDays 天',
    _g2: '不晚于今天',
    _g3: '偏离中位数不超过 14 天',
    _g4: '相邻开始日间隔不超过 $gateGapMaxDays 天',
    _g5: '$gatePeriodMinDays–$gatePeriodMaxDays 天',
  };

  static const Map<String, String> _expectedEn = <String, String>{
    _g1: '$gateCycleMinDays–$gateCycleMaxDays days',
    _g2: 'not after today',
    _g3: 'within 14 days of the median',
    _g4: 'at most $gateGapMaxDays days between starts',
    _g5: '$gatePeriodMinDays–$gatePeriodMaxDays days',
  };

  /// Derives G3/G4 baseline cycle lengths strictly from incoming [cycles]
  /// sorted chronologically by `period_start`.
  static List<double> baselineCycleLengths(
    List<(int index, Map<String, Object?> row)> cycles,
  ) {
    final calendar = _deriveCalendar(cycles);
    final lengths = <double>[];
    for (final entry in calendar.entries) {
      final cycleLength = _effectiveCycleLength(entry, calendar.derivedLength);
      if (cycleLength == null || !cycleLength.isFinite) {
        continue;
      }
      if (cycleLength < gateCycleMinDays || cycleLength > gateCycleMaxDays) {
        continue;
      }
      lengths.add(cycleLength);
    }
    return lengths;
  }

  /// Convenience wrapper indexing [cycles] `0..n-1` and deriving its own
  /// baseline.
  static List<ImportAnomaly> evaluateList(
    List<Map<String, Object?>> cycles, {
    required CalendarDate today,
  }) {
    final indexed = <(int, Map<String, Object?>)>[
      for (var i = 0; i < cycles.length; i++) (i, cycles[i]),
    ];
    return evaluate(indexed, today: today);
  }

  /// Evaluates G1–G5 anomalies in input row order (within each row: G1 -> G5).
  static List<ImportAnomaly> evaluate(
    List<(int index, Map<String, Object?> row)> cycles, {
    List<double>? baselineLengths,
    required CalendarDate today,
  }) {
    final effectiveBaseline = baselineLengths ?? baselineCycleLengths(cycles);
    final baselineMedian =
        effectiveBaseline.isEmpty ? null : PyMath.median(effectiveBaseline);
    final hasBaseline = baselineMedian != null && baselineMedian.isFinite;

    final calendar = _deriveCalendar(cycles);
    final anomalies = <ImportAnomaly>[];

    for (final entry in calendar.entries) {
      final row = entry.row;
      final providedDays = _strictDoubleOrNull(row['period_days']);
      final cycleLength =
          _effectiveCycleLength(entry, calendar.derivedLength);
      final double? periodDays;
      if (providedDays != null) {
        periodDays = providedDays;
      } else if (entry.start != null && entry.end != null) {
        periodDays = (PyMath.daysBetween(entry.start!, entry.end!) + 1)
            .toDouble();
      } else {
        periodDays = null;
      }

      final label = entry.start?.toIso() ?? '#${entry.idx + 1}';

      if (cycleLength != null &&
          (cycleLength < gateCycleMinDays || cycleLength > gateCycleMaxDays)) {
        final d = _pyDays(cycleLength);
        anomalies.add(
          _anomaly(
            code: _g1,
            field: 'cycle_length',
            value: cycleLength,
            message:
                '记录 $label 的周期长度 $d 天超出常见范围'
                '（$gateCycleMinDays–$gateCycleMaxDays 天）',
            messageEn:
                'Cycle record $label is ${_enDays(d)} long, outside the usual '
                '$gateCycleMinDays–$gateCycleMaxDays days.',
            messageEs:
                'El ciclo $label dura ${_esDays(d)}, fuera de lo habitual '
                '($gateCycleMinDays–$gateCycleMaxDays días).',
          ),
        );
      }

      for (final dateEntry in <(String, String, String, CalendarDate?)>[
        ('开始日期', 'period_start', 'inicio', entry.start),
        ('结束日期', 'period_end', 'fin', entry.end),
      ]) {
        final d = dateEntry.$4;
        if (d != null && d > today) {
          final which = dateEntry.$2;
          final whichEn = which.replaceFirst('period_', '');
          anomalies.add(
            _anomaly(
              code: _g2,
              field: which,
              value: d.toIso(),
              message:
                  '记录 $label 的${dateEntry.$1} ${d.toIso()} 晚于今天'
                  '（${today.toIso()}）',
              messageEn:
                  'Cycle record $label has a $whichEn date ${d.toIso()} '
                  'after today (${today.toIso()}).',
              messageEs:
                  'El ciclo $label tiene una fecha de ${dateEntry.$3} '
                  '${d.toIso()} posterior a hoy (${today.toIso()}).',
            ),
          );
        }
      }

      if (hasBaseline && cycleLength != null) {
        final deviation = (cycleLength - baselineMedian).abs();
        if (deviation > gateHistoryDeviationDays) {
          final d = _pyDays(cycleLength);
          final dev = PyMath.fixedFormat(deviation, 1);
          final med = PyMath.fixedFormat(baselineMedian, 1);
          final lim = gateHistoryDeviationDays.toInt();
          anomalies.add(
            _anomaly(
              code: _g3,
              field: 'cycle_length',
              value: cycleLength,
              message:
                  '记录 $label 的周期长度 $d 天与本次导入数据的中位数 '
                  '$med 天偏离 $dev 天（阈值 $lim 天）',
              messageEn:
                  'Cycle record $label is ${_enDays(d)} long, '
                  '$dev days from this import\'s median of $med days '
                  '(limit $lim days).',
              messageEs:
                  'El ciclo $label dura ${_esDays(d)}, a $dev días de la '
                  'mediana de esta importación ($med días, límite $lim días).',
            ),
          );
        }
      }

      final gapInfo = calendar.chronoGap[entry.idx];
      if (gapInfo != null && hasBaseline && gapInfo.gap > gateGapMaxDays) {
        final gStr = gapInfo.gap.toString();
        anomalies.add(
          _anomaly(
            code: _g4,
            field: 'period_start_gap',
            value: gapInfo.gap,
            message:
                '记录 $label 与上一条开始日 ${gapInfo.prevStart.toIso()} 间隔 '
                '${gapInfo.gap} 天（阈值 $gateGapMaxDays 天）',
            messageEn:
                'Cycle record $label starts ${_enDays(gStr)} after '
                '${gapInfo.prevStart.toIso()}; at most $gateGapMaxDays days '
                'are usual.',
            messageEs:
                'El ciclo $label empieza ${_esDays(gStr)} después de '
                '${gapInfo.prevStart.toIso()}; lo habitual es un máximo de '
                '$gateGapMaxDays días.',
          ),
        );
      }

      if (periodDays != null &&
          (periodDays < gatePeriodMinDays || periodDays > gatePeriodMaxDays)) {
        final pd = _pyDays(periodDays);
        anomalies.add(
          _anomaly(
            code: _g5,
            field: 'period_days',
            value: periodDays,
            message:
                '记录 $label 的经期时长 $pd 天超出常见范围'
                '（$gatePeriodMinDays–$gatePeriodMaxDays 天）',
            messageEn:
                'Period starting $label lasts ${_enDays(pd)}, outside the '
                'usual $gatePeriodMinDays–$gatePeriodMaxDays days.',
            messageEs:
                'El período que empieza el $label dura ${_esDays(pd)}, fuera '
                'de lo habitual ($gatePeriodMinDays–$gatePeriodMaxDays días).',
          ),
        );
      }
    }

    return anomalies;
  }

  static _GateCalendar _deriveCalendar(
    List<(int index, Map<String, Object?> row)> cycles,
  ) {
    final entries = <_GateEntry>[
      for (final item in cycles)
        _GateEntry(
          idx: item.$1,
          row: item.$2,
          start: PyMath.parseDateFromIsoFormat(item.$2['period_start']),
          end: PyMath.parseDateFromIsoFormat(item.$2['period_end']),
        ),
    ];

    final chrono = entries.where((_GateEntry e) => e.start != null).toList()
      ..sort((_GateEntry a, _GateEntry b) {
        final cmp = a.start!.compareTo(b.start!);
        return cmp != 0 ? cmp : a.idx.compareTo(b.idx);
      });

    final derivedLength = <int, double>{};
    final chronoGap = <int, _GapInfo>{};
    for (var k = 1; k < chrono.length; k++) {
      final prevStart = chrono[k - 1].start!;
      final current = chrono[k];
      final gap = PyMath.daysBetween(prevStart, current.start!);
      derivedLength[current.idx] = gap.toDouble();
      chronoGap[current.idx] = _GapInfo(gap: gap, prevStart: prevStart);
    }

    return _GateCalendar(
      entries: entries,
      derivedLength: derivedLength,
      chronoGap: chronoGap,
    );
  }

  static double? _effectiveCycleLength(
    _GateEntry entry,
    Map<int, double> derivedLength,
  ) =>
      _strictDoubleOrNull(entry.row['cycle_length']) ?? derivedLength[entry.idx];

  static double? _strictDoubleOrNull(Object? raw) {
    if (raw is num && raw.isFinite) {
      return raw.toDouble();
    }
    return null;
  }

  static String _pyDays(double value) => PyMath.fixedFormat(value, 0);

  static String _enDays(String n) => n == '1' ? '$n day' : '$n days';

  static String _esDays(String n) => n == '1' ? '$n día' : '$n días';

  static ImportAnomaly _anomaly({
    required String code,
    required String field,
    required Object? value,
    required String message,
    required String messageEn,
    required String messageEs,
  }) {
    return ImportAnomaly(
      code: code,
      field: field,
      value: value,
      expected: _expected[code]!,
      expectedEn: _expectedEn[code]!,
      message: message,
      messageEn: messageEn,
      messageEs: messageEs,
    );
  }
}

final class _GateEntry {
  final int idx;
  final Map<String, Object?> row;
  final CalendarDate? start;
  final CalendarDate? end;

  const _GateEntry({
    required this.idx,
    required this.row,
    required this.start,
    required this.end,
  });
}

final class _GapInfo {
  final int gap;
  final CalendarDate prevStart;

  const _GapInfo({required this.gap, required this.prevStart});
}

final class _GateCalendar {
  final List<_GateEntry> entries;
  final Map<int, double> derivedLength;
  final Map<int, _GapInfo> chronoGap;

  const _GateCalendar({
    required this.entries,
    required this.derivedLength,
    required this.chronoGap,
  });
}
