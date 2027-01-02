// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Synchronous atomic-write and in-place zero-overwrite file wiper contract.
///
/// Injectable so tests can exercise fault paths without touching real disk
/// syscalls (`CRV-007`).
abstract interface class FileWiper {
  /// Atomically persists [bytes] to [targetPath] using an exclusively created
  /// CSPRNG temporary sibling (`<targetPath>.<16-hex>.tmp`), refusing symlinks
  /// and reparse points.
  void writeAtomicBytesSync(String targetPath, List<int> bytes);

  /// Overwrites every existing byte of [path] in place with `0x00` (never
  /// `O_APPEND` or `O_TRUNC`), flushes to durable storage, unlinks [path], and
  /// syncs the parent directory on POSIX. No-op when [path] does not exist.
  /// Refuses symbolic links, reparse points, and directories.
  void zeroOverwriteAndDeleteSync(String path);
}

/// Zero-extra-binary synchronous `dart:ffi` implementation of [FileWiper]
/// supporting Android/Linux/macOS POSIX syscalls and Win32 `kernel32.dll`.
///
/// Note on flash storage: in-place zero-overwrite eliminates logical file
/// contents and shared hard-link blocks; modern SSD/UFS/eMMC FTL wear-leveling
/// may retain retired physical pages until controller garbage collection.
final class NativeFileWiper implements FileWiper {
  static const int _wipeChunkSize = 64 * 1024;
  static const int _maxTempRetries = 5;

  const NativeFileWiper();

  /// Generates a 16-character lowercase CSPRNG hexadecimal suffix.
  static String generateTempSuffix() {
    final Random rng = Random.secure();
    final Uint8List bytes = Uint8List(8);
    for (int i = 0; i < bytes.length; i++) {
      bytes[i] = rng.nextInt(256);
    }
    const String hex = '0123456789abcdef';
    final StringBuffer sb = StringBuffer();
    for (final int b in bytes) {
      sb.write(hex[(b >> 4) & 0x0f]);
      sb.write(hex[b & 0x0f]);
    }
    return sb.toString();
  }

  @override
  void writeAtomicBytesSync(String targetPath, List<int> bytes) {
    if (Platform.isWindows) {
      _WindowsFileWiper.writeAtomicBytesSync(targetPath, bytes);
      return;
    }
    if (Platform.isAndroid || Platform.isLinux || Platform.isMacOS) {
      _PosixFileWiper.writeAtomicBytesSync(targetPath, bytes);
      return;
    }
    throw UnsupportedError(
      'NativeFileWiper is not supported on ${Platform.operatingSystem}.',
    );
  }

  @override
  void zeroOverwriteAndDeleteSync(String path) {
    if (Platform.isWindows) {
      _WindowsFileWiper.zeroOverwriteAndDeleteSync(path);
      return;
    }
    if (Platform.isAndroid || Platform.isLinux || Platform.isMacOS) {
      _PosixFileWiper.zeroOverwriteAndDeleteSync(path);
      return;
    }
    throw UnsupportedError(
      'NativeFileWiper is not supported on ${Platform.operatingSystem}.',
    );
  }
}

// ---------------------------------------------------------------------------
// POSIX implementation (Android / Linux / macOS) via DynamicLibrary.process()
// ---------------------------------------------------------------------------

typedef _PosixOpenNative = Int32 Function(
  Pointer<Utf8> path,
  Int32 flags,
  VarArgs<(Uint32,)>,
);
typedef _PosixOpenDart = int Function(
  Pointer<Utf8> path,
  int flags,
  int mode,
);

typedef _PosixWriteNative = IntPtr Function(
  Int32 fd,
  Pointer<Uint8> buf,
  IntPtr count,
);
typedef _PosixWriteDart = int Function(
  int fd,
  Pointer<Uint8> buf,
  int count,
);

typedef _PosixLseekNative = Int64 Function(
  Int32 fd,
  Int64 offset,
  Int32 whence,
);
typedef _PosixLseek32Native = Int32 Function(
  Int32 fd,
  Int32 offset,
  Int32 whence,
);
typedef _PosixLseek32Dart = int Function(
  int fd,
  int offset,
  int whence,
);
typedef _PosixLseekDart = int Function(
  int fd,
  int offset,
  int whence,
);

typedef _PosixFsyncNative = Int32 Function(Int32 fd);
typedef _PosixFsyncDart = int Function(int fd);

