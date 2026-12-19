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
abstract final class DbCorruptionQuarantine {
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
    } on SqliteException catch (e) {
      return _quarantineAndRebuild(
        dbPath: dbPath,
        dek: dek,
        metaStore: metaStore,
        clock: clock,
        reason: e.message,
      );
    } on DatabaseCorruptionException catch (e) {
      return _quarantineAndRebuild(
        dbPath: dbPath,
        dek: dek,
        metaStore: metaStore,
        clock: clock,
        reason: e.message,
      );
    }
  }

  static QuarantineOpenResult _quarantineAndRebuild({
    required String dbPath,
    required Uint8List dek,
    required VaultMetaStore metaStore,
    DateTime Function()? clock,
    required String reason,
  }) {
    final now = (clock ?? DateTime.now)().toUtc();
    final stamp = _formatTimestamp(now);
    final candidatePaths = <String>[
      dbPath,
      '$dbPath-wal',
      '$dbPath-shm',
    ];

    final quarantined = <String>[];
    for (final srcPath in candidatePaths) {
      final srcFile = File(srcPath);
      if (!srcFile.existsSync()) {
        continue;
      }
      final destPath = _nextNonCollidingPath('$srcPath.corrupt-$stamp');
      _movePreservingBackupSync(srcFile, destPath);
      quarantined.add(destPath);
    }

    final freshDb = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
    final existingMeta = metaStore.readSync();
    if (existingMeta != null) {
      final quarantinedNames = quarantined
          .map((String p) => p.split(RegExp(r'[/\\]')).last)
          .join(', ');
      final notice = quarantinedNames.isEmpty
          ? 'Encrypted database corruption detected ($reason); rebuilt fresh vault.'
          : 'Encrypted database corruption quarantined ($quarantinedNames); rebuilt fresh vault.';
      metaStore.writeSync(
        existingMeta.copyWith(pendingCorruptionNotice: notice),
      );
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
    while (true) {
      final candidate = '$basePath-$attempt';
      if (!File(candidate).existsSync()) {
        return candidate;
      }
      attempt++;
    }
  }

  /// Renames [srcFile] to [destPath], falling back to copy + verify + delete
  /// if rename fails. Never deletes [srcFile] unless backup exists at [destPath].
  static void _movePreservingBackupSync(File srcFile, String destPath) {
    try {
      srcFile.renameSync(destPath);
      return;
    } on FileSystemException {
      final expectedLen = srcFile.lengthSync();
      srcFile.copySync(destPath);
      final destFile = File(destPath);
      if (!destFile.existsSync() || destFile.lengthSync() != expectedLen) {
        throw StateError(
          'Failed to preserve quarantined backup copy at $destPath',
        );
      }
      srcFile.deleteSync();
    }
  }

  static String _formatTimestamp(DateTime utc) {
    String two(int n) => n.toString().padLeft(2, '0');
    final y = utc.year.toString().padLeft(4, '0');
    return '$y${two(utc.month)}${two(utc.day)}_'
        '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}';
  }
}
