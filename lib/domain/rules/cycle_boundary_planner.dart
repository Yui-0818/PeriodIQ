// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/domain/entities/cycle.dart';
import 'package:periodiq/domain/vault/vault_models.dart';

/// Calendar boundary-editing operations ported 1:1 from
/// `win/frontend/js/core/edit.js:20-39`.
enum CycleBoundaryOp {
  start,
  end,
  clear,
  remove,
}

/// Resulting edit classification produced by [CycleBoundaryPlanner.plan].
enum CycleBoundaryKind {
  create,
  pullStart,
  trimHead,
  close,
  trimTail,
  extend,
  split,
  delete,
}

/// Atomic persistence step inside a [CycleBoundaryPlan].
sealed class CycleBoundaryStep {
  const CycleBoundaryStep();
}

/// Inserts a new cycle interval `[periodStart..periodEnd]`.
final class CreateCycleStep extends CycleBoundaryStep {
  final CalendarDate periodStart;
  final CalendarDate? periodEnd;

  const CreateCycleStep({
    required this.periodStart,
    this.periodEnd,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CreateCycleStep &&
          periodStart == other.periodStart &&
          periodEnd == other.periodEnd;

  @override
  int get hashCode => Object.hash(periodStart, periodEnd);

  @override
  String toString() =>
      'CreateCycleStep(periodStart: $periodStart, periodEnd: $periodEnd)';
}

/// Updates boundary dates of an existing persisted cycle identified by [id].
final class UpdateCycleStep extends CycleBoundaryStep {
  final int id;
  final CalendarDate? periodStart;
  final CalendarDate? periodEnd;

  const UpdateCycleStep({
    required this.id,
    this.periodStart,
    this.periodEnd,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UpdateCycleStep &&
          id == other.id &&
          periodStart == other.periodStart &&
          periodEnd == other.periodEnd;

  @override
  int get hashCode => Object.hash(id, periodStart, periodEnd);

  @override
  String toString() =>
      'UpdateCycleStep(id: $id, periodStart: $periodStart, periodEnd: $periodEnd)';
}

/// Deletes an existing persisted cycle identified by [id].
final class DeleteCycleStep extends CycleBoundaryStep {
  final int id;

  const DeleteCycleStep({required this.id});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DeleteCycleStep && id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'DeleteCycleStep(id: $id)';
}

/// Pure-Dart execution plan produced by [CycleBoundaryPlanner.plan].
final class CycleBoundaryPlan {
  final CycleBoundaryKind? kind;
  final List<CycleBoundaryStep> steps;
  final DomainErrorCode? noopReasonCode;
  final String? noopKey;

  CycleBoundaryPlan({
    this.kind,
    List<CycleBoundaryStep> steps = const <CycleBoundaryStep>[],
    this.noopReasonCode,
    this.noopKey,
  }) : steps = List<CycleBoundaryStep>.unmodifiable(steps);

  bool get isNoop => noopReasonCode != null || steps.isEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CycleBoundaryPlan &&
          kind == other.kind &&
          _stepListEquals(steps, other.steps) &&
          noopReasonCode == other.noopReasonCode &&
          noopKey == other.noopKey;

  @override
  int get hashCode =>
      Object.hash(kind, Object.hashAll(steps), noopReasonCode, noopKey);

  @override
  String toString() =>
      'CycleBoundaryPlan(kind: $kind, steps: $steps, '
      'noopReasonCode: $noopReasonCode, noopKey: $noopKey)';
}

/// Result returned by `CycleRepository.applyBoundaryPlan`.
final class CycleBoundaryResult {
  final CycleBoundaryKind? kind;
  final bool applied;
  final DomainErrorCode? noopErrorCode;
  final String? noopKey;

  const CycleBoundaryResult({
    this.kind,
    required this.applied,
    this.noopErrorCode,
    this.noopKey,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CycleBoundaryResult &&
          kind == other.kind &&
          applied == other.applied &&
          noopErrorCode == other.noopErrorCode &&
          noopKey == other.noopKey;

  @override
  int get hashCode => Object.hash(kind, applied, noopErrorCode, noopKey);

  @override
  String toString() =>
      'CycleBoundaryResult(kind: $kind, applied: $applied, '
      'noopErrorCode: $noopErrorCode, noopKey: $noopKey)';
}

/// Strict non-sensitive boundary (never stores health data or secrets).
/// On overlapping cycles, `covering` selects the earliest `periodStart`;
/// `pullStart` and `split` may yield `< 7`-day gaps classified downstream by
/// `CycleDerivedCalculator`.
abstract final class CycleBoundaryPlanner {
  static const int pullStartWindowDays = 7;

  /// Computes the effective inclusive end date of [cycle]. Only the
  /// chronologically latest open cycle (`periodEnd == null && !hasSuccessor`)
  /// extends through [today]; any historical non-latest open cycle occupies
  /// only its `periodStart` (`V4-I03`).
  static CalendarDate effectiveEnd(
    Cycle cycle,
    CalendarDate today, {
    bool hasSuccessor = false,
  }) {
    final CalendarDate rawEnd =
        cycle.periodEnd ?? (hasSuccessor ? cycle.periodStart : today);
    return rawEnd < cycle.periodStart ? cycle.periodStart : rawEnd;
  }

  /// Plans the atomic [CycleBoundaryStep] sequence for [op] on [day] given
  /// existing [cyclesAsc] and [today].
  static CycleBoundaryPlan plan({
    required List<Cycle> cyclesAsc,
    required CycleBoundaryOp op,
    required CalendarDate day,
    required CalendarDate today,
  }) {
    if (day > today) {
      return CycleBoundaryPlan(
        noopReasonCode: DomainErrorCode.validationError,
        noopKey: 'cal.futEdit',
      );
    }

    final List<Cycle> sorted = List<Cycle>.of(cyclesAsc)
      ..sort((Cycle a, Cycle b) {
        final int cmp = a.periodStart.compareTo(b.periodStart);
        if (cmp != 0) {
          return cmp;
        }
        return (a.id ?? 0).compareTo(b.id ?? 0);
      });

    bool hasSuccessorAt(int index) {
      final CalendarDate start = sorted[index].periodStart;
      for (int j = index + 1; j < sorted.length; j++) {
        if (sorted[j].periodStart > start) {
          return true;
        }
      }
      return false;
    }

    Cycle? covering;
    bool coveringHasSuccessor = false;
    for (int i = 0; i < sorted.length; i++) {
      final Cycle candidate = sorted[i];
      final bool hasSucc = hasSuccessorAt(i);
      final CalendarDate effEnd =
          effectiveEnd(candidate, today, hasSuccessor: hasSucc);
      if (candidate.periodStart <= day && day <= effEnd) {
        covering = candidate;
        coveringHasSuccessor = hasSucc;
        break;
      }
    }

    switch (op) {
      case CycleBoundaryOp.start:
        if (covering != null) {
          if (day == covering.periodStart) {
            return CycleBoundaryPlan(
              noopReasonCode: DomainErrorCode.validationError,
              noopKey: 'cal.alreadyStart',
            );
          }
          final int id = _requireCycleId(covering);
          return CycleBoundaryPlan(
            kind: CycleBoundaryKind.trimHead,
            steps: <CycleBoundaryStep>[
              UpdateCycleStep(id: id, periodStart: day),
            ],
          );
        }

        Cycle? nextWithinWindow;
        for (final Cycle candidate in sorted) {
          if (candidate.periodStart > day &&
              day.daysUntil(candidate.periodStart) <= pullStartWindowDays) {
            nextWithinWindow = candidate;
            break;
          }
        }
        if (nextWithinWindow != null) {
          final int id = _requireCycleId(nextWithinWindow);
          return CycleBoundaryPlan(
            kind: CycleBoundaryKind.pullStart,
            steps: <CycleBoundaryStep>[
              UpdateCycleStep(id: id, periodStart: day),
            ],
          );
        }
        return CycleBoundaryPlan(
          kind: CycleBoundaryKind.create,
          steps: <CycleBoundaryStep>[
            CreateCycleStep(
              periodStart: day,
              periodEnd: day == today ? null : day,
            ),
          ],
        );

      case CycleBoundaryOp.end:
        if (covering != null) {
          if (covering.periodEnd == day) {
            return CycleBoundaryPlan(
              noopReasonCode: DomainErrorCode.validationError,
              noopKey: 'cal.alreadyEnd',
            );
          }
          final int id = _requireCycleId(covering);
          return CycleBoundaryPlan(
            kind: covering.periodEnd == null
                ? CycleBoundaryKind.close
                : CycleBoundaryKind.trimTail,
            steps: <CycleBoundaryStep>[
              UpdateCycleStep(id: id, periodEnd: day),
            ],
          );
        }

        Cycle? latestPrev;
        for (int i = 0; i < sorted.length; i++) {
          final Cycle candidate = sorted[i];
          if (effectiveEnd(candidate, today, hasSuccessor: hasSuccessorAt(i)) <
              day) {
            latestPrev = candidate;
          }
        }
        if (latestPrev == null) {
          return CycleBoundaryPlan(
            noopReasonCode: DomainErrorCode.validationError,
            noopKey: 'cal.markFirst',
          );
        }
        final int id = _requireCycleId(latestPrev);
        return CycleBoundaryPlan(
          kind: CycleBoundaryKind.extend,
          steps: <CycleBoundaryStep>[
            UpdateCycleStep(id: id, periodEnd: day),
          ],
        );

      case CycleBoundaryOp.clear:
      case CycleBoundaryOp.remove:
        if (covering == null) {
          return CycleBoundaryPlan(
            noopReasonCode: DomainErrorCode.validationError,
            noopKey: 'cal.noCov',
          );
        }
        final int id = _requireCycleId(covering);
        final CalendarDate effEnd = effectiveEnd(
          covering,
          today,
          hasSuccessor: coveringHasSuccessor,
        );
        if (op == CycleBoundaryOp.remove || covering.periodStart == effEnd) {
          return CycleBoundaryPlan(
            kind: CycleBoundaryKind.delete,
            steps: <CycleBoundaryStep>[DeleteCycleStep(id: id)],
          );
        }
        if (day == covering.periodStart) {
          return CycleBoundaryPlan(
            kind: CycleBoundaryKind.trimHead,
            steps: <CycleBoundaryStep>[
              UpdateCycleStep(id: id, periodStart: day.plusDays(1)),
            ],
          );
        }
        if (day == effEnd) {
          return CycleBoundaryPlan(
            kind: CycleBoundaryKind.trimTail,
            steps: <CycleBoundaryStep>[
              UpdateCycleStep(id: id, periodEnd: day.minusDays(1)),
            ],
          );
        }
        return CycleBoundaryPlan(
          kind: CycleBoundaryKind.split,
          steps: <CycleBoundaryStep>[
            UpdateCycleStep(id: id, periodEnd: day.minusDays(1)),
            CreateCycleStep(
              periodStart: day.plusDays(1),
              periodEnd: covering.periodEnd,
            ),
          ],
        );
    }
  }

  static int _requireCycleId(Cycle cycle) {
    final int? id = cycle.id;
    if (id == null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Persisted cycle must have a non-null id.',
        field: 'id',
      );
    }
    return id;
  }
}

bool _stepListEquals(
  List<CycleBoundaryStep> a,
  List<CycleBoundaryStep> b,
) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