typedef _PosixCloseNative = Int32 Function(Int32 fd);
typedef _PosixCloseDart = int Function(int fd);

typedef _PosixUnlinkNative = Int32 Function(Pointer<Utf8> path);
typedef _PosixUnlinkDart = int Function(Pointer<Utf8> path);

typedef _PosixRenameNative = Int32 Function(
  Pointer<Utf8> oldPath,
  Pointer<Utf8> newPath,
);
typedef _PosixRenameDart = int Function(
  Pointer<Utf8> oldPath,
  Pointer<Utf8> newPath,
);

typedef _ErrnoLocationNative = Pointer<Int32> Function();
typedef _ErrnoLocationDart = Pointer<Int32> Function();

abstract final class _PosixFileWiper {
  static const int _oRdonly = 0;
  static const int _oWronly = 1;
  static const int _seekSet = 0;
  static const int _seekEnd = 2;
  static const int _mode0600 = 0x180; // 0600 octal

  static const int _enoent = 2;
  static const int _eintr = 4;
  static const int _eexist = 17;

  static final DynamicLibrary _libc = DynamicLibrary.process();
  static final _PosixOpenDart _open = _libc
      .lookupFunction<_PosixOpenNative, _PosixOpenDart>('open', isLeaf: true);
  static final _PosixWriteDart _write = _libc
      .lookupFunction<_PosixWriteNative, _PosixWriteDart>('write', isLeaf: true);
  static final _PosixLseekDart _lseek = _resolveLseek();
  static final _PosixFsyncDart _fsync = _libc
      .lookupFunction<_PosixFsyncNative, _PosixFsyncDart>('fsync', isLeaf: true);
  static final _PosixCloseDart _close = _libc
      .lookupFunction<_PosixCloseNative, _PosixCloseDart>('close', isLeaf: true);
  static final _PosixUnlinkDart _unlink = _libc
      .lookupFunction<_PosixUnlinkNative, _PosixUnlinkDart>(
    'unlink',
    isLeaf: true,
  );
  static final _PosixRenameDart _rename = _libc
      .lookupFunction<_PosixRenameNative, _PosixRenameDart>(
    'rename',
    isLeaf: true,
  );
  static final _ErrnoLocationDart _errnoPtr = _resolveErrnoLocation();

  static _PosixLseekDart _resolveLseek() {
    final Abi abi = Abi.current();
    final bool is32BitPosix = abi == Abi.androidArm ||
        abi == Abi.androidIA32 ||
        abi == Abi.linuxArm ||
        abi == Abi.linuxIA32;
    if ((is32BitPosix || Platform.isAndroid || Platform.isLinux) &&
        _libc.providesSymbol('lseek64')) {
      return _libc.lookupFunction<_PosixLseekNative, _PosixLseekDart>(
        'lseek64',
        isLeaf: true,
      );
    }
    if (is32BitPosix) {
      final _PosixLseek32Dart lseek32 = _libc.lookupFunction<
          _PosixLseek32Native, _PosixLseek32Dart>('lseek', isLeaf: true);
      return (int fd, int offset, int whence) => lseek32(fd, offset, whence);
    }
    return _libc.lookupFunction<_PosixLseekNative, _PosixLseekDart>(
      'lseek',
      isLeaf: true,
    );
  }

  static _ErrnoLocationDart _resolveErrnoLocation() {
    for (final String sym in const <String>[
      '__errno_location', // glibc / musl Linux
      '__errno', // Android bionic
      '__error', // Darwin macOS
    ]) {
      if (_libc.providesSymbol(sym)) {
        return _libc.lookupFunction<_ErrnoLocationNative, _ErrnoLocationDart>(
          sym,
          isLeaf: true,
        );
      }
    }
    throw UnsupportedError('Unable to locate POSIX errno accessor symbol.');
  }

  static int _errno() => _errnoPtr().value;

  static int _oCreat() => Platform.isMacOS ? 0x0200 : 0x0040;
  static int _oExcl() => Platform.isMacOS ? 0x0800 : 0x0080;
  static int _oCloexec() => Platform.isMacOS ? 0x01000000 : 0x00080000;

  static int _oNofollow() {
    final Abi abi = Abi.current();
    return switch (abi) {
      Abi.androidArm ||
      Abi.androidArm64 ||
      Abi.linuxArm ||
      Abi.linuxArm64 =>
        0x8000,
      Abi.macosArm64 || Abi.macosX64 => 0x0100,
      _ => 0x20000, // x64 / ia32 / riscv64 Linux & Android
    };
  }

