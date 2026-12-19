// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/data/repositories/sqlite_cycle_repository.dart';
import 'package:periodiq/data/repositories/sqlite_prediction_repository.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/algo/statistical_prediction_engine.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/rules/cycle_boundary_planner.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';

void main() {
  final today = CalendarDate(2026, 12, 11);

  group('CycleBoundaryPlanner pure-Dart rules', () {
    test('rejects future dates (day > today) without steps', () {
      final plan = CycleBoundaryPlanner.plan(
        cyclesAsc: const <Cycle>[],
        op: CycleBoundaryOp.start,
        day: CalendarDate(2026, 12, 12),
        today: today,
      );
      expect(plan.isNoop, isTrue);
      expect(plan.kind, isNull);
      expect(plan.steps, isEmpty);
      expect(plan.noopReasonCode, equals(DomainErrorCode.validationError));
      expect(plan.noopKey, equals('cal.futEdit'));
    });

    test('start creates open cycle on today and closed 1-day cycle in past', () {
      final todayPlan = CycleBoundaryPlanner.plan(
        cyclesAsc: const <Cycle>[],
        op: CycleBoundaryOp.start,
        day: today,
        today: today,
      );
      expect(todayPlan.isNoop, isFalse);
      expect(todayPlan.kind, equals(CycleBoundaryKind.create));
      expect(
        todayPlan.steps,
        equals(<CycleBoundaryStep>[
          CreateCycleStep(periodStart: today, periodEnd: null),
        ]),
      );

      final pastDay = CalendarDate(2026, 12, 5);
      final pastPlan = CycleBoundaryPlanner.plan(
        cyclesAsc: const <Cycle>[],
        op: CycleBoundaryOp.start,
        day: pastDay,
        today: today,
      );
      expect(pastPlan.kind, equals(CycleBoundaryKind.create));
      expect(
        pastPlan.steps,
        equals(<CycleBoundaryStep>[
          CreateCycleStep(periodStart: pastDay, periodEnd: pastDay),
        ]),
      );
    });

    test('start pulls next cycle start when within 1..7 days, creates at 8 days',
        () {
      final existing = <Cycle>[
        Cycle(
          id: 10,
          periodStart: CalendarDate(2026, 12, 8),
          periodEnd: CalendarDate(2026, 12, 10),
        ),
      ];

      final pullPlan = CycleBoundaryPlanner.plan(
        cyclesAsc: existing,
        op: CycleBoundaryOp.start,
        day: CalendarDate(2026, 12, 1), // 7 days before Dec 8
        today: today,
      );
      expect(pullPlan.kind, equals(CycleBoundaryKind.pullStart));
      expect(
        pullPlan.steps,
        equals(<CycleBoundaryStep>[
          UpdateCycleStep(id: 10, periodStart: CalendarDate(2026, 12, 1)),
        ]),
      );

      final createPlan = CycleBoundaryPlanner.plan(
        cyclesAsc: existing,
        op: CycleBoundaryOp.start,
        day: CalendarDate(2026, 11, 30), // 8 days before Dec 8
        today: today,
      );
      expect(createPlan.kind, equals(CycleBoundaryKind.create));
      expect(
        createPlan.steps,
        equals(<CycleBoundaryStep>[
          CreateCycleStep(
            periodStart: CalendarDate(2026, 11, 30),
            periodEnd: CalendarDate(2026, 11, 30),
          ),
        ]),
      );
    });

    test('start inside cycle triggers alreadyStart noop or trimHead', () {
      final existing = <Cycle>[
        Cycle(
          id: 3,
          periodStart: CalendarDate(2026, 12, 2),
          periodEnd: CalendarDate(2026, 12, 6),
        ),
      ];

      final noop = CycleBoundaryPlanner.plan(
        cyclesAsc: existing,
        op: CycleBoundaryOp.start,
        day: CalendarDate(2026, 12, 2),
        today: today,
      );
      expect(noop.isNoop, isTrue);
      expect(noop.noopKey, equals('cal.alreadyStart'));

      final trim = CycleBoundaryPlanner.plan(
        cyclesAsc: existing,
        op: CycleBoundaryOp.start,
        day: CalendarDate(2026, 12, 4),
        today: today,
      );
      expect(trim.kind, equals(CycleBoundaryKind.trimHead));
      expect(
        trim.steps,
        equals(<CycleBoundaryStep>[
          UpdateCycleStep(id: 3, periodStart: CalendarDate(2026, 12, 4)),
        ]),
      );
    });

    test('end covers alreadyEnd noop, close, trimTail, markFirst noop, and extend',
        () {
      final openCycle = <Cycle>[
        Cycle(
          id: 5,
          periodStart: CalendarDate(2026, 12, 8),
          periodEnd: null,
        ),
      ];
      final closePlan = CycleBoundaryPlanner.plan(
        cyclesAsc: openCycle,
        op: CycleBoundaryOp.end,
        day: today,
        today: today,
      );
      expect(closePlan.kind, equals(CycleBoundaryKind.close));
      expect(
        closePlan.steps,
        equals(<CycleBoundaryStep>[
          UpdateCycleStep(id: 5, periodEnd: today),
        ]),
      );

      final closedCycles = <Cycle>[
        Cycle(
          id: 1,
          periodStart: CalendarDate(2026, 11, 1),
          periodEnd: CalendarDate(2026, 11, 4),
        ),
        Cycle(
          id: 2,
          periodStart: CalendarDate(2026, 12, 1),
          periodEnd: CalendarDate(2026, 12, 5),
        ),
      ];

      final alreadyEnd = CycleBoundaryPlanner.plan(
        cyclesAsc: closedCycles,
        op: CycleBoundaryOp.end,
        day: CalendarDate(2026, 12, 5),
        today: today,
      );
      expect(alreadyEnd.isNoop, isTrue);
      expect(alreadyEnd.noopKey, equals('cal.alreadyEnd'));

      final trimTail = CycleBoundaryPlanner.plan(
        cyclesAsc: closedCycles,
        op: CycleBoundaryOp.end,
        day: CalendarDate(2026, 12, 3),
        today: today,
      );
      expect(trimTail.kind, equals(CycleBoundaryKind.trimTail));
      expect(
        trimTail.steps,
        equals(<CycleBoundaryStep>[
          UpdateCycleStep(id: 2, periodEnd: CalendarDate(2026, 12, 3)),
        ]),
      );

      final markFirst = CycleBoundaryPlanner.plan(
        cyclesAsc: closedCycles,
        op: CycleBoundaryOp.end,
        day: CalendarDate(2026, 10, 25),
        today: today,
      );
      expect(markFirst.isNoop, isTrue);
      expect(markFirst.noopKey, equals('cal.markFirst'));

      final extendPrev = CycleBoundaryPlanner.plan(
        cyclesAsc: closedCycles,
        op: CycleBoundaryOp.end,
        day: CalendarDate(2026, 11, 8),
        today: today,
      );
      expect(extendPrev.kind, equals(CycleBoundaryKind.extend));
      expect(
        extendPrev.steps,
        equals(<CycleBoundaryStep>[
          UpdateCycleStep(id: 1, periodEnd: CalendarDate(2026, 11, 8)),
        ]),
      );
    });

    test('clear and remove cover noCov noop, delete, trimHead, trimTail, and split',
        () {
      final closed = Cycle(
        id: 7,
        periodStart: CalendarDate(2026, 11, 10),
        periodEnd: CalendarDate(2026, 11, 14),
      );
      final singleDay = Cycle(
        id: 8,
        periodStart: CalendarDate(2026, 10, 10),
        periodEnd: CalendarDate(2026, 10, 10),
      );
      final open = Cycle(
        id: 9,
        periodStart: CalendarDate(2026, 12, 9),
        periodEnd: null,
      );
      final cycles = <Cycle>[singleDay, closed, open];

      final noCov = CycleBoundaryPlanner.plan(
        cyclesAsc: cycles,
        op: CycleBoundaryOp.clear,
        day: CalendarDate(2026, 11, 1),
        today: today,
      );
      expect(noCov.isNoop, isTrue);
      expect(noCov.noopKey, equals('cal.noCov'));

      final removeWhole = CycleBoundaryPlanner.plan(
        cyclesAsc: cycles,
        op: CycleBoundaryOp.remove,
        day: CalendarDate(2026, 11, 12),
        today: today,
      );
      expect(removeWhole.kind, equals(CycleBoundaryKind.delete));
      expect(
        removeWhole.steps,
        equals(<CycleBoundaryStep>[const DeleteCycleStep(id: 7)]),
      );

      final clearSingleDay = CycleBoundaryPlanner.plan(
        cyclesAsc: cycles,
        op: CycleBoundaryOp.clear,
        day: CalendarDate(2026, 10, 10),
        today: today,
      );
      expect(clearSingleDay.kind, equals(CycleBoundaryKind.delete));
      expect(
        clearSingleDay.steps,
        equals(<CycleBoundaryStep>[const DeleteCycleStep(id: 8)]),
      );

      final clearHead = CycleBoundaryPlanner.plan(
        cyclesAsc: cycles,
        op: CycleBoundaryOp.clear,
        day: CalendarDate(2026, 11, 10),
        today: today,
      );
      expect(clearHead.kind, equals(CycleBoundaryKind.trimHead));
      expect(
        clearHead.steps,
        equals(<CycleBoundaryStep>[
          UpdateCycleStep(id: 7, periodStart: CalendarDate(2026, 11, 11)),
        ]),
      );

      final clearOpenTail = CycleBoundaryPlanner.plan(
        cyclesAsc: cycles,
        op: CycleBoundaryOp.clear,
        day: today, // effectiveEnd of open cycle
        today: today,
      );
      expect(clearOpenTail.kind, equals(CycleBoundaryKind.trimTail));
      expect(
        clearOpenTail.steps,
        equals(<CycleBoundaryStep>[
          UpdateCycleStep(id: 9, periodEnd: CalendarDate(2026, 12, 10)),
        ]),
      );

      final splitOpen = CycleBoundaryPlanner.plan(
        cyclesAsc: cycles,
        op: CycleBoundaryOp.clear,
        day: CalendarDate(2026, 12, 10),
        today: today,
      );
      expect(splitOpen.kind, equals(CycleBoundaryKind.split));
      expect(
        splitOpen.steps,
        equals(<CycleBoundaryStep>[
          UpdateCycleStep(id: 9, periodEnd: CalendarDate(2026, 12, 9)),
          CreateCycleStep(periodStart: CalendarDate(2026, 12, 11), periodEnd: null),
        ]),
      );
    });
  });

  group('SqliteCycleRepository single-transaction applyBoundaryPlan', () {
    late Directory tempDir;
    late SqliteVaultRepository vault;
    late SqliteCycleRepository cycleRepo;
    late SqlitePredictionRepository predRepo;
    late DateTime fakeNow;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('periodiq_boundary_tx_');
      final dataDir = Directory('${tempDir.path}/data')
        ..createSync(recursive: true);
      final snapshotsDir = Directory('${tempDir.path}/snapshots')
        ..createSync(recursive: true);
      fakeNow = DateTime.utc(2026, 12, 11, 10, 0, 0);
      vault = SqliteVaultRepository(
        storagePaths: FixedAppStoragePaths(
          AppStorageLocations(
            dataDirPath: dataDir.path,
            legacyV3DbPath: '${tempDir.path}/legacy/app.db',
            snapshotsDirPath: snapshotsDir.path,
          ),
        ),
        secureStore: MemorySecureStore(),
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      await vault.initializeVault(
        nickname: 'Tester',
        passphrase: 'boundary-passphrase',
      );
      cycleRepo = SqliteCycleRepository(vault: vault, clock: () => fakeNow);
      predRepo = SqlitePredictionRepository(vault: vault, clock: () => fakeNow);
    });

    tearDown(() async {
      await vault.lock();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('executes split, close, pullStart, delete, and future-date rejection atomically',
        () async {
      // 1. Future date rejection leaves DB empty.
      final futRes = await cycleRepo.applyBoundaryPlan(
        op: CycleBoundaryOp.start,
        day: CalendarDate(2026, 12, 12),
        today: today,
      );
      expect(futRes.applied, isFalse);
      expect(futRes.noopErrorCode, equals(DomainErrorCode.validationError));
      expect(await cycleRepo.listCyclesAscending(), isEmpty);

      // 2. Create an older cycle (Nov 1..5) and open cycle on Dec 9.
      final c1 = await cycleRepo.applyBoundaryPlan(
        op: CycleBoundaryOp.start,
        day: CalendarDate(2026, 11, 1),
        today: today,
      );
      expect(c1.applied, isTrue);
      expect(c1.kind, equals(CycleBoundaryKind.create));

      final ext1 = await cycleRepo.applyBoundaryPlan(
        op: CycleBoundaryOp.end,
        day: CalendarDate(2026, 11, 5),
        today: today,
      );
      expect(ext1.applied, isTrue);
      expect(ext1.kind, equals(CycleBoundaryKind.extend));

      final c2 = await cycleRepo.applyBoundaryPlan(
        op: CycleBoundaryOp.start,
        day: CalendarDate(2026, 12, 9),
        today: today,
      );
      expect(c2.applied, isTrue);
      expect(c2.kind, equals(CycleBoundaryKind.create));

      // 3. Open end on Dec 9 -> open cycle until today (Dec 11) -> split on Dec 10!
      // Need open cycle first: delete Dec 9 (which was closed Dec 9..Dec 9) and start on Dec 9?
      // Wait: Dec 9 != today, so create made Dec 9..Dec 9; extend to today or delete & create.
      // Let's clear Dec 9? No, start on Dec 11? Wait: Dec 9..Dec 9 -> let's start on Dec 11 (2 days after Dec 9? No, Dec 11 is after Dec 9).
      // Better: clear Dec 9 (deletes it), start on Dec 9? Wait: create on past day sets periodEnd = day.
      // Start on today (Dec 11) -> open cycle, then pullStart to Dec 9!
      final delDec9 = await cycleRepo.applyBoundaryPlan(
        op: CycleBoundaryOp.remove,
        day: CalendarDate(2026, 12, 9),
        today: today,
      );
      expect(delDec9.kind, equals(CycleBoundaryKind.delete));

      final openToday = await cycleRepo.applyBoundaryPlan(
        op: CycleBoundaryOp.start,
        day: today,
        today: today,
      );
      expect(openToday.kind, equals(CycleBoundaryKind.create));

      final pullDec9 = await cycleRepo.applyBoundaryPlan(
        op: CycleBoundaryOp.start,
        day: CalendarDate(2026, 12, 9),
        today: today,
      );
      expect(pullDec9.kind, equals(CycleBoundaryKind.pullStart));

      var cycles = await cycleRepo.listCyclesAscending();
      expect(cycles.length, equals(2));
      expect(cycles[1].periodStart, equals(CalendarDate(2026, 12, 9)));
      expect(cycles[1].periodEnd, isNull);
      expect(cycles[1].cycleLength, equals(38.0));

      // 4. Split open cycle on Dec 10 -> [Dec 9..Dec 9] and [Dec 11..null] in one transaction!
      final splitRes = await cycleRepo.applyBoundaryPlan(
        op: CycleBoundaryOp.clear,
        day: CalendarDate(2026, 12, 10),
        today: today,
      );
      expect(splitRes.applied, isTrue);
      expect(splitRes.kind, equals(CycleBoundaryKind.split));

      cycles = await cycleRepo.listCyclesAscending();
      expect(cycles.length, equals(3));
      expect(cycles[1].periodStart, equals(CalendarDate(2026, 12, 9)));
      expect(cycles[1].periodEnd, equals(CalendarDate(2026, 12, 9)));
      expect(cycles[1].periodDays, equals(1));
      expect(cycles[2].periodStart, equals(CalendarDate(2026, 12, 11)));
      expect(cycles[2].periodEnd, isNull);
      expect(cycles[2].periodDays, isNull);

      // 5. Close open cycle on today and verify prediction result contract.
      final closeRes = await cycleRepo.applyBoundaryPlan(
        op: CycleBoundaryOp.end,
        day: today,
        today: today,
      );
      expect(closeRes.kind, equals(CycleBoundaryKind.close));
      cycles = await cycleRepo.listCyclesAscending();
      expect(cycles.last.periodEnd, equals(today));
      expect(cycles.last.periodDays, equals(1));

      final predResult = await predRepo.computePredictionResult(
        today: today,
        engine: const StatisticalPredictionEngine(),
      );
      expect(predResult, isNotNull);
      expect(predResult!.ovulationEstimate, isNotNull);

      final futureWindow = await predRepo.getCurrentFutureWindow(today);
      expect(futureWindow, isNotNull);
      expect(futureWindow!.predictedDate > today, isTrue);
    });

    test('addCycle and updateCycle enforce explicit today future-date guard',
        () async {
      await expectLater(
        () => cycleRepo.addCycle(
          periodStart: CalendarDate(2026, 12, 12),
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );

      final created = await cycleRepo.addCycle(
        periodStart: CalendarDate(2026, 12, 1),
        periodEnd: CalendarDate(2026, 12, 5),
        today: today,
      );
      await expectLater(
        () => cycleRepo.updateCycle(
          id: created.id!,
          periodStart: CalendarDate(2026, 12, 1),
          periodEnd: CalendarDate(2026, 12, 12),
          today: today,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );
    });
  });
}
