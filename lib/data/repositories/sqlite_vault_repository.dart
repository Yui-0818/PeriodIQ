// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/data/crypto/vault_meta_store.dart';
import 'package:periodiq/data/db/db_corruption_quarantine.dart';
import 'package:periodiq/data/db/encrypted_database.dart';
import 'package:periodiq/data/db/schema_v3.dart';
import 'package:periodiq/data/prefs/device_prefs_store.dart';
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

/// SQLite-backed implementation of [VaultRepository] managing the two-layer
/// authenticated `VaultMeta v2` envelope, `SchemaV3` `vault_security_state`,
/// no-passphrase escrow, atomic passphrase-change revocation (`SEAM4-003`),
/// hosted-key non-quarantine isolation (`DBM-004`), and 5-point wipe (`DBM-012`).
final class SqliteVaultRepository implements VaultRepository {
  static const String dbFileName = 'periodiq_v4.db';
  static const String metaFileName = 'vault_meta.json';
  static const String hostedDekKey = 'periodiq_vault_dek';
  static const int initialV2MetaEpoch = 2;
  static const String requiredEmergencyWipeToken = 'WIPE VAULT';

  final AppStoragePaths _storagePaths;
  final SecureStore _secureStore;
  final Pbkdf2Engine _pbkdf2Engine;
  final int _kdfIterations;
  final DateTime Function() _clock;
  final MonotonicClock _monotonicClock;
  final bool enableBackgroundTimer;
  final void Function()? _onLockedCallback;

  late VaultLockController _lockController;
  EncryptedDatabase? _db;
  Uint8List? _activeDek;
  int _lifecycleEpoch = 0;

  SqliteVaultRepository({
    required this._storagePaths,
    required this._secureStore,
    Pbkdf2Engine? pbkdf2Engine,
    int kdfIterations = VaultMeta.defaultKdfIterations,
    DateTime Function()? clock,
    MonotonicClock? monotonicClock,
    this.enableBackgroundTimer = false,
    void Function()? onLocked,
  })  : _pbkdf2Engine = pbkdf2Engine ?? Pbkdf2Engine.createPlatformDefault(),
        _kdfIterations = kdfIterations,
        _clock = clock ?? DateTime.now,
        _monotonicClock = monotonicClock ?? _defaultStopwatchElapsed(),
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

  /// Reads the encrypted `dismissed_tz_cycle_start` stored inside SQLCipher
  /// `vault_security_state` (`CRV-001`).
  CalendarDate? getDismissedTzCycleStartSync() {
    final EncryptedDatabase db = requireOpenDatabase();
    final VaultSecurityState sec = SchemaV3.readSecurityState(db.rawDb);
    final String? iso = sec.dismissedTzCycleStart;
    return iso == null ? null : CalendarDate.tryParseStrictIso(iso);
  }

  Future<CalendarDate?> getDismissedTzCycleStart() async =>
      getDismissedTzCycleStartSync();

  /// Persists or clears the encrypted `dismissed_tz_cycle_start` inside
  /// SQLCipher `vault_security_state` (`CRV-001`).
  Future<void> setDismissedTzCycleStart(CalendarDate? cycleStart) async {
    final EncryptedDatabase db = requireOpenDatabase();
    final String nowUtc = PyMath.formatSqliteUtc(_clock());
    db.runInTransaction((Database raw) {
      SchemaV3.upsertDismissedTzCycleStart(
        raw,
        cycleStartIso: cycleStart?.toIso(),
        updatedAtUtc: nowUtc,
      );
    });
  }

  /// Performs a one-shot O(1) migration of any legacy v4.1.0 `tz:<16-hex>`
  /// token from plaintext `device_prefs.json` into encrypted SQLCipher
  /// `vault_security_state` and unconditionally scrubs the plaintext field
  /// (`CRV-001`).
  Future<CalendarDate?> migrateLegacyDismissedTzTokenIfMatched({
    required JsonDevicePrefsRepository devicePrefsStore,
    CalendarDate? latestCycleStart,
  }) async {
    final EncryptedDatabase db = requireOpenDatabase();
    final String? legacyToken =
        await devicePrefsStore.readLegacyDismissedTzToken();
    if (legacyToken == null) {
      await devicePrefsStore.clearLegacyDismissedTzToken();
      return getDismissedTzCycleStartSync();
    }

    CalendarDate? matched;
    final CalendarDate? candidate =
        latestCycleStart ?? _readLatestCycleStartSync(db.rawDb);
    if (candidate != null &&
        JsonDevicePrefsRepository.opaqueCycleStartToken(candidate) ==
            legacyToken) {
      matched = candidate;
      final String nowUtc = PyMath.formatSqliteUtc(_clock());
      db.runInTransaction((Database raw) {
        SchemaV3.upsertDismissedTzCycleStart(
          raw,
          cycleStartIso: candidate.toIso(),
          updatedAtUtc: nowUtc,
        );
      });
    }
    await devicePrefsStore.clearLegacyDismissedTzToken();
    return matched ?? getDismissedTzCycleStartSync();
  }