  static int _oDirectory() {
    final Abi abi = Abi.current();
    return switch (abi) {
      Abi.androidArm ||
      Abi.androidArm64 ||
      Abi.linuxArm ||
      Abi.linuxArm64 =>
        0x4000,
      Abi.macosArm64 || Abi.macosX64 => 0x100000,
      _ => 0x10000, // x64 / ia32 / riscv64 Linux & Android
    };
  }

  static int _eloop() => Platform.isMacOS ? 62 : 40;

  static void writeAtomicBytesSync(String targetPath, List<int> bytes) {
    if (FileSystemEntity.isLinkSync(targetPath)) {
      throw FileSystemException(
        'Refusing to atomically overwrite symbolic link.',
        targetPath,
      );
    }
    final File target = File(targetPath);
    target.parent.createSync(recursive: true);

    String? tmpPath;
    int fd = -1;
    final int createFlags =
        _oWronly | _oCreat() | _oExcl() | _oNofollow() | _oCloexec();

    try {
      for (int attempt = 0; attempt < NativeFileWiper._maxTempRetries; attempt++) {
        final String candidate =
            '$targetPath.${NativeFileWiper.generateTempSuffix()}.tmp';
        final Pointer<Utf8> cCandidate = candidate.toNativeUtf8();
        try {
          fd = _open(cCandidate, createFlags, _mode0600);
        } finally {
          calloc.free(cCandidate);
        }
        if (fd >= 0) {
          tmpPath = candidate;
          break;
        }
        final int err = _errno();
        if (err == _eexist) {
          continue;
        }
        throw FileSystemException(
          'POSIX open(O_CREAT|O_EXCL|O_NOFOLLOW) failed (errno=$err).',
          candidate,
          OSError('open failed', err),
        );
      }

      if (fd < 0 || tmpPath == null) {
        throw FileSystemException(
          'Exhausted CSPRNG temporary filename retries.',
          targetPath,
        );
      }

      if (bytes.isNotEmpty) {
        _writeAllBytes(fd, bytes, tmpPath);
      }

      if (_fsync(fd) != 0) {
        final int err = _errno();
        throw FileSystemException(
          'POSIX fsync failed on temp file (errno=$err).',
          tmpPath,
          OSError('fsync failed', err),
        );
      }

      final int closedFd = fd;
      fd = -1;
      if (_close(closedFd) != 0) {
        final int err = _errno();
        throw FileSystemException(
          'POSIX close failed on temp file (errno=$err).',
          tmpPath,
          OSError('close failed', err),
        );
      }

      final Pointer<Utf8> cTmp = tmpPath.toNativeUtf8();
      final Pointer<Utf8> cTarget = targetPath.toNativeUtf8();
      int rc;
      int renameErr = 0;
      try {
        rc = _rename(cTmp, cTarget);
        if (rc != 0) {
          renameErr = _errno();
        }
      } finally {
        calloc.free(cTmp);
        calloc.free(cTarget);
      }
      if (rc != 0) {
        throw FileSystemException(
          'POSIX rename failed (errno=$renameErr).',
          targetPath,
          OSError('rename failed', renameErr),
        );
      }
      tmpPath = null; // Moved into place; do not unlink.

      _fsyncParentDirBestEffort(target.parent.path);
    } finally {
      if (fd >= 0) {
        _close(fd);
      }
      if (tmpPath != null) {
        _unlinkBestEffort(tmpPath);
      }
    }
  }

  static void zeroOverwriteAndDeleteSync(String path) {
    final FileSystemEntityType type =
        FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      return;
    }
    if (type == FileSystemEntityType.link) {
      throw FileSystemException('Refusing to wipe symbolic link.', path);
    }
    if (type == FileSystemEntityType.directory) {
      throw FileSystemException('Refusing to wipe directory.', path);
    }

    final int openFlags = _oWronly | _oNofollow() | _oCloexec();
    final Pointer<Utf8> cPath = path.toNativeUtf8();
    int fd;
    int openErr = 0;
    try {
      fd = _open(cPath, openFlags, 0);
      if (fd < 0) {
        openErr = _errno();
      }
    } finally {
      calloc.free(cPath);
    }

