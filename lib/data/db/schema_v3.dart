// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/data/db/schema_v1.dart';
import 'package:periodiq/data/db/schema_v2.dart';
import 'package:sqlite3/sqlite3.dart';

/// Encrypted singleton security state persisted inside `vault_security_state`
/// (`SchemaV3`, `CRV-001`, `CRV-002`, `DBM-002`).
final class VaultSecurityState {
  final int metaEpoch;
  final String? dismissedTzCycleStart;
  final String? migrationMarkerId;
  final String updatedAt;

  const VaultSecurityState({
    required this.metaEpoch,
    this.dismissedTzCycleStart,
    this.migrationMarkerId,
    required this.updatedAt,
  });
}

/// Schema v3 additive DDL (`PRAGMA user_version = 3`) for PeriodIQ v4.1.1.
///
/// Introduces encrypted `vault_security_state` holding:
/// - `meta_epoch`: monotonic anti-rollback epoch for `VaultMeta v2` (`CRV-002`).
/// - `dismissed_tz_cycle_start`: ISO cycle-start date replacing the plaintext
///   `device_prefs.json` `tz:` hash oracle (`CRV-001`).
/// - `migration_marker_id`: 128-bit marker verifying committed legacy v3
///   migration before wiping `app.db` (`DBM-002`).
abstract final class SchemaV3 {
  static const int currentSchemaVersion = 3;

  static const String createVaultSecurityStateTable = '''
CREATE TABLE IF NOT EXISTS vault_security_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  meta_epoch INTEGER NOT NULL DEFAULT 1 CHECK (meta_epoch >= 1),
  dismissed_tz_cycle_start TEXT,
  migration_marker_id TEXT,
  updated_at TEXT NOT NULL
);
''';

  static const String ensureSecurityStateRow = '''
INSERT OR IGNORE INTO vault_security_state (id, meta_epoch, updated_at)
VALUES (1, 1, CURRENT_TIMESTAMP);
''';

  /// Reads the singleton `vault_security_state` row, returning defaults if absent.
  static VaultSecurityState readSecurityState(Database db) {
    final ResultSet rows = db.select(
      'SELECT meta_epoch, dismissed_tz_cycle_start, migration_marker_id, updated_at '
      'FROM vault_security_state WHERE id = 1;',
    );
    if (rows.isEmpty) {
      return const VaultSecurityState(metaEpoch: 1, updatedAt: '');
    }
    final Row row = rows.first;
    final Object? rawEpoch = row['meta_epoch'];
    final int epoch = rawEpoch is int && rawEpoch >= 1 ? rawEpoch : 1;
    return VaultSecurityState(
      metaEpoch: epoch,
      dismissedTzCycleStart: row['dismissed_tz_cycle_start'] as String?,
      migrationMarkerId: row['migration_marker_id'] as String?,
      updatedAt: (row['updated_at'] as String?) ?? '',
    );
  }

  /// Writes or updates `meta_epoch` (and optionally `migration_marker_id`).
  static void upsertMetaEpoch(
    Database db, {
    required int metaEpoch,
    required String updatedAtUtc,
    String? migrationMarkerId,
  }) {
    if (metaEpoch < 1) {
      throw ArgumentError.value(metaEpoch, 'metaEpoch', 'Must be >= 1.');
    }
    if (migrationMarkerId != null) {
      db.execute(
        'INSERT INTO vault_security_state (id, meta_epoch, migration_marker_id, updated_at) '
        'VALUES (1, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET '
        'meta_epoch = excluded.meta_epoch, '
        'migration_marker_id = excluded.migration_marker_id, '
        'updated_at = excluded.updated_at;',
        <Object?>[metaEpoch, migrationMarkerId, updatedAtUtc],
      );
      return;
    }
    db.execute(
      'INSERT INTO vault_security_state (id, meta_epoch, updated_at) '
      'VALUES (1, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'meta_epoch = excluded.meta_epoch, '
      'updated_at = excluded.updated_at;',
      <Object?>[metaEpoch, updatedAtUtc],
    );
  }

  /// Writes or clears encrypted `dismissed_tz_cycle_start` (ISO date string).
  static void upsertDismissedTzCycleStart(
    Database db, {
    required String? cycleStartIso,
    required String updatedAtUtc,
  }) {
    db.execute(
      'INSERT INTO vault_security_state (id, meta_epoch, dismissed_tz_cycle_start, updated_at) '
      'VALUES (1, 1, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'dismissed_tz_cycle_start = excluded.dismissed_tz_cycle_start, '
      'updated_at = excluded.updated_at;',
      <Object?>[cycleStartIso, updatedAtUtc],
    );
  }
}

/// Forward-only SQLite `PRAGMA user_version` migrator up to v3 (`0->3`, `1->3`, `2->3`).
///
/// Strictly rejects invalid/downgrade versions (`dbVersion < 0 || dbVersion > 3`, `DBM-017`).
abstract final class SchemaV3Migrator {
  static void migrate(Database db) {
    final ResultSet versionRows = db.select('PRAGMA user_version;');
    final int dbVersion = (versionRows.first.values.first as int?) ?? 0;

    if (dbVersion < 0 || dbVersion > SchemaV3.currentSchemaVersion) {
      throw StateError(
        'Database schema version $dbVersion is unsupported '
        '(expected 0..${SchemaV3.currentSchemaVersion}).',
      );
    }
    if (dbVersion == SchemaV3.currentSchemaVersion) {
      db.execute(SchemaV3.ensureSecurityStateRow);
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
        SchemaV2Migrator.applyV1ToV2InTransaction(db);
      }
      if (dbVersion < SchemaV3.currentSchemaVersion) {
        db.execute(SchemaV3.createVaultSecurityStateTable);
        db.execute(SchemaV3.ensureSecurityStateRow);
        db.execute('PRAGMA user_version = ${SchemaV3.currentSchemaVersion};');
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
