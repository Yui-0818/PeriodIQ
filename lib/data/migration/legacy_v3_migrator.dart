// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/data/crypto/vault_meta_store.dart';
import 'package:periodiq/data/db/encrypted_database.dart';
import 'package:periodiq/data/migration/legacy_v3_password_verifier.dart';
import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:periodiq/domain/entities/daily_journal.dart';
import 'package:periodiq/domain/repositories/repositories.dart';
import 'package:periodiq/domain/rules/daily_record_gate.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';
import 'package:sqlite3/sqlite3.dart';

/// Migrates a plaintext v3 `app.db` account into an encrypted SQLCipher-v4
/// `periodiq_v4.db` vault with staged verification, 6-table row-count parity,
/// crash-recovery cleanup, and zero-overwrite legacy wipe (`V4-D10`).
final class LegacyV3Migrator implements LegacyMigrationRepository {
  static const String v4DbFileName = 'periodiq_v4.db';
  static const String metaFileName = 'vault_meta.json';
  static const String stagedSuffix = '.migrating';

  final AppStoragePaths _storagePaths;
  final Pbkdf2Engine _pbkdf2Engine;
  final LegacyV3PasswordVerifier _verifier;
  final int _v4KdfIterations;
  final DateTime Function() _clock;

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

  /// Finishes an interrupted legacy wipe when `vault_meta.json` recorded
  /// `migrationPendingLegacyCleanup == true` and `periodiq_v4.db` exists.
  @override
  Future<bool> completePendingLegacyCleanupIfNeeded() async {
    final locations = await _storagePaths.resolve();
    final metaStore = VaultMetaStore(_metaPath(locations));
    final meta = metaStore.readSync();
    if (meta == null || !meta.migrationPendingLegacyCleanup) {
      return false;
    }
    if (!File(_v4DbPath(locations)).existsSync()) {
      return false;
    }

    _wipeLegacyFilesSync(locations.legacyV3DbPath);
    metaStore.writeSync(meta.copyWith(migrationPendingLegacyCleanup: false));
    return true;
  }