    if (fd < 0) {
      if (openErr == _enoent) {
        return;
      }
      if (openErr == _eloop()) {
        throw FileSystemException(
          'Refusing to wipe symbolic link (ELOOP).',
          path,
          OSError('ELOOP', openErr),
        );
      }
      throw FileSystemException(
        'POSIX open(O_WRONLY|O_NOFOLLOW) failed for wipe (errno=$openErr).',
        path,
        OSError('open failed', openErr),
      );
    }

    try {
      final int length = _lseek(fd, 0, _seekEnd);
      if (length < 0) {
        final int err = _errno();
        throw FileSystemException(
          'POSIX lseek(SEEK_END) failed (errno=$err).',
          path,
          OSError('lseek failed', err),
        );
      }
      if (length > 0) {
        final int rewind = _lseek(fd, 0, _seekSet);
        if (rewind != 0) {
          final int err = _errno();
          throw FileSystemException(
            'POSIX lseek(SEEK_SET) failed (errno=$err).',
            path,
            OSError('lseek failed', err),
          );
        }

        final int chunkSize = length < NativeFileWiper._wipeChunkSize
            ? length
            : NativeFileWiper._wipeChunkSize;
        final Pointer<Uint8> zeros = calloc<Uint8>(chunkSize);
        try {
          int remaining = length;
          while (remaining > 0) {
            final int toWrite = remaining < chunkSize ? remaining : chunkSize;
            _writeNativeLoop(fd, zeros, toWrite, path);
            remaining -= toWrite;
          }
        } finally {
          calloc.free(zeros);
        }

        if (_fsync(fd) != 0) {
          final int err = _errno();
          throw FileSystemException(
            'POSIX fsync failed during zero-overwrite (errno=$err).',
            path,
            OSError('fsync failed', err),
          );
        }
      }
    } finally {
      _close(fd);
    }

    final Pointer<Utf8> cUnlink = path.toNativeUtf8();
    int unlinkRc;
    int unlinkErr = 0;
    try {
      unlinkRc = _unlink(cUnlink);
      if (unlinkRc != 0) {
        unlinkErr = _errno();
      }
    } finally {
      calloc.free(cUnlink);
    }
    if (unlinkRc != 0 && unlinkErr != _enoent) {
      throw FileSystemException(
        'POSIX unlink failed (errno=$unlinkErr).',
        path,
        OSError('unlink failed', unlinkErr),
      );
    }

    _fsyncParentDirBestEffort(File(path).parent.path);
  }

  static void _writeAllBytes(int fd, List<int> bytes, String path) {
    final int chunkLen = bytes.length < NativeFileWiper._wipeChunkSize
        ? bytes.length
        : NativeFileWiper._wipeChunkSize;
    final Pointer<Uint8> buf = calloc<Uint8>(chunkLen);
    try {
      final Uint8List view = buf.asTypedList(chunkLen);
      int offset = 0;
      while (offset < bytes.length) {
        final int take = (bytes.length - offset) < chunkLen
            ? (bytes.length - offset)
            : chunkLen;
        if (bytes is Uint8List) {
          view.setRange(0, take, bytes, offset);
        } else {
          for (int i = 0; i < take; i++) {
            view[i] = bytes[offset + i];
          }
        }
        _writeNativeLoop(fd, buf, take, path);
        offset += take;
      }
      view.fillRange(0, chunkLen, 0);
    } finally {
      calloc.free(buf);
    }
  }

  static void _writeNativeLoop(
    int fd,
    Pointer<Uint8> ptr,
    int count,
    String path,
  ) {
    int written = 0;
    while (written < count) {
      final int n = _write(fd, ptr + written, count - written);
      if (n > 0) {
        written += n;
        continue;
      }
      final int err = _errno();
      if (n < 0 && err == _eintr) {
        continue;
      }
      throw FileSystemException(
        'POSIX write failed (errno=$err).',
        path,
        OSError('write failed', err),
      );
    }
  }

  static void _unlinkBestEffort(String path) {
    final Pointer<Utf8> cPath = path.toNativeUtf8();
    try {
      _unlink(cPath);
    } finally {
      calloc.free(cPath);
    }
  }

  static void _fsyncParentDirBestEffort(String dirPath) {
    if (dirPath.isEmpty) {
      return;
    }
    final Pointer<Utf8> cDir = dirPath.toNativeUtf8();
    int dirFd = -1;
    try {
      dirFd = _open(cDir, _oRdonly | _oDirectory() | _oCloexec(), 0);
      if (dirFd >= 0) {
        _fsync(dirFd);
      }
    } finally {
      if (dirFd >= 0) {
        _close(dirFd);
      }
      calloc.free(cDir);
    }
  }
}

