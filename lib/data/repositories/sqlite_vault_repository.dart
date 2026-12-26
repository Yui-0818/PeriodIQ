// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/data/crypto/vault_meta_store.dart';
import 'package:periodiq/data/db/db_corruption_quarantine.dart';
import 'package:periodiq/data/db/encrypted_database.dart';
import 'package:periodiq/domain/entities/vault_profile.dart';
import 'package:periodiq/domain/entities/weight_log.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/vault/passphrase_policy.dart';
import 'package:periodiq/domain/vault/vault_lock_controller.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';
import 'package:sqlite3/sqlite3.dart';

/// SQLite-backed implementation of [VaultRepository] managing the envelope-keyed
/// encrypted `periodiq_v4.db`, no-passphrase escrow, 300s lock lifecycle,
/// and 5-point atomic wipe (`V4-D03`, `V4-D09`).
final class SqliteVaultRepository implements VaultRepository {
  static const String dbFileName = 'periodiq_v4.db';
  static const String metaFileName = 'vault_meta.json';
  static const String hostedDekKey = 'periodiq_vault_dek';
  static const String requiredEmergencyWipeToken = 'WIPE VAULT';

  final AppStoragePaths _storagePaths;
  final SecureStore _secureStore;
  final Pbkdf2Engine _pbkdf2Engine;
  final int _kdfIterations;
  final DateTime Function() _clock;
  final void Function()? _onLockedCallback;

  late VaultLockController _lockController;
  EncryptedDatabase? _db;
  Uint8List? _activeDek;

  SqliteVaultRepository({
    required this._storagePaths,
    required this._secureStore,
    Pbkdf2Engine? pbkdf2Engine,
    int kdfIterations = VaultMeta.defaultKdfIterations,
    DateTime Function()? clock,
    void Function()? onLocked,
  })  : _pbkdf2Engine = pbkdf2Engine ?? Pbkdf2Engine.createPlatformDefault(),
        _kdfIterations = kdfIterations,
        _clock = clock ?? DateTime.now,
        _onLockedCallback = onLocked {
    if (kdfIterations < Pbkdf2Engine.minIterations ||
        kdfIterations > Pbkdf2Engine.maxIterations) {
      throw RangeError.range(
        kdfIterations,
        Pbkdf2Engine.minIterations,
        Pbkdf2Engine.maxIterations,
        'kdfIterations',
      );
    }
    _lockController = _newController(
      initialState: VaultState.locked,
      noPassphraseEnabled: false,
    );
  }

  VaultLockController get lockController => _lockController;

  AppStoragePaths get storagePaths => _storagePaths;

  bool get isUnlocked =>
      _db != null &&
      !_db!.isClosed &&
      _activeDek != null &&
      _lockController.state == VaultState.unlocked;

  bool get hasActiveDekInMemory => _activeDek != null;

  /// Returns the currently unlocked [EncryptedDatabase] or throws
  /// [DomainErrorCode.vaultLocked].
  EncryptedDatabase requireOpenDatabase() {
    final db = _db;
    if (db == null ||
        db.isClosed ||
        _activeDek == null ||
        _lockController.state != VaultState.unlocked) {
      throw const DomainError(
        code: DomainErrorCode.vaultLocked,
        message: 'Vault is locked.',
      );
    }
    return db;
  }

  /// Returns a defensive copy of the active 32-byte DEK when unlocked.
  Uint8List requireActiveDekCopy() {
    requireOpenDatabase();
    return Uint8List.fromList(_activeDek!);
  }

  VaultLockController _newController({
    required VaultState initialState,
    required bool noPassphraseEnabled,
  }) {
    return VaultLockController(
      clock: _clock,
      initialState: initialState,
      noPassphraseEnabled: noPassphraseEnabled,
      onLockCallback: _handleControllerLocked,
    );
  }

  void _handleControllerLocked() {
    _clearMemoryAndCloseDb();
    _onLockedCallback?.call();
  }

