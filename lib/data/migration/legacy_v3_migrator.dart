// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/data/crypto/vault_meta_store.dart';
import 'package:periodiq/data/db/encrypted_database.dart';
import 'package:periodiq/data/db/schema_v3.dart';
import 'package:periodiq/data/migration/legacy_v3_password_verifier.dart';
import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:periodiq/domain/entities/daily_journal.dart';
import 'package:periodiq/domain/entities/weight_log.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/rules/daily_record_gate.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';
import 'package:sqlite3/sqlite3.dart';

/// Migrates a plaintext v3 `app.db` account into an encrypted SQLCipher-v4
/// `periodiq_v4.db` vault (`SchemaV3`, `VaultMeta v2`) with:
/// - Fail-closed multi-user protection (`DBM-001`, default `deferCleanup`)
/// - Crash-safe 2-phase commit (`pending_rename` + 128-bit `migrationMarkerId`,
///   `DBM-002`)
/// - Strict date normalization before staging commit (`DBM-010`)
/// - Isolated post-commit legacy wipe (`DBM-011`) incl. cold `-journal` (`DBM-012`)
/// - Concurrency mutex, busy-status reporting & journal truncation count (`DBM-018`)
final class LegacyV3Migrator implements LegacyMigrationRepository {
  static const String v4DbFileName = 'periodiq_v4.db';
  static const String metaFileName = 'vault_meta.json';
  static const String stagedSuffix = '.migrating';
  static const int _sqliteBusy = 5;
  static const int _sqliteLocked = 6;

  final AppStoragePaths _storagePaths;
  final Pbkdf2Engine _pbkdf2Engine;
  final LegacyV3PasswordVerifier _verifier;
  final int _v4KdfIterations;
  final DateTime Function() _clock;

  bool _migrationInProgress = false;
  bool _lastInspectWasBusy = false;

  LegacyV3Migrator({
    required this._storagePaths,
    Pbkdf2Engine? pbkdf2Engine,
    LegacyV3PasswordVerifier? verifier,
    int v4KdfIterations = VaultMeta.defaultKdfIterations,
    DateTime Function()? clock,
  })  : _pbkdf2Engine = pbkdf2Engine ?? Pbkdf2Engine.createPlatformDefault(),
        _verifier = verifier ??
            LegacyV3PasswordVerifier(
              pbkdf2Engine:
                  pbkdf2Engine ?? Pbkdf2Engine.createPlatformDefault(),
            ),
        _v4KdfIterations = v4KdfIterations,
        _clock = clock ?? DateTime.now {
    if (v4KdfIterations < Pbkdf2Engine.minIterations ||
        v4KdfIterations > Pbkdf2Engine.maxIterations) {
      throw RangeError.range(
        v4KdfIterations,
        Pbkdf2Engine.minIterations,
        Pbkdf2Engine.maxIterations,
        'v4KdfIterations',
      );
    }
  }

  /// `true` when the most recent [inspectLegacyCandidates] call encountered
  /// `SQLITE_BUSY` / `SQLITE_LOCKED` instead of an empty or missing database.
  bool get lastInspectWasBusy => _lastInspectWasBusy;