// ---------------------------------------------------------------------------
// Windows implementation via kernel32.dll (in KnownDLLs)
// ---------------------------------------------------------------------------

typedef _GetFileAttributesWNative = Uint32 Function(Pointer<Utf16> lpFileName);
typedef _GetFileAttributesWDart = int Function(Pointer<Utf16> lpFileName);

typedef _SetFileAttributesWNative = Int32 Function(
  Pointer<Utf16> lpFileName,
  Uint32 dwFileAttributes,
);
typedef _SetFileAttributesWDart = int Function(
  Pointer<Utf16> lpFileName,
  int dwFileAttributes,
);

typedef _CreateFileWNative = IntPtr Function(
  Pointer<Utf16> lpFileName,
  Uint32 dwDesiredAccess,
  Uint32 dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  Uint32 dwCreationDisposition,
  Uint32 dwFlagsAndAttributes,
  Pointer<Void> hTemplateFile,
);
typedef _CreateFileWDart = int Function(
  Pointer<Utf16> lpFileName,
  int dwDesiredAccess,
  int dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  int dwCreationDisposition,
  int dwFlagsAndAttributes,
  Pointer<Void> hTemplateFile,
);

typedef _GetFileInformationByHandleNative = Int32 Function(
  IntPtr hFile,
  Pointer<Uint32> lpFileInformation,
);
typedef _GetFileInformationByHandleDart = int Function(
  int hFile,
  Pointer<Uint32> lpFileInformation,
);

typedef _GetFileSizeExNative = Int32 Function(
  IntPtr hFile,
  Pointer<Int64> lpFileSize,
);
typedef _GetFileSizeExDart = int Function(
  int hFile,
  Pointer<Int64> lpFileSize,
);

typedef _WriteFileNative = Int32 Function(
  IntPtr hFile,
  Pointer<Uint8> lpBuffer,
  Uint32 nNumberOfBytesToWrite,
  Pointer<Uint32> lpNumberOfBytesWritten,
  Pointer<Void> lpOverlapped,
);
typedef _WriteFileDart = int Function(
  int hFile,
  Pointer<Uint8> lpBuffer,
  int nNumberOfBytesToWrite,
  Pointer<Uint32> lpNumberOfBytesWritten,
  Pointer<Void> lpOverlapped,
);

typedef _FlushFileBuffersNative = Int32 Function(IntPtr hFile);
typedef _FlushFileBuffersDart = int Function(int hFile);

typedef _CloseHandleNative = Int32 Function(IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);

typedef _DeleteFileWNative = Int32 Function(Pointer<Utf16> lpFileName);
typedef _DeleteFileWDart = int Function(Pointer<Utf16> lpFileName);

typedef _MoveFileExWNative = Int32 Function(
  Pointer<Utf16> lpExistingFileName,
  Pointer<Utf16> lpNewFileName,
  Uint32 dwFlags,
);
typedef _MoveFileExWDart = int Function(
  Pointer<Utf16> lpExistingFileName,
  Pointer<Utf16> lpNewFileName,
  int dwFlags,
);

typedef _GetLastErrorNative = Uint32 Function();
typedef _GetLastErrorDart = int Function();

abstract final class _WindowsFileWiper {
  static const int _genericWrite = 0x40000000;
  static const int _createNew = 1;
  static const int _openExisting = 3;

  static const int _invalidFileAttributes = 0xFFFFFFFF;
  static const int _invalidHandleValue = -1;

  static const int _fileAttributeReadonly = 0x00000001;
  static const int _fileAttributeDirectory = 0x00000010;
  static const int _fileAttributeNormal = 0x00000080;
  static const int _fileAttributeReparsePoint = 0x00000400;
  static const int _fileFlagOpenReparsePoint = 0x00200000;

  static const int _errorFileNotFound = 2;
  static const int _errorPathNotFound = 3;
  static const int _errorFileExists = 80;

  static const int _movefileReplaceExisting = 0x00000001;
  static const int _movefileWriteThrough = 0x00000008;