  void _clearMemoryAndCloseDb() {
    final db = _db;
    _db = null;
    if (db != null) {
      db.close();
    }
    final dek = _activeDek;
    _activeDek = null;
    if (dek != null) {
      VaultCryptoIsolate.zeroFill(dek);
    }
  }

  @override
  Future<VaultStatusSnapshot> getStatus() async {
    final locations = await _storagePaths.resolve();
    final metaStore = _metaStoreFor(locations);
    final meta = metaStore.readSync();

    if (meta == null) {
      _lockController.setNoPassphraseEnabled(false);
      return VaultStatusSnapshot(
        state: VaultState.uninitialized,
        noPassphraseEnabled: false,
      );
    }

    _lockController.setNoPassphraseEnabled(meta.noPassphraseEnabled);
    if (isUnlocked) {
      final profile = _readProfileSync(_db!);
      return VaultStatusSnapshot(
        state: VaultState.unlocked,
        noPassphraseEnabled: meta.noPassphraseEnabled,
        nickname: profile.nickname,
        pendingCorruptionNotice: meta.pendingCorruptionNotice,
      );
    }

    return VaultStatusSnapshot(
      state: VaultState.locked,
      noPassphraseEnabled: meta.noPassphraseEnabled,
      pendingCorruptionNotice: meta.pendingCorruptionNotice,
    );
  }

