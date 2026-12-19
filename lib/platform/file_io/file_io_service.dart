// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Supported offline backup/export file formats (`V4-I05`).
enum BackupFileFormat {
  json('json'),
  csv('csv');

  final String extension;

  const BackupFileFormat(this.extension);
}

/// Payload read from a user-selected backup file without exceeding the size gate.
final class PickedBackupFile {
  final String fileName;
  final int sizeBytes;
  final Uint8List bytes;

  const PickedBackupFile({
    required this.fileName,
    required this.sizeBytes,
    required this.bytes,
  });

  String decodeUtf8() => utf8.decode(bytes, allowMalformed: true);
}

/// Outcome status for native file pick/save operations.
enum FileIoStatus {
  ok,
  cancelled,
  tooLarge,
  unsupportedPlatform,
  failed,
}

/// Result returned by [FileIoService.pickBackupFile].
final class FilePickResult {
  final FileIoStatus status;
  final PickedBackupFile? file;
  final int? sizeBytes;
  final String? errorMessage;

  const FilePickResult({
    required this.status,
    this.file,
    this.sizeBytes,
    this.errorMessage,
  });

  const FilePickResult.ok(PickedBackupFile this.file)
      : status = FileIoStatus.ok,
        sizeBytes = null,
        errorMessage = null;

  const FilePickResult.cancelled()
      : status = FileIoStatus.cancelled,
        file = null,
        sizeBytes = null,
        errorMessage = null;

  const FilePickResult.tooLarge({this.sizeBytes})
      : status = FileIoStatus.tooLarge,
        file = null,
        errorMessage = null;

  const FilePickResult.unsupportedPlatform()
      : status = FileIoStatus.unsupportedPlatform,
        file = null,
        sizeBytes = null,
        errorMessage = null;

  const FilePickResult.failed([this.errorMessage])
      : status = FileIoStatus.failed,
        file = null,
        sizeBytes = null;
}

/// Result returned by [FileIoService.saveExportFile].
final class FileSaveResult {
  final FileIoStatus status;
  final String? savedPath;
  final String? errorMessage;

  const FileSaveResult({
    required this.status,
    this.savedPath,
    this.errorMessage,
  });

  const FileSaveResult.ok(String this.savedPath)
      : status = FileIoStatus.ok,
        errorMessage = null;

  const FileSaveResult.cancelled()
      : status = FileIoStatus.cancelled,
        savedPath = null,
        errorMessage = null;

  const FileSaveResult.unsupportedPlatform()
      : status = FileIoStatus.unsupportedPlatform,
        savedPath = null,
        errorMessage = null;

  const FileSaveResult.failed([this.errorMessage])
      : status = FileIoStatus.failed,
        savedPath = null;
}

/// Platform-isolated native backup import/export file dialog contract.
abstract interface class FileIoService {
  static const int defaultMaxImportBytes = 8 * 1024 * 1024;

  Future<FilePickResult> pickBackupFile({
    required BackupFileFormat format,
    int maxBytes = defaultMaxImportBytes,
  });

  Future<FileSaveResult> saveExportFile({
    required String suggestedFileName,
    required String content,
    required BackupFileFormat format,
  });

  Future<FileSaveResult> shareExportFile({
    required String suggestedFileName,
    required String content,
    required BackupFileFormat format,
  });

  Future<void> clearShareCache();

  bool get supportsNativePicker;

  bool get supportsNativeShare;
}

/// Native [FileIoService] backed by `io.github.yui0818.periodiq/file_io`.
///
/// Active on Windows desktop via Win32 COM `IFileOpenDialog` /
/// `IFileSaveDialog`, and on Android via zero-permission SAF
/// `ACTION_OPEN_DOCUMENT` / `ACTION_CREATE_DOCUMENT` plus scoped one-shot
/// read-only share.
final class MethodChannelFileIoService implements FileIoService {
  MethodChannelFileIoService({
    MethodChannel? channel,
    this.targetPlatformOverride,
  }) : _channel = channel ?? _defaultChannel;

  static const String channelName = 'io.github.yui0818.periodiq/file_io';

