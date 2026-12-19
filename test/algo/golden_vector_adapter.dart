// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/algo/algo.dart';
import 'package:periodiq/domain/entities/ovulation_window.dart';

/// Aggregated execution summary returned by [runAllGoldenVectors].
final class GoldenVectorSummary {
  final int totalCases;
  final int configCount;
  final Map<String, int> perGroupCounts;
  final int elapsedMicros;

  const GoldenVectorSummary({
    required this.totalCases,
    required this.configCount,
    required this.perGroupCounts,
    required this.elapsedMicros,
  });
}

/// Loads `test/fixtures/golden_algo_vectors.json` relative to [Directory.current].
Map<String, Object?> loadGoldenVectors() {
  final sep = Platform.pathSeparator;
  final file = File(
    '${Directory.current.path}${sep}test${sep}fixtures${sep}golden_algo_vectors.json',
  );
  if (!file.existsSync()) {
    throw StateError('Golden vector fixture not found: ${file.path}');
  }
  final decoded = jsonDecode(file.readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw StateError('Golden vector root must be a JSON object.');
  }
  return decoded;
}

/// Recursively compares [actual] against [expected] with [floatTol] for numbers.
void assertJsonEquals(
  String path,
  Object? expected,
  Object? actual, {
  double floatTol = 1e-9,
}) {
  if (expected == null && actual == null) {
    return;
  }
  if (expected == null || actual == null) {
    throw StateError('$path: expected=$expected, actual=$actual');
  }

  if (expected is Map<String, Object?> && actual is Map<String, Object?>) {
    final expKeys = expected.keys.toSet();
    final actKeys = actual.keys.toSet();
    if (expKeys.length != actKeys.length || !expKeys.containsAll(actKeys)) {
      throw StateError(
        '$path keys mismatch: expected=$expKeys, actual=$actKeys',
      );
    }
    for (final key in expKeys) {
      assertJsonEquals(
        '$path.$key',
        expected[key],
        actual[key],
        floatTol: floatTol,
      );
    }
    return;
  }

  if (expected is List<Object?> && actual is List<Object?>) {
    if (expected.length != actual.length) {
      throw StateError(
        '$path length mismatch: expected=${expected.length}, actual=${actual.length}',
      );
    }
    for (var i = 0; i < expected.length; i++) {
      assertJsonEquals(
        '$path[$i]',
        expected[i],
        actual[i],
        floatTol: floatTol,
      );
    }
    return;
  }

  if (expected is bool && actual is bool) {
    if (expected != actual) {
      throw StateError('$path: expected=$expected, actual=$actual');
    }
    return;
  }

  if (expected is num && actual is num) {
    final e = expected.toDouble();
    final a = actual.toDouble();
    if (e.isNaN && a.isNaN) {
      return;
    }
    if (e.isNaN != a.isNaN || (e - a).abs() > floatTol) {
      throw StateError(
        '$path: expected=$expected, actual=$actual (diff=${(e - a).abs()})',
      );
    }
    return;
  }

  if (expected is String && actual is String) {
    if (expected != actual) {
      throw StateError('$path: expected="$expected", actual="$actual"');
    }
    return;
  }

  if (expected != actual) {
    throw StateError('$path: expected=$expected, actual=$actual');
  }
}

/// Runs all `replay_ema` golden cases and returns the verified count.
int runReplayEma(Map<String, Object?> golden) {
  final cases = golden['replay_ema'] as List<Object?>;
  for (final raw in cases) {
    final c = raw as Map<String, Object?>;
    final name = c['name'] as String;
    final cycles = _toDoubleList(c['cycles'] as List<Object?>);
    final excludeLast = c['exclude_last'] as bool;
    final expected = (c['expected'] as num).toDouble();
    final actual = AlgoStats.replayEma(cycles, excludeLast: excludeLast);
    assertJsonEquals('replay_ema[$name]', expected, actual);
  }
  return cases.length;
}

