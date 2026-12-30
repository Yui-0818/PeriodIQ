// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:sqlite3/sqlite3.dart';

/// Schema v1 DDL and forward-only `PRAGMA user_version` migrator (`V4-D05`, `V4-D09`).
abstract final class SchemaV1 {
  static const int currentSchemaVersion = 1;

  static const String createProfileTable = '''
CREATE TABLE profile (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  nickname TEXT NOT NULL,
  birthday TEXT,
  weight_kg REAL,
  created_at TEXT NOT NULL DEFAULT (CURRENT_TIMESTAMP),
  updated_at TEXT NOT NULL DEFAULT (CURRENT_TIMESTAMP)
);
''';

  static const String createCyclesTable = '''
CREATE TABLE cycles (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  period_start TEXT NOT NULL,
  period_end TEXT,
  cycle_length REAL CHECK (cycle_length IS NULL OR (cycle_length >= ${AlgoConfig.minCycleDays} AND cycle_length <= ${AlgoConfig.maxCycleDays})),
  period_days INTEGER CHECK (period_days IS NULL OR period_days >= 1),
  is_anomalous INTEGER NOT NULL DEFAULT 0 CHECK (is_anomalous IN (0, 1)),
  note TEXT,
  created_at TEXT NOT NULL DEFAULT (CURRENT_TIMESTAMP),
  CHECK (period_end IS NULL OR period_end >= period_start),
  CHECK (period_end IS NOT NULL OR period_days IS NULL)
);
''';

  static const String createPredictionsTable = '''
CREATE TABLE predictions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  predicted_date TEXT NOT NULL,
  predicted_start_lower TEXT NOT NULL,
  predicted_start_upper TEXT NOT NULL,
  confidence REAL NOT NULL,
  model_version TEXT NOT NULL,
  model_params_json TEXT NOT NULL,
  actual_date TEXT,
  error_days INTEGER,
  created_at TEXT NOT NULL DEFAULT (CURRENT_TIMESTAMP)
);
''';

  static const String createModelParamsTable = '''
CREATE TABLE model_params (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  mean_cycle REAL NOT NULL DEFAULT ${AlgoConfig.priorMean},
  std_cycle REAL NOT NULL DEFAULT ${AlgoConfig.priorStd},
  n_records INTEGER NOT NULL DEFAULT 0,
  ema_cycle REAL NOT NULL DEFAULT ${AlgoConfig.priorMean},
  prior_mean REAL NOT NULL DEFAULT ${AlgoConfig.priorMean},
  prior_std REAL NOT NULL DEFAULT ${AlgoConfig.priorStd},
  prior_weight REAL NOT NULL DEFAULT 0.5,
  updated_at TEXT NOT NULL DEFAULT (CURRENT_TIMESTAMP)
);
''';

  static const String createDailyRecordsTable = '''
CREATE TABLE daily_records (
  record_date TEXT PRIMARY KEY,
  pain_present INTEGER NOT NULL CHECK (pain_present IN (0, 1)),
  pain_level INTEGER,
  flow_level INTEGER NOT NULL,
  mood_level INTEGER NOT NULL,
  mood_tags TEXT NOT NULL DEFAULT '[]',
  created_at TEXT NOT NULL DEFAULT (CURRENT_TIMESTAMP),
  updated_at TEXT NOT NULL DEFAULT (CURRENT_TIMESTAMP),
  CONSTRAINT chk_daily_pain CHECK (
    pain_present IN (0, 1) AND
    (pain_present = 0 OR (pain_level IS NOT NULL AND pain_level >= 1 AND pain_level <= 10)) AND
    (pain_present = 1 OR pain_level IS NULL)
  ),
  CONSTRAINT chk_daily_flow CHECK (flow_level >= 1 AND flow_level <= 10),
  CONSTRAINT chk_daily_mood CHECK (mood_level >= 1 AND mood_level <= 10)
);
''';

  static const String createDailyJournalTable = '''
CREATE TABLE daily_journal (
  record_date TEXT PRIMARY KEY,
  note TEXT CHECK (note IS NULL OR length(note) <= 1000),
  created_at TEXT NOT NULL DEFAULT (CURRENT_TIMESTAMP),
  updated_at TEXT NOT NULL DEFAULT (CURRENT_TIMESTAMP)
);
''';

  static const List<String> createIndexStatements = <String>[
    'CREATE INDEX idx_cycles_start ON cycles (period_start);',
    'CREATE INDEX idx_pred_created ON predictions (created_at, id);',
    'CREATE INDEX idx_pred_date ON predictions (predicted_date);',
  ];

  static List<String> get v1Statements => <String>[
        createProfileTable,
        createCyclesTable,
        createPredictionsTable,
        createModelParamsTable,
        createDailyRecordsTable,
        createDailyJournalTable,
        ...createIndexStatements,
      ];
}

/// Forward-only SQLite `PRAGMA user_version` schema migrator.
abstract final class SchemaMigrator {
  /// Inspects `PRAGMA user_version` and migrates sequentially up to
  /// [SchemaV1.currentSchemaVersion].
  ///
  /// Rejects downgrade attempts (`dbVersion > currentSchemaVersion`).
  static void migrate(Database db) {
    final versionRows = db.select('PRAGMA user_version;');
    final dbVersion = (versionRows.first.values.first as int?) ?? 0;

    if (dbVersion < 0 || dbVersion > SchemaV1.currentSchemaVersion) {
      throw StateError(
        'Database schema version $dbVersion is unsupported (expected 0..${SchemaV1.currentSchemaVersion}).',
      );
    }
    if (dbVersion == SchemaV1.currentSchemaVersion) {
      return;
    }

    db.execute('BEGIN IMMEDIATE;');
    try {
      if (dbVersion == 0) {
        for (final sql in SchemaV1.v1Statements) {
          db.execute(sql);
        }
        db.execute('PRAGMA user_version = ${SchemaV1.currentSchemaVersion};');
      }
      db.execute('COMMIT;');
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }
}