  static const MethodChannel _defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;
  final TargetPlatform? targetPlatformOverride;

  TargetPlatform get _platform =>
      targetPlatformOverride ?? defaultTargetPlatform;

  @override
  bool get supportsNativePicker =>
      !kIsWeb &&
      (_platform == TargetPlatform.windows ||
          _platform == TargetPlatform.android);

  @override
  bool get supportsNativeShare =>
      !kIsWeb && _platform == TargetPlatform.android;

  @override
  Future<FilePickResult> pickBackupFile({
    required BackupFileFormat format,
    int maxBytes = FileIoService.defaultMaxImportBytes,
  }) async {
    if (!supportsNativePicker) {
      return const FilePickResult.unsupportedPlatform();
    }
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMethod<Map<Object?, Object?>>(
        'pickBackupFile',
        <String, Object?>{
          'format': format.name,
          'maxBytes': maxBytes,
        },
      );
      if (raw == null) {
        return const FilePickResult.failed('Empty file picker response.');
      }
      final String? status = raw['status'] as String?;
      switch (status) {
        case 'ok':
          final String fileName =
              (raw['fileName'] as String?) ?? 'backup.${format.extension}';
          final Object? rawBytes = raw['bytes'];
          final Uint8List bytes = rawBytes is Uint8List
              ? Uint8List.fromList(rawBytes)
              : Uint8List(0);
          final int sizeBytes =
              (raw['sizeBytes'] as num?)?.toInt() ?? bytes.length;
          return FilePickResult.ok(
            PickedBackupFile(
              fileName: fileName,
              sizeBytes: sizeBytes,
              bytes: bytes,
            ),
          );
        case 'cancelled':
          return const FilePickResult.cancelled();
        case 'tooLarge':
          return FilePickResult.tooLarge(
            sizeBytes: (raw['sizeBytes'] as num?)?.toInt(),
          );
        case 'unsupportedPlatform':
          return const FilePickResult.unsupportedPlatform();
        default:
          return FilePickResult.failed(raw['errorMessage'] as String?);
      }
    } on MissingPluginException {
      return const FilePickResult.unsupportedPlatform();
    } on PlatformException catch (e) {
      return FilePickResult.failed(e.message ?? e.code);
    }
  }

  @override
  Future<FileSaveResult> saveExportFile({
    required String suggestedFileName,
    required String content,
    required BackupFileFormat format,
  }) async {
    if (!supportsNativePicker) {
      return const FileSaveResult.unsupportedPlatform();
    }
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMethod<Map<Object?, Object?>>(
        'saveExportFile',
        <String, Object?>{
          'suggestedFileName': suggestedFileName,
          'content': content,
          'format': format.name,
        },
      );
      if (raw == null) {
        return const FileSaveResult.failed('Empty file save response.');
      }
      final String? status = raw['status'] as String?;
      switch (status) {
        case 'ok':
          final String? savedPath = raw['savedPath'] as String?;
          if (savedPath == null || savedPath.trim().isEmpty) {
            return const FileSaveResult.failed('Missing savedPath.');
          }
          return FileSaveResult.ok(savedPath);
        case 'cancelled':
          return const FileSaveResult.cancelled();
        case 'unsupportedPlatform':
          return const FileSaveResult.unsupportedPlatform();
        default:
          return FileSaveResult.failed(raw['errorMessage'] as String?);
      }
    } on MissingPluginException {
      return const FileSaveResult.unsupportedPlatform();
    } on PlatformException catch (e) {
      return FileSaveResult.failed(e.message ?? e.code);
    }
  }

  @override
  Future<FileSaveResult> shareExportFile({
    required String suggestedFileName,
    required String content,
    required BackupFileFormat format,
  }) async {
    if (!supportsNativeShare) {
      return const FileSaveResult.unsupportedPlatform();
    }
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMethod<Map<Object?, Object?>>(
        'shareExportFile',
        <String, Object?>{
          'suggestedFileName': suggestedFileName,
          'content': content,
          'format': format.name,
        },
      );
      if (raw == null) {
        return const FileSaveResult.failed('Empty file share response.');
      }
      final String? status = raw['status'] as String?;
      switch (status) {
        case 'ok':
          final String? savedPath = raw['savedPath'] as String?;
          return FileSaveResult.ok(savedPath ?? suggestedFileName);
        case 'cancelled':
          return const FileSaveResult.cancelled();
        case 'unsupportedPlatform':
          return const FileSaveResult.unsupportedPlatform();
        default:
          return FileSaveResult.failed(raw['errorMessage'] as String?);
      }
    } on MissingPluginException {
      return const FileSaveResult.unsupportedPlatform();
    } on PlatformException catch (e) {
      return FileSaveResult.failed(e.message ?? e.code);
    }
  }

  @override
  Future<void> clearShareCache() async {
    if (!supportsNativeShare) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('clearShareCache');
    } catch (_) {
      // Best-effort cache zero-and-delete must never abort vault wipe.
    }
  }
}