/// Runs all `predict_core` golden cases and returns the verified count.
int runPredictCore(Map<String, Object?> golden) {
  final cases = golden['predict_core'] as List<Object?>;
  for (final raw in cases) {
    final c = raw as Map<String, Object?>;
    final name = c['name'] as String;
    final cycles = _toDoubleList(c['cycles'] as List<Object?>);
    final prevEma = (c['prev_ema'] as num?)?.toDouble();
    final expected = c['expected'] as Map<String, Object?>;
    final actual = AlgoStats.predictCore(cycles, prevEma).toJsonMap();
    assertJsonEquals('predict_core[$name]', expected, actual);
  }
  return cases.length;
}

/// Runs all `predict_next_period` golden cases and returns the verified count.
int runPredictNextPeriod(Map<String, Object?> golden) {
  final cases = golden['predict_next_period'] as List<Object?>;
  for (final raw in cases) {
    final c = raw as Map<String, Object?>;
    final name = c['name'] as String;
    final lastStartRaw = c['last_period_start'] as String?;
    final lastStart =
        lastStartRaw == null ? null : CalendarDate.parse(lastStartRaw);
    final cycles = _toDoubleList(c['cycles'] as List<Object?>);
    final prevEma = (c['prev_ema'] as num?)?.toDouble();
    final expected = c['expected'] as Map<String, Object?>;
    final actual = AlgoStats.predictNextPeriod(
      lastPeriodStart: lastStart,
      cycleLengths: cycles,
      prevEma: prevEma,
    ).toJsonMap();
    assertJsonEquals('predict_next_period[$name]', expected, actual);
  }
  return cases.length;
}

/// Runs all `on_new_cycle_added` golden cases and returns the verified count.
int runOnNewCycleAdded(Map<String, Object?> golden) {
  final cases = golden['on_new_cycle_added'] as List<Object?>;
  for (final raw in cases) {
    final c = raw as Map<String, Object?>;
    final name = c['name'] as String;
    final newStart = CalendarDate.parse(c['new_start'] as String);
    final prevStartRaw = c['prev_start'] as String?;
    final prevStart =
        prevStartRaw == null ? null : CalendarDate.parse(prevStartRaw);
    final cp = c['current_params'] as Map<String, Object?>;
    final currentParams = CurrentModelParams(
      cycleLengths: _toDoubleList(cp['cycle_lengths'] as List<Object?>),
      meanCycle: (cp['mean_cycle'] as num).toDouble(),
      stdCycle: (cp['std_cycle'] as num).toDouble(),
      nRecords: (cp['n_records'] as num).toInt(),
      emaCycle: (cp['ema_cycle'] as num).toDouble(),
      priorMean: (cp['prior_mean'] as num).toDouble(),
      priorStd: (cp['prior_std'] as num).toDouble(),
      priorWeight: (cp['prior_weight'] as num).toDouble(),
    );
    final expected = c['expected'] as Map<String, Object?>;
    final actual = AlgoBayesian.onNewCycleAdded(
      newStart: newStart,
      prevStart: prevStart,
      currentParams: currentParams,
    ).toJsonMap();
    assertJsonEquals('on_new_cycle_added[$name]', expected, actual);
  }
  return cases.length;
}