  static final DynamicLibrary _k32 = DynamicLibrary.open('kernel32.dll');
  static final _GetFileAttributesWDart _getFileAttributesW = _k32
      .lookupFunction<_GetFileAttributesWNative, _GetFileAttributesWDart>(
    'GetFileAttributesW',
    isLeaf: true,
  );
  static final _SetFileAttributesWDart _setFileAttributesW = _k32
      .lookupFunction<_SetFileAttributesWNative, _SetFileAttributesWDart>(
    'SetFileAttributesW',
    isLeaf: true,
  );
  static final _CreateFileWDart _createFileW = _k32.lookupFunction<
      _CreateFileWNative, _CreateFileWDart>('CreateFileW', isLeaf: true);
  static final _GetFileInformationByHandleDart _getFileInformationByHandle =
      _k32.lookupFunction<_GetFileInformationByHandleNative,
          _GetFileInformationByHandleDart>(
    'GetFileInformationByHandle',
    isLeaf: true,
  );
  static final _GetFileSizeExDart _getFileSizeEx = _k32.lookupFunction<
      _GetFileSizeExNative, _GetFileSizeExDart>('GetFileSizeEx', isLeaf: true);
  static final _WriteFileDart _writeFile =
      _k32.lookupFunction<_WriteFileNative, _WriteFileDart>('WriteFile');
  static final _FlushFileBuffersDart _flushFileBuffers =
      _k32.lookupFunction<_FlushFileBuffersNative, _FlushFileBuffersDart>(
    'FlushFileBuffers',
  );
  static final _CloseHandleDart _closeHandle = _k32.lookupFunction<
      _CloseHandleNative, _CloseHandleDart>('CloseHandle', isLeaf: true);
  static final _DeleteFileWDart _deleteFileW = _k32.lookupFunction<
      _DeleteFileWNative, _DeleteFileWDart>('DeleteFileW', isLeaf: true);
  static final _MoveFileExWDart _moveFileExW = _k32.lookupFunction<
      _MoveFileExWNative, _MoveFileExWDart>('MoveFileExW', isLeaf: true);
  static final _GetLastErrorDart _getLastError = _k32.lookupFunction<
      _GetLastErrorNative, _GetLastErrorDart>('GetLastError', isLeaf: true);

  static void writeAtomicBytesSync(String targetPath, List<int> bytes) {
    final Pointer<Utf16> wTarget = targetPath.toNativeUtf16();
    try {
      final int targetAttrs = _getFileAttributesW(wTarget);
      if (targetAttrs != _invalidFileAttributes &&
          (targetAttrs & _fileAttributeReparsePoint) != 0) {
        throw FileSystemException(
          'Refusing to atomically overwrite reparse point.',
          targetPath,
        );
      }
      if (targetAttrs != _invalidFileAttributes &&
          (targetAttrs & _fileAttributeDirectory) != 0) {
        throw FileSystemException(
          'Refusing to atomically overwrite directory.',
          targetPath,
        );
      }
    } finally {
      calloc.free(wTarget);
    }

    File(targetPath).parent.createSync(recursive: true);

    String? tmpPath;
    int handle = _invalidHandleValue;
    try {
      for (int attempt = 0; attempt < NativeFileWiper._maxTempRetries; attempt++) {
        final String candidate =
            '$targetPath.${NativeFileWiper.generateTempSuffix()}.tmp';
        final Pointer<Utf16> wCandidate = candidate.toNativeUtf16();
        int err = 0;
        try {
          handle = _createFileW(
            wCandidate,
            _genericWrite,
            0,
            nullptr,
            _createNew,
            _fileAttributeNormal | _fileFlagOpenReparsePoint,
            nullptr,
          );
          if (handle == _invalidHandleValue) {
            err = _getLastError();
          }
        } finally {
          calloc.free(wCandidate);
        }
        if (handle != _invalidHandleValue) {
          tmpPath = candidate;
          break;
        }
        if (err == _errorFileExists) {
          continue;
        }
        throw FileSystemException(
          'Win32 CreateFileW(CREATE_NEW) failed (err=$err).',
          candidate,
          OSError('CreateFileW failed', err),
        );
      }

      if (handle == _invalidHandleValue || tmpPath == null) {
        throw FileSystemException(
          'Exhausted CSPRNG temporary filename retries.',
          targetPath,
        );
      }

      if (bytes.isNotEmpty) {
        _writeAllBytesWin32(handle, bytes, tmpPath);
      }

      if (_flushFileBuffers(handle) == 0) {
        final int err = _getLastError();
        throw FileSystemException(
          'Win32 FlushFileBuffers failed (err=$err).',
          tmpPath,
          OSError('FlushFileBuffers failed', err),
        );
      }

      final int closeHandle = handle;
      handle = _invalidHandleValue;
      _closeHandle(closeHandle);

      final Pointer<Utf16> wTmp = tmpPath.toNativeUtf16();
      final Pointer<Utf16> wDest = targetPath.toNativeUtf16();
      int moveOk;
      int moveErr = 0;
      try {
        moveOk = _moveFileExW(
          wTmp,
          wDest,
          _movefileReplaceExisting | _movefileWriteThrough,
        );
        if (moveOk == 0) {
          moveErr = _getLastError();
        }
      } finally {
        calloc.free(wTmp);
        calloc.free(wDest);
      }
      if (moveOk == 0) {
        throw FileSystemException(
          'Win32 MoveFileExW failed (err=$moveErr).',
          targetPath,
          OSError('MoveFileExW failed', moveErr),
        );
      }
      tmpPath = null;
    } finally {
      if (handle != _invalidHandleValue) {
        _closeHandle(handle);
      }
      if (tmpPath != null) {
        _deleteBestEffort(tmpPath);
      }
    }
  }

