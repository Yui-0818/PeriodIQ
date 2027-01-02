// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';
import 'dart:typed_data';

import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/domain/repositories/repositories.dart';

typedef AtomicBytesWriter = void Function(String targetPath, List<int> bytes);

/// Encrypted pre-import snapshot store backed by AES-256-GCM (`VaultCryptoIsolate`)
/// with atomic `.tmp` + rename writes and rolling-15 retention (`V4-I05`).
///
/// Zero plaintext is ever written to disk.
final class EncryptedSnapshotStore {
  static const int maxSnapshots = 15;
  static const int maxSnapshotFileBytes = 8 * 1024 * 1024;
  static const String filePrefix = 'pre-import-';
  static const String fileExtension = '.enc';

  static final RegExp _snapshotNameRegex = RegExp(
    r'^pre-import-(\d{8}_\d{6}_\d{3})(?:-(\d+))?\.enc$',
  );

  final String snapshotsDirPath;
  final DateTime Function() _clock;
  final AtomicBytesWriter _writeAtomicBytes;

  EncryptedSnapshotStore({
    required this.snapshotsDirPath,
    DateTime Function()? clock,
    AtomicBytesWriter? writeAtomicBytes,
  })  : _clock = clock ?? DateTime.now,
        _writeAtomicBytes =
            writeAtomicBytes ?? SecureFileOps.writeAtomicBytesSync;

  /// Encrypts [plaintextBytes] under [dek] with canonical `PIQ1 v2` AES-GCM AAD
  /// bound to the final [snapshotId] and writes atomically.
  ///
  /// Does **not** prune older snapshots so callers prune strictly **after**
  /// committing their DB replacement transaction (`BKR-002`, `V4-I05`).
  Future<BackupSnapshotInfo> createSnapshot({
    required Uint8List plaintextBytes,
    required Uint8List dek,
  }) async {
    final dir = Directory(snapshotsDirPath);
    dir.createSync(recursive: true);

    final nowUtc = _clock().toUtc();
    final baseName = '$filePrefix${_formatStamp(nowUtc)}';
    final targetPath = _nextNonCollidingPath(baseName);
    final fileName = _basename(targetPath);
    final aad = VaultCryptoIsolate.buildSnapshotAad(snapshotId: fileName);
    final encrypted = await VaultCryptoIsolate.encryptBytesInIsolate(
      plaintextBytes,
      dek,
      aad: aad,
    );

    try {
      _writeAtomicBytes(targetPath, encrypted);
    } catch (_) {
      SecureFileOps.zeroOverwriteAndDeleteSync('$targetPath.tmp');
      rethrow;
    }

    return BackupSnapshotInfo(
      snapshotId: fileName,
      createdAtUtc: nowUtc.toIso8601String(),
      sizeBytes: encrypted.length,
    );
  }

  /// Reads and decrypts the snapshot identified by [snapshotId] using [dek].
  ///
  /// `PIQ1 v2` blobs strictly verify AES-GCM AAD bound to [snapshotId];
  /// legacy v4.1.0 `PIQ1 v1` blobs fall back transparently without AAD.
  Future<Uint8List> readSnapshot({
    required String snapshotId,
    required Uint8List dek,
  }) async {
    final resolved = _resolveSnapshotPath(snapshotId);
    if (FileSystemEntity.isLinkSync(resolved.path)) {
      throw FileSystemException(
        'Refusing to read symlink snapshot.',
        resolved.path,
      );
    }
    final file = File(resolved.path);
    if (!file.existsSync()) {
      throw FileSystemException('Snapshot not found.', resolved.path);
    }
    final int sizeBytes = file.lengthSync();
    if (sizeBytes > maxSnapshotFileBytes) {
      throw FileSystemException(
        'Snapshot file exceeds maximum size limit ($maxSnapshotFileBytes bytes).',
        resolved.path,
      );
    }
    final blob = file.readAsBytesSync();
    final version = VaultCryptoIsolate.peekBlobVersion(blob);
    final aad = version == VaultCryptoIsolate.blobVersionV2
        ? VaultCryptoIsolate.buildSnapshotAad(snapshotId: resolved.fileName)
        : null;
    return VaultCryptoIsolate.decryptBytesInIsolate(blob, dek, aad: aad);
  }