  @override
  Future<VaultProfile> initializeVault({
    required String nickname,
    required String passphrase,
    CalendarDate? birthday,
    double? weightKg,
    double? typicalCycleDays,
    String? selfRegularity,
  }) async {
    final locations = await _storagePaths.resolve();
    final metaStore = _metaStoreFor(locations);
    if (metaStore.existsSync()) {
      throw const DomainError(
        code: DomainErrorCode.vaultAlreadyInitialized,
        message: 'Vault is already initialized.',
      );
    }

    final trimmedNick = nickname.trim();
    if (trimmedNick.isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Nickname cannot be empty.',
        field: 'nickname',
      );
    }
    if (weightKg != null && (!weightKg.isFinite || weightKg <= 0)) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Weight must be a positive finite number.',
        field: 'weight_kg',
      );
    }
    _validateProfilePrior(
      typicalCycleDays: typicalCycleDays,
      selfRegularity: selfRegularity,
    );
    PassphrasePolicy.validate(passphrase);

    Directory(locations.dataDirPath).createSync(recursive: true);
    final dbPath = _dbPathFor(locations);

    final dek = VaultCryptoIsolate.generateRandomBytes(
      VaultCryptoIsolate.dekLengthBytes,
    );
    final salt = VaultCryptoIsolate.generateRandomBytes(
      VaultCryptoIsolate.saltLengthBytes,
    );
    final kek = await VaultCryptoIsolate.deriveKek(
      passphrase: passphrase,
      salt: salt,
      iterations: _kdfIterations,
      engine: _pbkdf2Engine,
    );

    EncryptedDatabase? openedDb;
    try {
      final wrapped = await VaultCryptoIsolate.wrapDek(dek, kek);
      openedDb = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
      final now = _clock();
      final nowUtc = PyMath.formatSqliteUtc(now);
      openedDb.runInTransaction((Database raw) {
        raw.execute(
          'INSERT INTO profile '
          '(id, nickname, birthday, weight_kg, typical_cycle_days, self_regularity, created_at, updated_at) '
          'VALUES (1, ?, ?, ?, ?, ?, ?, ?);',
          <Object?>[
            trimmedNick,
            birthday?.toIso(),
            weightKg,
            typicalCycleDays,
            selfRegularity,
            nowUtc,
            nowUtc,
          ],
        );
        if (weightKg != null &&
            weightKg >= WeightLog.minWeightKg &&
            weightKg <= WeightLog.maxWeightKg) {
          final today = CalendarDate(now.year, now.month, now.day);
          raw.execute(
            'INSERT INTO weight_logs (recorded_date, weight_kg, created_at) '
            'VALUES (?, ?, ?) '
            'ON CONFLICT(recorded_date) DO UPDATE SET '
            'weight_kg = excluded.weight_kg, created_at = excluded.created_at;',
            <Object?>[today.toIso(), weightKg, nowUtc],
          );
        }
        raw.execute(
          'INSERT INTO model_params (id, updated_at) VALUES (1, ?);',
          <Object?>[nowUtc],
        );
      });

      final meta = VaultMeta(
        kdfIterations: _kdfIterations,
        saltBase64: base64Encode(salt),
        wrappedDekBase64: base64Encode(wrapped.cipherText),
        dekNonceBase64: base64Encode(wrapped.nonce),
        dekMacBase64: base64Encode(wrapped.macBytes),
        noPassphraseEnabled: false,
      );
      metaStore.writeSync(meta);

      _clearMemoryAndCloseDb();
      _db = openedDb;
      openedDb = null;
      _activeDek = dek;
      _lockController.setNoPassphraseEnabled(false);
      _lockController.onUnlocked();

      return _readProfileSync(_db!);
    } catch (_) {
      openedDb?.close();
      VaultCryptoIsolate.zeroFill(dek);
      rethrow;
    } finally {
      VaultCryptoIsolate.zeroFill(kek);
    }
  }

  @override
  Future<VaultStatusSnapshot> unlock({required String passphrase}) async {
    final locations = await _storagePaths.resolve();
    final metaStore = _metaStoreFor(locations);
    final meta = metaStore.readSync();
    if (meta == null) {
      throw const DomainError(
        code: DomainErrorCode.vaultLocked,
        message: 'Vault is not initialized.',
      );
    }

    final kek = await VaultCryptoIsolate.deriveKek(
      passphrase: passphrase,
      salt: meta.saltBytes,
      iterations: meta.kdfIterations,
      engine: _pbkdf2Engine,
    );
    final Uint8List dek;
    try {
      dek = await VaultCryptoIsolate.unwrapDek(meta.wrappedDek, kek);
    } finally {
      VaultCryptoIsolate.zeroFill(kek);
    }

    return _finishUnlockWithDek(
      locations: locations,
      metaStore: metaStore,
      meta: meta,
      dek: dek,
    );
  }

  /// Unlocks the vault using the DEK copy escrowed in [SecureStore] when
  /// no-passphrase view is enabled.
  @override
  Future<VaultStatusSnapshot> unlockWithHostedKey() async {
    final locations = await _storagePaths.resolve();
    final metaStore = _metaStoreFor(locations);
    final meta = metaStore.readSync();
    if (meta == null || !meta.noPassphraseEnabled) {
      throw const DomainError(
        code: DomainErrorCode.vaultLocked,
        message: 'No-passphrase view is not enabled.',
      );
    }

    final hostedDek = await _secureStore.readBytes(hostedDekKey);
    if (hostedDek == null ||
        hostedDek.length != VaultCryptoIsolate.dekLengthBytes) {
      if (hostedDek != null) {
        VaultCryptoIsolate.zeroFill(hostedDek);
      }
      throw const DomainError(
        code: DomainErrorCode.vaultLocked,
        message: 'Hosted vault key is unavailable.',
      );
    }

    return _finishUnlockWithDek(
      locations: locations,
      metaStore: metaStore,
      meta: meta,
      dek: hostedDek,
    );
  }

  Future<VaultStatusSnapshot> _finishUnlockWithDek({
    required AppStorageLocations locations,
    required VaultMetaStore metaStore,
    required VaultMeta meta,
    required Uint8List dek,
  }) async {
    _clearMemoryAndCloseDb();
    try {
      final result = await DbCorruptionQuarantine.openOrRecover(
        dbPath: _dbPathFor(locations),
        dek: dek,
        metaStore: metaStore,
        clock: _clock,
      );
      _ensureCoreSingleRowsSync(result.database);
      _db = result.database;
      _activeDek = dek;
      _lockController.setNoPassphraseEnabled(meta.noPassphraseEnabled);
      _lockController.onUnlocked();
      return await getStatus();
    } catch (_) {
      VaultCryptoIsolate.zeroFill(dek);
      rethrow;
    }
  }

  @override
  Future<void> lock() async {
    _clearMemoryAndCloseDb();
    _lockController.lockNow();
  }

  @override
  Future<void> changePassphrase({
    required String currentPassphrase,
    required String newPassphrase,
  }) async {
    final locations = await _storagePaths.resolve();
    final metaStore = _metaStoreFor(locations);
    final meta = metaStore.readSync();
    if (meta == null) {
      throw const DomainError(
        code: DomainErrorCode.vaultLocked,
        message: 'Vault is not initialized.',
      );
    }

    final dek = await _verifyPassphraseAndUnwrapDek(meta, currentPassphrase);
    try {
      PassphrasePolicy.validate(newPassphrase);

      final newSalt = VaultCryptoIsolate.generateRandomBytes(
        VaultCryptoIsolate.saltLengthBytes,
      );
      final newKek = await VaultCryptoIsolate.deriveKek(
        passphrase: newPassphrase,
        salt: newSalt,
        iterations: _kdfIterations,
        engine: _pbkdf2Engine,
      );
      try {
        final newWrapped = await VaultCryptoIsolate.wrapDek(dek, newKek);
        metaStore.writeSync(
          meta.copyWith(
            kdfIterations: _kdfIterations,
            saltBase64: base64Encode(newSalt),
            wrappedDekBase64: base64Encode(newWrapped.cipherText),
            dekNonceBase64: base64Encode(newWrapped.nonce),
            dekMacBase64: base64Encode(newWrapped.macBytes),
          ),
        );
      } finally {
        VaultCryptoIsolate.zeroFill(newKek);
      }
    } finally {
      VaultCryptoIsolate.zeroFill(dek);
    }
  }

  @override
  Future<void> enableNoPassphraseView({
    required String currentPassphrase,
    required NoPassphraseRiskAck riskAck,
  }) async {
    riskAck.ensureValid();

    final locations = await _storagePaths.resolve();
    final metaStore = _metaStoreFor(locations);
    final meta = metaStore.readSync();
    if (meta == null) {
      throw const DomainError(
        code: DomainErrorCode.vaultLocked,
        message: 'Vault is not initialized.',
      );
    }

    final dek = await _verifyPassphraseAndUnwrapDek(meta, currentPassphrase);
    try {
      await _secureStore.writeBytes(hostedDekKey, dek);
      metaStore.writeSync(meta.copyWith(noPassphraseEnabled: true));
      _lockController.setNoPassphraseEnabled(true);
    } finally {
      VaultCryptoIsolate.zeroFill(dek);
    }
  }

  @override
  Future<void> disableNoPassphraseView() async {
    await _secureStore.deleteAll();
    final locations = await _storagePaths.resolve();
    final metaStore = _metaStoreFor(locations);
    final meta = metaStore.readSync();
    if (meta != null) {
      metaStore.writeSync(meta.copyWith(noPassphraseEnabled: false));
    }
    _lockController.setNoPassphraseEnabled(false);
  }

  @override
  Future<VaultProfile> getProfile() async {
    final db = requireOpenDatabase();
    return _readProfileSync(db);
  }

  @override
  Future<VaultProfile> updateProfile(VaultProfile profile) async {
    final db = requireOpenDatabase();
    final trimmedNick = profile.nickname.trim();
    if (trimmedNick.isEmpty) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Nickname cannot be empty.',
        field: 'nickname',
      );
    }
    final weight = profile.weightKg;
    if (weight != null && (!weight.isFinite || weight <= 0)) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Weight must be a positive finite number.',
        field: 'weight_kg',
      );
    }
    _validateProfilePrior(
      typicalCycleDays: profile.typicalCycleDays,
      selfRegularity: profile.selfRegularity,
    );

    final now = _clock();
    final nowUtc = PyMath.formatSqliteUtc(now);
    db.runInTransaction((Database raw) {
      raw.execute(
        'INSERT INTO profile '
        '(id, nickname, birthday, weight_kg, typical_cycle_days, self_regularity, created_at, updated_at) '
        'VALUES (1, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET '
        'nickname = excluded.nickname, '
        'birthday = excluded.birthday, '
        'weight_kg = excluded.weight_kg, '
        'typical_cycle_days = excluded.typical_cycle_days, '
        'self_regularity = excluded.self_regularity, '
        'updated_at = excluded.updated_at;',
        <Object?>[
          trimmedNick,
          profile.birthday?.toIso(),
          weight,
          profile.typicalCycleDays,
          profile.selfRegularity,
          nowUtc,
          nowUtc,
        ],
      );
      // #3: silently mirror valid weight updates into today's weight_logs row.
      if (weight != null &&
          weight >= WeightLog.minWeightKg &&
          weight <= WeightLog.maxWeightKg) {
        final today = CalendarDate(now.year, now.month, now.day);
        raw.execute(
          'INSERT INTO weight_logs (recorded_date, weight_kg, created_at) '
          'VALUES (?, ?, ?) '
          'ON CONFLICT(recorded_date) DO UPDATE SET '
          'weight_kg = excluded.weight_kg, created_at = excluded.created_at;',
          <Object?>[today.toIso(), weight, nowUtc],
        );
      }
    });
    return _readProfileSync(db);
  }

  @override
  Future<void> wipeAllData({required String currentPassphrase}) async {
    final locations = await _storagePaths.resolve();
    final metaStore = _metaStoreFor(locations);
    final meta = metaStore.readSync();
    if (meta == null) {
      throw const DomainError(
        code: DomainErrorCode.vaultLocked,
        message: 'Vault is not initialized.',
      );
    }

    final dek = await _verifyPassphraseAndUnwrapDek(meta, currentPassphrase);
    VaultCryptoIsolate.zeroFill(dek);
    await _executeFivePointWipe(locations, metaStore);
  }

  @override
  Future<void> emergencyWipeVaultWhenLocked({
    String? confirmationToken,
  }) async {
    if (confirmationToken != null &&
        confirmationToken.trim() != requiredEmergencyWipeToken) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Invalid emergency wipe confirmation token.',
        field: 'confirmation_token',
      );
    }
    final locations = await _storagePaths.resolve();
    final metaStore = _metaStoreFor(locations);
    await _executeFivePointWipe(locations, metaStore);
  }

  @override
  Future<void> acknowledgeCorruptionNotice() async {
    final locations = await _storagePaths.resolve();
    final metaStore = _metaStoreFor(locations);
    final meta = metaStore.readSync();
    if (meta != null && meta.pendingCorruptionNotice != null) {
      metaStore.writeSync(meta.copyWith(clearPendingCorruptionNotice: true));
    }
  }

  /// Patch #4: 5-point atomic wipe across DB + sidecars, snapshots,
  /// `vault_meta.json`, [SecureStore], and in-memory DEK + lock controller.
  Future<void> _executeFivePointWipe(
    AppStorageLocations locations,
    VaultMetaStore metaStore,
  ) async {
    // 1. Close active DB + zero-overwrite & delete main DB and sidecar files.
    _clearMemoryAndCloseDb();
    final dbPath = _dbPathFor(locations);
    const suffixes = <String>[
      '',
      '-wal',
      '-shm',
      '.migrating',
      '.migrating-wal',
      '.migrating-shm',
      '.tmp',
    ];
    for (final suffix in suffixes) {
      SecureFileOps.zeroOverwriteAndDeleteSync('$dbPath$suffix');
    }

    // 2. Zero-overwrite & delete ALL encrypted snapshots in snapshotsDirPath.
    final snapshotsDir = Directory(locations.snapshotsDirPath);
    if (snapshotsDir.existsSync()) {
      for (final entity in snapshotsDir.listSync(recursive: true)) {
        if (entity is File) {
          SecureFileOps.zeroOverwriteAndDeleteSync(entity.path);
        }
      }
    }

    // 3. Zero-overwrite & delete vault_meta.json (+ .tmp).
    metaStore.deleteZeroOverwriteSync();

    // 4. Destroy hosted DEK copy in native SecureStore.
    await _secureStore.deleteAll();

    // 5. Ensure DEK is cleared & reset VaultLockController in place to uninitialized.
    _lockController.resetToUninitialized();
  }

  Future<Uint8List> _verifyPassphraseAndUnwrapDek(
    VaultMeta meta,
    String passphrase,
  ) async {
    final kek = await VaultCryptoIsolate.deriveKek(
      passphrase: passphrase,
      salt: meta.saltBytes,
      iterations: meta.kdfIterations,
      engine: _pbkdf2Engine,
    );
    try {
      return await VaultCryptoIsolate.unwrapDek(meta.wrappedDek, kek);
    } finally {
      VaultCryptoIsolate.zeroFill(kek);
    }
  }

  void _ensureCoreSingleRowsSync(EncryptedDatabase db) {
    final nowUtc = PyMath.formatSqliteUtc(_clock());
    db.runInTransaction((Database raw) {
      raw.execute(
        'INSERT OR IGNORE INTO model_params (id, updated_at) VALUES (1, ?);',
        <Object?>[nowUtc],
      );
      raw.execute(
        'INSERT OR IGNORE INTO profile (id, nickname, created_at, updated_at) '
        "VALUES (1, '', ?, ?);",
        <Object?>[nowUtc, nowUtc],
      );
    });
  }

  VaultProfile _readProfileSync(EncryptedDatabase db) {
    final rows = db.rawDb.select(
      'SELECT nickname, birthday, weight_kg, typical_cycle_days, self_regularity, created_at '
      'FROM profile WHERE id = 1;',
    );
    if (rows.isEmpty) {
      return const VaultProfile(nickname: '');
    }
    final row = rows.first;
    final rawBirthday = row['birthday'] as String?;
    final rawWeight = row['weight_kg'];
    final rawTypical = row['typical_cycle_days'];
    return VaultProfile(
      nickname: (row['nickname'] as String?) ?? '',
      birthday: rawBirthday == null ? null : CalendarDate.tryParseStrictIso(rawBirthday),
      weightKg: rawWeight is num ? rawWeight.toDouble() : null,
      typicalCycleDays: rawTypical is num ? rawTypical.toDouble() : null,
      selfRegularity: row['self_regularity'] as String?,
      createdAtUtc: row['created_at'] as String?,
    );
  }

  static void _validateProfilePrior({
    double? typicalCycleDays,
    String? selfRegularity,
  }) {
    if (typicalCycleDays != null &&
        (!typicalCycleDays.isFinite ||
            typicalCycleDays < VaultProfile.minTypicalCycleDays ||
            typicalCycleDays > VaultProfile.maxTypicalCycleDays)) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'typicalCycleDays must be between 18 and 60.',
        field: 'typical_cycle_days',
      );
    }
    if (selfRegularity != null &&
        !VaultProfile.allowedRegularities.contains(selfRegularity)) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message:
            "selfRegularity must be 'regular', 'moderate', or 'irregular'.",
        field: 'self_regularity',
      );
    }
  }

  VaultMetaStore _metaStoreFor(AppStorageLocations locations) =>
      VaultMetaStore(_joinPath(locations.dataDirPath, metaFileName));

  String _dbPathFor(AppStorageLocations locations) =>
      _joinPath(locations.dataDirPath, dbFileName);

  static String _joinPath(String dir, String name) {
    final trimmed = dir.replaceAll(RegExp(r'[/\\]+$'), '');
    return '$trimmed${Platform.pathSeparator}$name';
  }
}