/// Runs all `evaluate_predictions` golden cases and returns the verified count.
int runEvaluatePredictions(Map<String, Object?> golden) {
  final cases = golden['evaluate_predictions'] as List<Object?>;
  for (final raw in cases) {
    final c = raw as Map<String, Object?>;
    final name = c['name'] as String;
    final predsRaw = c['predictions'] as List<Object?>;
    final predictions = predsRaw.map((Object? item) {
      final p = item as Map<String, Object?>;
      final actualRaw = p['actual_date'] as String?;
      return PredictionEvaluationInput(
        id: (p['id'] as num?)?.toInt(),
        predictedDate: CalendarDate.parse(p['predicted_date'] as String),
        predictedStartLower:
            CalendarDate.parse(p['predicted_start_lower'] as String),
        predictedStartUpper:
            CalendarDate.parse(p['predicted_start_upper'] as String),
        actualDate: actualRaw == null ? null : CalendarDate.parse(actualRaw),
        createdAt: p['created_at'] as String?,
      );
    }).toList(growable: false);
    final expected = c['expected'] as Map<String, Object?>;
    final actual = AlgoEval.evaluatePredictions(predictions).toJsonMap();
    assertJsonEquals('evaluate_predictions[$name]', expected, actual);
  }
  return cases.length;
}

/// Runs all `compute_fertility_window` golden cases via [AlgoOvulation.compute].
int runOvulationWindow(Map<String, Object?> golden) {
  final cases = golden['compute_fertility_window'] as List<Object?>;
  for (final raw in cases) {
    final c = raw as Map<String, Object?>;
    final name = c['name'] as String;
    final predRaw = c['predicted_period_date'] as String?;
    final startRaw = c['current_period_start'] as String?;
    final endRaw = c['current_period_end'] as String?;
    final est = AlgoOvulation.compute(
      predictedPeriodDate: predRaw == null ? null : CalendarDate.parse(predRaw),
      currentPeriodStart:
          startRaw == null ? null : CalendarDate.parse(startRaw),
      currentPeriodEnd: endRaw == null ? null : CalendarDate.parse(endRaw),
      cycleStd: (c['cycle_std'] as num).toDouble(),
      predictedPeriodDays: (c['predicted_period_days'] as num?)?.toInt(),
    );

    final window = est.ovulationWindow;
    final actual = <String, Object?>{
      'available': est.available,
      'ovulation_date': window?.ovulationDay.toIso(),
      'ovulation_sigma_days': est.sigmaDays,
      'fertile_window': window == null
          ? null
          : <String, Object?>{
              'start': window.windowStart.toIso(),
              'end': window.windowEnd.toIso(),
            },
      'less_certain_windows': est.phaseSpans
          .map(
            (CyclePhaseSpan span) => <String, Object?>{
              'phase': span.phase.name,
              'basis': span.basis?.name,
              'start': span.range.start.toIso(),
              'end': span.range.end.toIso(),
            },
          )
          .toList(growable: false),
      'predicted_period_days': est.predictedPeriodDays,
      'current_period_predicted_end': est.currentPeriodPredictedEnd?.toIso(),
      'next_period_predicted_end': est.nextPeriodPredictedEnd?.toIso(),
      'predicted_period_windows': est.predictedPeriodWindows
          .map(
            (DateRange r) => <String, Object?>{
              'start': r.start.toIso(),
              'end': r.end.toIso(),
            },
          )
          .toList(growable: false),
      'basis': est.basis,
    };

    final expected = c['expected'] as Map<String, Object?>;
    assertJsonEquals('compute_fertility_window[$name]', expected, actual);
  }
  return cases.length;
}

/// Runs all `prediction_trace` golden cases and returns the verified count.
int runPredictionTrace(Map<String, Object?> golden) {
  final cases = golden['prediction_trace'] as List<Object?>;
  for (final raw in cases) {
    final c = raw as Map<String, Object?>;
    final name = c['name'] as String;
    final lastStart = CalendarDate.parse(c['last_period_start'] as String);
    final cycles = _toDoubleList(c['cycles'] as List<Object?>);
    final prevEma = (c['prev_ema'] as num?)?.toDouble();
    final expected = c['expected'] as Map<String, Object?>;
    final actual = AlgoTrace.predictionTrace(
      lastPeriodStart: lastStart,
      cycleLengths: cycles,
      prevEma: prevEma,
    ).toJsonMap();
    assertJsonEquals('prediction_trace[$name]', expected, actual);
  }
  return cases.length;
}