  static MonotonicClock _defaultStopwatchElapsed() {
    final Stopwatch stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  VaultLockController _newController({
    required VaultState initialState,
    required bool noPassphraseEnabled,
  }) {
    return VaultLockController(
      clock: _clock,
      monotonicClock: _monotonicClock,
      initialState: initialState,
      noPassphraseEnabled: noPassphraseEnabled,
      enableBackgroundTimer: enableBackgroundTimer,
      onLockCallback: _handleControllerLocked,
    );
  }

  void _handleControllerLocked() {
    _clearMemoryAndCloseDb();
    _onLockedCallback?.call();
  }

  void _clearMemoryAndCloseDb() {
    _lifecycleEpoch++;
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
    final VaultMeta? meta;
    try {
      meta = metaStore.readSync();
    } on FormatException {
      // Fail closed without leaking raw FormatException (`DBM-019`).
      _lockController.setNoPassphraseEnabled(false);
      return VaultStatusSnapshot(
        state: VaultState.locked,
        noPassphraseEnabled: false,
        pendingCorruptionNotice:
            'Encrypted vault metadata could not be verified.',
      );
    }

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
    bool metaWritten = false;
    try {
      final VaultMeta meta = await VaultMetaStore.buildSignedMetaV2(
        dek: dek,
        kek: kek,
        salt: salt,
        kdfIterations: _kdfIterations,
        metaEpoch: initialV2MetaEpoch,
        noPassphraseEnabled: false,
      );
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
        SchemaV3.upsertMetaEpoch(
          raw,
          metaEpoch: initialV2MetaEpoch,
          updatedAtUtc: nowUtc,
        );
      });

      metaStore.writeSync(meta);
      metaWritten = true;

      // Read profile before committing unlocked state (`DBM-006`).
      final VaultProfile profile = _readProfileSync(openedDb);

      _clearMemoryAndCloseDb();
      _db = openedDb;
      openedDb = null;
      _activeDek = dek;
      _lockController.setNoPassphraseEnabled(false);
      _lockController.onUnlocked();

      return profile;
    } catch (_) {
      openedDb?.close();
      if (!metaWritten) {
        _deleteDbAndSidecarsBestEffort(dbPath);
      }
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

    // NOTE (`CRV-010`): PassphrasePolicy is intentionally NOT enforced here.
    final kek = await VaultCryptoIsolate.deriveKek(
      passphrase: passphrase,
      salt: meta.saltBytes,
      iterations: meta.kdfIterations,
      engine: _pbkdf2Engine,
    );
    final Uint8List? upgradeV2Kek =
        (meta.schemaVersion == VaultMeta.legacySchemaVersion ||
                meta.metaEpoch < initialV2MetaEpoch)
            ? Uint8List.fromList(kek)
            : null;
    final Uint8List dek;
    try {
      dek = await VaultCryptoIsolate.unwrapDek(
        meta.wrappedDek,
        kek,
        aad: meta.dekAad,
      );
      if (!await VaultMetaStore.verifyMetaMac(meta, dek)) {
        VaultCryptoIsolate.zeroFill(dek);
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'vaultMetaMacInvalid: Envelope metadata MAC check failed.',
          field: 'vault_meta',
        );
      }
    } catch (_) {
      if (upgradeV2Kek != null) {
        VaultCryptoIsolate.zeroFill(upgradeV2Kek);
      }
      rethrow;
    } finally {
      VaultCryptoIsolate.zeroFill(kek);
    }

