// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/rules/prediction_actual_backfill.dart';

void main() {
  group('PredictionActualBackfill', () {
    test('resolves early arrival before predictedDate via created_at anchor', () {
      final cycles = <BackfillCycleRow>[
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 3, 1),
          createdAtUtc: '2026-03-01 08:00:00',
        ),
        BackfillCycleRow(
          // Arrived 3 days early compared to predicted 2026-03-29!
          periodStart: CalendarDate(2026, 3, 26),
          createdAtUtc: '2026-03-26 09:00:00',
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 4, 25),
          createdAtUtc: '2026-04-25 09:00:00',
        ),
      ];
      final predictions = <BackfillPredictionRow>[
        BackfillPredictionRow(
          id: 10,
          predictedDate: CalendarDate(2026, 3, 29),
          createdAtUtc: '2026-03-01 08:00:05',
        ),
      ];

      final updates = PredictionActualBackfill.plan(
        cycles: cycles,
        predictions: predictions,
      );

      expect(updates, <BackfillUpdate>[
        BackfillUpdate(
          predictionId: 10,
          actualDate: CalendarDate(2026, 3, 26),
          errorDays: 3,
        ),
      ]);
    });

    test('protects against same-second created_at tie (>= 2 candidates)', () {
      const sharedSecond = '2026-05-01 12:00:00';
      final cycles = <BackfillCycleRow>[
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 4, 1),
          createdAtUtc: sharedSecond,
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 5, 1),
          createdAtUtc: sharedSecond,
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 5, 30),
          createdAtUtc: '2026-05-30 08:00:00',
        ),
      ];
      final predictions = <BackfillPredictionRow>[
        BackfillPredictionRow(
          id: 20,
          predictedDate: CalendarDate(2026, 5, 29),
          createdAtUtc: sharedSecond,
        ),
      ];

      final updates = PredictionActualBackfill.plan(
        cycles: cycles,
        predictions: predictions,
      );
      expect(updates, isEmpty);
    });

    test('preserveExisting preserves verified predictions and backfills null only', () {
      final cycles = <BackfillCycleRow>[
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 3, 1),
          createdAtUtc: '2026-03-01 08:00:00',
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 3, 28),
          createdAtUtc: '2026-03-28 08:00:00',
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 4, 26),
          createdAtUtc: '2026-04-26 08:00:00',
        ),
      ];
      final predictions = <BackfillPredictionRow>[
        BackfillPredictionRow(
          id: 1,
          predictedDate: CalendarDate(2026, 3, 29),
          // Historical actual preserved verbatim even if different
          actualDate: CalendarDate(2026, 3, 27),
          errorDays: 2,
          createdAtUtc: '2026-03-01 08:00:05',
        ),
        BackfillPredictionRow(
          id: 2,
          predictedDate: CalendarDate(2026, 4, 25),
          actualDate: null,
          errorDays: null,
          createdAtUtc: '2026-03-28 08:00:05',
        ),
      ];

      final updates = PredictionActualBackfill.plan(
        cycles: cycles,
        predictions: predictions,
        preserveExisting: true,
      );
      expect(updates, <BackfillUpdate>[
        BackfillUpdate(
          predictionId: 2,
          actualDate: CalendarDate(2026, 4, 26),
          errorDays: 1,
        ),
      ]);
    });

    test('PUT editedOldStart/editedNewStart updates only matching verified predictions', () {
      final cycles = <BackfillCycleRow>[
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 3, 1),
          createdAtUtc: '2026-03-01 08:00:00',
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 4, 5), // edited from 2026-04-01
          createdAtUtc: '2026-04-01 08:00:00',
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 5, 2),
          createdAtUtc: '2026-05-02 08:00:00',
        ),
      ];
      final predictions = <BackfillPredictionRow>[
        BackfillPredictionRow(
          id: 1,
          predictedDate: CalendarDate(2026, 3, 30),
          actualDate: CalendarDate(2026, 4, 1),
          errorDays: 2,
          createdAtUtc: '2026-03-01 08:00:05',
        ),
        BackfillPredictionRow(
          id: 2,
          predictedDate: CalendarDate(2026, 5, 1),
          actualDate: CalendarDate(2026, 5, 2),
          errorDays: 1,
          createdAtUtc: '2026-04-01 08:00:05',
        ),
      ];

      final updates = PredictionActualBackfill.plan(
        cycles: cycles,
        predictions: predictions,
        editedOldStart: CalendarDate(2026, 4, 1),
        editedNewStart: CalendarDate(2026, 4, 5),
      );
      expect(updates, <BackfillUpdate>[
        BackfillUpdate(
          predictionId: 1,
          actualDate: CalendarDate(2026, 4, 5),
          errorDays: 6,
        ),
      ]);
    });

    test('DELETE path leaves verified predictions untouched and plan is idempotent', () {
      final cycles = <BackfillCycleRow>[
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 3, 1),
          createdAtUtc: '2026-03-01 08:00:00',
        ),
      ];
      final predictions = <BackfillPredictionRow>[
        // Verified prediction whose successor cycle was later deleted.
        // preserveExisting=true (or not calling backfill on delete) keeps it untouched;
        // even without preserveExisting, no successor > anchor keeps original value.
        BackfillPredictionRow(
          id: 1,
          predictedDate: CalendarDate(2026, 3, 29),
          actualDate: CalendarDate(2026, 3, 28),
          errorDays: 1,
          createdAtUtc: '2026-03-01 08:00:05',
        ),
      ];

      expect(
        PredictionActualBackfill.plan(
          cycles: cycles,
          predictions: predictions,
          preserveExisting: true,
        ),
        isEmpty,
      );

      // Idempotency: once an update is applied, re-running returns [].
      final cyclesWithNext = <BackfillCycleRow>[
        ...cycles,
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 3, 28),
          createdAtUtc: '2026-03-28 08:00:00',
        ),
      ];
      expect(
        PredictionActualBackfill.plan(
          cycles: cyclesWithNext,
          predictions: predictions,
        ),
        isEmpty,
      );
    });

    test('canonicalizes mixed T/space ISO timestamps, offsets, and fractional-second ties (BKR-009)', () {
      // 2026-01-15T08:00:00Z < 2026-01-15 11:00:00, so anchor must be 2026-01-29 -> actual 2026-02-26 (err=0).
      final mixedCycles = <BackfillCycleRow>[
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 1, 1),
          createdAtUtc: '2026-01-15 10:00:00',
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 1, 29),
          createdAtUtc: '2026-01-15T08:00:00Z',
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 2, 26),
          createdAtUtc: '2026-02-26T18:00:00+08:00',
        ),
      ];
      final mixedPred = <BackfillPredictionRow>[
        BackfillPredictionRow(
          id: 99,
          predictedDate: CalendarDate(2026, 2, 26),
          createdAtUtc: '2026-01-15 11:00:00',
        ),
      ];
      expect(
        PredictionActualBackfill.plan(
          cycles: mixedCycles,
          predictions: mixedPred,
        ),
        <BackfillUpdate>[
          BackfillUpdate(
            predictionId: 99,
            actualDate: CalendarDate(2026, 2, 26),
            errorDays: 0,
          ),
        ],
      );

      // Fractional-second timestamps within the same UTC second trigger sameSecond >= 2 tie guard.
      final fracTieCycles = <BackfillCycleRow>[
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 1, 1),
          createdAtUtc: '2026-01-15 10:00:00.100Z',
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 1, 29),
          createdAtUtc: '2026-01-15T10:00:00.900Z',
        ),
        BackfillCycleRow(
          periodStart: CalendarDate(2026, 2, 26),
          createdAtUtc: '2026-02-26 10:00:00',
        ),
      ];
      final fracTiePred = <BackfillPredictionRow>[
        BackfillPredictionRow(
          id: 100,
          predictedDate: CalendarDate(2026, 2, 26),
          createdAtUtc: '2026-01-15 10:00:00',
        ),
      ];
      expect(
        PredictionActualBackfill.plan(
          cycles: fracTieCycles,
          predictions: fracTiePred,
        ),
        isEmpty,
      );
    });
  });
}
