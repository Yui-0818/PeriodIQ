// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:typed_data';

import 'package:periodiq/data/db/schema_v2.dart';
import 'package:sqlite3/sqlite3.dart';

/// Exception thrown when an encrypted SQLite database fails integrity checks.
final class DatabaseCorruptionException implements Exception {
  final String message;

  const DatabaseCorruptionException(this.message);

  @override
  String toString() => 'DatabaseCorruptionException: $message';
}

/// Diagnostic probe snapshot from `sqlite3mc` cipher & integrity PRAGMAs.
final class CipherIntegrityProbeResult {
  final String cipher;
  final String sqlite3mcVersion;
  final String quickCheck;
  final String? cipherIntegrityCheckOutput;
  final String? cipherIntegrityCheckError;

  const CipherIntegrityProbeResult({
    required this.cipher,
    required this.sqlite3mcVersion,
    required this.quickCheck,
    this.cipherIntegrityCheckOutput,
    this.cipherIntegrityCheckError,
  });

  @override
  String toString() =>
      'CipherIntegrityProbeResult(cipher: $cipher, '
      'sqlite3mcVersion: $sqlite3mcVersion, quickCheck: $quickCheck, '
      'cipherIntegrityCheckOutput: $cipherIntegrityCheckOutput, '
      'cipherIntegrityCheckError: $cipherIntegrityCheckError)';
}

/// Fail-closed SQLite3 Multiple Ciphers (`sqlite3mc`, SQLCipher v4) handle.
final class EncryptedDatabase {
  final Database rawDb;
  final String dbPath;
  bool _closed = false;

  EncryptedDatabase._(this.rawDb, this.dbPath);

  bool get isClosed => _closed;

  /// Opens [dbPath] encrypted with 32-byte raw [dek] in SQLCipher v4 mode.
  ///
  /// Enforces:
  /// 1. `dek.length == 32`.
  /// 2. Fail-closed cipher gate (`PRAGMA cipher` and `PRAGMA sqlite3mc_version`).
  /// 3. Strict PRAGMA order (`cipher='sqlcipher'`, `legacy=4`, `key="x'<hex>'"`).
  /// 4. `PRAGMA quick_check` single-row `'ok'`.
  /// 5. `WAL`, `foreign_keys = ON`, `busy_timeout = 5000`.
  /// 6. Forward-only [SchemaMigrator.migrate].
  static EncryptedDatabase openEncrypted({
    required String dbPath,
    required Uint8List dek,
  }) {
    if (dek.length != 32) {
      throw ArgumentError.value(
        dek.length,
        'dek',
        'DEK must be exactly 32 bytes.',
      );
    }

    final db = sqlite3.open(dbPath);
    try {
      // Fail-Closed Cipher Gate before writing any byte (PRAGMA cipher does not
      // touch encrypted file pages on existing DBs, whereas SELECT requires key).
      final initialCipher = _readSingleScalarString(db, 'PRAGMA cipher;');
      if (initialCipher == null || initialCipher.isEmpty) {
        throw StateError('sqlite3mc cipher extension not active');
      }

      // Strict PRAGMA order for SQLCipher v4 raw 256-bit key mode.
      final hexDek = _toLowerHex(dek);
      db.execute("PRAGMA cipher = 'sqlcipher';");
      db.execute('PRAGMA legacy = 4;');
      db.execute("PRAGMA key = \"x'$hexDek'\";");

      // Confirm sqlite3mc version & SQLCipher mode once key is applied.
      // Let SqliteException propagate on corrupt/unreadable DB pages.
      final activeCipher = _readSingleScalarString(db, 'PRAGMA cipher;');
      final mcVersionRows = db.select('SELECT sqlite3mc_version();');
      final mcVersion = mcVersionRows.isEmpty
          ? null
          : mcVersionRows.first.values.first?.toString().trim();
      if (activeCipher != 'sqlcipher' ||
          mcVersion == null ||
          mcVersion.isEmpty) {
        throw StateError('sqlite3mc cipher extension not active');
      }

      // Integrity gate: fails on wrong key or corrupted ciphertext/header.
      final quickRows = db.select('PRAGMA quick_check;');
      final quickOk =
          quickRows.length == 1 && quickRows.first.values.first == 'ok';
      if (!quickOk) {
        final detail = quickRows.isEmpty
            ? '<empty>'
            : quickRows.map((Row r) => r.values.first).join('; ');
        throw DatabaseCorruptionException(
          'PRAGMA quick_check failed: $detail',
        );
      }

      db.execute('PRAGMA journal_mode = WAL;');
      db.execute('PRAGMA foreign_keys = ON;');
      db.execute('PRAGMA busy_timeout = 5000;');

      SchemaV2Migrator.migrate(db);
      return EncryptedDatabase._(db, dbPath);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// Opens a legacy plaintext SQLite database read-only (no `PRAGMA key`) for
  /// v3 -> v4 migration inspection.
  static Database openPlaintextReadOnly(String legacyDbPath) {
    return sqlite3.open(legacyDbPath, mode: OpenMode.readOnly);
  }

  /// Probes `PRAGMA cipher`, `PRAGMA sqlite3mc_version`, `PRAGMA quick_check`,
  /// and `PRAGMA cipher_integrity_check` without crashing if unsupported.
  CipherIntegrityProbeResult probeCipherIntegrity() {
    _ensureOpen();
    final cipher = _readSingleScalarString(rawDb, 'PRAGMA cipher;') ?? '';
    final mcVersion =
        _readSingleScalarString(rawDb, 'SELECT sqlite3mc_version();') ?? '';
    final quick = _readSingleScalarString(rawDb, 'PRAGMA quick_check;') ?? '';

    String? integrityOut;
    String? integrityErr;
    try {
      final rows = rawDb.select('PRAGMA cipher_integrity_check;');
      if (rows.isEmpty) {
        integrityOut = '<empty>';
      } else {
        integrityOut = rows
            .map((Row r) => r.values.map((Object? v) => '$v').join(','))
            .join('; ');
      }
    } catch (e) {
      integrityErr = e.toString();
    }

    return CipherIntegrityProbeResult(
      cipher: cipher,
      sqlite3mcVersion: mcVersion,
      quickCheck: quick,
      cipherIntegrityCheckOutput: integrityOut,
      cipherIntegrityCheckError: integrityErr,
    );
  }

  /// Executes [action] inside an immediate write transaction (`BEGIN IMMEDIATE`),
  /// committing on success and rolling back on any thrown error.
  T runInTransaction<T>(T Function(Database db) action) {
    _ensureOpen();
    rawDb.execute('BEGIN IMMEDIATE;');
    try {
      final result = action(rawDb);
      rawDb.execute('COMMIT;');
      return result;
    } catch (_) {
      try {
        rawDb.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    rawDb.close();
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('EncryptedDatabase ($dbPath) is already closed.');
    }
  }

  static String? _readSingleScalarString(Database db, String sql) {
    try {
      final rows = db.select(sql);
      if (rows.isEmpty || rows.first.values.isEmpty) {
        return null;
      }
      final val = rows.first.values.first;
      return val?.toString().trim();
    } catch (_) {
      return null;
    }
  }

  static String _toLowerHex(Uint8List bytes) {
    const hexChars = '0123456789abcdef';
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(hexChars[(b >> 4) & 0x0f]);
      buf.write(hexChars[b & 0x0f]);
    }
    return buf.toString();
  }
}