  static void zeroOverwriteAndDeleteSync(String path) {
    final FileSystemEntityType entityType =
        FileSystemEntity.typeSync(path, followLinks: false);
    if (entityType == FileSystemEntityType.notFound) {
      return;
    }
    if (entityType == FileSystemEntityType.link) {
      throw FileSystemException(
        'Refusing to wipe reparse point or symlink.',
        path,
      );
    }
    if (entityType == FileSystemEntityType.directory) {
      throw FileSystemException('Refusing to wipe directory.', path);
    }

    final Pointer<Utf16> wPath = path.toNativeUtf16();
    int handle = _invalidHandleValue;
    try {
      final int attrs = _getFileAttributesW(wPath);
      if (attrs == _invalidFileAttributes) {
        final int err = _getLastError();
        if (err == _errorFileNotFound ||
            err == _errorPathNotFound ||
            FileSystemEntity.typeSync(path, followLinks: false) ==
                FileSystemEntityType.notFound) {
          return;
        }
        throw FileSystemException(
          'Win32 GetFileAttributesW failed (err=$err).',
          path,
          OSError('GetFileAttributesW failed', err),
        );
      }
      if ((attrs & _fileAttributeReparsePoint) != 0) {
        throw FileSystemException(
          'Refusing to wipe reparse point or symlink.',
          path,
        );
      }
      if ((attrs & _fileAttributeDirectory) != 0) {
        throw FileSystemException('Refusing to wipe directory.', path);
      }
      if ((attrs & _fileAttributeReadonly) != 0) {
        final int cleared = attrs & ~_fileAttributeReadonly;
        if (_setFileAttributesW(wPath, cleared) == 0) {
          final int err = _getLastError();
          throw FileSystemException(
            'Win32 SetFileAttributesW failed clearing read-only (err=$err).',
            path,
            OSError('SetFileAttributesW failed', err),
          );
        }
      }

      handle = _createFileW(
        wPath,
        _genericWrite,
        0,
        nullptr,
        _openExisting,
        _fileFlagOpenReparsePoint,
        nullptr,
      );
      if (handle == _invalidHandleValue) {
        final int err = _getLastError();
        if (err == _errorFileNotFound || err == _errorPathNotFound) {
          return;
        }
        throw FileSystemException(
          'Win32 CreateFileW(OPEN_EXISTING) failed for wipe (err=$err).',
          path,
          OSError('CreateFileW failed', err),
        );
      }

      // TOCTOU-safe reparse-point check on the opened handle itself.
      final Pointer<Uint32> fileInfo = calloc<Uint32>(13); // 52 bytes
      final int infoOk;
      final int handleAttrs;
      try {
        infoOk = _getFileInformationByHandle(handle, fileInfo);
        handleAttrs = infoOk != 0 ? fileInfo.value : 0;
      } finally {
        calloc.free(fileInfo);
      }
      if (infoOk == 0) {
        final int err = _getLastError();
        throw FileSystemException(
          'Win32 GetFileInformationByHandle failed (err=$err).',
          path,
          OSError('GetFileInformationByHandle failed', err),
        );
      }
      if ((handleAttrs & _fileAttributeReparsePoint) != 0) {
        throw FileSystemException(
          'Refusing to wipe reparse point handle.',
          path,
        );
      }
      if ((handleAttrs & _fileAttributeDirectory) != 0) {
        throw FileSystemException('Refusing to wipe directory handle.', path);
      }

      final Pointer<Int64> pSize = calloc<Int64>();
      final int sizeOk;
      final int fileSize;
      try {
        sizeOk = _getFileSizeEx(handle, pSize);
        fileSize = sizeOk != 0 ? pSize.value : 0;
      } finally {
        calloc.free(pSize);
      }
      if (sizeOk == 0) {
        final int err = _getLastError();
        throw FileSystemException(
          'Win32 GetFileSizeEx failed (err=$err).',
          path,
          OSError('GetFileSizeEx failed', err),
        );
      }

      if (fileSize > 0) {
        final int chunkSize = fileSize < NativeFileWiper._wipeChunkSize
            ? fileSize
            : NativeFileWiper._wipeChunkSize;
        final Pointer<Uint8> zeros = calloc<Uint8>(chunkSize);
        final Pointer<Uint32> pWritten = calloc<Uint32>();
        try {
          int remaining = fileSize;
          while (remaining > 0) {
            final int toWrite = remaining < chunkSize ? remaining : chunkSize;
            _writeNativeLoopWin32(handle, zeros, toWrite, pWritten, path);
            remaining -= toWrite;
          }
        } finally {
          calloc.free(pWritten);
          calloc.free(zeros);
        }

        if (_flushFileBuffers(handle) == 0) {
          final int err = _getLastError();
          throw FileSystemException(
            'Win32 FlushFileBuffers failed during zero-overwrite (err=$err).',
            path,
            OSError('FlushFileBuffers failed', err),
          );
        }
      }

      final int closeHandle = handle;
      handle = _invalidHandleValue;
      _closeHandle(closeHandle);

      if (_deleteFileW(wPath) == 0) {
        final int err = _getLastError();
        if (err != _errorFileNotFound && err != _errorPathNotFound) {
          throw FileSystemException(
            'Win32 DeleteFileW failed (err=$err).',
            path,
            OSError('DeleteFileW failed', err),
          );
        }
      }
    } finally {
      if (handle != _invalidHandleValue) {
        _closeHandle(handle);
      }
      calloc.free(wPath);
    }
  }

