// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/data/crypto/secure_file_ops.dart';
import 'package:periodiq/data/crypto/vault_crypto_isolate.dart';
import 'package:periodiq/data/crypto/vault_meta_store.dart';
import 'package:periodiq/data/db/db_corruption_quarantine.dart';
import 'package:periodiq/data/db/encrypted_database.dart';
import 'package:periodiq/data/db/schema_v2.dart';
import 'package:periodiq/data/db/schema_v3.dart';
import 'package:periodiq/data/migration/legacy_v3_migrator.dart';
import 'package:periodiq/data/migration/legacy_v3_password_verifier.dart';
import 'package:periodiq/data/prefs/device_prefs_store.dart';
import 'package:periodiq/data/repositories/sqlite_vault_repository.dart';
import 'package:periodiq/domain/vault/vault_models.dart';
import 'package:periodiq/platform/crypto/pbkdf2_engine.dart';
import 'package:periodiq/platform/secure_store/secure_store.dart';
import 'package:periodiq/platform/storage/app_storage_paths.dart';
import 'package:periodiq/platform/storage/native_file_wiper.dart';
import 'package:sqlite3/sqlite3.dart';

/// Tracks `delete()` vs `deleteAll()` calls to prove scoped revocation (`SEAM4-003`).
final class _SpySecureStore implements SecureStore {
  final MemorySecureStore _inner = MemorySecureStore();
  final List<String> deletedKeys = <String>[];
  int deleteAllCalls = 0;
  bool failNextWrite = false;
  bool failNextDelete = false;

  @override
  Future<void> writeBytes(String key, Uint8List bytes) async {
    if (failNextWrite) {
      failNextWrite = false;
      throw const FileSystemException('Injected write failure');
    }
    await _inner.writeBytes(key, bytes);
  }

  @override
  Future<Uint8List?> readBytes(String key) => _inner.readBytes(key);

  @override
  Future<void> delete(String key) async {
    if (failNextDelete) {
      failNextDelete = false;
      throw const FileSystemException('Injected delete failure');
    }
    deletedKeys.add(key);
    await _inner.delete(key);
  }

  @override
  Future<void> deleteAll() async {
    deleteAllCalls++;
    await _inner.deleteAll();
  }
}

/// Fault-injecting [FileWiper] used to verify post-commit legacy wipe isolation
/// (`DBM-011`) and rollback on metadata write failure (`DBM-019`).
final class _FaultInjectingWiper implements FileWiper {
  final FileWiper _delegate = const NativeFileWiper();
  String? failWipePathContains;
  String? failWritePathContains;

  @override
  void writeAtomicBytesSync(String targetPath, List<int> bytes) {
    final String? needle = failWritePathContains;
    if (needle != null && targetPath.contains(needle)) {
      throw FileSystemException('Injected atomic write failure', targetPath);
    }
    _delegate.writeAtomicBytesSync(targetPath, bytes);
  }

  @override
  void zeroOverwriteAndDeleteSync(String path) {
    final String? needle = failWipePathContains;
    if (needle != null && path.contains(needle)) {
      throw FileSystemException('Injected wipe failure', path);
    }
    _delegate.zeroOverwriteAndDeleteSync(path);
  }
}