  /// Zero-overwrites and deletes the snapshot identified by [snapshotId].
  Future<void> deleteSnapshot(String snapshotId) async {
    final resolved = _resolveSnapshotPath(snapshotId);
    if (FileSystemEntity.isLinkSync(resolved.path)) {
      throw FileSystemException(
        'Refusing to delete symlink snapshot.',
        resolved.path,
      );
    }
    SecureFileOps.zeroOverwriteAndDeleteSync(resolved.path);
    SecureFileOps.zeroOverwriteAndDeleteSync('${resolved.path}.tmp');
  }

  /// Lists all valid `.enc` snapshots in [snapshotsDirPath] ordered newest-first.
  Future<List<BackupSnapshotInfo>> listSnapshots() async {
    final entries = _scanEntriesAscSync();
    return entries.reversed
        .map(
          (_SnapshotEntry e) => BackupSnapshotInfo(
            snapshotId: e.fileName,
            createdAtUtc: e.createdAtUtc,
            sizeBytes: e.sizeBytes,
          ),
        )
        .toList(growable: false);
  }

  /// Prunes oldest snapshots beyond [maxSnapshots] (15) while explicitly
  /// exempting [protectSnapshotId] so backward clock skew never self-prunes
  /// a newly created snapshot (`BKR-002`, `V4-I05`).
  int pruneBeyondLimitSync({String? protectSnapshotId}) {
    final protectedName = protectSnapshotId == null
        ? null
        : (protectSnapshotId.endsWith(fileExtension)
            ? _basename(protectSnapshotId)
            : '${_basename(protectSnapshotId)}$fileExtension');
    final entries = _scanEntriesAscSync();
    if (entries.length <= maxSnapshots) {
      return 0;
    }
    var excess = entries.length - maxSnapshots;
    var pruned = 0;
    for (final entry in entries) {
      if (excess <= 0) {
        break;
      }
      if (protectedName != null && entry.fileName == protectedName) {
        continue;
      }
      try {
        SecureFileOps.zeroOverwriteAndDeleteSync(entry.file.path);
        excess--;
        pruned++;
      } catch (_) {
        // Best-effort pruning of stale backups should not abort a valid commit.
      }
    }
    return pruned;
  }

  List<_SnapshotEntry> _scanEntriesAscSync() {
    final dir = Directory(snapshotsDirPath);
    if (!dir.existsSync()) {
      return const <_SnapshotEntry>[];
    }

    final entries = <_SnapshotEntry>[];
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File || FileSystemEntity.isLinkSync(entity.path)) {
        continue;
      }
      final name = _basename(entity.path);
      if (!_snapshotNameRegex.hasMatch(name)) {
        continue;
      }
      final stat = entity.statSync();
      if (stat.type != FileSystemEntityType.file) {
        continue;
      }
      final parsed = _SnapshotEntry.tryFromFile(
        file: entity,
        fileName: name,
        sizeBytes: stat.size,
        modifiedUtc: stat.modified.toUtc(),
      );
      if (parsed != null) {
        entries.add(parsed);
      }
    }

    entries.sort((_SnapshotEntry a, _SnapshotEntry b) {
      final stampCmp = a.sortStamp.compareTo(b.sortStamp);
      if (stampCmp != 0) {
        return stampCmp;
      }
      final seqCmp = a.collisionSeq.compareTo(b.collisionSeq);
      if (seqCmp != 0) {
        return seqCmp;
      }
      return a.fileName.compareTo(b.fileName);
    });
    return entries;
  }

  String _nextNonCollidingPath(String baseName) {
    final firstPath = _joinPath(snapshotsDirPath, '$baseName$fileExtension');
    if (!File(firstPath).existsSync() && !File('$firstPath.tmp').existsSync()) {
      return firstPath;
    }
    var seq = 1;
    while (true) {
      final candidate =
          _joinPath(snapshotsDirPath, '$baseName-$seq$fileExtension');
      if (!File(candidate).existsSync() &&
          !File('$candidate.tmp').existsSync()) {
        return candidate;
      }
      seq++;
    }
  }

  ({String fileName, String path}) _resolveSnapshotPath(String snapshotId) {
    if (snapshotId.isEmpty ||
        snapshotId.contains('\x00') ||
        snapshotId.contains(':') ||
        snapshotId.contains('/') ||
        snapshotId.contains('\\') ||
        snapshotId.contains('..')) {
      throw ArgumentError.value(
        snapshotId,
        'snapshotId',
        'Invalid snapshot identifier.',
      );
    }
    final normalized = snapshotId.endsWith(fileExtension)
        ? snapshotId
        : '$snapshotId$fileExtension';
    if (!_snapshotNameRegex.hasMatch(normalized)) {
      throw ArgumentError.value(
        snapshotId,
        'snapshotId',
        'Snapshot identifier does not match canonical format.',
      );
    }
    return (
      fileName: normalized,
      path: _joinPath(snapshotsDirPath, normalized),
    );
  }

  static String _formatStamp(DateTime utc) {
    final y = utc.year.toString().padLeft(4, '0');
    final m = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    final hh = utc.hour.toString().padLeft(2, '0');
    final mm = utc.minute.toString().padLeft(2, '0');
    final ss = utc.second.toString().padLeft(2, '0');
    final ms = utc.millisecond.toString().padLeft(3, '0');
    return '$y$m${d}_$hh$mm${ss}_$ms';
  }

  static String _joinPath(String dir, String name) {
    final trimmed = dir.replaceAll(RegExp(r'[/\\]+$'), '');
    return '$trimmed${Platform.pathSeparator}$name';
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx == -1 ? normalized : normalized.substring(idx + 1);
  }
}