  /// Inspects `legacyV3DbPath` read-only when `periodiq_v4.db` does NOT exist.
  ///
  /// Patch #4 defensive handling: missing, empty (0-user), missing-table, or
  /// corrupt/unreadable legacy `app.db` files never throw or block startup.
  @override
  Future<List<LegacyUserCandidate>> inspectLegacyCandidates() async {
    final locations = await _storagePaths.resolve();
    if (File(_v4DbPath(locations)).existsSync()) {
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
      final hasCycles = _tableExistsSync(legacyDb, 'cycles');
      final hasJournal = _tableExistsSync(legacyDb, 'daily_journal');

      final userRows = legacyDb.select('SELECT * FROM users ORDER BY id ASC;');
      if (userRows.isEmpty) {
        return const <LegacyUserCandidate>[];
      }

      final candidates = <LegacyUserCandidate>[];
      for (final row in userRows) {
        final id = (row['id'] as num).toInt();
        final username = (row['username'] as String?) ?? '';
        final nickname = hasNickname ? row['nickname'] as String? : null;
        final createdAt = hasCreatedAt ? row['created_at'] as String? : null;

        var cycleCount = 0;
        if (hasCycles) {
          final cntRows = legacyDb.select(
            'SELECT COUNT(*) AS cnt FROM cycles WHERE user_id = ?;',
            <Object?>[id],
          );
          cycleCount = (cntRows.first['cnt'] as num).toInt();
        }

        var journalCount = 0;
        if (hasJournal) {
          final cntRows = legacyDb.select(
            'SELECT COUNT(*) AS cnt FROM daily_journal WHERE user_id = ?;',
            <Object?>[id],
          );
          journalCount = (cntRows.first['cnt'] as num).toInt();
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
    } on SqliteException {
      return const <LegacyUserCandidate>[];
    } catch (_) {
      return const <LegacyUserCandidate>[];
    } finally {
      legacyDb?.close();
    }
  }

  /// Migrates legacy user [userId] into a fresh SQLCipher-v4 encrypted vault
  /// after verifying [passphrase] against v3 PBKDF2-SHA256 hash.
  ///
  /// When [deleteLegacyDb] is explicitly supplied, it overrides [cleanupPolicy];
  /// otherwise [LegacyCleanupPolicy.wipeAfterVerified] wipes `app.db` + sidecars
  /// (and [LegacyCleanupPolicy.deferCleanup] preserves `app.db`).
  @override
  Future<LegacyMigrationReport> migrateLegacyUser({
    required int userId,
    required String passphrase,
    LegacyCleanupPolicy cleanupPolicy = LegacyCleanupPolicy.wipeAfterVerified,
    bool? deleteLegacyDb,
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

    final shouldCleanupLegacy =
        deleteLegacyDb ?? (cleanupPolicy == LegacyCleanupPolicy.wipeAfterVerified);
    final nowUtc = PyMath.formatSqliteUtc(_clock());

    final _LegacySnapshot snapshot;
    Database? legacyDb;
    try {
      legacyDb = EncryptedDatabase.openPlaintextReadOnly(
        locations.legacyV3DbPath,
      );
      if (!_tableExistsSync(legacyDb, 'users')) {
        throw const DomainError(
          code: DomainErrorCode.legacyMigrationFailed,
          message: 'Legacy database contains no users table.',
        );
      }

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
      final storedHash = (userRow['password_hash'] as String?) ?? '';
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

    try {
      final wrapped = await VaultCryptoIsolate.wrapDek(dek, kek);

      // Stage into periodiq_v4.db.migrating in one transaction, then flush WAL & close.
      final stagedDb = EncryptedDatabase.openEncrypted(
        dbPath: stagedPath,
        dek: dek,
      );
      try {
        stagedDb.runInTransaction((Database raw) {
          _writeSnapshotSync(raw, snapshot);
        });
        stagedDb.rawDb.execute('PRAGMA wal_checkpoint(TRUNCATE);');
      } finally {
        stagedDb.close();
      }

      // Re-open staged DB fresh with DEK, verify PRAGMA quick_check == 'ok'
      // and exact 6-table row-count parity, then checkpoint & close.
      final verifyDb = EncryptedDatabase.openEncrypted(
        dbPath: stagedPath,
        dek: dek,
      );
      try {
        _verifyQuickCheckAndParitySync(verifyDb.rawDb, snapshot);
        verifyDb.rawDb.execute('PRAGMA wal_checkpoint(TRUNCATE);');
      } finally {
        verifyDb.close();
      }

      // Remove empty WAL/SHM sidecars if still around before atomic rename.
      _deleteSidecarsOnlySync(stagedPath);

      final meta = VaultMeta(
        kdfIterations: _v4KdfIterations,
        saltBase64: base64Encode(salt),
        wrappedDekBase64: base64Encode(wrapped.cipherText),
        dekNonceBase64: base64Encode(wrapped.nonce),
        dekMacBase64: base64Encode(wrapped.macBytes),
        noPassphraseEnabled: false,
        migrationPendingLegacyCleanup: shouldCleanupLegacy,
      );

      metaStore.writeSync(meta);
      try {
        File(stagedPath).renameSync(v4DbPath);
      } catch (_) {
        metaStore.deleteZeroOverwriteSync();
        rethrow;
      }

      var legacyWiped = false;
      if (shouldCleanupLegacy) {
        _wipeLegacyFilesSync(locations.legacyV3DbPath);
        metaStore.writeSync(
          meta.copyWith(migrationPendingLegacyCleanup: false),
        );
        legacyWiped = true;
      }

      return LegacyMigrationReport(
        migratedNickname: snapshot.profile.nickname,
        cyclesCount: snapshot.cycles.length,
        predictionsCount: snapshot.predictions.length,
        dailyRecordsCount: snapshot.dailyRecords.length,
        journalsCount: snapshot.journals.length,
        legacyWiped: legacyWiped,
      );
    } catch (e) {
      _deleteDbAndSidecarsSync(stagedPath);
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

  static _LegacySnapshot _readLegacyUserSnapshotSync(
    Database legacyDb, {
    required Row userRow,
    required int userId,
    required String nowUtc,
  }) {
    final userCols = _tableColumnsSync(legacyDb, 'users');
    final username = ((userRow['username'] as String?) ?? '').trim();
    final rawNick = userCols.contains('nickname')
        ? ((userRow['nickname'] as String?) ?? '').trim()
        : '';
    final nickname = rawNick.isNotEmpty
        ? rawNick
        : (username.isNotEmpty ? username : 'User');

    final rawBirthday =
        userCols.contains('birthday') ? userRow['birthday'] as String? : null;
    final birthday = rawBirthday == null
        ? null
        : CalendarDate.tryParseStrictIso(rawBirthday)?.toIso();

    final rawWeight =
        userCols.contains('weight_kg') ? userRow['weight_kg'] : null;
    final double? weightKg =
        (rawWeight is num && rawWeight.isFinite && rawWeight > 0)
            ? rawWeight.toDouble()
            : null;

    final rawUserCreated = userCols.contains('created_at')
        ? userRow['created_at'] as String?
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
        final start =
            PyMath.parseDateFromIsoFormat(row['period_start'])?.toIso() ??
                (row['period_start'] as String);
        final rawEnd = row['period_end'];
        final end = rawEnd == null
            ? null
            : (PyMath.parseDateFromIsoFormat(rawEnd)?.toIso() ??
                rawEnd.toString());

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
        final note = row['note'] as String?;
        final createdAt = (row['created_at'] as String?) ?? nowUtc;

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
        final predDate = (row['predicted_date'] as String);
        final lower = (row['predicted_start_lower'] as String);
        final upper = (row['predicted_start_upper'] as String);
        final confidence = (row['confidence'] as num).toDouble();
        final modelVersion = (row['model_version'] as String?) ?? 'unknown';
        final modelParamsJson = (row['model_params_json'] as String?) ?? '{}';
        final actualDate = row['actual_date'] as String?;
        final rawErr = row['error_days'];
        final errorDays = rawErr is num ? rawErr.toInt() : null;
        final createdAt = (row['created_at'] as String?) ?? nowUtc;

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
        modelParams = _LegacyModelParamsRow(
          meanCycle: (mp['mean_cycle'] as num).toDouble(),
          stdCycle: (mp['std_cycle'] as num).toDouble(),
          nRecords: (mp['n_records'] as num).toInt(),
          emaCycle: (mp['ema_cycle'] as num).toDouble(),
          priorMean: (mp['prior_mean'] as num).toDouble(),
          priorStd: (mp['prior_std'] as num).toDouble(),
          priorWeight: (mp['prior_weight'] as num).toDouble(),
          updatedAt: (mp['updated_at'] as String?) ?? nowUtc,
        );
      }
    }

    // Read daily_journal first so daily_journal wins per date over legacy mood_note.
    final journalsByDate = <String, _LegacyJournalRow>{};
    if (_tableExistsSync(legacyDb, 'daily_journal')) {
      final journalRows = legacyDb.select(
        'SELECT * FROM daily_journal WHERE user_id = ? ORDER BY record_date ASC, id ASC;',
        <Object?>[userId],
      );
      for (final row in journalRows) {
        final recordDate = (row['record_date'] as String);
        final rawNote = row['note'] as String?;
        if (rawNote == null || rawNote.trim().isEmpty) {
          continue;
        }
        final note = _truncateToMaxCodePoints(
          rawNote,
          DailyJournal.maxCodePoints,
        );
        final createdAt = (row['created_at'] as String?) ?? nowUtc;
        final updatedAt = (row['updated_at'] as String?) ?? nowUtc;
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
        final recordDate = (row['record_date'] as String);
        final painRaw = row['pain_present'];
        final painPresent = painRaw == 1 || painRaw == true;
        final painLevelRaw = row['pain_level'];
        final int? painLevel =
            painPresent && painLevelRaw is num ? painLevelRaw.toInt() : null;
        final flowLevel = (row['flow_level'] as num).toInt();
        final moodLevel = (row['mood_level'] as num).toInt();
        final moodTagsList = hasMoodTags
            ? DailyRecordGate.decodeMoodTags(row['mood_tags'] as String?)
            : const <String>[];
        final moodTagsJson = DailyRecordGate.encodeMoodTags(moodTagsList);
        final createdAt = (row['created_at'] as String?) ?? nowUtc;
        final updatedAt = (row['updated_at'] as String?) ?? nowUtc;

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
          final moodNote = row['mood_note'] as String?;
          if (moodNote != null && moodNote.trim().isNotEmpty) {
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
    );
  }

  static void _writeSnapshotSync(Database raw, _LegacySnapshot snapshot) {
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
  }

  static void _verifyQuickCheckAndParitySync(
    Database raw,
    _LegacySnapshot snapshot,
  ) {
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
  }

  static void _deleteSidecarsOnlySync(String dbPath) {
    SecureFileOps.zeroOverwriteAndDeleteSync('$dbPath-wal');
    SecureFileOps.zeroOverwriteAndDeleteSync('$dbPath-shm');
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

  const _LegacySnapshot({
    required this.profile,
    required this.cycles,
    required this.predictions,
    required this.modelParams,
    required this.dailyRecords,
    required this.journals,
  });
}
