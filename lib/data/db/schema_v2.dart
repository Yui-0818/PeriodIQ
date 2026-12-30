// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/data/db/schema_v1.dart';
import 'package:sqlite3/sqlite3.dart';

/// Schema v2 forward-only DDL (`PRAGMA user_version = 2`) for PeriodIQ v4.1.0.
///
/// Purely additive over [SchemaV1]:
/// - `cycles.disruptor_flags` bitmask (#1)
/// - `profile.typical_cycle_days` & `profile.self_regularity` (S1 cold-start prior)
/// - `weight_logs` relative weight trajectory (#3; ZERO height/BMI columns)
/// - `cycle_signals` unified causal multi-signal table (#4 TZ offset, #5 mucus, #6 PPG RHR)
abstract final class SchemaV2 {
  static const int currentSchemaVersion = 2;

  static const String addCyclesDisruptorFlagsColumn =
      'ALTER TABLE cycles ADD COLUMN disruptor_flags INTEGER NOT NULL DEFAULT 0 '
      'CHECK (disruptor_flags >= 0);';

  static const String addProfileTypicalCycleDaysColumn =
      'ALTER TABLE profile ADD COLUMN typical_cycle_days REAL '
      'CHECK (typical_cycle_days IS NULL OR '
      '(typical_cycle_days >= 18.0 AND typical_cycle_days <= 60.0));';

  static const String addProfileSelfRegularityColumn =
      'ALTER TABLE profile ADD COLUMN self_regularity TEXT '
      "CHECK (self_regularity IS NULL OR self_regularity IN ('regular', 'moderate', 'irregular'));";

  static const String createWeightLogsTable = '''
CREATE TABLE IF NOT EXISTS weight_logs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  recorded_date TEXT NOT NULL UNIQUE,
  weight_kg REAL NOT NULL CHECK (weight_kg >= 25.0 AND weight_kg <= 250.0),
  created_at TEXT NOT NULL
);
''';

  static const String createWeightLogsIndex =
      'CREATE INDEX IF NOT EXISTS idx_weight_logs_date '
      'ON weight_logs (recorded_date DESC);';

  static const String createCycleSignalsTable = '''
CREATE TABLE IF NOT EXISTS cycle_signals (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  recorded_date TEXT NOT NULL,
  signal_type TEXT NOT NULL CHECK (signal_type IN ('tz_offset_min', 'cervical_mucus', 'ppg_rhr')),
  value_num REAL,
  value_text TEXT,
  sqi REAL CHECK (sqi IS NULL OR (sqi >= 0.0 AND sqi <= 1.0)),
  accepted INTEGER NOT NULL DEFAULT 1 CHECK (accepted IN (0, 1)),
  created_at TEXT NOT NULL,
  UNIQUE(recorded_date, signal_type)
);
''';

  static const String createCycleSignalsIndex =
      'CREATE INDEX IF NOT EXISTS idx_cycle_signals_type_date '
      'ON cycle_signals (signal_type, recorded_date DESC);';

  static void _applyV1ToV2(Database db) {
    final Set<String> cycleCols = _tableColumns(db, 'cycles');
    if (!cycleCols.contains('disruptor_flags')) {
      db.execute(addCyclesDisruptorFlagsColumn);
    }

    final Set<String> profileCols = _tableColumns(db, 'profile');
    if (!profileCols.contains('typical_cycle_days')) {
      db.execute(addProfileTypicalCycleDaysColumn);
    }
    if (!profileCols.contains('self_regularity')) {
      db.execute(addProfileSelfRegularityColumn);
    }

    db.execute(createWeightLogsTable);
    db.execute(createWeightLogsIndex);
    db.execute(createCycleSignalsTable);
    db.execute(createCycleSignalsIndex);
  }

  static Set<String> _tableColumns(Database db, String tableName) {
    final ResultSet rows = db.select('PRAGMA table_info($tableName);');
    return rows.map((Row r) => r['name'] as String).toSet();
  }
}

/// Forward-only SQLite `PRAGMA user_version` migrator up to v2 (`0 -> 2`, `1 -> 2`).
///
/// Rejects downgrade attempts (`dbVersion > 2`).
abstract final class SchemaV2Migrator {
  /// Inspects `PRAGMA user_version` and migrates sequentially up to
  /// [SchemaV2.currentSchemaVersion] inside a single `BEGIN IMMEDIATE` transaction.
  static void migrate(Database db) {
    final ResultSet versionRows = db.select('PRAGMA user_version;');
    final int dbVersion = (versionRows.first.values.first as int?) ?? 0;

    if (dbVersion < 0 || dbVersion > SchemaV2.currentSchemaVersion) {
      throw StateError(
        'Database schema version $dbVersion is unsupported (expected 0..${SchemaV2.currentSchemaVersion}).',
      );
    }
    if (dbVersion == SchemaV2.currentSchemaVersion) {
      return;
    }

    db.execute('BEGIN IMMEDIATE;');
    try {
      if (dbVersion == 0) {
        for (final String sql in SchemaV1.v1Statements) {
          db.execute(sql);
        }
      }
      if (dbVersion < SchemaV2.currentSchemaVersion) {
        SchemaV2._applyV1ToV2(db);
        db.execute('PRAGMA user_version = ${SchemaV2.currentSchemaVersion};');
      }
      db.execute('COMMIT;');
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  /// Applies v1->v2 DDL without opening a nested transaction (for use inside
  /// [SchemaV3Migrator]).
  static void applyV1ToV2InTransaction(Database db) {
    SchemaV2._applyV1ToV2(db);
  }
}
