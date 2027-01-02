// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/repositories/sqlite_row_mappers.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/entities/daily_journal.dart';
import 'package:periodiq/domain/entities/daily_record.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/rules/daily_journal_gate.dart';
import 'package:periodiq/domain/rules/daily_record_gate.dart';
import 'package:sqlite3/sqlite3.dart';

/// SQLite-backed implementation of [DailyRepository] enforcing [DailyRecordGate]
/// (2-day period-day window + controlled 18 mood tags) and [DailyJournalGate]
/// (today-only write, max 1000 Unicode code points, private local-only).
final class SqliteDailyRepository implements DailyRepository {
  final SqliteVaultRepository _vault;
  final DateTime Function() _clock;
  final CalendarDate Function() _todayProvider;

  SqliteDailyRepository({
    required this._vault,
    DateTime Function()? clock,
    CalendarDate Function()? todayProvider,
  })  : _clock = clock ?? DateTime.now,
        _todayProvider = todayProvider ?? _defaultTodayProvider(clock);

  static CalendarDate Function() _defaultTodayProvider(
    DateTime Function()? clock,
  ) {
    final resolvedClock = clock ?? DateTime.now;
    return () {
      final now = resolvedClock();
      return CalendarDate(now.year, now.month, now.day);
    };
  }

  @override
  Future<DailyRecord?> getDailyRecord(CalendarDate date) async {
    final db = _vault.requireOpenDatabase();
    final rows = db.rawDb.select(
      'SELECT * FROM daily_records WHERE record_date = ?;',
      <Object?>[date.toIso()],
    );
    if (rows.isEmpty) {
      return null;
    }
    return SqliteRowMappers.dailyRecordFromRow(rows.first);
  }

  @override
  Future<List<DailyRecord>> listDailyRecords({
    CalendarDate? from,
    CalendarDate? to,
  }) async {
    final db = _vault.requireOpenDatabase();
    final clauses = <String>[];
    final params = <Object?>[];
    if (from != null) {
      clauses.add('record_date >= ?');
      params.add(from.toIso());
    }
    if (to != null) {
      clauses.add('record_date <= ?');
      params.add(to.toIso());
    }
    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')} ';
    final rows = db.rawDb.select(
      'SELECT * FROM daily_records ${where}ORDER BY record_date ASC;',
      params,
    );
    return rows.map(SqliteRowMappers.dailyRecordFromRow).toList(growable: false);
  }

  @override
  Future<DailyRecord> upsertDailyRecord(
    DailyRecord record, {
    CalendarDate? today,
  }) async {
    final db = _vault.requireOpenDatabase();
    final resolvedToday = today ?? _todayProvider();

    return db.runInTransaction((Database raw) {
      final validated = DailyRecordGate.validate(
        painPresent: record.painPresent,
        painLevel: record.painLevel,
        flowLevel: record.flowLevel,
        moodLevel: record.moodLevel,
        moodTags: record.moodTags,
        day: record.recordDate,
        today: resolvedToday,
        isPeriodDay: (CalendarDate day) => _isPeriodDaySync(raw, day),
      );

      final nowUtc = PyMath.formatSqliteUtc(_clock());
      final iso = validated.recordDate.toIso();
      raw.execute(
        'INSERT INTO daily_records '
        '(record_date, pain_present, pain_level, flow_level, mood_level, mood_tags, created_at, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(record_date) DO UPDATE SET '
        'pain_present = excluded.pain_present, '
        'pain_level = excluded.pain_level, '
        'flow_level = excluded.flow_level, '
        'mood_level = excluded.mood_level, '
        'mood_tags = excluded.mood_tags, '
        'updated_at = excluded.updated_at;',
        <Object?>[
          iso,
          validated.painPresent ? 1 : 0,
          validated.painLevel,
          validated.flowLevel,
          validated.moodLevel,
          DailyRecordGate.encodeMoodTags(validated.moodTags),
          nowUtc,
          nowUtc,
        ],
      );
      final rows = raw.select(
        'SELECT * FROM daily_records WHERE record_date = ?;',
        <Object?>[iso],
      );
      return SqliteRowMappers.dailyRecordFromRow(rows.first);
    });
  }

