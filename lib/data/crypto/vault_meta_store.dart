// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';

/// Cryptographic envelope metadata persisted in `vault_meta.json`.
///
/// Supports two-layer authenticated `schemaVersion: 2` (`ERR-09`, `CRV-002`):
/// - Layer 1: KEK-wrapped DEK AES-256-GCM AAD binding immutable crypto params
///   and monotonic `metaEpoch`.
/// - Layer 2: DEK-derived HMAC-SHA256 (`metaMacBase64`) authenticating both
///   params and mutable flags (`noPassphraseEnabled`, `migrationStage`,
///   `migrationPendingLegacyCleanup`, `migrationMarkerId`,
///   `pendingCorruptionNotice`).
///
/// Reads legacy v4.1.0 `schemaVersion: 1` strictly for transparent upgrade.
/// Strictly contains zero nickname or physiological data (`V4-D09`).
final class VaultMeta {
  static const int legacySchemaVersion = 1;
  static const int currentSchemaVersion = 2;
  static const String defaultKdfAlgo = 'pbkdf2_sha256';
  static const int defaultKdfIterations = 600000;
  static const int minValidatedKdfIterations = 1000;
  static const int maxCorruptionNoticeLength = 256;

  static const String stageActive = 'active';
  static const String stagePendingRename = 'pending_rename';
  static const Set<String> allowedMigrationStages = <String>{
    stageActive,
    stagePendingRename,
  };

  static const Set<String> _v1AllowedKeys = <String>{
    'schemaVersion',
    'kdfAlgo',
    'kdfIterations',
    'saltBase64',
    'wrappedDekBase64',
    'dekNonceBase64',
    'dekMacBase64',
    'noPassphraseEnabled',
    'migrationPendingLegacyCleanup',
    'pendingCorruptionNotice',
  };

  static const Set<String> _v2AllowedKeys = <String>{
    ..._v1AllowedKeys,
    'metaEpoch',
    'migrationStage',
    'migrationMarkerId',
    'metaMacBase64',
  };

  static final RegExp _markerHexRegex = RegExp(r'^[0-9a-f]{32}$');
  static final RegExp _whitespaceRegex = RegExp(r'\s');
  static final RegExp _controlCharRegex = RegExp(r'[\x00-\x1f\x7f]');
  static final RegExp _noticeAllowedPrefixRegex = RegExp(
    r'^(?:Encrypted database corruption (?:detected|quarantined)|Encrypted vault )',
  );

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
  final int metaEpoch;
  final String migrationStage;
  final String? migrationMarkerId;
  final String? metaMacBase64;

  const VaultMeta({
    this.schemaVersion = legacySchemaVersion,
    this.kdfAlgo = defaultKdfAlgo,
    this.kdfIterations = defaultKdfIterations,
    required this.saltBase64,
    required this.wrappedDekBase64,
    required this.dekNonceBase64,
    required this.dekMacBase64,
    this.noPassphraseEnabled = false,
    this.migrationPendingLegacyCleanup = false,
    this.pendingCorruptionNotice,
    this.metaEpoch = 1,
    this.migrationStage = stageActive,
    this.migrationMarkerId,
    this.metaMacBase64,
  });

  Uint8List get saltBytes =>
      _decodeStrictBase64(saltBase64, 'saltBase64', VaultCryptoIsolate.saltLengthBytes);

  WrappedDek get wrappedDek => WrappedDek(
        cipherText: _decodeStrictBase64(
          wrappedDekBase64,
          'wrappedDekBase64',
          VaultCryptoIsolate.dekLengthBytes,
        ),
        nonce: _decodeStrictBase64(
          dekNonceBase64,
          'dekNonceBase64',
          VaultCryptoIsolate.nonceLengthBytes,
        ),
        macBytes: _decodeStrictBase64(
          dekMacBase64,
          'dekMacBase64',
          VaultCryptoIsolate.macLengthBytes,
        ),
      );

