// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';

import 'golden_vector_adapter.dart';

void main() {
  final golden = loadGoldenVectors();

  group('Golden algorithm vectors (71 cases + 38 config checks)', () {
    test('replay_ema matches golden (8 cases)', () {
      expect(runReplayEma(golden), equals(8));
    });

    test('predict_core matches golden (18 cases)', () {
      expect(runPredictCore(golden), equals(18));
    });

    test('predict_next_period matches golden (12 cases)', () {
      expect(runPredictNextPeriod(golden), equals(12));
    });

    test('on_new_cycle_added matches golden (13 cases)', () {
      expect(runOnNewCycleAdded(golden), equals(13));
    });

    test('evaluate_predictions matches golden (6 cases)', () {
      expect(runEvaluatePredictions(golden), equals(6));
    });

    test('ovulation_window matches compute_fertility_window golden (8 cases)', () {
      expect(runOvulationWindow(golden), equals(8));
    });

    test('prediction_trace matches golden (6 cases)', () {
      expect(runPredictionTrace(golden), equals(6));
    });

    test('config constants match golden (38 checks)', () {
      expect(runConfig(golden), equals(38));
    });

    test('aggregate summary equals 71 cases + 38 config checks', () {
      final summary = runAllGoldenVectors();
      expect(summary.totalCases, equals(71));
      expect(summary.configCount, equals(38));
    });
  });
}
