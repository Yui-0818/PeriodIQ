// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';
import 'dart:typed_data';

/// Atomic file write and zero-overwrite deletion primitives for local storage.
abstract final class SecureFileOps {
  static const int _wipeChunkSize = 64 * 1024;

  /// Atomically writes [bytes] to [targetPath] via `<targetPath>.tmp`,
  /// flushing to OS buffers before renaming into place.
  static void writeAtomicBytesSync(String targetPath, List<int> bytes) {
    final target = File(targetPath);
    target.parent.createSync(recursive: true);

    final tmpPath = '$targetPath.tmp';
    final tmpFile = File(tmpPath);
    final raf = tmpFile.openSync(mode: FileMode.write);
    try {
      raf.writeFromSync(bytes);
      raf.flushSync();
    } finally {
      raf.closeSync();
    }
    tmpFile.renameSync(targetPath);
  }

  /// Overwrites every byte of the file at [path] with zeros, flushes, and
  /// deletes it. No-op when the file does not exist.
  static void zeroOverwriteAndDeleteSync(String path) {
    final file = File(path);
    if (!file.existsSync()) {
      return;
    }
    final length = file.lengthSync();
    if (length > 0) {
      final zeroChunk = Uint8List(
        length < _wipeChunkSize ? length : _wipeChunkSize,
      );
      final raf = file.openSync(mode: FileMode.writeOnlyAppend);
      try {
        raf.setPositionSync(0);
        var remaining = length;
        while (remaining > 0) {
          final writeLen =
              remaining < zeroChunk.length ? remaining : zeroChunk.length;
          raf.writeFromSync(zeroChunk, 0, writeLen);
          remaining -= writeLen;
        }
        raf.flushSync();
      } finally {
        raf.closeSync();
      }
    }
    file.deleteSync();
  }
}