  /// Finishes an interrupted legacy wipe ONLY when safe (`DBM-002`):
  /// - Refuses blind pre-unlock wipe whenever `migrationStage == 'pending_rename'`
  ///   or `migrationMarkerId != null` (must be verified post-unlock against
  ///   encrypted `vault_security_state.migration_marker_id` in
  ///   `SqliteVaultRepository`).
  /// - For legacy `schemaVersion == 1` metadata without a marker, wipes only if
  ///   `periodiq_v4.db` exists and no orphaned `.migrating` staging file remains.
  @override
  Future<bool> completePendingLegacyCleanupIfNeeded() async {
    final locations = await _storagePaths.resolve();
    final metaStore = VaultMetaStore(_metaPath(locations));
    final VaultMeta? meta;
    try {
      meta = metaStore.readSync();
    } catch (_) {
      return false;
    }
    if (meta == null || !meta.migrationPendingLegacyCleanup) {
      return false;
    }
    // `VaultMeta v2` updates must be signed by DEK post-unlock; any record
    // carrying a migration marker or pending_rename must also verify its DB
    // marker post-unlock before wiping legacy app.db (`DBM-002`, `CRV-002`).
    if (meta.schemaVersion != VaultMeta.legacySchemaVersion ||
        meta.migrationStage == VaultMeta.stagePendingRename ||
        meta.migrationMarkerId != null) {
      return false;
    }
    final String v4DbPath = _v4DbPath(locations);
    if (!File(v4DbPath).existsSync() ||
        File('$v4DbPath$stagedSuffix').existsSync()) {
      return false;
    }

    try {
      _wipeLegacyFilesSync(locations.legacyV3DbPath);
      metaStore.writeSync(meta.copyWith(migrationPendingLegacyCleanup: false));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Inspects `legacyV3DbPath` read-only when neither `periodiq_v4.db` nor
  /// `vault_meta.json` exists (`DBM-018`).
  ///
  /// Missing, empty (0-user), missing-table, or corrupt/unreadable legacy
  /// `app.db` files never throw or block startup.
  @override
  Future<List<LegacyUserCandidate>> inspectLegacyCandidates() async {
    _lastInspectWasBusy = false;
    final locations = await _storagePaths.resolve();
    if (File(_v4DbPath(locations)).existsSync() ||
        VaultMetaStore(_metaPath(locations)).existsSync()) {
      return const <LegacyUserCandidate>[];
    }

    final legacyFile = File(locations.legacyV3DbPath);
    if (!legacyFile.existsSync()) {
      return const <LegacyUserCandidate>[];
    }

    Database? legacyDb;
    try {
      legacyDb = EncryptedDatabase.openPlaintextReadOnly(
        locations.legacyV3DbPath,
      );
      legacyDb.execute('PRAGMA busy_timeout = 2000;');
      if (!_tableExistsSync(legacyDb, 'users')) {
        return const <LegacyUserCandidate>[];
      }

      final userCols = _tableColumnsSync(legacyDb, 'users');
      if (!userCols.contains('id') ||
          !userCols.contains('username') ||
          !userCols.contains('password_hash')) {
        return const <LegacyUserCandidate>[];
      }

      final hasNickname = userCols.contains('nickname');
      final hasCreatedAt = userCols.contains('created_at');
      final hasCycles = _tableExistsSync(legacyDb, 'cycles') &&
          _tableColumnsSync(legacyDb, 'cycles').contains('user_id');
      final hasJournal = _tableExistsSync(legacyDb, 'daily_journal') &&
          _tableColumnsSync(legacyDb, 'daily_journal').contains('user_id');

      final userRows = legacyDb.select('SELECT * FROM users ORDER BY id ASC;');
      if (userRows.isEmpty) {
        return const <LegacyUserCandidate>[];
      }

      final candidates = <LegacyUserCandidate>[];
      for (final row in userRows) {
        final Object? rawId = row['id'];
        if (rawId is! num) {
          continue;
        }
        final id = rawId.toInt();
        final username = row['username']?.toString() ?? '';
        final nickname = hasNickname ? row['nickname']?.toString() : null;
        final createdAt = hasCreatedAt ? row['created_at']?.toString() : null;

        var cycleCount = 0;
        if (hasCycles) {
          final cntRows = legacyDb.select(
            'SELECT COUNT(*) AS cnt FROM cycles WHERE user_id = ?;',
            <Object?>[id],
          );
          final Object? rawCnt = cntRows.isEmpty ? null : cntRows.first['cnt'];
          cycleCount = rawCnt is num ? rawCnt.toInt() : 0;
        }

        var journalCount = 0;
        if (hasJournal) {
          final cntRows = legacyDb.select(
            'SELECT COUNT(*) AS cnt FROM daily_journal WHERE user_id = ?;',
            <Object?>[id],
          );
          final Object? rawCnt = cntRows.isEmpty ? null : cntRows.first['cnt'];
          journalCount = rawCnt is num ? rawCnt.toInt() : 0;
        }

        candidates.add(
          LegacyUserCandidate(
            id: id,
            username: username,
            nickname: nickname,
            cycleCount: cycleCount,
            journalCount: journalCount,
            createdAtUtc: createdAt,
          ),
        );
      }
      return List<LegacyUserCandidate>.unmodifiable(candidates);
    } on SqliteException catch (e) {
      final int code = e.resultCode & 0xff;
      if (code == _sqliteBusy || code == _sqliteLocked) {
        _lastInspectWasBusy = true;
      }
      return const <LegacyUserCandidate>[];
    } catch (_) {
      return const <LegacyUserCandidate>[];
    } finally {
      legacyDb?.close();
    }
  }

  /// Migrates legacy user [userId] into a fresh SQLCipher-v4 `SchemaV3`
  /// encrypted vault after verifying [passphrase] against v3 PBKDF2-SHA256.
  ///
  /// Safety guarantees:
  /// - Defaults to [LegacyCleanupPolicy.deferCleanup] (`DBM-001`).
  /// - When `SELECT COUNT(*) FROM users > 1`, forces `deferCleanup` unless
  ///   [confirmWipeOtherUsers] is explicitly `true` (`DBM-001`).
  /// - Uses 2-phase commit (`pending_rename` + 128-bit `migrationMarkerId` in
  ///   `vault_security_state`) so crash recovery never wipes `app.db` blindly
  ///   or creates an empty v4 DB (`DBM-002`).
  @override
  Future<LegacyMigrationReport> migrateLegacyUser({
    required int userId,
    required String passphrase,
    LegacyCleanupPolicy cleanupPolicy = LegacyCleanupPolicy.deferCleanup,
    bool? deleteLegacyDb,
    bool confirmWipeOtherUsers = false,
  }) async {
    if (_migrationInProgress) {
      throw const DomainError(
        code: DomainErrorCode.legacyMigrationFailed,
        message: 'A legacy migration is already in progress.',
      );
    }
    _migrationInProgress = true;
    try {
      return await _runMigration(
        userId: userId,
        passphrase: passphrase,
        cleanupPolicy: cleanupPolicy,
        deleteLegacyDb: deleteLegacyDb,
        confirmWipeOtherUsers: confirmWipeOtherUsers,
      );
    } finally {
      _migrationInProgress = false;
    }
  }

  Future<LegacyMigrationReport> _runMigration({
    required int userId,
    required String passphrase,
    required LegacyCleanupPolicy cleanupPolicy,
    required bool? deleteLegacyDb,
    required bool confirmWipeOtherUsers,
  }) async {
    final locations = await _storagePaths.resolve();
    final v4DbPath = _v4DbPath(locations);
    final metaPath = _metaPath(locations);
    final metaStore = VaultMetaStore(metaPath);

    if (File(v4DbPath).existsSync() || metaStore.existsSync()) {
      throw const DomainError(
        code: DomainErrorCode.vaultAlreadyInitialized,
        message: 'Encrypted v4 vault already exists.',
      );
    }
    if (!File(locations.legacyV3DbPath).existsSync()) {
      throw const DomainError(
        code: DomainErrorCode.legacyMigrationFailed,
        message: 'Legacy v3 database does not exist.',
      );
    }

    final bool requestedCleanup =
        deleteLegacyDb ?? (cleanupPolicy == LegacyCleanupPolicy.wipeAfterVerified);
    final nowUtc = PyMath.formatSqliteUtc(_clock());

    final _LegacySnapshot snapshot;
    final int totalUserCount;
    Database? legacyDb;
    try {
      legacyDb = EncryptedDatabase.openPlaintextReadOnly(
        locations.legacyV3DbPath,
      );
      legacyDb.execute('PRAGMA busy_timeout = 5000;');
      if (!_tableExistsSync(legacyDb, 'users')) {
        throw const DomainError(
          code: DomainErrorCode.legacyMigrationFailed,
          message: 'Legacy database contains no users table.',
        );
      }

      final countRows = legacyDb.select('SELECT COUNT(*) AS cnt FROM users;');
      final Object? rawTotal = countRows.isEmpty ? 0 : countRows.first['cnt'];
      totalUserCount = rawTotal is num ? rawTotal.toInt() : 0;

      final userRows = legacyDb.select(
        'SELECT * FROM users WHERE id = ?;',
        <Object?>[userId],
      );
      if (userRows.isEmpty) {
        throw DomainError(
          code: DomainErrorCode.legacyMigrationFailed,
          message: 'Legacy user $userId not found.',
          field: 'userId',
        );
      }
      final userRow = userRows.first;
      final storedHash = userRow['password_hash']?.toString() ?? '';
      final verified = await _verifier.verify(
        passphrase: passphrase,
        storedHash: storedHash,
      );
      if (!verified) {
        throw const DomainError(
          code: DomainErrorCode.wrongPassphrase,
          message: 'Incorrect legacy passphrase.',
          field: 'passphrase',
        );
      }

      snapshot = _readLegacyUserSnapshotSync(
        legacyDb,
        userRow: userRow,
        userId: userId,
        nowUtc: nowUtc,
      );
    } on DomainError {
      rethrow;
    } on SqliteException catch (e) {
      throw DomainError(
        code: DomainErrorCode.legacyMigrationFailed,
        message: 'Failed to read legacy v3 database: ${e.message}',
      );
    } finally {
      legacyDb?.close();
    }

    // Fail-closed multi-user guard (`DBM-001`): never wipe another user's
    // legacy plaintext data without explicit secondary confirmation.
    final bool shouldCleanupLegacy =
        requestedCleanup && (totalUserCount <= 1 || confirmWipeOtherUsers);

    Directory(locations.dataDirPath).createSync(recursive: true);
    final stagedPath = '$v4DbPath$stagedSuffix';
    _deleteDbAndSidecarsSync(stagedPath);

    final dek = VaultCryptoIsolate.generateRandomBytes(
      VaultCryptoIsolate.dekLengthBytes,
    );
    final salt = VaultCryptoIsolate.generateRandomBytes(
      VaultCryptoIsolate.saltLengthBytes,
    );
    final kek = await VaultCryptoIsolate.deriveKek(
      passphrase: passphrase,
      salt: salt,
      iterations: _v4KdfIterations,
      engine: _pbkdf2Engine,
    );
    final String markerId = VaultCryptoIsolate.generateMarkerIdHex();

    bool committed = false;
    try {
      // Stage into periodiq_v4.db.migrating in one transaction (SchemaV3),
      // write migrationMarkerId, then flush & assert WAL checkpoint busy == 0.
      final stagedDb = EncryptedDatabase.openEncrypted(
        dbPath: stagedPath,
        dek: dek,
      );
      try {
        stagedDb.runInTransaction((Database raw) {
          _writeSnapshotSync(raw, snapshot, markerId: markerId, nowUtc: nowUtc);
        });
        _checkpointAndAssertNotBusySync(stagedDb.rawDb);
      } finally {
        stagedDb.close();
      }

      // Re-open staged DB fresh with DEK, verify PRAGMA quick_check == 'ok',
      // exact 6-table parity, and migration_marker_id, then checkpoint cleanly.
      final verifyDb = EncryptedDatabase.openEncrypted(
        dbPath: stagedPath,
        dek: dek,
      );
      try {
        _verifyQuickCheckAndParitySync(
          verifyDb.rawDb,
          snapshot,
          expectedMarkerId: markerId,
        );
        _checkpointAndAssertNotBusySync(verifyDb.rawDb);
      } finally {
        verifyDb.close();
      }

      // Remove empty WAL/SHM/journal sidecars before atomic rename.
      _deleteSidecarsOnlySync(stagedPath);

      // Phase 1: write VaultMeta v2 with stage='pending_rename' + markerId.
      final VaultMeta pendingMeta = await VaultMetaStore.buildSignedMetaV2(
        dek: dek,
        kek: kek,
        salt: salt,
        kdfIterations: _v4KdfIterations,
        metaEpoch: 1,
        noPassphraseEnabled: false,
        migrationStage: VaultMeta.stagePendingRename,
        migrationPendingLegacyCleanup: shouldCleanupLegacy,
        migrationMarkerId: markerId,
      );
      metaStore.writeSync(pendingMeta);

      try {
        File(stagedPath).renameSync(v4DbPath);
      } catch (_) {
        metaStore.deleteZeroOverwriteSync();
        rethrow;
      }
      committed = true;

      // Phase 2: transition VaultMeta v2 to stage='active' (signed by DEK).
      final VaultMeta activeMeta = await VaultMetaStore.signMetaV2(
        pendingMeta.copyWith(migrationStage: VaultMeta.stageActive),
        dek,
      );
      metaStore.writeSync(activeMeta);

      // Post-commit legacy wipe isolated in its own try/catch (`DBM-011`):
      // a wipe I/O failure MUST NOT fail an already committed v4 migration.
      var legacyWiped = false;
      if (shouldCleanupLegacy) {
        try {
          _wipeLegacyFilesSync(locations.legacyV3DbPath);
          final VaultMeta clearedMeta = await VaultMetaStore.signMetaV2(
            activeMeta.copyWith(migrationPendingLegacyCleanup: false),
            dek,
          );
          metaStore.writeSync(clearedMeta);
          legacyWiped = true;
        } catch (_) {
          // Leave migrationPendingLegacyCleanup == true for marker-verified
          // retry on next unlock.
          legacyWiped = false;
        }
      }

      return LegacyMigrationReport(
        migratedNickname: snapshot.profile.nickname,
        cyclesCount: snapshot.cycles.length,
        predictionsCount: snapshot.predictions.length,
        dailyRecordsCount: snapshot.dailyRecords.length,
        journalsCount: snapshot.journals.length,
        legacyWiped: legacyWiped,
        truncatedJournalCount: snapshot.truncatedJournalCount,
      );
    } catch (e) {
      if (!committed) {
        _deleteDbAndSidecarsSync(stagedPath);
      }
      if (e is DomainError) {
        rethrow;
      }
      throw DomainError(
        code: DomainErrorCode.legacyMigrationFailed,
        message: 'Legacy v3 migration failed: $e',
      );
    } finally {
      VaultCryptoIsolate.zeroFill(kek);
      VaultCryptoIsolate.zeroFill(dek);
    }
  }

  static void _checkpointAndAssertNotBusySync(Database db) {
    final ResultSet rows = db.select('PRAGMA wal_checkpoint(TRUNCATE);');
    if (rows.isEmpty) {
      return;
    }
    final Object? busyVal = rows.first.values.isNotEmpty
        ? rows.first.values.first
        : 0;
    final int busy = busyVal is num ? busyVal.toInt() : 0;
    if (busy != 0) {
      throw const DomainError(
        code: DomainErrorCode.legacyMigrationFailed,
        message: 'WAL checkpoint reported busy handle before commit.',
      );
    }
  }

  static final RegExp _compactDateRegex = RegExp(r'^(\d{4})(\d{2})(\d{2})$');

  static CalendarDate? _parseLegacyDate(Object? raw) {
    final CalendarDate? parsed = PyMath.parseDateFromIsoFormat(raw);
    if (parsed != null) {
      return parsed;
    }
    if (raw is String || raw is int) {
      // SQLite `DATE` columns have numeric affinity, so `'20261101'` comes back as `int`.
      final Match? compact =
          _compactDateRegex.firstMatch(raw.toString().trim());
      if (compact != null) {
        final String iso =
            '${compact.group(1)}-${compact.group(2)}-${compact.group(3)}';
        return CalendarDate.tryParseStrictIso(iso);
      }
    }
    return null;
  }

  static String _normalizeRequiredDate(
    Object? raw, {
    required String table,
    required String column,
  }) {
    final CalendarDate? parsed = _parseLegacyDate(raw);
    if (parsed == null) {
      throw DomainError(
        code: DomainErrorCode.legacyMigrationFailed,
        message: 'Unparseable date in legacy $table.$column.',
        field: column,
      );
    }
    return parsed.toIso();
  }

  static String? _normalizeOptionalDate(
    Object? raw, {
    required String table,
    required String column,
  }) {
    if (raw == null) {
      return null;
    }
    if (raw is String && raw.trim().isEmpty) {
      return null;
    }
    final CalendarDate? parsed = _parseLegacyDate(raw);
    if (parsed == null) {
      throw DomainError(
        code: DomainErrorCode.legacyMigrationFailed,
        message: 'Unparseable optional date in legacy $table.$column.',
        field: column,
      );
    }
    return parsed.toIso();
  }

  static _LegacySnapshot _readLegacyUserSnapshotSync(
    Database legacyDb, {
    required Row userRow,
    required int userId,
    required String nowUtc,
  }) {
    final userCols = _tableColumnsSync(legacyDb, 'users');
    final username = (userRow['username']?.toString() ?? '').trim();
    final rawNick = userCols.contains('nickname')
        ? (userRow['nickname']?.toString() ?? '').trim()
        : '';
    final nickname = rawNick.isNotEmpty
        ? rawNick
        : (username.isNotEmpty ? username : 'User');

    final rawBirthday =
        userCols.contains('birthday') ? userRow['birthday'] : null;
    final birthday =
        rawBirthday == null ? null : _parseLegacyDate(rawBirthday)?.toIso();

    final rawWeight =
        userCols.contains('weight_kg') ? userRow['weight_kg'] : null;
    final double? weightKg =
        (rawWeight is num && rawWeight.isFinite && rawWeight > 0)
            ? rawWeight.toDouble()
            : null;

    final rawUserCreated = userCols.contains('created_at')
        ? userRow['created_at']?.toString()
        : null;
    final userCreatedAt =
        (rawUserCreated != null && rawUserCreated.isNotEmpty)
            ? rawUserCreated
            : nowUtc;

    final profile = _LegacyProfileRow(
      nickname: nickname,
      birthday: birthday,
      weightKg: weightKg,
      createdAt: userCreatedAt,
      updatedAt: nowUtc,
    );

    final cycles = <_LegacyCycleRow>[];
    if (_tableExistsSync(legacyDb, 'cycles')) {
      final cycleRows = legacyDb.select(
        'SELECT * FROM cycles WHERE user_id = ? ORDER BY period_start ASC, id ASC;',
        <Object?>[userId],
      );
      for (final row in cycleRows) {
        final start = _normalizeRequiredDate(
          row['period_start'],
          table: 'cycles',
          column: 'period_start',
        );
        final end = _normalizeOptionalDate(
          row['period_end'],
          table: 'cycles',
          column: 'period_end',
        );
        if (end != null && end.compareTo(start) < 0) {
          throw const DomainError(
            code: DomainErrorCode.legacyMigrationFailed,
            message: 'Legacy cycle period_end precedes period_start.',
            field: 'period_end',
          );
        }

        final rawLen = row['cycle_length'];
        double? cycleLen = rawLen is num && rawLen.isFinite
            ? rawLen.toDouble()
            : null;
        if (cycleLen != null &&
            (cycleLen < AlgoConfig.minCycleDays ||
                cycleLen > AlgoConfig.maxCycleDays)) {
          cycleLen = null;
        }

        final rawDays = row['period_days'];
        int? periodDays = end == null
            ? null
            : (rawDays is num ? rawDays.toInt() : null);
        if (periodDays != null && periodDays < 1) {
          periodDays = null;
        }

        final rawAnom = row['is_anomalous'];
        final isAnomalous = rawAnom == 1 || rawAnom == true;
        final note = row['note']?.toString();
        final createdAt = row['created_at']?.toString() ?? nowUtc;

        cycles.add(
          _LegacyCycleRow(
            periodStart: start,
            periodEnd: end,
            cycleLength: cycleLen,
            periodDays: periodDays,
            isAnomalous: isAnomalous,
            note: note,
            createdAt: createdAt.isEmpty ? nowUtc : createdAt,
          ),
        );
      }
    }

    final predictions = <_LegacyPredictionRow>[];
    if (_tableExistsSync(legacyDb, 'predictions')) {
      final predRows = legacyDb.select(
        'SELECT * FROM predictions WHERE user_id = ? ORDER BY id ASC;',
        <Object?>[userId],
      );
      for (final row in predRows) {
        final predDate = _normalizeRequiredDate(
          row['predicted_date'],
          table: 'predictions',
          column: 'predicted_date',
        );
        final lower = _normalizeRequiredDate(
          row['predicted_start_lower'],
          table: 'predictions',
          column: 'predicted_start_lower',
        );
        final upper = _normalizeRequiredDate(
          row['predicted_start_upper'],
          table: 'predictions',
          column: 'predicted_start_upper',
        );
        final Object? rawConf = row['confidence'];
        if (rawConf is! num || !rawConf.isFinite) {
          throw const DomainError(
            code: DomainErrorCode.legacyMigrationFailed,
            message: 'Invalid confidence value in legacy predictions.',
            field: 'confidence',
          );
        }
        final confidence = rawConf.toDouble();
        final modelVersion = row['model_version']?.toString() ?? 'unknown';
        final modelParamsJson = row['model_params_json']?.toString() ?? '{}';
        final actualDate = _normalizeOptionalDate(
          row['actual_date'],
          table: 'predictions',
          column: 'actual_date',
        );
        final rawErr = row['error_days'];
        final errorDays = rawErr is num ? rawErr.toInt() : null;
        final createdAt = row['created_at']?.toString() ?? nowUtc;

        predictions.add(
          _LegacyPredictionRow(
            predictedDate: predDate,
            predictedStartLower: lower,
            predictedStartUpper: upper,
            confidence: confidence,
            modelVersion: modelVersion,
            modelParamsJson: modelParamsJson,
            actualDate: actualDate,
            errorDays: errorDays,
            createdAt: createdAt.isEmpty ? nowUtc : createdAt,
          ),
        );
      }
    }

    _LegacyModelParamsRow modelParams = _LegacyModelParamsRow.defaults(nowUtc);
    if (_tableExistsSync(legacyDb, 'model_params')) {
      final mpRows = legacyDb.select(
        'SELECT * FROM model_params WHERE user_id = ? LIMIT 1;',
        <Object?>[userId],
      );
      if (mpRows.isNotEmpty) {
        final mp = mpRows.first;
        double safeDouble(Object? v, double fallback) =>
            v is num && v.isFinite ? v.toDouble() : fallback;
        final rawN = mp['n_records'];
        modelParams = _LegacyModelParamsRow(
          meanCycle: safeDouble(mp['mean_cycle'], AlgoConfig.priorMean),
          stdCycle: safeDouble(mp['std_cycle'], AlgoConfig.priorStd),
          nRecords: rawN is num ? rawN.toInt() : 0,
          emaCycle: safeDouble(mp['ema_cycle'], AlgoConfig.priorMean),
          priorMean: safeDouble(mp['prior_mean'], AlgoConfig.priorMean),
          priorStd: safeDouble(mp['prior_std'], AlgoConfig.priorStd),
          priorWeight: safeDouble(mp['prior_weight'], 0.5),
          updatedAt: mp['updated_at']?.toString() ?? nowUtc,
        );
      }
    }

    // Read daily_journal first so daily_journal wins per date over legacy mood_note.
    int truncatedJournalCount = 0;
    final journalsByDate = <String, _LegacyJournalRow>{};
    if (_tableExistsSync(legacyDb, 'daily_journal')) {
      final journalRows = legacyDb.select(
        'SELECT * FROM daily_journal WHERE user_id = ? ORDER BY record_date ASC, id ASC;',
        <Object?>[userId],
      );
      for (final row in journalRows) {
        final recordDate = _normalizeRequiredDate(
          row['record_date'],
          table: 'daily_journal',
          column: 'record_date',
        );
        final rawNote = row['note']?.toString();
        if (rawNote == null || rawNote.trim().isEmpty) {
          continue;
        }
        final bool wasTruncated =
            rawNote.runes.length > DailyJournal.maxCodePoints;
        if (wasTruncated) {
          truncatedJournalCount++;
        }
        final note = _truncateToMaxCodePoints(
          rawNote,
          DailyJournal.maxCodePoints,
        );
        final createdAt = row['created_at']?.toString() ?? nowUtc;
        final updatedAt = row['updated_at']?.toString() ?? nowUtc;
        journalsByDate[recordDate] = _LegacyJournalRow(
          recordDate: recordDate,
          note: note,
          createdAt: createdAt.isEmpty ? nowUtc : createdAt,
          updatedAt: updatedAt.isEmpty ? nowUtc : updatedAt,
        );
      }
    }

    final dailyRecords = <_LegacyDailyRecordRow>[];
    if (_tableExistsSync(legacyDb, 'daily_records')) {
      final dailyCols = _tableColumnsSync(legacyDb, 'daily_records');
      final hasMoodTags = dailyCols.contains('mood_tags');
      final hasMoodNote = dailyCols.contains('mood_note');

      final dailyRows = legacyDb.select(
        'SELECT * FROM daily_records WHERE user_id = ? ORDER BY record_date ASC, id ASC;',
        <Object?>[userId],
      );
      final seenDates = <String, int>{};
      for (final row in dailyRows) {
        final recordDate = _normalizeRequiredDate(
          row['record_date'],
          table: 'daily_records',
          column: 'record_date',
        );
        final painRaw = row['pain_present'];
        final painPresent = painRaw == 1 || painRaw == true;
        final painLevelRaw = row['pain_level'];
        final int? painLevel =
            painPresent && painLevelRaw is num ? painLevelRaw.toInt() : null;
        final flowRaw = row['flow_level'];
        final moodRaw = row['mood_level'];
        if (flowRaw is! num || moodRaw is! num) {
          throw const DomainError(
            code: DomainErrorCode.legacyMigrationFailed,
            message: 'Invalid numeric values in legacy daily_records.',
            field: 'daily_records',
          );
        }
        final flowLevel = flowRaw.toInt();
        final moodLevel = moodRaw.toInt();
        final moodTagsList = hasMoodTags
            ? DailyRecordGate.decodeMoodTags(row['mood_tags']?.toString())
            : const <String>[];
        final moodTagsJson = DailyRecordGate.encodeMoodTags(moodTagsList);
        final createdAt = row['created_at']?.toString() ?? nowUtc;
        final updatedAt = row['updated_at']?.toString() ?? nowUtc;

        final record = _LegacyDailyRecordRow(
          recordDate: recordDate,
          painPresent: painPresent,
          painLevel: painLevel,
          flowLevel: flowLevel,
          moodLevel: moodLevel,
          moodTagsJson: moodTagsJson,
          createdAt: createdAt.isEmpty ? nowUtc : createdAt,
          updatedAt: updatedAt.isEmpty ? nowUtc : updatedAt,
        );

        final existingIdx = seenDates[recordDate];
        if (existingIdx != null) {
          dailyRecords[existingIdx] = record;
        } else {
          seenDates[recordDate] = dailyRecords.length;
          dailyRecords.add(record);
        }

        // Legacy daily_records.mood_note fallback (daily_journal wins per date).
        if (hasMoodNote && !journalsByDate.containsKey(recordDate)) {
          final moodNote = row['mood_note']?.toString();
          if (moodNote != null && moodNote.trim().isNotEmpty) {
            if (moodNote.runes.length > DailyJournal.maxCodePoints) {
              truncatedJournalCount++;
            }
            journalsByDate[recordDate] = _LegacyJournalRow(
              recordDate: recordDate,
              note: _truncateToMaxCodePoints(
                moodNote,
                DailyJournal.maxCodePoints,
              ),
              createdAt: record.createdAt,
              updatedAt: record.updatedAt,
            );
          }
        }
      }
    }

    final journals = journalsByDate.values.toList(growable: false)
      ..sort(
        (_LegacyJournalRow a, _LegacyJournalRow b) =>
            a.recordDate.compareTo(b.recordDate),
      );

    return _LegacySnapshot(
      profile: profile,
      cycles: cycles,
      predictions: predictions,
      modelParams: modelParams,
      dailyRecords: dailyRecords,
      journals: journals,
      truncatedJournalCount: truncatedJournalCount,
    );
  }

  static void _writeSnapshotSync(
    Database raw,
    _LegacySnapshot snapshot, {
    required String markerId,
    required String nowUtc,
  }) {
    raw.execute(
      'INSERT INTO profile (id, nickname, birthday, weight_kg, created_at, updated_at) '
      'VALUES (1, ?, ?, ?, ?, ?);',
      <Object?>[
        snapshot.profile.nickname,
        snapshot.profile.birthday,
        snapshot.profile.weightKg,
        snapshot.profile.createdAt,
        snapshot.profile.updatedAt,
      ],
    );

    // Mirror valid legacy profile weight into weight_logs (`DBM-018`).
    final double? weightKg = snapshot.profile.weightKg;
    if (weightKg != null &&
        weightKg >= WeightLog.minWeightKg &&
        weightKg <= WeightLog.maxWeightKg) {
      final CalendarDate createdDate =
          PyMath.parseDateFromIsoFormat(snapshot.profile.createdAt) ??
              PyMath.parseDateFromIsoFormat(nowUtc) ??
              CalendarDate(1970, 1, 1);
      raw.execute(
        'INSERT INTO weight_logs (recorded_date, weight_kg, created_at) '
        'VALUES (?, ?, ?) '
        'ON CONFLICT(recorded_date) DO UPDATE SET '
        'weight_kg = excluded.weight_kg, created_at = excluded.created_at;',
        <Object?>[createdDate.toIso(), weightKg, snapshot.profile.createdAt],
      );
    }

    for (final c in snapshot.cycles) {
      raw.execute(
        'INSERT INTO cycles '
        '(period_start, period_end, cycle_length, period_days, is_anomalous, note, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?);',
        <Object?>[
          c.periodStart,
          c.periodEnd,
          c.cycleLength,
          c.periodDays,
          c.isAnomalous ? 1 : 0,
          c.note,
          c.createdAt,
        ],
      );
    }

    for (final p in snapshot.predictions) {
      raw.execute(
        'INSERT INTO predictions '
        '(predicted_date, predicted_start_lower, predicted_start_upper, '
        'confidence, model_version, model_params_json, actual_date, '
        'error_days, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);',
        <Object?>[
          p.predictedDate,
          p.predictedStartLower,
          p.predictedStartUpper,
          p.confidence,
          p.modelVersion,
          p.modelParamsJson,
          p.actualDate,
          p.errorDays,
          p.createdAt,
        ],
      );
    }

    final mp = snapshot.modelParams;
    raw.execute(
      'INSERT INTO model_params '
      '(id, mean_cycle, std_cycle, n_records, ema_cycle, prior_mean, '
      'prior_std, prior_weight, updated_at) '
      'VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?);',
      <Object?>[
        mp.meanCycle,
        mp.stdCycle,
        mp.nRecords,
        mp.emaCycle,
        mp.priorMean,
        mp.priorStd,
        mp.priorWeight,
        mp.updatedAt,
      ],
    );

    for (final d in snapshot.dailyRecords) {
      raw.execute(
        'INSERT INTO daily_records '
        '(record_date, pain_present, pain_level, flow_level, mood_level, '
        'mood_tags, created_at, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?);',
        <Object?>[
          d.recordDate,
          d.painPresent ? 1 : 0,
          d.painLevel,
          d.flowLevel,
          d.moodLevel,
          d.moodTagsJson,
          d.createdAt,
          d.updatedAt,
        ],
      );
    }

    for (final j in snapshot.journals) {
      raw.execute(
        'INSERT INTO daily_journal (record_date, note, created_at, updated_at) '
        'VALUES (?, ?, ?, ?);',
        <Object?>[j.recordDate, j.note, j.createdAt, j.updatedAt],
      );
    }

    SchemaV3.upsertMetaEpoch(
      raw,
      metaEpoch: 1,
      migrationMarkerId: markerId,
      updatedAtUtc: nowUtc,
    );
  }

  static void _verifyQuickCheckAndParitySync(
    Database raw,
    _LegacySnapshot snapshot, {
    required String expectedMarkerId,
  }) {
    final quickRows = raw.select('PRAGMA quick_check;');
    if (quickRows.length != 1 || quickRows.first.values.first != 'ok') {
      throw const DomainError(
        code: DomainErrorCode.legacyMigrationFailed,
        message: 'Staged encrypted DB failed PRAGMA quick_check.',
      );
    }

    final expectedCounts = <String, int>{
      'profile': 1,
      'cycles': snapshot.cycles.length,
      'predictions': snapshot.predictions.length,
      'model_params': 1,
      'daily_records': snapshot.dailyRecords.length,
      'daily_journal': snapshot.journals.length,
    };

    for (final entry in expectedCounts.entries) {
      final actual = _countTableRowsSync(raw, entry.key);
      if (actual != entry.value) {
        throw DomainError(
          code: DomainErrorCode.legacyMigrationFailed,
          message:
              'Migration row-count parity mismatch on "${entry.key}": '
              'expected ${entry.value}, got $actual.',
        );
      }
    }

    final VaultSecurityState sec = SchemaV3.readSecurityState(raw);
    if (sec.migrationMarkerId != expectedMarkerId) {
      throw const DomainError(
        code: DomainErrorCode.legacyMigrationFailed,
        message: 'Staged encrypted DB migration marker mismatch.',
      );
    }
  }

  static int _countTableRowsSync(Database raw, String table) {
    final rows = raw.select('SELECT COUNT(*) AS cnt FROM $table;');
    return (rows.first['cnt'] as num).toInt();
  }

  static bool _tableExistsSync(Database raw, String tableName) {
    final rows = raw.select(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;",
      <Object?>[tableName],
    );
    return rows.isNotEmpty;
  }

  static Set<String> _tableColumnsSync(Database raw, String tableName) {
    final rows = raw.select('PRAGMA table_info($tableName);');
    return rows.map((Row r) => r['name'] as String).toSet();
  }

  static String _truncateToMaxCodePoints(String text, int maxCodePoints) {
    final runes = text.runes;
    if (runes.length <= maxCodePoints) {
      return text;
    }
    return String.fromCharCodes(runes.take(maxCodePoints));
  }

  static void _wipeLegacyFilesSync(String legacyDbPath) {
    SecureFileOps.zeroOverwriteAndDeleteSync(legacyDbPath);
    SecureFileOps.zeroOverwriteAndDeleteSync('$legacyDbPath-wal');
    SecureFileOps.zeroOverwriteAndDeleteSync('$legacyDbPath-shm');
    SecureFileOps.zeroOverwriteAndDeleteSync('$legacyDbPath-journal');
  }

  static void _deleteSidecarsOnlySync(String dbPath) {
    SecureFileOps.zeroOverwriteAndDeleteSync('$dbPath-wal');
    SecureFileOps.zeroOverwriteAndDeleteSync('$dbPath-shm');
    SecureFileOps.zeroOverwriteAndDeleteSync('$dbPath-journal');
  }

  static void _deleteDbAndSidecarsSync(String dbPath) {
    SecureFileOps.zeroOverwriteAndDeleteSync(dbPath);
    _deleteSidecarsOnlySync(dbPath);
  }

  static String _v4DbPath(AppStorageLocations locations) =>
      _joinPath(locations.dataDirPath, v4DbFileName);

  static String _metaPath(AppStorageLocations locations) =>
      _joinPath(locations.dataDirPath, metaFileName);

  static String _joinPath(String dir, String name) {
    final trimmed = dir.replaceAll(RegExp(r'[/\\]+$'), '');
    return '$trimmed${Platform.pathSeparator}$name';
  }
}

final class _LegacyProfileRow {
  final String nickname;
  final String? birthday;
  final double? weightKg;
  final String createdAt;
  final String updatedAt;

  const _LegacyProfileRow({
    required this.nickname,
    required this.birthday,
    required this.weightKg,
    required this.createdAt,
    required this.updatedAt,
  });
}

final class _LegacyCycleRow {
  final String periodStart;
  final String? periodEnd;
  final double? cycleLength;
  final int? periodDays;
  final bool isAnomalous;
  final String? note;
  final String createdAt;

  const _LegacyCycleRow({
    required this.periodStart,
    required this.periodEnd,
    required this.cycleLength,
    required this.periodDays,
    required this.isAnomalous,
    required this.note,
    required this.createdAt,
  });
}

final class _LegacyPredictionRow {
  final String predictedDate;
  final String predictedStartLower;
  final String predictedStartUpper;
  final double confidence;
  final String modelVersion;
  final String modelParamsJson;
  final String? actualDate;
  final int? errorDays;
  final String createdAt;

  const _LegacyPredictionRow({
    required this.predictedDate,
    required this.predictedStartLower,
    required this.predictedStartUpper,
    required this.confidence,
    required this.modelVersion,
    required this.modelParamsJson,
    required this.actualDate,
    required this.errorDays,
    required this.createdAt,
  });
}

final class _LegacyModelParamsRow {
  final double meanCycle;
  final double stdCycle;
  final int nRecords;
  final double emaCycle;
  final double priorMean;
  final double priorStd;
  final double priorWeight;
  final String updatedAt;

  const _LegacyModelParamsRow({
    required this.meanCycle,
    required this.stdCycle,
    required this.nRecords,
    required this.emaCycle,
    required this.priorMean,
    required this.priorStd,
    required this.priorWeight,
    required this.updatedAt,
  });

  factory _LegacyModelParamsRow.defaults(String nowUtc) =>
      _LegacyModelParamsRow(
        meanCycle: AlgoConfig.priorMean,
        stdCycle: AlgoConfig.priorStd,
        nRecords: 0,
        emaCycle: AlgoConfig.priorMean,
        priorMean: AlgoConfig.priorMean,
        priorStd: AlgoConfig.priorStd,
        priorWeight: 0.5,
        updatedAt: nowUtc,
      );
}

final class _LegacyDailyRecordRow {
  final String recordDate;
  final bool painPresent;
  final int? painLevel;
  final int flowLevel;
  final int moodLevel;
  final String moodTagsJson;
  final String createdAt;
  final String updatedAt;

  const _LegacyDailyRecordRow({
    required this.recordDate,
    required this.painPresent,
    required this.painLevel,
    required this.flowLevel,
    required this.moodLevel,
    required this.moodTagsJson,
    required this.createdAt,
    required this.updatedAt,
  });
}

final class _LegacyJournalRow {
  final String recordDate;
  final String note;
  final String createdAt;
  final String updatedAt;

  const _LegacyJournalRow({
    required this.recordDate,
    required this.note,
    required this.createdAt,
    required this.updatedAt,
  });
}

final class _LegacySnapshot {
  final _LegacyProfileRow profile;
  final List<_LegacyCycleRow> cycles;
  final List<_LegacyPredictionRow> predictions;
  final _LegacyModelParamsRow modelParams;
  final List<_LegacyDailyRecordRow> dailyRecords;
  final List<_LegacyJournalRow> journals;
  final int truncatedJournalCount;

  const _LegacySnapshot({
    required this.profile,
    required this.cycles,
    required this.predictions,
    required this.modelParams,
    required this.dailyRecords,
    required this.journals,
    required this.truncatedJournalCount,
  });
}