  @override
  Future<void> deleteDailyRecord(CalendarDate date) async {
    final db = _vault.requireOpenDatabase();
    db.runInTransaction((Database raw) {
      raw.execute(
        'DELETE FROM daily_records WHERE record_date = ?;',
        <Object?>[date.toIso()],
      );
    });
  }

  @override
  Future<DailyJournal?> getDailyJournal(CalendarDate date) async {
    final db = _vault.requireOpenDatabase();
    final rows = db.rawDb.select(
      'SELECT * FROM daily_journal WHERE record_date = ?;',
      <Object?>[date.toIso()],
    );
    if (rows.isEmpty) {
      return null;
    }
    return SqliteRowMappers.dailyJournalFromRow(rows.first);
  }

  @override
  Future<List<DailyJournal>> listDailyJournals({
    CalendarDate? from,
    CalendarDate? to,
  }) async {
    final db = _vault.requireOpenDatabase();
    final clauses = <String>[];
    final params = <Object?>[];
    if (from != null) {
      clauses.add('record_date >= ?');
      params.add(from.toIso());
    }
    if (to != null) {
      clauses.add('record_date <= ?');
      params.add(to.toIso());
    }
    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')} ';
    final rows = db.rawDb.select(
      'SELECT * FROM daily_journal ${where}ORDER BY record_date ASC;',
      params,
    );
    return rows
        .map(SqliteRowMappers.dailyJournalFromRow)
        .toList(growable: false);
  }

  @override
  Future<DailyJournal?> saveDailyJournal({
    required CalendarDate date,
    required String? note,
    required CalendarDate today,
  }) async {
    final db = _vault.requireOpenDatabase();
    final validated = DailyJournalGate.validate(
      note: note,
      day: date,
      today: today,
    );

    return db.runInTransaction((Database raw) {
      final iso = date.toIso();
      if (validated == null) {
        raw.execute(
          'DELETE FROM daily_journal WHERE record_date = ?;',
          <Object?>[iso],
        );
        return null;
      }

      final nowUtc = PyMath.formatSqliteUtc(_clock());
      raw.execute(
        'INSERT INTO daily_journal (record_date, note, created_at, updated_at) '
        'VALUES (?, ?, ?, ?) '
        'ON CONFLICT(record_date) DO UPDATE SET '
        'note = excluded.note, '
        'updated_at = excluded.updated_at;',
        <Object?>[iso, validated.note, nowUtc, nowUtc],
      );
      return validated;
    });
  }

  Future<DailyJournal?> upsertDailyJournal({
    required CalendarDate date,
    required String? note,
    required CalendarDate today,
  }) =>
      saveDailyJournal(date: date, note: note, today: today);

  static bool _isPeriodDaySync(Database raw, CalendarDate day) {
    final iso = day.toIso();
    // Only the chronologically latest open cycle (`period_end IS NULL`) extends
    // forward; historical non-latest open rows match only their `period_start`
    // while keeping `period_end = NULL` untouched in SQLite (`V4-I03`).
    final rows = raw.select(
      'SELECT 1 FROM cycles c '
      'WHERE c.period_start <= ? '
      'AND ('
      '  (c.period_end IS NOT NULL AND c.period_end >= ?) '
      '  OR ('
      '    c.period_end IS NULL '
      '    AND ('
      '      c.period_start = ? '
      '      OR NOT EXISTS ('
      '        SELECT 1 FROM cycles c2 WHERE c2.period_start > c.period_start'
      '      )'
      '    )'
      '  )'
      ') LIMIT 1;',
      <Object?>[iso, iso, iso],
    );
    return rows.isNotEmpty;
  }
}
