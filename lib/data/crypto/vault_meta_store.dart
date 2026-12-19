// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';

/// Cryptographic envelope metadata persisted in `vault_meta.json`.
///
/// Strictly contains zero nickname or physiological data (`V4-D09`).
final class VaultMeta {
  static const int currentSchemaVersion = 1;
  static const String defaultKdfAlgo = 'pbkdf2_sha256';
  static const int defaultKdfIterations = 600000;

  final int schemaVersion;
  final String kdfAlgo;
  final int kdfIterations;
  final String saltBase64;
  final String wrappedDekBase64;
  final String dekNonceBase64;
  final String dekMacBase64;
  final bool noPassphraseEnabled;
  final bool migrationPendingLegacyCleanup;
  final String? pendingCorruptionNotice;

  const VaultMeta({
    this.schemaVersion = currentSchemaVersion,
    this.kdfAlgo = defaultKdfAlgo,
    this.kdfIterations = defaultKdfIterations,
    required this.saltBase64,
    required this.wrappedDekBase64,
    required this.dekNonceBase64,
    required this.dekMacBase64,
    this.noPassphraseEnabled = false,
    this.migrationPendingLegacyCleanup = false,
    this.pendingCorruptionNotice,
  });

  Uint8List get saltBytes => Uint8List.fromList(base64Decode(saltBase64));

  WrappedDek get wrappedDek => WrappedDek(
        cipherText: Uint8List.fromList(base64Decode(wrappedDekBase64)),
        nonce: Uint8List.fromList(base64Decode(dekNonceBase64)),
        macBytes: Uint8List.fromList(base64Decode(dekMacBase64)),
      );

