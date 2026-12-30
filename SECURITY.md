# Security Policy / 安全策略

## Reporting a Vulnerability

If you discover a security or privacy vulnerability in PeriodIQ (for example, an unintended data leak, local vault/lock bypass, platform channel exposure, or local storage exposure), **please do not open a public GitHub Issue**.

Instead, report it privately via email:

- **Contact**: `aaaj6719@gmail.com`
- **Subject**: `[PeriodIQ Security] <brief description>`

Please include steps to reproduce, affected platform (Windows or Android), and any relevant proof-of-concept details. You will receive an acknowledgement as soon as possible.

## Security Guarantees Verified in Every Build

### Vault, Envelope & Lifecycle Hardening
- **`VaultMeta v2` Dual-Layer Envelope & `SchemaV3` Anti-Rollback**: Immutable envelope fields plus a monotonic `meta_epoch` are bound into KEK AES-GCM AAD, mutable flags are authenticated via a DEK-derived HMAC-SHA256 (`metaMacBase64`), and `SQLCipher Schema v3` (`vault_security_state.meta_epoch`) blocks stale `vault_meta.json` replay while upgrading legacy v4.1.0 `VaultMeta v1` transparently.
- **Passphrase-Change Auto-Revocation (`SEAM4-003`)**: `changePassphrase()` deletes the scoped hosted DEK key in OS secure storage (never `deleteAll()`), forces `noPassphraseEnabled = false`, and increments `meta_epoch` atomically so previously escrowed credentials cannot survive passphrase rotation.
- **Locked-Only 5-Point Emergency Wipe (`BRG-002`)**: `vault.emergencyWipe` is strictly restricted to the locked state (`!isUnlocked && _db == null && _activeDek == null`), requires the explicit `'WIPE VAULT'` confirmation token, awaits share-cache/reminder-KeyStore cleanup before returning `wiped: true`, and uses a single guarded `_secureStore.deleteAll()` site strictly inside `_executeFivePointWipe()`.
- **Crash-Safe Multi-User Legacy Migration (`DBM-001` / `DBM-002`)**: Default migration preserves multi-user legacy v3 `app.db` files (`deferCleanup`), uses two-phase `pending_rename` + 128-bit `migrationMarkerId` verification, and scrubs legacy files only after row-count parity and unlock verification.
- **Synchronous `LOCK_EPOCH` Scrub & Strict CSP**: `index.html` ships zero inline `<script>` blocks under `<meta>` CSP (`script-src 'self'; connect-src 'none'`; native response headers add `frame-ancestors 'none'` and `X-Content-Type-Options: nosniff`). `bridge.js` captures and immediately deletes `window.__piqBridgeToken` into closure scope. Lock/wipe paths increment `LOCK_EPOCH` to discard late RPC replies and synchronously scrub RAM, DOM, canvas, and backup plaintext closures.

### Dual-Platform Privacy Gate v3 (`tool/ci/privacy_gate_policy.json`, Rules R1–R12)
- **GitHub Actions Linux PR CI (`.github/workflows/ci.yml`)**: Least-privilege (`permissions: contents: read`, `persist-credentials: false`, zero secrets, full commit-SHA pinned Actions), dynamically reads `.fvmrc`, and enforces: `flutter analyze`, exact `pubspec.yaml`/`pubspec.lock` dependency allowlist, **17/17 active** `kModuleGateFlags` static rules + negative self-tests, `node --test` web runtime contracts, real `sqlite3mc` cross-layer security tests, `1,671` golden vectors, C11 `gcc -fsanitize=address,undefined` PBKDF2 checks, and `verify_release_artifacts.dart --self-test` poisoned-fixture checks.
- **Android Release Hardening (APK + AAB)**: XML-DOM manifest parser enforces the exact permission allowlist (`POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, opt-in `CAMERA`, `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`), `allowBackup="false"`, `usesCleartextTraffic="false"`, `dataExtractionRules` + `fullBackupContent` excluding all domains (`cloud-backup` & `device-transfer`), `exported="false"` on private components, `isDebuggable = false`, **`.aab` audit via `bundletool` (fail-closed)**, **`apksigner` v2+v3 signing** pinned to the release certificate SHA-256, `zipalign -P 16`, explicit `useLegacyPackaging = false`, removal of `DebugProbesKt.bin`/`version-control-info.textproto`/`OFL.txt`, and bundled `assets/notices/THIRD_PARTY_NOTICES.txt`.
- **Windows Release Hardening (`verify_windows_release.ps1` + Gate 4B/5B)**: Verifies `native_assets.json` carries zero drive-letter or build-machine paths (relative `"sqlite3mc.dll"` only), checks `periodiq.exe` PE `DllCharacteristics` (`HEVA`, `ASLR`, `NX`, **`CFG=True / 0x4000`**), scans ASCII & UTF-16LE bytes for zero test/path sentinels (`PERIODIQ_TEST_ISOLATION`, `PIQ_TEST_SANDBOX_ROOT`, `MENSTRUAL_DB_PATH`, `keystore.properties`, `my_project`), enforces root `LICENSE`/`NOTICE`/`THIRD_PARTY_NOTICES.txt` and zero `.pdb`/`.db`/`.jks`/`OFL.txt`, and validates native C++ helpers via isolated CTest & Debug-only `%TEMP%` sandbox smoke (never touching `%LOCALAPPDATA%`).
- **Release Traceability (`SHA256SUMS.txt`)**: Generated from clean tag commits recording exact 40-char `HEAD` SHA, Git `tree` SHA, split-ABI Android `versionCode`s (`abiBase + buildNumber`), pinned signing fingerprint, byte sizes, and SHA-256 hashes verified by `verify_release_artifacts.dart`.