void main() {
  late Directory tempDir;
  late Directory dataDir;
  late Directory snapshotsDir;
  late Directory legacyDir;
  late String legacyDbPath;
  late FixedAppStoragePaths storagePaths;
  late _SpySecureStore secureStore;
  late DateTime fakeNow;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('piq_m3a_hardening_');
    dataDir = Directory('${tempDir.path}/data')..createSync(recursive: true);
    snapshotsDir = Directory('${tempDir.path}/snapshots')
      ..createSync(recursive: true);
    legacyDir = Directory('${tempDir.path}/legacy')
      ..createSync(recursive: true);
    legacyDbPath = '${legacyDir.path}/app.db';
    storagePaths = FixedAppStoragePaths(
      AppStorageLocations(
        dataDirPath: dataDir.path,
        legacyV3DbPath: legacyDbPath,
        snapshotsDirPath: snapshotsDir.path,
      ),
    );
    secureStore = _SpySecureStore();
    fakeNow = DateTime.utc(2026, 12, 15, 9, 0, 0);
  });

  tearDown(() {
    SecureFileOps.resetWiper();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  String dbPath() => '${dataDir.path}/${SqliteVaultRepository.dbFileName}';
  String metaPath() => '${dataDir.path}/${SqliteVaultRepository.metaFileName}';

  String hexOf(Uint8List bytes) =>
      bytes.map((int b) => b.toRadixString(16).padLeft(2, '0')).join();

  void createLegacyV3Schema(Database db) {
    db.execute('''
CREATE TABLE users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  username TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  nickname TEXT,
  birthday TEXT,
  weight_kg REAL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE cycles (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL,
  period_start DATE NOT NULL,
  period_end DATE,
  cycle_length INTEGER,
  period_days INTEGER,
  note TEXT DEFAULT '',
  is_anomalous BOOLEAN DEFAULT 0,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE predictions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL,
  predicted_date DATE NOT NULL,
  predicted_start_upper DATE NOT NULL,
  predicted_start_lower DATE NOT NULL,
  confidence REAL NOT NULL,
  model_version TEXT NOT NULL,
  model_params_json TEXT NOT NULL,
  actual_date DATE,
  error_days INTEGER,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE model_params (
  user_id INTEGER PRIMARY KEY,
  mean_cycle REAL NOT NULL DEFAULT 28.0,
  std_cycle REAL NOT NULL DEFAULT 7.0,
  n_records INTEGER NOT NULL DEFAULT 0,
  ema_cycle REAL NOT NULL DEFAULT 28.0,
  prior_mean REAL NOT NULL DEFAULT 28.0,
  prior_std REAL NOT NULL DEFAULT 7.0,
  prior_weight REAL NOT NULL DEFAULT 0.5,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE daily_records (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL,
  record_date DATE NOT NULL,
  pain_present BOOLEAN NOT NULL DEFAULT 0,
  pain_level INTEGER,
  flow_level INTEGER NOT NULL,
  mood_level INTEGER NOT NULL,
  mood_note TEXT,
  mood_tags TEXT NOT NULL DEFAULT '[]',
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
    db.execute('''
CREATE TABLE daily_journal (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL,
  record_date DATE NOT NULL,
  note TEXT,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
''');
  }

  Future<void> seedAuthenticV410Fixture({
    required String passphrase,
    required Uint8List dek,
    required bool noPassphraseEnabled,
    required CalendarDate latestCycleStart,
  }) async {
    const engine = PureDartPbkdf2Engine();
    final salt = VaultCryptoIsolate.generateRandomBytes(16);
    final kek = await VaultCryptoIsolate.deriveKek(
      passphrase: passphrase,
      salt: salt,
      iterations: 1000,
      engine: engine,
    );
    // Legacy v1 pre-AAD wrapped DEK.
    final wrapped = await VaultCryptoIsolate.wrapDek(dek, kek);
    VaultCryptoIsolate.zeroFill(kek);

    final metaStore = VaultMetaStore(metaPath());
    metaStore.writeSync(
      VaultMeta(
        schemaVersion: VaultMeta.legacySchemaVersion,
        kdfAlgo: VaultMeta.defaultKdfAlgo,
        kdfIterations: 1000,
        saltBase64: base64Encode(salt),
        wrappedDekBase64: base64Encode(wrapped.cipherText),
        dekNonceBase64: base64Encode(wrapped.nonce),
        dekMacBase64: base64Encode(wrapped.macBytes),
        noPassphraseEnabled: noPassphraseEnabled,
      ),
    );

    // Build authentic SchemaV2 encrypted database (PRAGMA user_version = 2).
    final raw = sqlite3.open(dbPath());
    raw.execute("PRAGMA cipher = 'sqlcipher';");
    raw.execute('PRAGMA legacy = 4;');
    raw.execute("PRAGMA key = \"x'${hexOf(dek)}'\";");
    SchemaV2Migrator.migrate(raw);
    expect(raw.select('PRAGMA user_version;').first.values.first, equals(2));
    raw.execute(
      "INSERT INTO profile (id, nickname, created_at, updated_at) "
      "VALUES (1, 'LegacyLuna', '2026-11-01 00:00:00', '2026-11-01 00:00:00');",
    );
    raw.execute(
      "INSERT INTO cycles (period_start, period_end, period_days) "
      "VALUES (?, ?, 5);",
      <Object?>[latestCycleStart.toIso(), latestCycleStart.plusDays(4).toIso()],
    );
    raw.close();

    // Seed legacy device_prefs.json (schemaVersion: 2) carrying tz: token.
    final String token =
        JsonDevicePrefsRepository.opaqueCycleStartToken(latestCycleStart);
    File('${dataDir.path}/device_prefs.json').writeAsStringSync(
      jsonEncode(<String, Object?>{
        'schemaVersion': 2,
        'tiltParallaxEnabled': true,
        'windowCloseAction': 'exit',
        'cervicalMucusEnabled': false,
        'ppgEnabled': false,
        'lastTzOffsetMin': 480,
        'dismissedTzPromptCycleStart': token,
      }),
      flush: true,
    );

    if (noPassphraseEnabled) {
      await secureStore.writeBytes(SqliteVaultRepository.hostedDekKey, dek);
    }
  }

  group('Gate 2A — Legacy v4.1 Seamless Upgrade & Envelope Security', () {
    test('upgrades authentic legacy v4.1 vault (Meta v1, DB v2, legacy tz: token) transparently without lockout or quarantine',
        () async {
      // Weak legacy passphrase proves CRV-010 never blocks unlock().
      const legacyPassphrase = '123456';
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final latestCycle = CalendarDate(2026, 11, 14);
      await seedAuthenticV410Fixture(
        passphrase: legacyPassphrase,
        dek: dek,
        noPassphraseEnabled: true,
        latestCycleStart: latestCycle,
      );

      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);

      // Step 1: Hosted unlock works seamlessly on v1 meta & upgrades DB v2 -> v3 + scrubs tz: token.
      final hostedStatus = await vault.unlockWithHostedKey();
      expect(hostedStatus.state, equals(VaultState.unlocked));
      expect(hostedStatus.nickname, equals('LegacyLuna'));
      expect(hostedStatus.noPassphraseEnabled, isTrue);
      expect(vault.getDismissedTzCycleStartSync(), equals(latestCycle));
      expect(
        vault.requireOpenDatabase().rawDb
            .select('PRAGMA user_version;')
            .first
            .values
            .first,
        equals(SchemaV3.currentSchemaVersion),
      );
      final prefsJsonAfter = jsonDecode(
        File('${dataDir.path}/device_prefs.json').readAsStringSync(),
      ) as Map<String, Object?>;
      expect(prefsJsonAfter['schemaVersion'], equals(3));
      expect(prefsJsonAfter.containsKey('dismissedTzPromptCycleStart'), isFalse);
      await vault.lock();

      // Step 2: Passphrase unlock upgrades VaultMeta v1 -> v2 seamlessly while preserving noPassphraseEnabled.
      final passStatus = await vault.unlock(passphrase: legacyPassphrase);
      expect(passStatus.state, equals(VaultState.unlocked));
      expect(passStatus.noPassphraseEnabled, isTrue);
      final upgradedMeta = VaultMetaStore(metaPath()).readSync()!;
      expect(upgradedMeta.schemaVersion, equals(VaultMeta.currentSchemaVersion));
      expect(upgradedMeta.metaEpoch, equals(2));
      expect(upgradedMeta.metaMacBase64, isNotNull);
      expect(await VaultMetaStore.verifyMetaMac(upgradedMeta, dek), isTrue);

      final corruptFiles = dataDir
          .listSync()
          .where((FileSystemEntity e) => e.path.contains('.corrupt-'))
          .toList();
      expect(corruptFiles, isEmpty);
    });

    test('CRV-002 & CRV-011: rejects VaultMeta v2 flag tamper, unknown keys, bad KDF, and rollback',
        () async {
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);

      await vault.initializeVault(
        nickname: 'SealUser',
        passphrase: 'alpha-secure-pass',
      );
      await vault.enableNoPassphraseView(
        currentPassphrase: 'alpha-secure-pass',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
        ),
      );
      final String savedOldMetaJson = File(metaPath()).readAsStringSync();
      await vault.lock();

      // 1) Tamper mutable flag `noPassphraseEnabled` -> DEK-MAC rejects!
      final Map<String, Object?> tamperedFlag =
          jsonDecode(savedOldMetaJson) as Map<String, Object?>;
      tamperedFlag['noPassphraseEnabled'] = false;
      File(metaPath()).writeAsStringSync(jsonEncode(tamperedFlag), flush: true);
      await expectLater(
        () => vault.unlock(passphrase: 'alpha-secure-pass'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.message,
            'message',
            contains('vaultMetaMacInvalid'),
          ),
        ),
      );

      // 2) Inject unknown key / bad kdfAlgo / tiny iterations (`CRV-011`).
      final Map<String, Object?> extraKey =
          jsonDecode(savedOldMetaJson) as Map<String, Object?>;
      extraKey['extraPii'] = 'leak';
      expect(() => VaultMeta.fromJsonMap(extraKey), throwsFormatException);

      final Map<String, Object?> badAlgo =
          jsonDecode(savedOldMetaJson) as Map<String, Object?>;
      badAlgo['kdfAlgo'] = 'none';
      expect(() => VaultMeta.fromJsonMap(badAlgo), throwsFormatException);

      final Map<String, Object?> badIter =
          jsonDecode(savedOldMetaJson) as Map<String, Object?>;
      badIter['kdfIterations'] = 1;
      expect(() => VaultMeta.fromJsonMap(badIter), throwsFormatException);

      final Map<String, Object?> badNotice =
          jsonDecode(savedOldMetaJson) as Map<String, Object?>;
      badNotice['pendingCorruptionNotice'] = 'C:\\secret\\path';
      expect(() => VaultMeta.fromJsonMap(badNotice), throwsFormatException);

      // 3) Restore authentic old meta, change passphrase (`SEAM4-003`), then attempt rollback.
      File(metaPath()).writeAsStringSync(savedOldMetaJson, flush: true);
      await secureStore.writeBytes('unrelated_sentinel', Uint8List.fromList(<int>[7, 8, 9]));
      secureStore.deletedKeys.clear();
      secureStore.deleteAllCalls = 0;

      await vault.changePassphrase(
        currentPassphrase: 'alpha-secure-pass',
        newPassphrase: 'beta-secure-pass',
      );

      // Scoped delete ONLY (`SEAM4-003`): hosted DEK deleted, unrelated sentinel preserved, deleteAll never called!
      expect(secureStore.deletedKeys, equals(<String>[SqliteVaultRepository.hostedDekKey]));
      expect(secureStore.deleteAllCalls, equals(0));
      expect(await secureStore.readBytes(SqliteVaultRepository.hostedDekKey), isNull);
      expect(await secureStore.readBytes('unrelated_sentinel'), isNotNull);

      final VaultMeta rekeyedMeta = VaultMetaStore(metaPath()).readSync()!;
      expect(rekeyedMeta.noPassphraseEnabled, isFalse);
      expect(rekeyedMeta.metaEpoch, equals(3));

      // Roll back vault_meta.json to pre-rekey epoch=2 -> rejected by DB meta_epoch=3!
      File(metaPath()).writeAsStringSync(savedOldMetaJson, flush: true);
      await expectLater(
        () => vault.unlock(passphrase: 'alpha-secure-pass'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.message,
            'message',
            contains('vaultMetaRollbackDetected'),
          ),
        ),
      );
    });

    test('CRV-003: PIQ1 v2 binds AAD and rejects renamed/missing-AAD blobs while reading legacy v1',
        () async {
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final plain = Uint8List.fromList(utf8.encode('{"cycles":[]}'));
      final aadA = VaultCryptoIsolate.buildSnapshotAad(
        snapshotId: 'pre-import-20261215_090000_000.enc',
      );
      final aadB = VaultCryptoIsolate.buildSnapshotAad(
        snapshotId: 'pre-import-20991231_000000_000.enc',
      );

      final encV2 = await VaultCryptoIsolate.encryptBytesInIsolate(
        plain,
        dek,
        aad: aadA,
      );
      expect(VaultCryptoIsolate.peekBlobVersion(encV2), equals(2));
      expect(
        await VaultCryptoIsolate.decryptBytesInIsolate(encV2, dek, aad: aadA),
        equals(plain),
      );
      await expectLater(
        () => VaultCryptoIsolate.decryptBytesInIsolate(encV2, dek, aad: aadB),
        throwsFormatException,
      );
      await expectLater(
        () => VaultCryptoIsolate.decryptBytesInIsolate(encV2, dek),
        throwsFormatException,
      );

      // Legacy v1 compatibility (no AAD).
      final encV1 = await VaultCryptoIsolate.encryptBytesInIsolate(plain, dek);
      expect(VaultCryptoIsolate.peekBlobVersion(encV1), equals(1));
      expect(
        await VaultCryptoIsolate.decryptBytesInIsolate(encV1, dek),
        equals(plain),
      );
    });

    test('CRV-007: hard-link same-inode in-place zeroing proves physical wipe without O_APPEND/O_TRUNC',
        () async {
      final String fileA = '${tempDir.path}/wipe_a.bin';
      final String fileB = '${tempDir.path}/wipe_b.bin';
      final Uint8List secret = Uint8List.fromList(
        List<int>.generate(131072, (int i) => (i % 251) + 1),
      );
      SecureFileOps.writeAtomicBytesSync(fileA, secret);
      expect(File(fileA).readAsBytesSync(), equals(secret));

      // Create hard link B pointing to the exact same inode / NTFS file record.
      final ProcessResult linkRes = Platform.isWindows
          ? Process.runSync(
              'cmd',
              <String>[
                '/c',
                'mklink',
                '/H',
                fileB.replaceAll('/', '\\'),
                fileA.replaceAll('/', '\\'),
              ],
            )
          : Process.runSync('ln', <String>[fileA, fileB]);
      expect(
        linkRes.exitCode,
        equals(0),
        reason: 'Hard-link creation failed: ${linkRes.stderr} ${linkRes.stdout}',
      );
      expect(File(fileB).lengthSync(), equals(secret.length));

      // In-place zero-overwrite + delete A -> B must stay exact same length and 100% 0x00!
      SecureFileOps.zeroOverwriteAndDeleteSync(fileA);
      expect(File(fileA).existsSync(), isFalse);
      expect(File(fileB).existsSync(), isTrue);
      final Uint8List afterBytes = File(fileB).readAsBytesSync();
      expect(afterBytes.length, equals(secret.length));
      expect(afterBytes.every((int b) => b == 0), isTrue);

      // Verify zero stray CSPRNG temp files remain.
      final strayTmps = tempDir
          .listSync()
          .where((FileSystemEntity e) => e.path.endsWith('.tmp'))
          .toList();
      expect(strayTmps, isEmpty);
    });

    test('CRV-009 & CRV-012: System32 bcrypt parity, prototype-key guard & toString redaction',
        () async {
      if (Platform.isWindows) {
        final salt = VaultCryptoIsolate.generateRandomBytes(16);
        final winKey = await const WindowsBcryptPbkdf2Engine().deriveKey(
          passphrase: 'system32-bcrypt-check',
          salt: salt,
          iterations: 1000,
        );
        final dartKey = await const PureDartPbkdf2Engine().deriveKey(
          passphrase: 'system32-bcrypt-check',
          salt: salt,
          iterations: 1000,
        );
        expect(winKey, equals(dartKey));
      }

      for (final badKey in const <String>[
        '__proto__',
        'constructor',
        'prototype',
        'toString',
        'valueOf',
      ]) {
        expect(
          ThemeIds.tryNormalizeThemeId(badKey),
          isNull,
          reason: 'badKey=$badKey must be rejected',
        );
      }

      const loc = AppStorageLocations(
        dataDirPath: 'sensitive_user_dir',
        legacyV3DbPath: 'sensitive_legacy_dir',
        snapshotsDirPath: 'sensitive_snap_dir',
      );
      expect(loc.toString(), isNot(contains('sensitive_user_dir')));
      final snap = VaultStatusSnapshot(
        state: VaultState.unlocked,
        noPassphraseEnabled: false,
        nickname: 'SecretLuna',
        pendingCorruptionNotice: 'Encrypted database corruption detected.',
      );
      expect(snap.toString(), isNot(contains('SecretLuna')));
    });
  });

  group('Gate 2A — DBM-001/002/003/004/010/011/012/018/019 Hardening', () {
    test('DBM-001: multi-user default & unconfirmed wipe fail closed; confirmed wipe removes cold -journal',
        () async {
      const engine = PureDartPbkdf2Engine();
      final verifier = LegacyV3PasswordVerifier(pbkdf2Engine: engine);
      final h1 = await verifier.hashForTesting(
        passphrase: 'user-one-pass',
        iterations: 1000,
      );
      final h2 = await verifier.hashForTesting(
        passphrase: 'user-two-pass',
        iterations: 1000,
      );

      final legacy = sqlite3.open(legacyDbPath);
      legacy.execute('PRAGMA journal_mode = PERSIST;');
      createLegacyV3Schema(legacy);
      legacy.execute(
        "INSERT INTO users (id, username, password_hash, nickname) VALUES "
        "(1, 'alice', ?, 'Alice'), (2, 'bob', ?, 'Bob');",
        <Object?>[h1, h2],
      );
      legacy.execute(
        "INSERT INTO cycles (user_id, period_start, period_end) VALUES "
        "(1, '20261101', '20261105');",
      );
      legacy.close();
      expect(File('$legacyDbPath-journal').existsSync(), isTrue);

      final migrator = LegacyV3Migrator(
        storagePaths: storagePaths,
        pbkdf2Engine: engine,
        verifier: verifier,
        v4KdfIterations: 1000,
        clock: () => fakeNow,
      );

      // Default call preserves app.db AND normalizes compact date '20261101' (`DBM-010`).
      final reportDefault = await migrator.migrateLegacyUser(
        userId: 1,
        passphrase: 'user-one-pass',
      );
      expect(reportDefault.legacyWiped, isFalse);
      expect(File(legacyDbPath).existsSync(), isTrue);
      expect(File('$legacyDbPath-journal').existsSync(), isTrue);
      final verifyVault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: engine,
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      await verifyVault.unlock(passphrase: 'user-one-pass');
      expect(
        verifyVault.requireOpenDatabase().rawDb
            .select('SELECT period_start FROM cycles;')
            .single['period_start'],
        equals('2026-11-01'),
      );
      await verifyVault.lock();

      // Explicit wipe with confirmWipeOtherUsers=true wipes app.db AND cold -journal!
      for (final f in dataDir.listSync()) {
        f.deleteSync(recursive: true);
      }
      final reportConfirmed = await migrator.migrateLegacyUser(
        userId: 1,
        passphrase: 'user-one-pass',
        cleanupPolicy: LegacyCleanupPolicy.wipeAfterVerified,
        confirmWipeOtherUsers: true,
      );
      expect(reportConfirmed.legacyWiped, isTrue);
      expect(File(legacyDbPath).existsSync(), isFalse);
      expect(File('$legacyDbPath-journal').existsSync(), isFalse);
    });

    test('DBM-002: pending_rename crash recovery recovers .migrating, refuses empty DB, and verifies marker before wipe',
        () async {
      const engine = PureDartPbkdf2Engine();
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final salt = VaultCryptoIsolate.generateRandomBytes(16);
      final kek = await VaultCryptoIsolate.deriveKek(
        passphrase: 'crash-recover-pass',
        salt: salt,
        iterations: 1000,
        engine: engine,
      );
      final markerId = VaultCryptoIsolate.generateMarkerIdHex();

      // Stage orphaned .migrating encrypted DB with markerId + 1 cycle.
      final stagedPath = '${dbPath()}.migrating';
      final staged = EncryptedDatabase.openEncrypted(dbPath: stagedPath, dek: dek);
      staged.runInTransaction((Database raw) {
        raw.execute(
          "INSERT INTO profile (id, nickname) VALUES (1, 'MigratedUser');",
        );
        raw.execute(
          "INSERT INTO cycles (period_start, period_end, period_days) "
          "VALUES ('2026-10-01', '2026-10-05', 5);",
        );
        SchemaV3.upsertMetaEpoch(
          raw,
          metaEpoch: 1,
          migrationMarkerId: markerId,
          updatedAtUtc: '2026-12-15 09:00:00',
        );
      });
      staged.close();

      // Write VaultMeta v2 with stage='pending_rename' + migrationPendingLegacyCleanup=true.
      final pendingMeta = await VaultMetaStore.buildSignedMetaV2(
        dek: dek,
        kek: kek,
        salt: salt,
        kdfIterations: 1000,
        metaEpoch: 1,
        migrationStage: VaultMeta.stagePendingRename,
        migrationPendingLegacyCleanup: true,
        migrationMarkerId: markerId,
      );
      VaultCryptoIsolate.zeroFill(kek);
      VaultMetaStore(metaPath()).writeSync(pendingMeta);

      // Leftover legacy plaintext app.db.
      File(legacyDbPath).writeAsBytesSync(utf8.encode('LEGACY_DB'), flush: true);

      // Pre-unlock blind cleanup MUST refuse while pending_rename / marker is set!
      final migrator = LegacyV3Migrator(
        storagePaths: storagePaths,
        pbkdf2Engine: engine,
        v4KdfIterations: 1000,
      );
      expect(await migrator.completePendingLegacyCleanupIfNeeded(), isFalse);
      expect(File(legacyDbPath).existsSync(), isTrue);

      // Unlock recovers .migrating -> periodiq_v4.db, verifies marker, and cleans app.db!
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: engine,
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);

      final status = await vault.unlock(passphrase: 'crash-recover-pass');
      expect(status.state, equals(VaultState.unlocked));
      expect(status.nickname, equals('MigratedUser'));
      expect(File(dbPath()).existsSync(), isTrue);
      expect(File(stagedPath).existsSync(), isFalse);
      expect(File(legacyDbPath).existsSync(), isFalse);

      final activeMeta = VaultMetaStore(metaPath()).readSync()!;
      expect(activeMeta.migrationStage, equals(VaultMeta.stageActive));
      expect(activeMeta.migrationPendingLegacyCleanup, isFalse);

      // If BOTH periodiq_v4.db and .migrating vanish while marker is set -> fail closed!
      await vault.lock();
      File(dbPath()).deleteSync();
      await expectLater(
        () => vault.unlock(passphrase: 'crash-recover-pass'),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.legacyMigrationFailed,
          ),
        ),
      );
      expect(File(dbPath()).existsSync(), isFalse);
    });

    test('DBM-003: SQLITE_BUSY never triggers quarantine or .corrupt-* files',
        () async {
      final dek = VaultCryptoIsolate.generateRandomBytes(32);
      final metaStore = VaultMetaStore(metaPath());
      final db = EncryptedDatabase.openEncrypted(dbPath: dbPath(), dek: dek);
      db.rawDb.execute("INSERT INTO profile (id, nickname) VALUES (1, 'Busy');");

      // Hold an exclusive write transaction on a second handle (`SQLITE_BUSY`).
      db.rawDb.execute('BEGIN EXCLUSIVE;');
      db.rawDb.execute(
        "UPDATE profile SET nickname = 'BusyLock' WHERE id = 1;",
      );

      await expectLater(
        () => DbCorruptionQuarantine.openOrRecover(
          dbPath: dbPath(),
          dek: dek,
          metaStore: metaStore,
          clock: () => fakeNow,
        ),
        throwsA(isA<SqliteException>()),
      );

      db.rawDb.execute('ROLLBACK;');
      db.close();

      final corruptFiles = dataDir
          .listSync()
          .where((FileSystemEntity e) => e.path.contains('.corrupt-'))
          .toList();
      expect(corruptFiles, isEmpty);
    });

    test('DBM-004: bad hosted key deletes key and falls back to passphrase with ZERO quarantine',
        () async {
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: const PureDartPbkdf2Engine(),
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);

      await vault.initializeVault(
        nickname: 'HostedUser',
        passphrase: 'hosted-real-pass',
      );
      await vault.enableNoPassphraseView(
        currentPassphrase: 'hosted-real-pass',
        riskAck: const NoPassphraseRiskAck(
          understoodLocalDiskExposure: true,
          acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
        ),
      );
      await vault.lock();

      // Corrupt the escrowed key in SecureStore.
      await secureStore.writeBytes(
        SqliteVaultRepository.hostedDekKey,
        VaultCryptoIsolate.generateRandomBytes(32),
      );

      await expectLater(
        vault.unlockWithHostedKey,
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.vaultLocked,
          ),
        ),
      );
      expect(await secureStore.readBytes(SqliteVaultRepository.hostedDekKey), isNull);
      expect(
        dataDir
            .listSync()
            .where((FileSystemEntity e) => e.path.contains('.corrupt-')),
        isEmpty,
      );

      // Real passphrase unlock recovers intact DB with zero loss!
      final status = await vault.unlock(passphrase: 'hosted-real-pass');
      expect(status.state, equals(VaultState.unlocked));
      expect(status.nickname, equals('HostedUser'));
    });

    test('DBM-011, DBM-012, DBM-019 & BRG-002: post-commit wipe failure, .corrupt-* wipe, rollback & locked-only guard',
        () async {
      // 1) DBM-011: post-commit wipe failure returns legacyWiped=false without throwing.
      const engine = PureDartPbkdf2Engine();
      final verifier = LegacyV3PasswordVerifier(pbkdf2Engine: engine);
      final h = await verifier.hashForTesting(
        passphrase: 'wipe-fail-pass',
        iterations: 1000,
      );
      final legacy = sqlite3.open(legacyDbPath);
      createLegacyV3Schema(legacy);
      legacy.execute(
        "INSERT INTO users (id, username, password_hash, nickname) "
        "VALUES (1, 'solo', ?, 'Solo');",
        <Object?>[h],
      );
      legacy.close();

      final wiper = _FaultInjectingWiper()..failWipePathContains = 'legacy';
      SecureFileOps.setWiperForTesting(wiper);

      final migrator = LegacyV3Migrator(
        storagePaths: storagePaths,
        pbkdf2Engine: engine,
        verifier: verifier,
        v4KdfIterations: 1000,
        clock: () => fakeNow,
      );
      final report = await migrator.migrateLegacyUser(
        userId: 1,
        passphrase: 'wipe-fail-pass',
        cleanupPolicy: LegacyCleanupPolicy.wipeAfterVerified,
      );
      expect(report.legacyWiped, isFalse);
      expect(
        VaultMetaStore(metaPath()).readSync()!.migrationPendingLegacyCleanup,
        isTrue,
      );
      SecureFileOps.resetWiper();

      // 2) DBM-019: enableNoPassphraseView rolls back hosted DEK on meta write error.
      final vault = SqliteVaultRepository(
        storagePaths: storagePaths,
        secureStore: secureStore,
        pbkdf2Engine: engine,
        kdfIterations: 1000,
        clock: () => fakeNow,
      );
      addTearDown(vault.lock);
      await vault.unlock(passphrase: 'wipe-fail-pass');

      final metaFailWiper = _FaultInjectingWiper()
        ..failWritePathContains = 'vault_meta.json';
      SecureFileOps.setWiperForTesting(metaFailWiper);
      await expectLater(
        () => vault.enableNoPassphraseView(
          currentPassphrase: 'wipe-fail-pass',
          riskAck: const NoPassphraseRiskAck(
            understoodLocalDiskExposure: true,
            acknowledgedPhrase: NoPassphraseRiskAck.enConfirmationPhrase,
          ),
        ),
        throwsA(isA<FileSystemException>()),
      );
      SecureFileOps.resetWiper();
      expect(await secureStore.readBytes(SqliteVaultRepository.hostedDekKey), isNull);

      // 3) BRG-002: emergencyWipeVaultWhenLocked rejects unlocked calls unconditionally.
      await expectLater(
        () => vault.emergencyWipeVaultWhenLocked(
          confirmationToken: SqliteVaultRepository.requiredEmergencyWipeToken,
          requireConfirmationToken: true,
        ),
        throwsA(
          isA<DomainError>().having(
            (DomainError e) => e.code,
            'code',
            DomainErrorCode.validationError,
          ),
        ),
      );
      expect(File(dbPath()).existsSync(), isTrue);

      // 4) DBM-012: locked emergency wipe deletes .corrupt-* and -journal sidecars too!
      await vault.lock();
      final File corruptFile = File('${dbPath()}.corrupt-20261215_090000')
        ..writeAsBytesSync(<int>[1, 2, 3], flush: true);
      final File journalFile = File('${dbPath()}-journal')
        ..writeAsBytesSync(<int>[4, 5, 6], flush: true);
      await expectLater(
        () => vault.emergencyWipeVaultWhenLocked(
          requireConfirmationToken: true,
        ),
        throwsA(isA<DomainError>()),
      );
      await vault.emergencyWipeVaultWhenLocked(
        confirmationToken: SqliteVaultRepository.requiredEmergencyWipeToken,
        requireConfirmationToken: true,
      );
      expect(corruptFile.existsSync(), isFalse);
      expect(journalFile.existsSync(), isFalse);
      expect(File(dbPath()).existsSync(), isFalse);
      expect(File(metaPath()).existsSync(), isFalse);
    });
  });
}