  Uint8List? get metaMacBytes => metaMacBase64 == null
      ? null
      : _decodeStrictBase64(
          metaMacBase64!,
          'metaMacBase64',
          VaultCryptoIsolate.metaMacLengthBytes,
        );

  /// Returns canonical Layer-1 AAD for `schemaVersion == 2`, or `null` for v1.
  Uint8List? get dekAad => schemaVersion == currentSchemaVersion
      ? VaultCryptoIsolate.buildDekAad(
          schemaVersion: schemaVersion,
          kdfAlgo: kdfAlgo,
          kdfIterations: kdfIterations,
          saltBytes: saltBytes,
          metaEpoch: metaEpoch,
        )
      : null;

  /// Canonical Layer-2 MAC payload covering parameters and mutable flags.
  Uint8List get metaMacPayload => VaultCryptoIsolate.buildMetaMacPayload(
        schemaVersion: schemaVersion,
        kdfAlgo: kdfAlgo,
        kdfIterations: kdfIterations,
        saltBase64: saltBase64,
        metaEpoch: metaEpoch,
        noPassphraseEnabled: noPassphraseEnabled,
        migrationStage: migrationStage,
        migrationPendingLegacyCleanup: migrationPendingLegacyCleanup,
        migrationMarkerId: migrationMarkerId,
        pendingCorruptionNotice: pendingCorruptionNotice,
      );