/// Recorded export call captured by [MemoryFileIoService].
final class RecordedMemoryExport {
  final String suggestedFileName;
  final String content;
  final BackupFileFormat format;
  final String savedPath;

  const RecordedMemoryExport({
    required this.suggestedFileName,
    required this.content,
    required this.format,
    required this.savedPath,
  });
}

/// Deterministic in-memory [FileIoService] for unit and widget tests.
final class MemoryFileIoService implements FileIoService {
  MemoryFileIoService({
    this.supportsNativePicker = true,
    this.supportsNativeShare = false,
    this.nextPickResult,
    this.nextSaveResult,
  });

  @override
  bool supportsNativePicker;

  @override
  bool supportsNativeShare;

  FilePickResult? nextPickResult;
  FileSaveResult? nextSaveResult;
  int clearShareCacheCalls = 0;

  final List<RecordedMemoryExport> savedExports = <RecordedMemoryExport>[];
  final List<RecordedMemoryExport> sharedExports = <RecordedMemoryExport>[];

  @override
  Future<FilePickResult> pickBackupFile({
    required BackupFileFormat format,
    int maxBytes = FileIoService.defaultMaxImportBytes,
  }) async {
    if (!supportsNativePicker) {
      return const FilePickResult.unsupportedPlatform();
    }
    final FilePickResult? configured = nextPickResult;
    if (configured == null) {
      return const FilePickResult.cancelled();
    }
    final PickedBackupFile? file = configured.file;
    if (configured.status == FileIoStatus.ok &&
        file != null &&
        file.sizeBytes > maxBytes) {
      return FilePickResult.tooLarge(sizeBytes: file.sizeBytes);
    }
    return configured;
  }

  @override
  Future<FileSaveResult> saveExportFile({
    required String suggestedFileName,
    required String content,
    required BackupFileFormat format,
  }) async {
    if (!supportsNativePicker) {
      return const FileSaveResult.unsupportedPlatform();
    }
    final FileSaveResult? configured = nextSaveResult;
    if (configured != null) {
      if (configured.status == FileIoStatus.ok) {
        savedExports.add(
          RecordedMemoryExport(
            suggestedFileName: suggestedFileName,
            content: content,
            format: format,
            savedPath: configured.savedPath ?? suggestedFileName,
          ),
        );
      }
      return configured;
    }
    final String path = '/memory/$suggestedFileName';
    savedExports.add(
      RecordedMemoryExport(
        suggestedFileName: suggestedFileName,
        content: content,
        format: format,
        savedPath: path,
      ),
    );
    return FileSaveResult.ok(path);
  }

  @override
  Future<FileSaveResult> shareExportFile({
    required String suggestedFileName,
    required String content,
    required BackupFileFormat format,
  }) async {
    if (!supportsNativeShare) {
      return const FileSaveResult.unsupportedPlatform();
    }
    final String path = '/memory/share/$suggestedFileName';
    sharedExports.add(
      RecordedMemoryExport(
        suggestedFileName: suggestedFileName,
        content: content,
        format: format,
        savedPath: path,
      ),
    );
    return FileSaveResult.ok(path);
  }

  @override
  Future<void> clearShareCache() async {
    clearShareCacheCalls += 1;
  }
}