    try {
      return await _finishUnlockWithDek(
        locations: locations,
        metaStore: metaStore,
        meta: meta,
        dek: dek,
        allowQuarantine: true,
        upgradeV1Kek: upgradeV2Kek,
      );
    } finally {
      if (upgradeV2Kek != null) {
        VaultCryptoIsolate.zeroFill(upgradeV2Kek);
      }
    }
  }

  /// Unlocks the vault using the DEK copy escrowed in [SecureStore] when
  /// no-passphrase view is enabled.
  ///
  /// CRITICAL (`DBM-004`): NEVER routes unverified escrowed keys into
  /// [DbCorruptionQuarantine]. On `SQLITE_NOTADB` / `SQLITE_CORRUPT`, deletes
  /// the bad hosted key, disables no-passphrase mode, and throws
  /// [DomainErrorCode.vaultLocked] so the user falls back cleanly to passphrase
  /// unlock with ZERO false quarantine.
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

    final Uint8List? hostedDek;
    try {
      hostedDek = await _secureStore.readBytes(hostedDekKey);
    } catch (_) {
      // Fail closed without deleting on read exception (`ERR-06`); next
      // passphrase unlock reconciles `noPassphraseEnabled = false` (`DATA-007`).
      _lockController.setNoPassphraseEnabled(false);
      throw const DomainError(
        code: DomainErrorCode.vaultLocked,
        message:
            'Hosted vault key could not be read; please unlock with passphrase.',
      );
    }
    if (hostedDek == null ||
        hostedDek.length != VaultCryptoIsolate.dekLengthBytes) {
      if (hostedDek != null) {
        VaultCryptoIsolate.zeroFill(hostedDek);
      }
      await _secureStore.delete(hostedDekKey);
      _lockController.setNoPassphraseEnabled(false);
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
      allowQuarantine: false,
      verifyMacAfterOpen: meta.schemaVersion == VaultMeta.currentSchemaVersion,
      upgradeV1Kek: null,
    );
  }

  Future<VaultStatusSnapshot> _finishUnlockWithDek({
    required AppStorageLocations locations,
    required VaultMetaStore metaStore,
    required VaultMeta meta,
    required Uint8List dek,
    required bool allowQuarantine,
    bool verifyMacAfterOpen = false,
    required Uint8List? upgradeV1Kek,
  }) async {
    _clearMemoryAndCloseDb();
    final String dbPath = _dbPathFor(locations);
    EncryptedDatabase? openedDb;
    try {
      // Recover orphaned .migrating staging DB or fail closed before opening
      // so crash windows never create an empty database (`DBM-002`).
      _recoverPendingRenameOrFailClosed(dbPath: dbPath, meta: meta);

      final bool dbExistedBeforeOpen = File(dbPath).existsSync();
      bool recoveredFromCorruption = false;

      if (allowQuarantine) {
        final QuarantineOpenResult result =
            await DbCorruptionQuarantine.openOrRecover(
          dbPath: dbPath,
          dek: dek,
          metaStore: metaStore,
          clock: _clock,
        );
        openedDb = result.database;
        recoveredFromCorruption = result.recoveredFromCorruption;
      } else {
        try {
          openedDb = EncryptedDatabase.openEncrypted(dbPath: dbPath, dek: dek);
        } catch (e) {
          if (DbCorruptionQuarantine.isConfirmedCorruptionError(e)) {
            // Bad/stale hosted key (`DBM-004`): destroy ONLY the escrowed key,
            // leave periodiq_v4.db untouched, and fall back to passphrase unlock.
            await _secureStore.delete(hostedDekKey);
            if (meta.schemaVersion == VaultMeta.legacySchemaVersion) {
              metaStore.writeSync(meta.copyWith(noPassphraseEnabled: false));
            }
            _lockController.setNoPassphraseEnabled(false);
            throw const DomainError(
              code: DomainErrorCode.vaultLocked,
              message:
                  'Hosted vault key failed verification; please unlock with passphrase.',
            );
          }
          rethrow;
        }
      }

      // Reload meta in case quarantine updated pendingCorruptionNotice.
      VaultMeta effectiveMeta = metaStore.readSync() ?? meta;

      // On the hosted-key path, verify Layer-2 MAC AFTER confirming the key
      // actually opens periodiq_v4.db so a bad escrowed key triggers safe
      // key-deletion fallback rather than being misclassified as meta tamper.
      if (verifyMacAfterOpen &&
          !await VaultMetaStore.verifyMetaMac(effectiveMeta, dek)) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'vaultMetaMacInvalid: Envelope metadata MAC check failed.',
          field: 'vault_meta',
        );
      }

      _ensureCoreSingleRowsSync(openedDb);
      final VaultSecurityState secState =
          SchemaV3.readSecurityState(openedDb.rawDb);
      final String nowUtc = PyMath.formatSqliteUtc(_clock());

      // Anti-rollback enforcement (`CRV-002`).
      if (effectiveMeta.metaEpoch < secState.metaEpoch) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message:
              'vaultMetaRollbackDetected: Vault metadata epoch is older than database state.',
          field: 'vault_meta',
        );
      }
      if (effectiveMeta.metaEpoch > secState.metaEpoch) {
        openedDb.runInTransaction((Database raw) {
          SchemaV3.upsertMetaEpoch(
            raw,
            metaEpoch: effectiveMeta.metaEpoch,
            updatedAtUtc: nowUtc,
          );
        });
      }

      // Transition pending_rename -> active once DB opens cleanly (`DBM-002`).
      if (effectiveMeta.migrationStage == VaultMeta.stagePendingRename) {
        effectiveMeta = effectiveMeta.copyWith(
          migrationStage: VaultMeta.stageActive,
        );
        if (effectiveMeta.schemaVersion == VaultMeta.currentSchemaVersion) {
          effectiveMeta = await VaultMetaStore.signMetaV2(effectiveMeta, dek);
        }
        metaStore.writeSync(effectiveMeta);
      }

      // Post-unlock marker-verified legacy cleanup (`DBM-002`).
      if (effectiveMeta.migrationPendingLegacyCleanup &&
          !recoveredFromCorruption) {
        final bool markerVerified = effectiveMeta.migrationMarkerId != null
            ? secState.migrationMarkerId == effectiveMeta.migrationMarkerId
            : dbExistedBeforeOpen;
        if (markerVerified) {
          try {
            _wipeLegacyFilesBestEffort(locations.legacyV3DbPath);
            effectiveMeta = effectiveMeta.copyWith(
              migrationPendingLegacyCleanup: false,
            );
            if (effectiveMeta.schemaVersion == VaultMeta.currentSchemaVersion) {
              effectiveMeta =
                  await VaultMetaStore.signMetaV2(effectiveMeta, dek);
            }
            metaStore.writeSync(effectiveMeta);
          } catch (_) {
            // Retain migrationPendingLegacyCleanup for retry on next unlock.
          }
        }
      }

      // Reconcile desynchronized noPassphraseEnabled on passphrase unlock when
      // hosted DEK is missing or mismatched (`DATA-007`, restores `V4-D03`
      // 300s auto-lock).
      if (allowQuarantine && effectiveMeta.noPassphraseEnabled) {
        Uint8List? hosted;
        try {
          hosted = await _secureStore.readBytes(hostedDekKey);
        } catch (_) {
          // Treat KeyStore/DPAPI read failure (e.g. KeyPermanentlyInvalidated)
          // as missing/invalid so passphrase unlock never locks out (`ERR-06`,
          // `DATA-007`).
          hosted = null;
        }
        bool matches = false;
        try {
          matches = hosted != null &&
              hosted.length == VaultCryptoIsolate.dekLengthBytes &&
              VaultCryptoIsolate.constantTimeEquals(hosted, dek);
        } finally {
          if (hosted != null) {
            VaultCryptoIsolate.zeroFill(hosted);
          }
        }
        if (!matches) {
          try {
            await _secureStore.delete(hostedDekKey);
          } catch (_) {
            // Best-effort cleanup of stale/missing hosted key during reconcile.
          }
          effectiveMeta = effectiveMeta.copyWith(noPassphraseEnabled: false);
          if (effectiveMeta.schemaVersion == VaultMeta.currentSchemaVersion) {
            effectiveMeta =
                await VaultMetaStore.signMetaV2(effectiveMeta, dek);
          }
          metaStore.writeSync(effectiveMeta);
        }
      }

      // Transparent v4.1.0 VaultMeta v1 -> v2 upgrade (and epoch >= 2 bump so
      // stripping v2 down to v1 fails closed with vaultMetaRollbackDetected on
      // hosted-key unlock) strictly on authenticated passphrase unlock (`L-03`,
      // `DATA-006`).
      if ((effectiveMeta.schemaVersion == VaultMeta.legacySchemaVersion ||
              effectiveMeta.metaEpoch < initialV2MetaEpoch) &&
          upgradeV1Kek != null) {
        final int upgradedEpoch =
            math.max(initialV2MetaEpoch, secState.metaEpoch);
        effectiveMeta = await VaultMetaStore.buildSignedMetaV2(
          dek: dek,
          kek: upgradeV1Kek,
          salt: effectiveMeta.saltBytes,
          kdfIterations: effectiveMeta.kdfIterations,
          metaEpoch: upgradedEpoch,
          noPassphraseEnabled: effectiveMeta.noPassphraseEnabled,
          migrationStage: VaultMeta.stageActive,
          migrationPendingLegacyCleanup:
              effectiveMeta.migrationPendingLegacyCleanup,
          migrationMarkerId: effectiveMeta.migrationMarkerId,
          pendingCorruptionNotice: effectiveMeta.pendingCorruptionNotice,
        );
        metaStore.writeSync(effectiveMeta);
        if (upgradedEpoch > secState.metaEpoch) {
          openedDb.runInTransaction((Database raw) {
            SchemaV3.upsertMetaEpoch(
              raw,
              metaEpoch: upgradedEpoch,
              updatedAtUtc: nowUtc,
            );
          });
        }
      }

      // One-shot v4.1.0 legacy `tz:` token migration & scrub (`CRV-001`).
      await _migrateLegacyTzTokenBestEffort(openedDb.rawDb, nowUtc);

      // Build status snapshot BEFORE flipping unlocked state so any read error
      // never leaves vault unlocked with zeroed DEK (`DBM-006`).
      final VaultProfile profile = _readProfileSync(openedDb);
      final VaultStatusSnapshot snapshot = VaultStatusSnapshot(
        state: VaultState.unlocked,
        noPassphraseEnabled: effectiveMeta.noPassphraseEnabled,
        nickname: profile.nickname,
        pendingCorruptionNotice: effectiveMeta.pendingCorruptionNotice,
      );

      _db = openedDb;
      openedDb = null;
      _activeDek = dek;
      _lockController.setNoPassphraseEnabled(effectiveMeta.noPassphraseEnabled);
      _lockController.onUnlocked();
      return snapshot;
    } catch (_) {
      openedDb?.close();
      _clearMemoryAndCloseDb();
      VaultCryptoIsolate.zeroFill(dek);
      _lockController.lockNow();
      rethrow;
    }
  }

  void _recoverPendingRenameOrFailClosed({
    required String dbPath,
    required VaultMeta meta,
  }) {
    final File dbFile = File(dbPath);
    if (dbFile.existsSync()) {
      return;
    }
    final String stagedPath = '$dbPath.migrating';
    final File stagedFile = File(stagedPath);
    if (stagedFile.existsSync() &&
        meta.migrationStage == VaultMeta.stagePendingRename) {
      for (final String sidecar in const <String>['-wal', '-shm', '-journal']) {
        final File srcSide = File('$stagedPath$sidecar');
        final File dstSide = File('$dbPath$sidecar');
        if (srcSide.existsSync() && !dstSide.existsSync()) {
          srcSide.renameSync(dstSide.path);
        }
      }
      stagedFile.renameSync(dbPath);
      return;
    }
    if (meta.migrationStage == VaultMeta.stagePendingRename ||
        meta.migrationMarkerId != null) {
      throw const DomainError(
        code: DomainErrorCode.legacyMigrationFailed,
        message:
            'Migrated database file is missing; refusing to create an empty vault.',
      );
    }
  }

  Future<void> _migrateLegacyTzTokenBestEffort(
    Database raw,
    String nowUtc,
  ) async {
    try {
      final JsonDevicePrefsRepository devicePrefsStore =
          JsonDevicePrefsRepository(storagePaths: _storagePaths);
      final String? legacyToken =
          await devicePrefsStore.readLegacyDismissedTzToken();
      if (legacyToken == null) {
        return;
      }
      final CalendarDate? latest = _readLatestCycleStartSync(raw);
      if (latest != null &&
          JsonDevicePrefsRepository.opaqueCycleStartToken(latest) ==
              legacyToken) {
        raw.execute('BEGIN IMMEDIATE;');
        try {
          SchemaV3.upsertDismissedTzCycleStart(
            raw,
            cycleStartIso: latest.toIso(),
            updatedAtUtc: nowUtc,
          );
          raw.execute('COMMIT;');
        } catch (_) {
          try {
            raw.execute('ROLLBACK;');
          } catch (_) {}
          rethrow;
        }
      }
      await devicePrefsStore.clearLegacyDismissedTzToken();
    } catch (_) {
      // Never block vault unlock on best-effort device_prefs cleanup.
    }
  }

  @override
  Future<void> lock() async {
    _clearMemoryAndCloseDb();
    _lockController.lockNow();
  }

  /// Atomically revokes any OS-escrowed DEK (`_secureStore.delete(hostedDekKey)`
  /// — NEVER `deleteAll()`!), flips `noPassphraseEnabled = false`, increments
  /// `metaEpoch` in both `VaultMeta v2` and SQLCipher `vault_security_state`,
  /// and re-wraps the DEK under [newPassphrase] (`SEAM4-003`, `CRV-002`).
  @override
  Future<void> changePassphrase({
    required String currentPassphrase,
    required String newPassphrase,
  }) async {
    final int startEpoch = _lifecycleEpoch;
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
      if (_lifecycleEpoch != startEpoch) {
        throw const DomainError(
          code: DomainErrorCode.vaultLocked,
          message: 'Vault state changed during passphrase update.',
        );
      }
      PassphrasePolicy.validate(newPassphrase);

      final int initialDbEpoch;
      EncryptedDatabase? readDb;
      bool ownsReadDb = false;
      try {
        if (_db != null && !_db!.isClosed) {
          readDb = _db!;
        } else {
          // Direct locked call: open bare encrypted DB without quarantine.
          readDb = EncryptedDatabase.openEncrypted(
            dbPath: _dbPathFor(locations),
            dek: dek,
          );
          ownsReadDb = true;
        }
        initialDbEpoch = SchemaV3.readSecurityState(readDb.rawDb).metaEpoch;
      } finally {
        if (ownsReadDb) {
          readDb?.close();
        }
      }

      if (meta.metaEpoch < initialDbEpoch) {
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message:
              'vaultMetaRollbackDetected: Vault metadata epoch is older than database state.',
          field: 'vault_meta',
        );
      }

      final int nextEpoch = math.max(meta.metaEpoch, initialDbEpoch) + 1;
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
        // Guard against concurrent lock/unlock/wipe across PBKDF2 #2 (`BRG-003`).
        if (_lifecycleEpoch != startEpoch) {
          throw const DomainError(
            code: DomainErrorCode.vaultLocked,
            message: 'Vault state changed during passphrase update.',
          );
        }
        final VaultMeta? freshMeta = metaStore.readSync();
        if (freshMeta == null || freshMeta.metaEpoch != meta.metaEpoch) {
          throw const DomainError(
            code: DomainErrorCode.vaultLocked,
            message: 'Vault metadata changed during passphrase update.',
          );
        }

        // Revoke hosted DEK FIRST before mutating vault_meta.json or DB (`SEAM4-003`).
        // If this throws, old passphrase remains valid and zero half-rekey occurs.
        await _secureStore.delete(hostedDekKey);

        if (_lifecycleEpoch != startEpoch) {
          throw const DomainError(
            code: DomainErrorCode.vaultLocked,
            message: 'Vault state changed during passphrase update.',
          );
        }

        final VaultMeta updatedMeta = await VaultMetaStore.buildSignedMetaV2(
          dek: dek,
          kek: newKek,
          salt: newSalt,
          kdfIterations: _kdfIterations,
          metaEpoch: nextEpoch,
          noPassphraseEnabled: false,
          migrationStage: VaultMeta.stageActive,
          migrationPendingLegacyCleanup:
              freshMeta.migrationPendingLegacyCleanup,
          migrationMarkerId: freshMeta.migrationMarkerId,
          pendingCorruptionNotice: freshMeta.pendingCorruptionNotice,
        );

        if (_lifecycleEpoch != startEpoch) {
          throw const DomainError(
            code: DomainErrorCode.vaultLocked,
            message: 'Vault state changed during passphrase update.',
          );
        }

        // Never reuse a stale `targetDb` handle captured before PBKDF2 #2.
        EncryptedDatabase? writeDb;
        bool ownsWriteDb = false;
        bool metaWritten = false;
        try {
          if (_db != null && !_db!.isClosed) {
            writeDb = _db!;
          } else {
            writeDb = EncryptedDatabase.openEncrypted(
              dbPath: _dbPathFor(locations),
              dek: dek,
            );
            ownsWriteDb = true;
          }
          final VaultSecurityState currentSec =
              SchemaV3.readSecurityState(writeDb.rawDb);
          if (freshMeta.metaEpoch < currentSec.metaEpoch) {
            throw const DomainError(
              code: DomainErrorCode.validationError,
              message:
                  'vaultMetaRollbackDetected: Vault metadata epoch is older than database state.',
              field: 'vault_meta',
            );
          }

          metaStore.writeSync(updatedMeta);
          metaWritten = true;

          final String nowUtc = PyMath.formatSqliteUtc(_clock());
          writeDb.runInTransaction((Database raw) {
            SchemaV3.upsertMetaEpoch(
              raw,
              metaEpoch: nextEpoch,
              updatedAtUtc: nowUtc,
            );
          });
          _lockController.setNoPassphraseEnabled(false);
        } catch (_) {
          if (metaWritten) {
            try {
              metaStore.writeSync(freshMeta);
            } catch (_) {}
          }
          rethrow;
        } finally {
          if (ownsWriteDb) {
            writeDb?.close();
          }
        }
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
    bool wroteHostedKey = false;
    try {
      await _secureStore.writeBytes(hostedDekKey, dek);
      wroteHostedKey = true;

      VaultMeta updated = meta.copyWith(noPassphraseEnabled: true);
      if (updated.schemaVersion == VaultMeta.currentSchemaVersion) {
        updated = await VaultMetaStore.signMetaV2(updated, dek);
      }
      metaStore.writeSync(updated);
      _lockController.setNoPassphraseEnabled(true);
    } catch (_) {
      // Roll back escrowed DEK if metadata write fails (`DBM-019`).
      if (wroteHostedKey) {
        try {
          await _secureStore.delete(hostedDekKey);
        } catch (_) {}
      }
      rethrow;
    } finally {
      VaultCryptoIsolate.zeroFill(dek);
    }
  }

  @override
  Future<void> disableNoPassphraseView() async {
    Uint8List? signingDek;
    bool ownsSigningDek = false;
    if (_activeDek != null) {
      signingDek = _activeDek;
    } else {
      Uint8List? hosted;
      try {
        hosted = await _secureStore.readBytes(hostedDekKey);
      } catch (_) {
        // Still proceed to delete(hostedDekKey) and clear controller flag
        // without corrupting vault_meta.json (`ERR-06`, `DATA-004`).
        hosted = null;
      }
      if (hosted != null &&
          hosted.length == VaultCryptoIsolate.dekLengthBytes) {
        signingDek = hosted;
        ownsSigningDek = true;
      } else if (hosted != null) {
        VaultCryptoIsolate.zeroFill(hosted);
      }
    }

    try {
      final locations = await _storagePaths.resolve();
      final metaStore = _metaStoreFor(locations);
      final meta = metaStore.readSync();
      // When locked and signing with OS-escrowed DEK (`ownsSigningDek`),
      // verify `verifyMetaMac` BEFORE re-signing so a stale/corrupted hosted
      // key can never overwrite `vault_meta.json` (`DATA-004`).
      bool canSignMeta = true;
      if (meta != null &&
          meta.schemaVersion == VaultMeta.currentSchemaVersion &&
          ownsSigningDek &&
          signingDek != null) {
        canSignMeta = await VaultMetaStore.verifyMetaMac(meta, signingDek);
      }

      // Delete ONLY the hosted DEK key (never `deleteAll()`, `SEAM4-003`).
      await _secureStore.delete(hostedDekKey);

      if (meta != null) {
        VaultMeta updated = meta.copyWith(noPassphraseEnabled: false);
        if (updated.schemaVersion == VaultMeta.currentSchemaVersion) {
          if (signingDek != null && canSignMeta) {
            updated = await VaultMetaStore.signMetaV2(updated, signingDek);
            metaStore.writeSync(updated);
          }
        } else {
          metaStore.writeSync(updated);
        }
      }
      _lockController.setNoPassphraseEnabled(false);
    } finally {
      if (ownsSigningDek && signingDek != null) {
        VaultCryptoIsolate.zeroFill(signingDek);
      }
    }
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

  /// Emergency 5-point wipe allowed strictly while locked (`BRG-002`).
  ///
  /// Keeps [requireConfirmationToken] defaulting to `false` temporarily so
  /// M4's `vault_session_notifier.dart:424` keeps compiling until M4 passes
  /// `requireConfirmationToken: true` — while unconditionally enforcing
  /// `!isUnlocked && _db == null && _activeDek == null` and rejecting any
  /// wrong non-null [confirmationToken].
  @override
  Future<void> emergencyWipeVaultWhenLocked({
    String? confirmationToken,
    bool requireConfirmationToken = false,
  }) async {
    if (isUnlocked || _db != null || _activeDek != null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Emergency wipe is only permitted while the vault is locked.',
        field: 'vault_state',
      );
    }
    if (requireConfirmationToken && confirmationToken == null) {
      throw const DomainError(
        code: DomainErrorCode.validationError,
        message: 'Emergency wipe confirmation token is required.',
        field: 'confirmation_token',
      );
    }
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
    if (meta == null || meta.pendingCorruptionNotice == null) {
      return;
    }
    VaultMeta updated = meta.copyWith(clearPendingCorruptionNotice: true);
    if (updated.schemaVersion == VaultMeta.currentSchemaVersion) {
      requireOpenDatabase();
      updated = await VaultMetaStore.signMetaV2(updated, _activeDek!);
    }
    metaStore.writeSync(updated);
  }

  /// 5-point best-effort wipe across DB + sidecars + `.corrupt-*` (`DBM-012`),
  /// snapshots, `vault_meta.json`, [SecureStore], and RAM DEK + lock state.
  /// Continues across all 5 points even if one file is locked, aggregating
  /// errors afterwards (`DBM-019`).
  Future<void> _executeFivePointWipe(
    AppStorageLocations locations,
    VaultMetaStore metaStore,
  ) async {
    final List<Object> errors = <Object>[];

    // 1. Close active DB + zero-overwrite & delete main DB, sidecars, .corrupt-*.
    try {
      _clearMemoryAndCloseDb();
    } catch (e) {
      errors.add(e);
    }

    final dbPath = _dbPathFor(locations);
    const suffixes = <String>[
      '',
      '-wal',
      '-shm',
      '-journal',
      '.migrating',
      '.migrating-wal',
      '.migrating-shm',
      '.migrating-journal',
      '.tmp',
    ];
    for (final suffix in suffixes) {
      try {
        SecureFileOps.zeroOverwriteAndDeleteSync('$dbPath$suffix');
      } catch (e) {
        errors.add(e);
      }
    }

    // Also zero-overwrite & delete quarantined `.corrupt-*` and random `.tmp` files.
    final Directory dataDir = Directory(locations.dataDirPath);
    if (dataDir.existsSync()) {
      final RegExp dbArtifactPattern = RegExp(
        '^${RegExp.escape(dbFileName)}(?:|-wal|-shm|-journal)\\.corrupt-|^${RegExp.escape(dbFileName)}\\.[0-9a-f]{16}\\.tmp\$',
      );
      try {
        for (final FileSystemEntity entity in dataDir.listSync(followLinks: false)) {
          if (entity is File) {
            final String name =
                entity.path.replaceAll('\\', '/').split('/').last;
            if (dbArtifactPattern.hasMatch(name)) {
              try {
                SecureFileOps.zeroOverwriteAndDeleteSync(entity.path);
              } catch (e) {
                errors.add(e);
              }
            }
          }
        }
      } catch (e) {
        errors.add(e);
      }
    }

    // 2. Zero-overwrite & delete ALL encrypted snapshots in snapshotsDirPath.
    final snapshotsDir = Directory(locations.snapshotsDirPath);
    if (snapshotsDir.existsSync()) {
      try {
        for (final entity in snapshotsDir.listSync(recursive: true, followLinks: false)) {
          if (entity is File) {
            try {
              SecureFileOps.zeroOverwriteAndDeleteSync(entity.path);
            } catch (e) {
              errors.add(e);
            }
          }
        }
      } catch (e) {
        errors.add(e);
      }
    }

    // 3. Zero-overwrite & delete vault_meta.json (+ .tmp / random .<16-hex>.tmp).
    try {
      metaStore.deleteZeroOverwriteSync();
    } catch (e) {
      errors.add(e);
    }

    // 4. Destroy hosted DEK copy in native SecureStore (full-wipe scope).
    try {
      await _secureStore.deleteAll();
    } catch (e) {
      errors.add(e);
    }

    // 5. Ensure DEK is cleared & reset VaultLockController in place to uninitialized.
    _lockController.resetToUninitialized();

    if (errors.isNotEmpty) {
      throw errors.first;
    }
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
      final Uint8List dek = await VaultCryptoIsolate.unwrapDek(
        meta.wrappedDek,
        kek,
        aad: meta.dekAad,
      );
      if (!await VaultMetaStore.verifyMetaMac(meta, dek)) {
        VaultCryptoIsolate.zeroFill(dek);
        throw const DomainError(
          code: DomainErrorCode.validationError,
          message: 'vaultMetaMacInvalid: Envelope metadata MAC check failed.',
          field: 'vault_meta',
        );
      }
      return dek;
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
      raw.execute(
        'INSERT OR IGNORE INTO vault_security_state (id, meta_epoch, updated_at) '
        'VALUES (1, 1, ?);',
        <Object?>[nowUtc],
      );
    });
  }

  static CalendarDate? _readLatestCycleStartSync(Database raw) {
    final ResultSet rows = raw.select(
      'SELECT period_start FROM cycles ORDER BY period_start DESC LIMIT 1;',
    );
    if (rows.isEmpty) {
      return null;
    }
    final String? iso = rows.first['period_start'] as String?;
    return iso == null ? null : CalendarDate.tryParseStrictIso(iso);
  }

  static void _deleteDbAndSidecarsBestEffort(String dbPath) {
    for (final String suffix in const <String>['', '-wal', '-shm', '-journal']) {
      try {
        SecureFileOps.zeroOverwriteAndDeleteSync('$dbPath$suffix');
      } catch (_) {}
    }
  }

  static void _wipeLegacyFilesBestEffort(String legacyDbPath) {
    SecureFileOps.zeroOverwriteAndDeleteSync(legacyDbPath);
    SecureFileOps.zeroOverwriteAndDeleteSync('$legacyDbPath-wal');
    SecureFileOps.zeroOverwriteAndDeleteSync('$legacyDbPath-shm');
    SecureFileOps.zeroOverwriteAndDeleteSync('$legacyDbPath-journal');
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
      birthday: rawBirthday == null
          ? null
          : CalendarDate.tryParseStrictIso(rawBirthday),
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