  VaultMeta copyWith({
    int? schemaVersion,
    String? kdfAlgo,
    int? kdfIterations,
    String? saltBase64,
    String? wrappedDekBase64,
    String? dekNonceBase64,
    String? dekMacBase64,
    bool? noPassphraseEnabled,
    bool? migrationPendingLegacyCleanup,
    String? pendingCorruptionNotice,
    bool clearPendingCorruptionNotice = false,
  }) {
    return VaultMeta(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      kdfAlgo: kdfAlgo ?? this.kdfAlgo,
      kdfIterations: kdfIterations ?? this.kdfIterations,
      saltBase64: saltBase64 ?? this.saltBase64,
      wrappedDekBase64: wrappedDekBase64 ?? this.wrappedDekBase64,
      dekNonceBase64: dekNonceBase64 ?? this.dekNonceBase64,
      dekMacBase64: dekMacBase64 ?? this.dekMacBase64,
      noPassphraseEnabled: noPassphraseEnabled ?? this.noPassphraseEnabled,
      migrationPendingLegacyCleanup:
          migrationPendingLegacyCleanup ?? this.migrationPendingLegacyCleanup,
      pendingCorruptionNotice: clearPendingCorruptionNotice
          ? null
          : (pendingCorruptionNotice ?? this.pendingCorruptionNotice),
    );
  }

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'schemaVersion': schemaVersion,
        'kdfAlgo': kdfAlgo,
        'kdfIterations': kdfIterations,
        'saltBase64': saltBase64,
        'wrappedDekBase64': wrappedDekBase64,
        'dekNonceBase64': dekNonceBase64,
        'dekMacBase64': dekMacBase64,
        'noPassphraseEnabled': noPassphraseEnabled,
        'migrationPendingLegacyCleanup': migrationPendingLegacyCleanup,
        'pendingCorruptionNotice': pendingCorruptionNotice,
      };

  static VaultMeta fromJsonMap(Map<String, Object?> json) {
    final schemaVersion = _requireInt(json, 'schemaVersion');
    if (schemaVersion != currentSchemaVersion) {
      throw FormatException(
        'Unsupported vault_meta schemaVersion: $schemaVersion',
      );
    }
    return VaultMeta(
      schemaVersion: schemaVersion,
      kdfAlgo: _requireString(json, 'kdfAlgo'),
      kdfIterations: _requireInt(json, 'kdfIterations'),
      saltBase64: _requireString(json, 'saltBase64'),
      wrappedDekBase64: _requireString(json, 'wrappedDekBase64'),
      dekNonceBase64: _requireString(json, 'dekNonceBase64'),
      dekMacBase64: _requireString(json, 'dekMacBase64'),
      noPassphraseEnabled: _optionalBool(json, 'noPassphraseEnabled'),
      migrationPendingLegacyCleanup:
          _optionalBool(json, 'migrationPendingLegacyCleanup'),
      pendingCorruptionNotice:
          _optionalString(json, 'pendingCorruptionNotice'),
    );
  }

  static int _requireInt(Map<String, Object?> json, String key) {
    final val = json[key];
    if (val is! int) {
      throw FormatException('Missing or invalid int field "$key".');
    }
    return val;
  }

  static String _requireString(Map<String, Object?> json, String key) {
    final val = json[key];
    if (val is! String || val.isEmpty) {
      throw FormatException('Missing or invalid string field "$key".');
    }
    return val;
  }

  static bool _optionalBool(Map<String, Object?> json, String key) {
    final val = json[key];
    if (val == null) return false;
    if (val is! bool) {
      throw FormatException('Invalid bool field "$key".');
    }
    return val;
  }

  static String? _optionalString(Map<String, Object?> json, String key) {
    final val = json[key];
    if (val == null) return null;
    if (val is! String) {
      throw FormatException('Invalid nullable string field "$key".');
    }
    return val;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VaultMeta &&
          schemaVersion == other.schemaVersion &&
          kdfAlgo == other.kdfAlgo &&
          kdfIterations == other.kdfIterations &&
          saltBase64 == other.saltBase64 &&
          wrappedDekBase64 == other.wrappedDekBase64 &&
          dekNonceBase64 == other.dekNonceBase64 &&
          dekMacBase64 == other.dekMacBase64 &&
          noPassphraseEnabled == other.noPassphraseEnabled &&
          migrationPendingLegacyCleanup == other.migrationPendingLegacyCleanup &&
          pendingCorruptionNotice == other.pendingCorruptionNotice;

  @override
  int get hashCode => Object.hash(
        schemaVersion,
        kdfAlgo,
        kdfIterations,
        saltBase64,
        wrappedDekBase64,
        dekNonceBase64,
        dekMacBase64,
        noPassphraseEnabled,
        migrationPendingLegacyCleanup,
        pendingCorruptionNotice,
      );
}

/// Atomic JSON persistence store for `vault_meta.json`.
final class VaultMetaStore {
  final String metaFilePath;

  const VaultMetaStore(this.metaFilePath);

  String get tempFilePath => '$metaFilePath.tmp';

  bool existsSync() => File(metaFilePath).existsSync();

  VaultMeta? readSync() {
    final file = File(metaFilePath);
    if (!file.existsSync()) {
      return null;
    }
    final raw = file.readAsStringSync();
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('vault_meta.json root must be a JSON object.');
    }
    return VaultMeta.fromJsonMap(decoded);
  }

  Future<VaultMeta?> read() async => readSync();

  void writeSync(VaultMeta meta) {
    final encoded = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(meta.toJsonMap()),
    );
    SecureFileOps.writeAtomicBytesSync(metaFilePath, encoded);
  }

  Future<void> write(VaultMeta meta) async => writeSync(meta);

  /// Zero-overwrites both `vault_meta.json` and `vault_meta.json.tmp` before
  /// deleting them from disk.
  void deleteZeroOverwriteSync() {
    SecureFileOps.zeroOverwriteAndDeleteSync(metaFilePath);
    SecureFileOps.zeroOverwriteAndDeleteSync(tempFilePath);
  }

  Future<void> deleteZeroOverwrite() async => deleteZeroOverwriteSync();
}
