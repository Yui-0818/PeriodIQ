// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/repositories/sqlite_row_mappers.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/entities/weight_log.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:sqlite3/sqlite3.dart';

/// SQLite-backed implementation of [WeightLogRepository] for relative 90-day
/// weight trajectory (`weight_logs`, `#3`).
///
/// Stores strictly mass in kg (`[25.0, 250.0]`) — zero height or BMI columns.
final class SqliteWeightLogRepository implements WeightLogRepository {
  final SqliteVaultRepository _vault;
  final DateTime Function() _clock;

  SqliteWeightLogRepository({
    required this._vault,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  @override
  Future<List<WeightLog>> listWeightLogs({
    CalendarDate? from,
    CalendarDate? to,
  }) async {
    final db = _vault.requireOpenDatabase();
    final clauses = <String>[];
    final params = <Object?>[];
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
      'SELECT * FROM weight_logs ${where}ORDER BY recorded_date ASC;',
      params,
    );
    return rows.map(SqliteRowMappers.weightLogFromRow).toList(growable: false);
  }

  @override
  Future<WeightLog> upsertWeightLog({
    required CalendarDate recordedDate,
    required double weightKg,
    CalendarDate? today,
  }) async {
    final db = _vault.requireOpenDatabase();
    if (today != null && recordedDate > today) {
      throw DomainError(
        code: DomainErrorCode.validationError,
        message:
            'recordedDate (${recordedDate.toIso()}) cannot be after today '
            '(${today.toIso()}).',
        field: 'recorded_date',
      );
    }
    if (!weightKg.isFinite ||
        weightKg < WeightLog.minWeightKg ||
        weightKg > WeightLog.maxWeightKg) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message:
            'weightKg must be between ${WeightLog.minWeightKg} and '
            '${WeightLog.maxWeightKg}.',
        field: 'weight_kg',
      );
    }
    final nowUtc = PyMath.formatSqliteUtc(_clock());
    final iso = recordedDate.toIso();
    return db.runInTransaction((Database raw) {
      raw.execute(
        'INSERT INTO weight_logs (recorded_date, weight_kg, created_at) '
        'VALUES (?, ?, ?) '
        'ON CONFLICT(recorded_date) DO UPDATE SET '
        'weight_kg = excluded.weight_kg, '
        'created_at = excluded.created_at;',
        <Object?>[iso, weightKg, nowUtc],
      );
      final rows = raw.select(
        'SELECT * FROM weight_logs WHERE recorded_date = ?;',
        <Object?>[iso],
      );
      return SqliteRowMappers.weightLogFromRow(rows.first);
    });
  }

  @override
  Future<bool> deleteWeightLog(CalendarDate recordedDate) async {
    final db = _vault.requireOpenDatabase();
    return db.runInTransaction((Database raw) {
      raw.execute(
        'DELETE FROM weight_logs WHERE recorded_date = ?;',
        <Object?>[recordedDate.toIso()],
      );
      return raw.updatedRows > 0;
    });
  }
}