final class _SnapshotEntry {
  final File file;
  final String fileName;
  final String sortStamp;
  final int collisionSeq;
  final String createdAtUtc;
  final int sizeBytes;

  const _SnapshotEntry({
    required this.file,
    required this.fileName,
    required this.sortStamp,
    required this.collisionSeq,
    required this.createdAtUtc,
    required this.sizeBytes,
  });

  static _SnapshotEntry? tryFromFile({
    required File file,
    required String fileName,
    required int sizeBytes,
    required DateTime modifiedUtc,
  }) {
    final match = EncryptedSnapshotStore._snapshotNameRegex.firstMatch(fileName);
    if (match == null) {
      return null;
    }
    final stamp = match.group(1)!;
    final seqStr = match.group(2);
    final int seq;
    if (seqStr == null) {
      seq = 0;
    } else {
      final parsedSeq = int.tryParse(seqStr);
      if (parsedSeq == null || parsedSeq < 0) {
        return null;
      }
      seq = parsedSeq;
    }
    final parsedUtc = _parseStampUtc(stamp);
    if (parsedUtc == null) {
      return null;
    }
    return _SnapshotEntry(
      file: file,
      fileName: fileName,
      sortStamp: stamp,
      collisionSeq: seq,
      createdAtUtc: parsedUtc.toIso8601String(),
      sizeBytes: sizeBytes,
    );
  }

  static DateTime? _parseStampUtc(String stamp) {
    // yyyyMMdd_HHmmss_SSS (len 19)
    if (stamp.length != 19) {
      return null;
    }
    final year = int.tryParse(stamp.substring(0, 4));
    final month = int.tryParse(stamp.substring(4, 6));
    final day = int.tryParse(stamp.substring(6, 8));
    final hour = int.tryParse(stamp.substring(9, 11));
    final minute = int.tryParse(stamp.substring(11, 13));
    final second = int.tryParse(stamp.substring(13, 15));
    final milli = int.tryParse(stamp.substring(16, 19));
    if (year == null ||
        month == null ||
        day == null ||
        hour == null ||
        minute == null ||
        second == null ||
        milli == null) {
      return null;
    }
    final parsed = DateTime.utc(year, month, day, hour, minute, second, milli);
    // Reject silent calendar rollover (e.g. Feb 30 -> Mar 2) (BKR-016).
    if (parsed.year != year ||
        parsed.month != month ||
        parsed.day != day ||
        parsed.hour != hour ||
        parsed.minute != minute ||
        parsed.second != second ||
        parsed.millisecond != milli) {
      return null;
    }
    return parsed;
  }
}
