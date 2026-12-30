// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/repositories/sqlite_row_mappers.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/entities/cycle_signal.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:sqlite3/sqlite3.dart';

/// SQLite-backed implementation of [CycleSignalRepository] for causal
/// multi-signal observations (`#4 tz_offset_min`, `#5 cervical_mucus`,
/// `#6 ppg_rhr`).
final class SqliteCycleSignalRepository implements CycleSignalRepository {
  final SqliteVaultRepository _vault;
  final DateTime Function() _clock;

  SqliteCycleSignalRepository({
    required this._vault,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  @override
  Future<List<CycleSignal>> listSignals({
    String? signalType,
    CalendarDate? from,
    CalendarDate? to,
  }) async {
    final db = _vault.requireOpenDatabase();
    if (signalType != null &&
        !CycleSignal.allowedSignalTypes.contains(signalType)) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: 'Unsupported signalType: $signalType',
        field: 'signal_type',
      );
    }
    final clauses = <String>[];
    final params = <Object?>[];
    if (signalType != null) {
      clauses.add('signal_type = ?');
      params.add(signalType);
    }
    if (from != null) {
      clauses.add('recorded_date >= ?');
      params.add(from.toIso());
    }
    if (to != null) {
      clauses.add('recorded_date <= ?');
      params.add(to.toIso());
    }
    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')} ';
    final rows = db.rawDb.select(
      'SELECT * FROM cycle_signals ${where}ORDER BY recorded_date ASC, signal_type ASC;',
      params,
    );
    return rows
        .map(SqliteRowMappers.cycleSignalFromRow)
        .toList(growable: false);
  }

  @override
  Future<CycleSignal> upsertSignal(CycleSignal signal) async {
    final db = _vault.requireOpenDatabase();
    // Validate domain invariant (re-checks Fail-Closed PPG gate defensively).
    final CycleSignal checked;
    try {
      checked = CycleSignal(
        recordedDate: signal.recordedDate,
        signalType: signal.signalType,
        valueNum: signal.valueNum,
        valueText: signal.valueText,
        sqi: signal.sqi,
        accepted: signal.accepted,
        createdAtUtc: signal.createdAtUtc,
      );
    } on ArgumentError catch (e) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: e.message?.toString() ?? 'Invalid cycle signal.',
        field: 'signal',
      );
    }

    final nowUtc = checked.createdAtUtc ?? PyMath.formatSqliteUtc(_clock());
    final iso = checked.recordedDate.toIso();
    return db.runInTransaction((Database raw) {
      raw.execute(
        'INSERT INTO cycle_signals '
        '(recorded_date, signal_type, value_num, value_text, sqi, accepted, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(recorded_date, signal_type) DO UPDATE SET '
        'value_num = excluded.value_num, '
        'value_text = excluded.value_text, '
        'sqi = excluded.sqi, '
        'accepted = excluded.accepted, '
        'created_at = excluded.created_at '
        'WHERE excluded.accepted >= cycle_signals.accepted;',
        <Object?>[
          iso,
          checked.signalType,
          checked.valueNum,
          checked.valueText,
          checked.sqi,
          checked.accepted ? 1 : 0,
          nowUtc,
        ],
      );
      final rows = raw.select(
        'SELECT * FROM cycle_signals WHERE recorded_date = ? AND signal_type = ?;',
        <Object?>[iso, checked.signalType],
      );
      return SqliteRowMappers.cycleSignalFromRow(rows.first);
    });
  }

  @override
  Future<bool> deleteSignal({
    required CalendarDate recordedDate,
    required String signalType,
  }) async {
    final db = _vault.requireOpenDatabase();
    if (!CycleSignal.allowedSignalTypes.contains(signalType)) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message: 'Unsupported signalType: $signalType',
        field: 'signal_type',
      );
    }
    return db.runInTransaction((Database raw) {
      raw.execute(
        'DELETE FROM cycle_signals WHERE recorded_date = ? AND signal_type = ?;',
        <Object?>[recordedDate.toIso(), signalType],
      );
      return raw.updatedRows > 0;
    });
  }
}