  static void _writeAllBytesWin32(int handle, List<int> bytes, String path) {
    final int chunkLen = bytes.length < NativeFileWiper._wipeChunkSize
        ? bytes.length
        : NativeFileWiper._wipeChunkSize;
    final Pointer<Uint8> buf = calloc<Uint8>(chunkLen);
    final Pointer<Uint32> pWritten = calloc<Uint32>();
    try {
      final Uint8List view = buf.asTypedList(chunkLen);
      int offset = 0;
      while (offset < bytes.length) {
        final int take = (bytes.length - offset) < chunkLen
            ? (bytes.length - offset)
            : chunkLen;
        if (bytes is Uint8List) {
          view.setRange(0, take, bytes, offset);
        } else {
          for (int i = 0; i < take; i++) {
            view[i] = bytes[offset + i];
          }
        }
        _writeNativeLoopWin32(handle, buf, take, pWritten, path);
        offset += take;
      }
      view.fillRange(0, chunkLen, 0);
    } finally {
      calloc.free(pWritten);
      calloc.free(buf);
    }
  }

  static void _writeNativeLoopWin32(
    int handle,
    Pointer<Uint8> ptr,
    int count,
    Pointer<Uint32> pWritten,
    String path,
  ) {
    int writtenTotal = 0;
    while (writtenTotal < count) {
      pWritten.value = 0;
      final int ok = _writeFile(
        handle,
        ptr + writtenTotal,
        count - writtenTotal,
        pWritten,
        nullptr,
      );
      if (ok == 0) {
        final int err = _getLastError();
        throw FileSystemException(
          'Win32 WriteFile failed (err=$err).',
          path,
          OSError('WriteFile failed', err),
        );
      }
      final int written = pWritten.value;
      if (written <= 0) {
        throw FileSystemException(
          'Win32 WriteFile returned zero bytes written.',
          path,
        );
      }
      writtenTotal += written;
    }
  }

  static void _deleteBestEffort(String path) {
    final Pointer<Utf16> wPath = path.toNativeUtf16();
    try {
      _deleteFileW(wPath);
    } finally {
      calloc.free(wPath);
    }
  }
}
