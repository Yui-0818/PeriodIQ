// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';
import 'dart:typed_data';

import 'package:periodiq/data/crypto/vault_meta_store.dart';
import 'package:periodiq/data/db/encrypted_database.dart';
import 'package:sqlite3/sqlite3.dart';

/// Result returned by [DbCorruptionQuarantine.openOrRecover].
final class QuarantineOpenResult {
  final EncryptedDatabase database;
  final bool recoveredFromCorruption;
  final List<String> quarantinedFiles;

  QuarantineOpenResult({
    required this.database,
    required this.recoveredFromCorruption,
    List<String> quarantinedFiles = const <String>[],
  }) : quarantinedFiles = List<String>.unmodifiable(quarantinedFiles);
}

/// Corruption quarantine and recovery wrapper around [EncryptedDatabase] (`V4-D09`).
///
/// MUST ONLY be called AFTER the DEK has been legally unwrapped via AEAD
/// verification so a wrong passphrase never triggers database quarantine.
///
/// Narrowly catches ONLY [DatabaseCorruptionException], `SQLITE_CORRUPT (11)`,
/// and `SQLITE_NOTADB (26)` (`DBM-003`). Busy locks, I/O errors, permission
/// failures, and schema-version errors ALWAYS propagate without quarantining.
abstract final class DbCorruptionQuarantine {
  static const int _sqliteCorrupt = 11;
  static const int _sqliteNotADb = 26;

  /// Returns `true` iff [error] represents confirmed SQLite page/header corruption.
  static bool isConfirmedCorruptionError(Object error) {
    if (error is DatabaseCorruptionException) {
      return true;
    }
    if (error is SqliteException) {
      final int primary = error.resultCode & 0xff;
      final int extendedPrimary = error.extendedResultCode & 0xff;
      return primary == _sqliteCorrupt ||
          primary == _sqliteNotADb ||
          extendedPrimary == _sqliteCorrupt ||
          extendedPrimary == _sqliteNotADb;
    }
    return false;
  }

  static Future<QuarantineOpenResult> openOrRecover({
    required String dbPath,
    required Uint8List dek,
    required VaultMetaStore metaStore,
    DateTime Function()? clock,
  }) async {
    try {
      final db = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
      return QuarantineOpenResult(
        database: db,
        recoveredFromCorruption: false,
      );
    } on DatabaseCorruptionException catch (e) {
      return _quarantineAndRebuild(
        dbPath: dbPath,
        dek: dek,
        metaStore: metaStore,
        clock: clock,
        reason: e.message,
      );
    } on SqliteException catch (e) {
      if (!isConfirmedCorruptionError(e)) {
        rethrow;
      }
      return _quarantineAndRebuild(
        dbPath: dbPath,
        dek: dek,
        metaStore: metaStore,
        clock: clock,
        reason: e.message,
      );
    }
  }

  static Future<QuarantineOpenResult> _quarantineAndRebuild({
    required String dbPath,
    required Uint8List dek,
    required VaultMetaStore metaStore,
    DateTime Function()? clock,
    required String reason,
  }) async {
    final now = (clock ?? DateTime.now)().toUtc();
    final stamp = _formatTimestamp(now);
    final candidatePaths = <String>[
      dbPath,
      '$dbPath-wal',
      '$dbPath-shm',
      '$dbPath-journal',
    ];

    final movedPairs = <({String src, String dest})>[];
    final quarantined = <String>[];
    try {
      for (final srcPath in candidatePaths) {
        final srcFile = File(srcPath);
        if (!srcFile.existsSync()) {
          continue;
        }
        final destPath = _nextNonCollidingPath('$srcPath.corrupt-$stamp');
        _moveStrictRenameSync(srcFile, destPath);
        movedPairs.add((src: srcPath, dest: destPath));
        quarantined.add(destPath);
      }
    } catch (_) {
      // Best-effort rollback of partial moves so the vault is not split (`DBM-009`).
      for (final pair in movedPairs.reversed) {
        try {
          final destFile = File(pair.dest);
          if (destFile.existsSync() && !File(pair.src).existsSync()) {
            destFile.renameSync(pair.src);
          }
        } catch (_) {}
      }
      rethrow;
    }

    final EncryptedDatabase freshDb =
        EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
    try {
      final VaultMeta? existingMeta = metaStore.readSync();
      if (existingMeta != null) {
        final String quarantinedNames = quarantined
            .map((String p) => p.split(RegExp(r'[/\\]')).last)
            .join(', ');
        final String rawNotice = quarantinedNames.isEmpty
            ? 'Encrypted database corruption detected ($reason); rebuilt fresh vault.'
            : 'Encrypted database corruption quarantined ($quarantinedNames); rebuilt fresh vault.';
        final String safeNotice = VaultMeta.sanitizeCorruptionNotice(rawNotice);
        final VaultMeta updated =
            existingMeta.copyWith(pendingCorruptionNotice: safeNotice);
        final VaultMeta toWrite =
            existingMeta.schemaVersion == VaultMeta.currentSchemaVersion
                ? await VaultMetaStore.signMetaV2(updated, dek)
                : updated;
        metaStore.writeSync(toWrite);
      }
    } catch (_) {
      freshDb.close();
      rethrow;
    }

    return QuarantineOpenResult(
      database: freshDb,
      recoveredFromCorruption: true,
      quarantinedFiles: quarantined,
    );
  }

  static String _nextNonCollidingPath(String basePath) {
    if (!File(basePath).existsSync()) {
      return basePath;
    }
    var attempt = 1;
    while (attempt <= 10000) {
      final candidate = '$basePath-$attempt';
      if (!File(candidate).existsSync()) {
        return candidate;
      }
      attempt++;
    }
    throw StateError('Exhausted quarantine collision attempts for $basePath');
  }

  /// Atomically renames [srcFile] to [destPath]. Refuses `copySync`+`deleteSync`
  /// fallback when a sharing lock holds the source file open so intact DBs are
  /// never duplicated (`DBM-003`, `DBM-009`).
  static void _moveStrictRenameSync(File srcFile, String destPath) {
    srcFile.renameSync(destPath);
  }

  static String _formatTimestamp(DateTime utc) {
    String two(int n) => n.toString().padLeft(2, '0');
    final y = utc.year.toString().padLeft(4, '0');
    return '$y${two(utc.month)}${two(utc.day)}_'
        '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}';
  }
}