/// Verifies all 38 `config` golden constants at exact `0.0` tolerance.
int runConfig(Map<String, Object?> golden) {
  final cfg = golden['config'] as Map<String, Object?>;
  final nums = cfg['numbers'] as Map<String, Object?>;
  for (final entry in nums.entries) {
    assertJsonEquals(
      'config.numbers.${entry.key}',
      (entry.value as num).toDouble(),
      AlgoConfig.number(entry.key),
      floatTol: 0.0,
    );
  }

  final ints = cfg['ints'] as Map<String, Object?>;
  for (final entry in ints.entries) {
    final expected = (entry.value as num).toInt();
    switch (entry.key) {
      case 'FERTILE_PRE_OVULATION_DAYS':
        assertJsonEquals(
          'config.ints.FERTILE_PRE_OVULATION_DAYS',
          expected,
          AlgoConfig.ovulationPreDays,
          floatTol: 0.0,
        );
        assertJsonEquals(
          'config.ints.OVULATION_PRE_DAYS',
          expected,
          AlgoConfig.intValue('OVULATION_PRE_DAYS'),
          floatTol: 0.0,
        );
      case 'FERTILE_POST_OVULATION_DAYS':
        assertJsonEquals(
          'config.ints.FERTILE_POST_OVULATION_DAYS',
          expected,
          AlgoConfig.ovulationPostDays,
          floatTol: 0.0,
        );
        assertJsonEquals(
          'config.ints.OVULATION_POST_DAYS',
          expected,
          AlgoConfig.intValue('OVULATION_POST_DAYS'),
          floatTol: 0.0,
        );
      default:
        assertJsonEquals(
          'config.ints.${entry.key}',
          expected,
          AlgoConfig.intValue(entry.key),
          floatTol: 0.0,
        );
    }
  }

  final texts = cfg['texts'] as Map<String, Object?>;
  for (final entry in texts.entries) {
    if (entry.key == 'API_PREFIX') {
      assertJsonEquals(
        'config.texts.API_PREFIX',
        '/api/v1',
        entry.value,
        floatTol: 0.0,
      );
      var threwArgumentError = false;
      try {
        AlgoConfig.text('API_PREFIX');
      } on ArgumentError {
        threwArgumentError = true;
      }
      if (!threwArgumentError) {
        throw StateError(
          'AlgoConfig.text("API_PREFIX") must throw ArgumentError.',
        );
      }
    } else {
      assertJsonEquals(
        'config.texts.${entry.key}',
        entry.value,
        AlgoConfig.text(entry.key),
        floatTol: 0.0,
      );
    }
  }

  return nums.length + ints.length + texts.length;
}

/// Executes all 8 golden vector sections and returns a [GoldenVectorSummary].
GoldenVectorSummary runAllGoldenVectors() {
  final sw = Stopwatch()..start();
  final golden = loadGoldenVectors();
  final perGroupCounts = <String, int>{
    'replay_ema': runReplayEma(golden),
    'predict_core': runPredictCore(golden),
    'predict_next_period': runPredictNextPeriod(golden),
    'on_new_cycle_added': runOnNewCycleAdded(golden),
    'evaluate_predictions': runEvaluatePredictions(golden),
    'compute_fertility_window': runOvulationWindow(golden),
    'prediction_trace': runPredictionTrace(golden),
  };
  final configCount = runConfig(golden);
  sw.stop();

  var totalCases = 0;
  for (final count in perGroupCounts.values) {
    totalCases += count;
  }

  return GoldenVectorSummary(
    totalCases: totalCases,
    configCount: configCount,
    perGroupCounts: Map<String, int>.unmodifiable(perGroupCounts),
    elapsedMicros: sw.elapsedMicroseconds,
  );
}

List<double> _toDoubleList(List<Object?> raw) =>
    raw.map((Object? e) => (e as num).toDouble()).toList(growable: false);
