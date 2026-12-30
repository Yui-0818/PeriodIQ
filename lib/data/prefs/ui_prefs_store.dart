// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';

/// Atomic, non-sensitive pre-unlock UI preferences store persisted at
/// `<dataDirPath>/ui_prefs.json` (`V4-D11`, `V4-D12`).
///
/// Strictly enforces a whitelist of `{schemaVersion, themeId, locale}` (with
/// backward-compatible read support for legacy `themeMode`) and falls back
/// silently to `const UiPrefs()` on missing, empty, corrupt, or invalid
/// payloads so cold start is never blocked.
final class JsonUiPrefsRepository implements UiPrefsRepository {
  static const int currentSchemaVersion = 1;
  static const int maxFileBytes = 64 * 1024;
  static const String defaultFileName = 'ui_prefs.json';
  static const Set<String> allowedLocaleCodes = <String>{
    'zh-CN',
    'en',
    'es',
  };

  final AppStoragePaths _storagePaths;
  final String _fileName;

  JsonUiPrefsRepository({
    required AppStoragePaths storagePaths,
    String fileName = defaultFileName,
  }) : this._raw(storagePaths: storagePaths, fileName: fileName);

  JsonUiPrefsRepository._raw({
    required this._storagePaths,
    required this._fileName,
  });

  @override
  Future<UiPrefs> load() async {
    try {
      final locations = await _storagePaths.resolve();
      final String path = _joinPath(locations.dataDirPath, _fileName);
      if (FileSystemEntity.isLinkSync(path)) {
        return const UiPrefs();
      }
      final file = File(path);
      if (!file.existsSync()) {
        return const UiPrefs();
      }
      final stat = file.statSync();
      if (stat.type != FileSystemEntityType.file || stat.size > maxFileBytes) {
        return const UiPrefs();
      }
      final raw = file.readAsStringSync();
      if (raw.trim().isEmpty) {
        return const UiPrefs();
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) {
        return const UiPrefs();
      }
      final schemaVersion = decoded['schemaVersion'];
      if (schemaVersion is! int || schemaVersion != currentSchemaVersion) {
        return const UiPrefs();
      }

      final String? themeId = _parseThemeId(decoded);
      if (themeId == null) {
        return const UiPrefs();
      }
      // Decouple invalid locale fallback from valid themeId (CRV-014).
      final localeCode = _parseLocaleCode(decoded['locale']);

      return UiPrefs(
        themeId: themeId,
        localeCode: localeCode.valid ? localeCode.value : null,
      );
    } catch (_) {
      return const UiPrefs();
    }
  }

  @override
  Future<void> save(UiPrefs prefs) async {
    final locations = await _storagePaths.resolve();
    final filePath = _joinPath(locations.dataDirPath, _fileName);
    final sanitizedLocale = allowedLocaleCodes.contains(prefs.localeCode)
        ? prefs.localeCode
        : null;
    final sanitizedThemeId = ThemeIds.normalizeThemeId(prefs.themeId);
    final payload = <String, Object?>{
      'schemaVersion': currentSchemaVersion,
      'themeId': sanitizedThemeId,
      'locale': sanitizedLocale,
    };
    final bytes = utf8.encode(jsonEncode(payload));
    SecureFileOps.writeAtomicBytesSync(filePath, bytes);
  }

  static String? _parseThemeId(Map<Object?, Object?> decoded) {
    if (decoded.containsKey('themeId')) {
      final Object? rawThemeId = decoded['themeId'];
      if (rawThemeId is! String) {
        return null;
      }
      return ThemeIds.tryNormalizeThemeId(rawThemeId);
    }
    if (decoded.containsKey('themeMode')) {
      final Object? rawThemeMode = decoded['themeMode'];
      if (rawThemeMode is! String) {
        return null;
      }
      return switch (rawThemeMode) {
        'dark' => ThemeIds.astralNight,
        'light' => ThemeIds.astralDay,
        'system' => ThemeIds.system,
        _ => null,
      };
    }
    return null;
  }

  static ({bool valid, String? value}) _parseLocaleCode(Object? raw) {
    if (raw == null) {
      return (valid: true, value: null);
    }
    if (raw is! String) {
      return (valid: false, value: null);
    }
    if (allowedLocaleCodes.contains(raw)) {
      return (valid: true, value: raw);
    }
    return (valid: false, value: null);
  }

  static String _joinPath(String dir, String name) {
    final trimmed = dir.replaceAll(RegExp(r'[/\\]+$'), '');
    return '$trimmed${Platform.pathSeparator}$name';
  }
}
