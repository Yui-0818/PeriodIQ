// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:typed_data';

import 'package:periodiq/data/db/schema_v3.dart';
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
  /// 2. Immediate `PRAGMA busy_timeout = 5000` before touching encrypted pages
  ///    so concurrent locks wait instead of falsely triggering quarantine (`DBM-003`).
  /// 3. Fail-closed cipher gate (`PRAGMA cipher`, `PRAGMA sqlite3mc_version`,
  ///    `PRAGMA legacy == 4`, `PRAGMA secure_delete == 1`).
  /// 4. `PRAGMA temp_store = MEMORY` asserted `== 2` (`DBM-008`).
  /// 5. `PRAGMA quick_check` single-row `'ok'`.
  /// 6. `WAL`, `foreign_keys = ON`.
  /// 7. Forward-only [SchemaV3Migrator.migrate] (rejecting `< 0 || > 3`, `DBM-017`).
  ///
  /// Residual runtime note (`DBM-016`): Dart `String` values passed to
  /// `PRAGMA key` are immutable on the Dart heap and cannot be zeroed in place.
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
    final Uint8List hexBytes = Uint8List(dek.length * 2);
    try {
      // Must be the very first PRAGMA so busy/locked handles wait up to 5s
      // before any page read, quick_check, journal_mode, or DDL (`DBM-003`).
      db.execute('PRAGMA busy_timeout = 5000;');

      // Fail-Closed Cipher Gate before writing any byte (PRAGMA cipher does not
      // touch encrypted file pages on existing DBs, whereas SELECT requires key).
      final initialCipher = _readSingleScalarString(db, 'PRAGMA cipher;');
      if (initialCipher == null || initialCipher.isEmpty) {
        throw StateError('sqlite3mc cipher extension not active');
      }

      // Strict PRAGMA order for SQLCipher v4 raw 256-bit key mode.
      _writeLowerHexBytes(dek, hexBytes);
      final hexDek = String.fromCharCodes(hexBytes);
      hexBytes.fillRange(0, hexBytes.length, 0);

      db.execute("PRAGMA cipher = 'sqlcipher';");
      db.execute('PRAGMA legacy = 4;');
      db.execute("PRAGMA key = \"x'$hexDek'\";");

      // Keep temporary sort/index/view tables strictly in RAM (`DBM-008`).
      db.execute('PRAGMA temp_store = MEMORY;');

      // Confirm sqlite3mc version & SQLCipher v4 mode once key is applied.
      // Let SqliteException propagate on corrupt/unreadable/busy DB pages.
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

      final int? legacyMode = _readSingleScalarInt(db, 'PRAGMA legacy;');
      if (legacyMode != 4) {
        throw StateError(
          'Expected SQLCipher legacy mode 4, got $legacyMode.',
        );
      }

      final int? tempStoreMode = _readSingleScalarInt(db, 'PRAGMA temp_store;');
      if (tempStoreMode != 2) {
        throw StateError(
          'Expected PRAGMA temp_store = MEMORY (2), got $tempStoreMode.',
        );
      }

      int? secureDelete = _readSingleScalarInt(db, 'PRAGMA secure_delete;');
      if (secureDelete == 0) {
        db.execute('PRAGMA secure_delete = 1;');
        secureDelete = _readSingleScalarInt(db, 'PRAGMA secure_delete;');
      }
      if (secureDelete != 1) {
        throw StateError(
          'Expected PRAGMA secure_delete = 1, got $secureDelete.',
        );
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

      SchemaV3Migrator.migrate(db);
      return EncryptedDatabase._(db, dbPath);
    } catch (_) {
      hexBytes.fillRange(0, hexBytes.length, 0);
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
    try {
      rawDb.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    } catch (_) {
      // Best-effort WAL truncation on close (`DBM-016`).
    }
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

  static int? _readSingleScalarInt(Database db, String sql) {
    try {
      final rows = db.select(sql);
      if (rows.isEmpty || rows.first.values.isEmpty) {
        return null;
      }
      final Object? val = rows.first.values.first;
      if (val is int) {
        return val;
      }
      if (val is num) {
        return val.toInt();
      }
      return int.tryParse(val?.toString().trim() ?? '');
    } catch (_) {
      return null;
    }
  }

  static void _writeLowerHexBytes(Uint8List bytes, Uint8List out) {
    const List<int> hexCodes = <int>[
      0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37,
      0x38, 0x39, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66,
    ];
    for (int i = 0; i < bytes.length; i++) {
      final int b = bytes[i];
      out[i * 2] = hexCodes[(b >> 4) & 0x0f];
      out[i * 2 + 1] = hexCodes[b & 0x0f];
    }
  }
}