  /// Sanitizes a corruption notice message so it complies with strict v1/v2
  /// metadata validation (no control chars, no raw path separators, bounded).
  static String sanitizeCorruptionNotice(String raw) {
    final String stripped = raw
        .replaceAll(_controlCharRegex, ' ')
        .replaceAll('\\', ' ')
        .replaceAll('/', ' ')
        .trim();
    final String prefixed = _noticeAllowedPrefixRegex.hasMatch(stripped)
        ? stripped
        : 'Encrypted database corruption detected; rebuilt fresh vault.';
    if (prefixed.length <= maxCorruptionNoticeLength) {
      return prefixed;
    }
    return prefixed.substring(0, maxCorruptionNoticeLength);
  }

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
    int? metaEpoch,
    String? migrationStage,
    String? migrationMarkerId,
    bool clearMigrationMarkerId = false,
    String? metaMacBase64,
    bool clearMetaMacBase64 = false,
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
      metaEpoch: metaEpoch ?? this.metaEpoch,
      migrationStage: migrationStage ?? this.migrationStage,
      migrationMarkerId: clearMigrationMarkerId
          ? null
          : (migrationMarkerId ?? this.migrationMarkerId),
      metaMacBase64: clearMetaMacBase64
          ? null
          : (metaMacBase64 ?? this.metaMacBase64),
    );
  }

  Map<String, Object?> toJsonMap() {
    if (schemaVersion == currentSchemaVersion) {
      final String? mac = metaMacBase64;
      if (mac == null) {
        throw const FormatException(
          'VaultMeta schemaVersion 2 requires metaMacBase64.',
        );
      }
      final Map<String, Object?> map = <String, Object?>{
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
        'metaEpoch': metaEpoch,
        'migrationStage': migrationStage,
        'migrationMarkerId': migrationMarkerId,
        'metaMacBase64': mac,
      };
      // Self-validate before persisting to disk.
      return VaultMeta.fromJsonMap(map)._rawMap();
    }
    if (schemaVersion == legacySchemaVersion) {
      return <String, Object?>{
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
    }
    throw FormatException('Unsupported vault_meta schemaVersion: $schemaVersion');
  }

  Map<String, Object?> _rawMap() => <String, Object?>{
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
        'metaEpoch': metaEpoch,
        'migrationStage': migrationStage,
        'migrationMarkerId': migrationMarkerId,
        'metaMacBase64': metaMacBase64,
      };

  static VaultMeta fromJsonMap(Map<String, Object?> json) {
    final int schemaVersion = _requireInt(json, 'schemaVersion');
    if (schemaVersion != legacySchemaVersion &&
        schemaVersion != currentSchemaVersion) {
      throw FormatException(
        'Unsupported vault_meta schemaVersion: $schemaVersion',
      );
    }

    final Set<String> allowlist = schemaVersion == currentSchemaVersion
        ? _v2AllowedKeys
        : _v1AllowedKeys;
    for (final String key in json.keys) {
      if (!allowlist.contains(key)) {
        throw FormatException('Unexpected vault_meta field "$key".');
      }
    }

    final String kdfAlgo = _requireString(json, 'kdfAlgo');
    if (kdfAlgo != defaultKdfAlgo) {
      throw FormatException('Unsupported vault_meta kdfAlgo: $kdfAlgo');
    }

    final int kdfIterations = _requireInt(json, 'kdfIterations');
    if (kdfIterations < minValidatedKdfIterations ||
        kdfIterations > Pbkdf2Engine.maxIterations) {
      throw FormatException(
        'Invalid vault_meta kdfIterations: $kdfIterations',
      );
    }

    final String saltBase64 = _requireString(json, 'saltBase64');
    final String wrappedDekBase64 = _requireString(json, 'wrappedDekBase64');
    final String dekNonceBase64 = _requireString(json, 'dekNonceBase64');
    final String dekMacBase64 = _requireString(json, 'dekMacBase64');

    _decodeStrictBase64(
      saltBase64,
      'saltBase64',
      VaultCryptoIsolate.saltLengthBytes,
    );
    _decodeStrictBase64(
      wrappedDekBase64,
      'wrappedDekBase64',
      VaultCryptoIsolate.dekLengthBytes,
    );
    _decodeStrictBase64(
      dekNonceBase64,
      'dekNonceBase64',
      VaultCryptoIsolate.nonceLengthBytes,
    );
    _decodeStrictBase64(
      dekMacBase64,
      'dekMacBase64',
      VaultCryptoIsolate.macLengthBytes,
    );

    final bool noPassphraseEnabled = _optionalBool(json, 'noPassphraseEnabled');
    final bool migrationPendingLegacyCleanup =
        _optionalBool(json, 'migrationPendingLegacyCleanup');
    final String? pendingCorruptionNotice =
        _optionalSanitizedNotice(json, 'pendingCorruptionNotice');

    if (schemaVersion == legacySchemaVersion) {
      return VaultMeta(
        schemaVersion: legacySchemaVersion,
        kdfAlgo: kdfAlgo,
        kdfIterations: kdfIterations,
        saltBase64: saltBase64,
        wrappedDekBase64: wrappedDekBase64,
        dekNonceBase64: dekNonceBase64,
        dekMacBase64: dekMacBase64,
        noPassphraseEnabled: noPassphraseEnabled,
        migrationPendingLegacyCleanup: migrationPendingLegacyCleanup,
        pendingCorruptionNotice: pendingCorruptionNotice,
      );
    }

    final int metaEpoch = _requireInt(json, 'metaEpoch');
    if (metaEpoch < 1) {
      throw FormatException('Invalid vault_meta metaEpoch: $metaEpoch');
    }
    final String migrationStage = _requireString(json, 'migrationStage');
    if (!allowedMigrationStages.contains(migrationStage)) {
      throw FormatException(
        'Invalid vault_meta migrationStage: $migrationStage',
      );
    }
    final String? migrationMarkerId =
        _optionalString(json, 'migrationMarkerId');
    if (migrationMarkerId != null &&
        !_markerHexRegex.hasMatch(migrationMarkerId)) {
      throw const FormatException(
        'Invalid vault_meta migrationMarkerId format.',
      );
    }
    final String metaMacBase64 = _requireString(json, 'metaMacBase64');
    _decodeStrictBase64(
      metaMacBase64,
      'metaMacBase64',
      VaultCryptoIsolate.metaMacLengthBytes,
    );

    return VaultMeta(
      schemaVersion: currentSchemaVersion,
      kdfAlgo: kdfAlgo,
      kdfIterations: kdfIterations,
      saltBase64: saltBase64,
      wrappedDekBase64: wrappedDekBase64,
      dekNonceBase64: dekNonceBase64,
      dekMacBase64: dekMacBase64,
      noPassphraseEnabled: noPassphraseEnabled,
      migrationPendingLegacyCleanup: migrationPendingLegacyCleanup,
      pendingCorruptionNotice: pendingCorruptionNotice,
      metaEpoch: metaEpoch,
      migrationStage: migrationStage,
      migrationMarkerId: migrationMarkerId,
      metaMacBase64: metaMacBase64,
    );
  }

  static Uint8List _decodeStrictBase64(
    String value,
    String field,
    int expectedBytes,
  ) {
    if (value.isEmpty || _whitespaceRegex.hasMatch(value)) {
      throw FormatException('Invalid base64 encoding in "$field".');
    }
    final Uint8List decoded = Uint8List.fromList(base64Decode(value));
    if (decoded.length != expectedBytes || base64Encode(decoded) != value) {
      VaultCryptoIsolate.zeroFill(decoded);
      throw FormatException(
        'Invalid base64 length or canonical form in "$field".',
      );
    }
    return decoded;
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

  static String? _optionalSanitizedNotice(
    Map<String, Object?> json,
    String key,
  ) {
    final String? val = _optionalString(json, key);
    if (val == null) {
      return null;
    }
    if (val.isEmpty ||
        val.length > maxCorruptionNoticeLength ||
        _controlCharRegex.hasMatch(val) ||
        val.contains('/') ||
        val.contains('\\') ||
        !_noticeAllowedPrefixRegex.hasMatch(val)) {
      throw FormatException('Invalid vault_meta "$key" value.');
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
          pendingCorruptionNotice == other.pendingCorruptionNotice &&
          metaEpoch == other.metaEpoch &&
          migrationStage == other.migrationStage &&
          migrationMarkerId == other.migrationMarkerId &&
          metaMacBase64 == other.metaMacBase64;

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
        metaEpoch,
        migrationStage,
        migrationMarkerId,
        metaMacBase64,
      );

  @override
  String toString() =>
      'VaultMeta(schemaVersion: $schemaVersion, metaEpoch: $metaEpoch, '
      'migrationStage: $migrationStage, '
      'noPassphraseEnabled: $noPassphraseEnabled, '
      'hasMarker: ${migrationMarkerId != null}, '
      'hasCorruptionNotice: ${pendingCorruptionNotice != null})';
}

/// Atomic JSON persistence store for `vault_meta.json` with Two-Layer v2
/// envelope signing & constant-time verification (`ERR-09`, `CRV-002`).
final class VaultMetaStore {
  static const int maxMetaFileBytes = 64 * 1024;

  final String metaFilePath;

  const VaultMetaStore(this.metaFilePath);

  String get tempFilePath => '$metaFilePath.tmp';

  /// Signs [meta] as `schemaVersion: 2` with a DEK-derived HMAC-SHA256 tag
  /// covering all parameters and mutable flags.
  static Future<VaultMeta> signMetaV2(VaultMeta meta, Uint8List dek) async {
    final VaultMeta v2 = meta.copyWith(
      schemaVersion: VaultMeta.currentSchemaVersion,
      clearMetaMacBase64: true,
    );
    final Uint8List macBytes = await VaultCryptoIsolate.computeMetaMac(
      canonicalPayload: v2.metaMacPayload,
      dek: dek,
    );
    try {
      return v2.copyWith(metaMacBase64: base64Encode(macBytes));
    } finally {
      VaultCryptoIsolate.zeroFill(macBytes);
    }
  }

  /// Verifies the Layer-2 DEK-derived HMAC-SHA256 tag on a `schemaVersion: 2`
  /// [VaultMeta]. Returns `true` for legacy `schemaVersion: 1`.
  static Future<bool> verifyMetaMac(VaultMeta meta, Uint8List dek) async {
    if (meta.schemaVersion == VaultMeta.legacySchemaVersion) {
      return true;
    }
    final Uint8List? stored = meta.metaMacBytes;
    if (stored == null) {
      return false;
    }
    final Uint8List expected = await VaultCryptoIsolate.computeMetaMac(
      canonicalPayload: meta.metaMacPayload,
      dek: dek,
    );
    try {
      return VaultCryptoIsolate.constantTimeEquals(stored, expected);
    } finally {
      VaultCryptoIsolate.zeroFill(stored);
      VaultCryptoIsolate.zeroFill(expected);
    }
  }

  /// Wraps [dek] under [kek] using canonical `VaultMeta v2` Layer-1 AAD and
  /// signs Layer-2 `metaMacBase64` with [dek].
  static Future<VaultMeta> buildSignedMetaV2({
    required Uint8List dek,
    required Uint8List kek,
    required Uint8List salt,
    required int kdfIterations,
    required int metaEpoch,
    bool noPassphraseEnabled = false,
    String migrationStage = VaultMeta.stageActive,
    bool migrationPendingLegacyCleanup = false,
    String? migrationMarkerId,
    String? pendingCorruptionNotice,
  }) async {
    final Uint8List aad = VaultCryptoIsolate.buildDekAad(
      schemaVersion: VaultMeta.currentSchemaVersion,
      kdfAlgo: VaultMeta.defaultKdfAlgo,
      kdfIterations: kdfIterations,
      saltBytes: salt,
      metaEpoch: metaEpoch,
    );
    final WrappedDek wrapped = await VaultCryptoIsolate.wrapDek(
      dek,
      kek,
      aad: aad,
    );
    try {
      final VaultMeta unsigned = VaultMeta(
        schemaVersion: VaultMeta.currentSchemaVersion,
        kdfAlgo: VaultMeta.defaultKdfAlgo,
        kdfIterations: kdfIterations,
        saltBase64: base64Encode(salt),
        wrappedDekBase64: base64Encode(wrapped.cipherText),
        dekNonceBase64: base64Encode(wrapped.nonce),
        dekMacBase64: base64Encode(wrapped.macBytes),
        noPassphraseEnabled: noPassphraseEnabled,
        migrationPendingLegacyCleanup: migrationPendingLegacyCleanup,
        pendingCorruptionNotice: pendingCorruptionNotice,
        metaEpoch: metaEpoch,
        migrationStage: migrationStage,
        migrationMarkerId: migrationMarkerId,
      );
      return await signMetaV2(unsigned, dek);
    } finally {
      wrapped.zeroize();
    }
  }

  bool existsSync() => File(metaFilePath).existsSync();

  VaultMeta? readSync() {
    if (FileSystemEntity.isLinkSync(metaFilePath)) {
      throw const FormatException('vault_meta.json must not be a symlink.');
    }
    final file = File(metaFilePath);
    if (!file.existsSync()) {
      return null;
    }
    final int length = file.lengthSync();
    if (length <= 0 || length > maxMetaFileBytes) {
      throw FormatException('vault_meta.json size out of bounds: $length');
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

  /// Zero-overwrites `vault_meta.json`, `vault_meta.json.tmp`, and any CSPRNG
  /// temp siblings (`vault_meta.json.<16-hex>.tmp`) before deleting them.
  void deleteZeroOverwriteSync() {
    SecureFileOps.zeroOverwriteAndDeleteSync(metaFilePath);
    SecureFileOps.zeroOverwriteAndDeleteSync(tempFilePath);
    final File metaFile = File(metaFilePath);
    final Directory parent = metaFile.parent;
    if (!parent.existsSync()) {
      return;
    }
    final String baseName =
        metaFilePath.replaceAll('\\', '/').split('/').last;
    final RegExp tmpPattern = RegExp(
      '^${RegExp.escape(baseName)}\\.[0-9a-f]{16}\\.tmp\$',
    );
    for (final FileSystemEntity entity in parent.listSync(followLinks: false)) {
      if (entity is File) {
        final String name = entity.path.replaceAll('\\', '/').split('/').last;
        if (tmpPattern.hasMatch(name)) {
          SecureFileOps.zeroOverwriteAndDeleteSync(entity.path);
        }
      }
    }
  }

  Future<void> deleteZeroOverwrite() async => deleteZeroOverwriteSync();
}
