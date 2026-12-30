// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'package:periodiq/platform/storage/native_file_wiper.dart';

/// Atomic file write and zero-overwrite deletion primitives for local storage.
///
/// Delegates to [NativeFileWiper] (POSIX `open(O_WRONLY|O_NOFOLLOW|O_CLOEXEC)`
/// / Win32 `CreateFileW(OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT)`) so
/// overwrites always occur in place without `O_APPEND` or `O_TRUNC` (`CRV-007`).
abstract final class SecureFileOps {
  static FileWiper _wiper = const NativeFileWiper();

  /// Active [FileWiper] implementation. Overridable for fault-injection tests.
  static FileWiper get wiper => _wiper;

  /// Overrides the active [FileWiper] for testing.
  static void setWiperForTesting(FileWiper wiper) {
    _wiper = wiper;
  }

  /// Restores the default [NativeFileWiper].
  static void resetWiper() {
    _wiper = const NativeFileWiper();
  }

  /// Atomically writes [bytes] to [targetPath] via a CSPRNG temporary sibling
  /// `<targetPath>.<16-hex>.tmp`, flushing to durable storage before renaming.
  static void writeAtomicBytesSync(String targetPath, List<int> bytes) {
    _wiper.writeAtomicBytesSync(targetPath, bytes);
  }

  /// Overwrites every byte of the file at [path] in place with zeros, flushes,
  /// deletes it, and syncs the parent directory on POSIX. No-op when absent.
  static void zeroOverwriteAndDeleteSync(String path) {
    _wiper.zeroOverwriteAndDeleteSync(path);
  }
}
