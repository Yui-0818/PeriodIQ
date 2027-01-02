# Changelog / 更新日志

## [4.1.4] - 2027-01-02 (Android split-ABI `versionCode 1045 / 2045 / 4045` · Windows x64)

Full-stack reliability, ABI/concurrency safety, cross-WebView compatibility, and anti-tautology CI hardening release across **8 sequential single-writer modules (`M1–M8`)** — preserving zero-network privacy, monochrome cosmic glass aesthetics, existing `v4.1.x` vault compatibility, and all `1,671` golden vectors.

### Highlights / 核心更新

- **`M1` — PPG DSP & ML v2.0.0 Engine Hardening / PPG 信号与算法边界加固**:
  - Hardened `PpgSignalProcessor` against `NaN`/`Infinity`, Nyquist violations, and 8-bit sample scaling edge cases, with expanded unit coverage in `test/core/ppg_signal_processor_test.dart`.
  - Hardened `AdaptiveV2Engine`, `CqrMondrian`, `PiqbV1Reader`, `PeriodiqV2Engine`, and `VaultProfile` calibrator, prior, and date bounds while keeping all `1,671` golden vectors intact (`71` v1 + `500` `adaptive_v2` + `500` `hybrid` + `500` `v2_multimodal` + `100` PPG).
- **`M2` — P0 `armeabi-v7a` `lseek64` FFI ABI, Dual-Clock 300s Lock & Data Hardening / 32 位 ARM ABI 修复、双时钟自动锁与存储加固**:
  - **P0**: Fixed `native_file_wiper.dart` `armeabi-v7a` `lseek64` FFI ABI mismatch (and enforced via Gate 1 static ABI contract).
  - Hardened `VaultLockController` dual-clock 300-second background auto-lock, historical open-cycle boundary/reminder rules (`CycleBoundaryPlanner`, `ReminderPlanner`), `VaultMeta v2` / `SqliteVaultRepository` hardening, `LegacyV3Migrator`, `BackupService`, `EncryptedSnapshotStore`, and `CsvCycleCodec`.
- **`M3` — Vault Lifecycle Serialization & Bridge Security / 保险箱生命周期串行化与桥接加固**:
  - Serialized concurrent vault lifecycle transitions inside `VaultSessionNotifier`, hardened bootstrap/emergency-wipe/device-prefs handling (`DevicePrefsStore`), sanitized RPC error responses, and tightened payload write caps (`BridgeDispatcher`, `BridgeSerializers`, `CycleDataNotifier`, `KernelProviders`).
- **`M4` — Web Core Async `LOCK_EPOCH`, Resume, Tilt Sync, Auth & History Mood / 前端内核异步隔离与交互修复**:
  - Hardened async `LOCK_EPOCH` gating, `visibilitychange` resume handling, tilt port sync, Auth Step 1 weak-passphrase rejection preserving nickname, History real `mood_level` & `mood_tags` rendering, and desktop titlebar transition hygiene (`api.domain.js`, `app.js`, `bridge.js`, `edit.js`, `state.js`, `auth.js`, `you.*.js`, `desktop.js`).
- **`M5` — Web UI Lock-Scrub Wave B, Insights Closing Dates, 360px ES Calendar & CJK Typography / 锁屏清零 B 波、洞察闭合日期与排版修复**:
  - Completed lock-scrub Wave B eliminating post-unlock blank headings/cards across pages; fixed Insights forecast ladder to plot exact closing dates (`v.end`) with `<7d`/`>90d` gaps; fixed Today `#k3` 0-complete guard; ensured 360px Spanish (`es`) Calendar fits cleanly with single-line `#ql` (`nowrap`); fixed desktop Windows `zh-CN` Journal `h1` weight (`400`) and trilingual i18n refinements (`es.js`, `zh-CN.js`).
- **`M6` — Android Tilt Livelock, WebView `<79` Fallback, KeyStore Self-Heal & Gradle Gate 9c / Android 原生稳定性与兼容性加固**:
  - Fixed `TiltSensorHandler.kt` livelock & OFF-state recenter (`{0.5, 0.5}`), added WebView `<79` virtual token delivery fallback in `MainActivity.kt`, added `SecureStoreHandler.kt` KeyStore write self-healing, guarded `PpgCameraHandler.kt` lifecycle races, hardened `FileIoHandler.kt`, and upgraded Gradle Privacy Gate Rule 9c (`build.gradle.kts`) with new `AndroidM6HardeningTest.kt` and `TiltSensorMathTest.kt` cases.
- **`M7` — Windows WebView2 `ProcessFailed`, `WM_ENDSESSION` Zeroing & Long-Path DLL / Windows 原生容错与退出清零**:
  - Hardened `webview2_window.{h,cpp}` with `ProcessFailed` recovery and DPI/move sync, added `WM_ENDSESSION` sensitive buffer zeroing in `main.cpp`/`win32_window.cpp`, hardened long-path DLL loading and `Runner.rc` metadata, and expanded pure-C++ `windows/tests/win_native_tests.cpp` and `run_windows_sandbox_smoke.ps1`.
- **`M8` — Anti-Tautology CI Gates, Privacy Gate v3 & Docs Sync / 反同义反复门禁与发布校验升级**:
  - Upgraded `.github/workflows/ci.yml` (all Actions SHA-pinned, `permissions: contents: read`, zero secrets) adding `android-jvm-and-privacy` and `windows-native-ctest` jobs plus mandatory Chromium enforcement (`PIQ_REQUIRE_CHROMIUM: '1'`).
  - Upgraded `verify_release_artifacts.dart` (`31/31` `--self-test` poisoned/clean fixtures), `verify_windows_release.ps1` (PE Load Config `/DEPENDENTLOADFLAG:0xA00`, mandatory `native_assets.json`, ASCII/UTF-16LE forbidden-path scan across `exe`/`dll`/`app.so`, zip-slip & bounded inflate, Android `aapt2 dump xmltree` `exported="false"` + optional camera `uses-feature`), Gate 1 (`gate_rules.dart`, `gate_self_test.dart`, bidirectional 65-RPC contract, FFI `lseek64`/`open` ABI contract, flat CSS gate), and Gate 2C (`18/18` Node web runtime & Edge CSS layout smoke across `411x914 en`, `360x740 es`, `1280x800 zh-CN`).
  - Synchronized `PRIVACY.md`, `README.md`, and `README_zh.md`.

### Verification & Honest `unverified` Notes

- **Automated Suites (`fix/v4.1.4 @ 62671cf`)**: `fvm flutter analyze` (`0` issues), `fvm flutter test` (`501/501`), Gate 1 (`65/65`), Gate 4B `--self-test` (`31/31`), Gate 2C (`18/18` + fail-closed missing-Chromium check), `1,671` golden vectors (`71` v1 + `38` config + `100` PPG + `500` `adaptive_v2` + `500` `hybrid` + `500` `v2_multimodal`), Windows Layer-A CTest (`1/1`) + Layer-B isolated WebView2 InPrivate sandbox smoke (`B1/B2 exit=2`, `B3 exit=1`, `B4 ok:true`), and Privacy Gate v3 Release verification (`R1–R12`).
- **3-Target Final Acceptance (`62671cf`, isolated synthetic `Luna` data)**:
  - **Redmi K60 (`4b98e856`, Android 15 / HyperOS `OS3.0.8.0.VMNCNXM`, WebView `159`, `120 Hz`)**: `52/52` local resources, `0` console/JS/CSP/runtime errors, HyperOS IME focus, real QTI `GAME_ROTATION_VECTOR` tilt ACK/recovery, Today/Calendar/History mood/Insights `v.end`/Journal API/You/lock-scrub & re-unlock PASS (`gfxinfo`: `873` frames, `24` jank `2.75%`, `p50 13ms`, `p95 21ms`).
  - **API 35 x86_64 AVD (`PeriodIQ_API35_x86_64`, WebView `124`)**: `52/52` local resources, `0` errors, Gboard IME & legacy short-passphrase safety, `360px` ES Calendar (`pgSW=360`, single-line `#ql`), cold `animator_duration_scale=0` `#tilt-reduced-note`, orientation/config change + Home/resume + Back exit, lock-scrub & re-unlock PASS.
  - **Windows Headless Edge CDP 12-Cell Matrix (`1280x800`/`800x600`/`360x740`/`412x915` × Dark/Light × `zh-CN`/`en`/`es`)**: `0` console/JS/CSP/external errors, `body.piq-shell:lang(zh)` Journal `h1` `400` and `0` CJK weights outside `400`/`700`, `--grain: none`, clean titlebar transitions, History `>90d` clamped, `360x740` ES Calendar rest `pgSW=360`, lock-scrub `0` `analysis.trace` leak, re-unlock headings & `#rhr-t1`/`#rhr-t2` restored.
- **Unverified**: Remote GitHub Actions runner execution of `.github/workflows/ci.yml` (pending PR push); physical older Android WebView `<79` hardware; real OS shutdown `WM_ENDSESSION`; physical multi-monitor mixed-DPI CJK IME drag; real-device Camera2 finger-over-lens PPG & SAF file picker/share sheet; clean Windows VM cold launch without dev directories. Release `periodiq.exe` was never launched on the dev machine (`L-05`).

## [4.1.3] - 2027-01-01 (Android split-ABI `versionCode 1044 / 2044 / 4044` · Windows x64)

Cross-device compatibility & stability release fixing Insights CSS rendering on older WebViews, Android IME/autofill/opacity focus glitches on Auth passphrase fields, and gyroscope/tilt-parallax reliability across heterogeneous Android sensor stacks — keeping zero-network privacy, monochrome cosmic glass aesthetics, and full desktop parity intact.

### Highlights / 核心更新

- **Insights Cross-Device CSS Compatibility / 洞察页跨设备 CSS 兼容性重构**:
  - Completely flattened `web_frontend/css/insights.css` from native CSS Nesting to universal flat CSS (`398` top-level CSSOM rules, `0` nested style rules, `0` nested at-rules, `44,443 B`) with **0 computed-style diffs** across all 4 viewport/theme combinations (`mobile/desktop × dark/light`, `69` selectors × `48` properties).
  - Added permanent repo-wide CSS compatibility gates in `test/architecture/layer_dependency_test.dart` (balanced syntax + zero CSS nesting across all `web_frontend/css/*.css`) and a new headless Chromium layout smoke suite `test/web_runtime/css_layout_smoke.test.mjs`, updating `web_bridge_contract_test.dart` caps & flat selector assertions.
- **Auth IME, Insets, Autofill & Focus Hardening / 鉴权页输入法、内边距与焦点加固**:
  - Moved `ViewCompat.setOnApplyWindowInsetsListener` and `ViewCompat.requestApplyInsets` from `webView` to `rootView` in `MainActivity.kt` so Chromium retains its internal inset handling while preserving Edge-to-Edge `systemBars`/`displayCutout`/`ime`; added `lastImeBottom` deduplication to eliminate per-frame `evaluateJavascript` storms and enabled `IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS` (API 26+).
  - Replaced double-counted `var(--x-kb) + var(--piq-inset-ime)` padding with `max(...)`, replaced `opacity: 0` on `.x-sec`/`.sec`/`#secin` masked inputs with transparent fill/text/caret (keeping `type="password"`), guarded `auth.js` `starChain.fit()` canvas buffer resizing behind dimension change checks, coalesced `ResizeObserver`/`visualViewport` `measure()` through `requestAnimationFrame`, and protected passphrase inputs from transient `window.__piqIme(false)` blurs.
- **Cross-Device Gyroscope Watchdog, Delivery Fallback & Reduced-Motion UX / 跨设备体感视差看门狗、回落与减动效提示**:
  - Added pure-Kotlin `TiltSensorTierSelector` in `TiltSensorHandler.kt` with a `650 ms` first-valid-sample watchdog, `6`-invalid-sample rejection (zero/NaN/infinite quaternions/accel), session-scoped dead-tier blacklist persisting across OFF→ON toggles, `activeTier` guard in `onSensorChanged` against stale queued events, `maxReportLatencyUs = 0`, `hasAnyTiltSensor()` hardware probe, and concise `PIQ_TILT` diagnostic logging.
  - Added `hasAnyTiltSensor` MethodChannel plumbing across `MainActivity.kt`, `AndroidTiltSensorService.checkAvailability()`, and `BridgeDispatcher` (`app.info.supportsTiltSensor`), two-way `tiltPort` teardown (`window.__piqTiltReset`), cold-start ACK/retry handshake (`800 ms` timeout, `2` attempts), and a `16 ms`-throttled `evaluateJavascript` fallback when `WebMessageChannel` is unavailable or fails.
  - Added trilingual `'you.tiltReducedNote'` (`zh-CN`/`en`/`es`) displaying a monochrome `.tilt-pop.piq-callout` (`#tilt-reduced-note`) inside You Zone 01 whenever tilt is enabled while `reducedMotion` is active.
- **Verification & Honest `unverified` Notes**:
  - Full automated suites passed: `fvm flutter analyze` (`0` issues), `fvm flutter test` (`450/450`), `gradlew :app:testDebugUnitTest` + `privacyGateDebug` (`scanned=170 hits=0`), `node --test` (`14/14`), and Windows Layer-A CTest (`1/1`) + Layer-B isolated WebView2 sandbox smoke (`ok:true`).
  - Runtime verified on **Redmi K60** (`4b98e856`, WebView `159`, HyperOS `com.miui.securityinputmethod` focus/CDP/Insights `398` rules/QTI `GAME_ROTATION_VECTOR` `9 ms` ACK + OFF→ON recovery), **API 35 x86_64 AVD** (WebView `124`, Setup IME/`#tilt-reduced-note`/Insights/tilt ACK), and diagnosed on **Xiaomi 15 Pro** (`dd6d4d5f`, HyperOS `OS3.0.302.0.WOBCNXM`) confirming the watchdog cleanly cascaded all 3 tiers when the device's OS/HAL `lsm6dsv` IMU sensor hub was frozen.
  - Older physical Android WebView `<120` hardware remains `unverified`.

## [4.1.2] - 2027-01-01 (Android split-ABI `versionCode 1043 / 2043 / 4043` · Windows x64)

Mobile 60fps compositor overhaul, zero-cut **Unhurried Celestial Pacing Grammar**, deterministic cold-start gyroscope recovery, and full-stack UX/interaction polish across all 5 pages — engineered for rock-solid smoothness on 4GB–6GB RAM Android devices while preserving full desktop (`body.piq-shell`) parity, zero-network privacy, and 100% test/contract integrity.

### Highlights / 核心更新

- **Mobile 60fps Compositor Engine (Zero Animations Cut) / 面向 4–6GB 手机的 60fps 零削减合成器重构**:
  - **You Page Celestial Singularity Handoff**: Replaced anisotropic mid-morph `border-radius` / `clip-path` transitions with symmetric zero-opacity singularity handoffs (`50%` circle ↔ isotropic rounded glass chamber, `max_scale = 1.000`, bridged by `<0.05ms` 4-point star glint), eliminating square-to-circle snaps and cutting `OnCreateSharedImage` / `WaitSyncToken` stalls while keeping `.entering` affine canvas overlays rigidly locked (`prepareEnter()` + `afterEnter()`).
  - **History Page Single-Layout GPU FLIP & Lockstep Auto-Center**: Replaced per-frame `grid-template-rows` expansion with single-layout GPU FLIP + pure-math ruler/tick sync (`flipShiftFor()`) and `t = 0` lockstep 44% optical auto-centering, restored the History ruler (`isShell` scope guard + headless `boot_hist()` `loop()` runtime contract), and eliminated History display/focus-weight glitches.
  - **Calendar Zero-Reflow Drawer, Harmonious Pacing & Reliable `#dx` Close**: Retired mobile `#dp` `clipPath` open, `#dpw.dp-closing` `grid-template-rows` close, and `110ms` rect polling in favor of pure GPU WAAPI (`780ms` open / `660ms` close, `cubic-bezier(.22,.61,.36,1)`), lockstep `calScrollGlide` landing cleanly at `scrollY = 0`, trimmed `#ql` cross-month delay (`500ms → 260ms`), stabilized `.pt-tray` (`min-height: 60px`), fixed `calendar.css` IME specificity shadow (`body:not(.piq-shell).piq-ime #pg-cal main`), and hardened `#dx` tap capture (`pointerdown` instant glide cancel + non-keyboard `e.preventDefault()` deferring `#nt` blur until after close begins).
  - **Insights Pre-Enter Hydration & Pure-Translate Orb**: Added `prepareEnter()` pre-hydrating `orbitRect`, centered `#orb`, and synchronous Frame 0 `#hb/#hf` 3D astrolabe rendering before `.entering` fade-in (eliminating cold/warm top-left jumps), locked mobile `#orb` to pure `translate3d`, and replaced mobile `swapHead()`/`roll()` raster blurs with compositor transforms.
  - **Licenses Modal & App-Wide VRAM Sweep**: Added symmetric expand/collapse choreography and sibling backdrop dimming for **You → Zone 05** `#lic-sheet`; retired mobile `.gl-rw`/`.gl-sw` rotating `mask-composite` sprites globally, replaced mobile `motion.js disclosure()` `clipPath` with GPU transforms, scoped per-frame CSS variables to page roots, and upgraded **Journal `.x-nt` `fit()`** to a zero-collapse grow fast-path (`0px` scroll jump while typing/deleting).
- **Android Cold-Start Gyroscope Handshake & Single-Owner Calibration / 冷启动陀螺仪确定性握手与灵敏度校准**:
  - Added origin-locked, `bridgeToken`-verified `window.syncTiltPort` fast-path in `MainActivity.kt` + Android-only `requestTiltPortSync()` in `app.js` (eliminating the cold-boot unlock↔port race with zero polling loops), fixed the AndroidX `WebMessagePortImpl` callback wrapper identity check (`hostPort !== tiltHostPort`) so `piq:tilt-ack` lands cleanly on cold start (`23ms`) and Home→Resume (`15ms`), and kept `Gate 2C (xi)` locked-state isolation intact.
  - Re-calibrated `TiltSensorHandler.kt` (`MAX_TILT_RAD = 0.28f`, `BASELINE_TAU_SEC = 7.5f`, `SMOOTH_TAU_SEC = 0.060f`, `0.15s + 0.35s` cosine warmup, `MAX_SLEW_PER_SEC = 3.2f`, `DEADZONE_DELTA = 0.008f / 0.014f`) and unchoked mobile JS double-filtering (`9.0/s`, `2.4*dt`, smoothstep `idleMix` with `0.45s` decay) with 7/7 `TiltSensorMathTest` JVM tests.
- **Verification & Honest `unverified` Notes**:
  - Verified on Redmi K60 (`4b98e856`) across all 5 pages (`0` runtime exceptions, `0` console errors, `16/16` live `rAF` frames, SurfaceFlinger video inspection, Calendar `#ql` `78.6 fps`, `rAF p95 24.9ms`, cold-start `tilt_port_ack ready=true`), plus full automated gates (`13/13` web contracts, `448/448` Flutter/Dart tests, `7/7` Android unit tests, `Privacy Gate v3` `hits=0`).
  - Physical 4GB–6GB low/mid-end Android hardware and clean Windows VM without dev directories remain `unverified` (Windows desktop validated via isolated Gate 5B + compile-time isolated sandbox).

## [4.1.1] - 2026-12-30 (Android split-ABI `versionCode 1042 / 2042 / 4042` · Windows x64)

Comprehensive root-cause remediation release closing **217/217 unique audited findings (`2 P0 · 38 P1 · 110 P2 · 67 P3`)** across **8 sequential single-writer modules (`M1–M8`)**, upgrading CI to the **Dual-Track Critical-Chain Quality Gate (Gates 1–6)** and enforcing **Dual-Platform Privacy Gate v3 (Rules R1–R12)** while maintaining seamless backward compatibility for existing `v4.1.0` vaults and zero drift across all `1,671` golden vectors.

### Summary by Remediation Module / 八大修复模块摘要

- **Module 1 (`M1`) — CI Foundation, Static Gate v3 & Core Math / PPG DSP (`14 IDs`)**:
  - Landed `.github/workflows/ci.yml` (least-privilege, zero secrets, SHA-pinned Actions, `.fvmrc` dynamic pinning), tracked `tool/ci/` policy & orchestrators (`privacy_gate_policy.json`, `run_quality_gate.{ps1,sh}`), `THIRD_PARTY_NOTICES.txt` source & bundled asset, and `test/architecture/{gate_rules,security_static_invariants_test,gate_self_test}.dart` with exact `pubspec.yaml`/`pubspec.lock` allowlist, multi-branch conditional-import parser, and repo-wide PolyForm header coverage.
  - Hardened `SpecialMath` (`logBetainc` / Student-t / overflow), `PyMath` (`-0.0` sign & overflow), `Sha256Pure` buffer zeroing, and 5-gate `PpgSignalProcessor` (subharmonic alias rejection `>180 BPM`, raw-sample saturation ratio, non-overlapping subwindow consensus, timestamp resampling + R/G coherence, `NaN`/`Infinity` fail-closed).
  - Added Linux `gcc -std=c11 -fsanitize=address,undefined` C11 PBKDF2 parity branch.
- **Module 2 (`M2`) — Stat v1 & ML v2.0.0 Causality, CUSUM Unlock & Backtest Integrity (`34 IDs`)**:
  - Fixed backward `cycleLength` clipping across `PredictionContext` and `MultiModalPredictionContext`, aligned `disruptorFlags` with the following interval (`sorted[i - 1]`), stopped `isAnomalous` from deadlocking Hawkins CUSUM drift resets, and fixed `AlgoEval` walk-forward backtest filtering of `<7` / `>90d` intervals via `actualCycleGapDays`.
  - Adopted Council **Option A** honest calibration telemetry (`cqrBucket < 0` reports `L0-B` / `uncalibrated` / `hermiteGate = 0.0` instead of false `calibrated`); documented `weights_v2.piqb` as dormant pending `v4.2.0` recalibration; hardened `PiqbV1Reader` & `calibrator_v2.json` bounds/TOCTOU safety while preserving all `1,571` algorithm golden vectors (`+100` PPG = `1,671` total).
  - Killed the tautological stress test assertion (`resetCount >= 0` → `>= 1` on undisrupted drift).
- **Module 3 (`M3a`/`M3b`) — `VaultMeta v2`, `SQLCipher Schema v3`, Crash-Safe Migration & Backup Hardening (`47 IDs`)**:
  - **P0 `DBM-001`**: Enforced default `deferCleanup` preserving multi-user legacy v3 `app.db` files (`COUNT(*) > 1`), with two-phase `pending_rename` + 128-bit `migrationMarkerId` crash recovery (`DBM-002`).
  - Introduced dual-layer `VaultMeta v2` (KEK-AAD immutable fields + `meta_epoch`, DEK-derived HMAC-SHA256 `metaMacBase64` for mutable flags) and additive `SchemaV3` (`vault_security_state.meta_epoch` & encrypted `dismissed_tz_cycle_start`, migrating & scrubbing legacy plaintext `tz:` tokens once on unlock).
  - Enforced atomic scoped hosted-DEK revocation on `changePassphrase()` (`SEAM4-003`), locked-only emergency wipe guard, `O_NOFOLLOW`/reparse-safe synchronous FFI zero-overwrite wiper (`CRV-007`), `System32\bcrypt.dll` full-path load, narrowed `DbCorruptionQuarantine` (busy-lock / bad hosted key never trigger `.corrupt-*`), `PIQ1 v2` AAD snapshots, 7-column CSV `dailyRecords` persistence, O(n) CSV / explicit-stack JSON parsing, and `cycle_signals` `WHERE excluded.accepted >= cycle_signals.accepted` protection.
- **Module 4 (`M4`) — Headless Bridge FSM, Lock/Wipe Serialization & Platform Services (`20 IDs`)**:
  - **P0 `BRG-002`**: Restricted `vault.emergencyWipe` strictly to locked state requiring exact `'WIPE VAULT'` confirmation token and awaited 5-point cleanup (share cache + reminder KeyStore alias + `.corrupt-*` / sidecars) before returning `wiped: true`.
  - Added monotonic `_lifecycleEpoch` preventing concurrent unlock/lock races, tiered RPC payload caps (`128 KiB` locked / `1 MiB` regular / `20 MiB` backup import / `8 MiB` decoded), cold-boot-only bootstrap auto-unlock, monotonic `onAppResumed()` 300s auto-lock, 5-gate tilt hibernation (`SEAM3-002`), and 3 new RPCs (`window.setBackInterceptEnabled`, `app.licenses`, `backup.restoreSnapshot` — `65` total).
- **Module 5 (`M5`) — Offline CSP, One-Shot Token, Cold-Boot Locale & 6-Page Lock Scrub (`23 IDs`)**:
  - Externalized `js/core/boot.js` with zero inline `<script>` blocks under strict `<meta>` CSP (`script-src 'self'; connect-src 'none'`), immediate `delete window.__piqBridgeToken` closure capture, CSPRNG request IDs, and `30s` RPC timeout.
  - Fixed shared Android/Windows cold-boot system locale handshake (`RTD-001` / `SEAM5-003`), defaulted `auth.js` multi-user deletion checkbox to unchecked (`WCA-003`), added unified `LOCK_EPOCH` discarding late RPC replies, implemented `registerLockScrub` across all 6 pages (preserving `#jtoday .x-td`), and landed `node --test` Gate 2C runtime contracts.
- **Module 6 (`M6`) — Midnight Rollover, Charts, Trilingual i18n OptA & Windows CJK `400/700` (`27 IDs`)**:
  - Added unlocked cross-midnight `hydrate()` refresh (`WCB-003`), single-source future prediction enforcement (`> TODAY`, zero local-mean fallback), `complete < 2` spread suppression (`RTD-004`), draft auto-flush + IME guard, `validIntervals` paired Hero ring filtering, and LUT / RHR axis safety guards.
  - Applied `V4-I02` OptA `zh-CN` pure-number spacing (`共{n}次`), localized `trace_localizer.dart`, removed hardcoded CSS/Canvas English strings, clamped Windows `body.piq-shell:lang(zh)` fonts strictly to `400`/`700` via semantic `--fw-*` tokens & `core.canvasFont()`, and added offline **You → Zone 05** third-party licenses drawer.
- **Module 7 (`M7`) — Android D2D XML, 3-Layer Screen Shield, Camera2 PPG & Gradle Gate v3 (`25 IDs`)**:
  - Added `res/xml/data_extraction_rules.xml` & `full_backup_content.xml` excluding all backup/D2D domains (`SEAM1-001`), explicit `usesCleartextTraffic="false"` (`AND-008`), 3-layer screen privacy shield preserving manual screenshots (`AND-001`: API 33+ `setRecentsScreenshotEnabled(false)` + `onPause` monochrome curtain + API 26–32 dynamic `FLAG_SECURE`), synced `enableOnBackInvokedCallback="true"` (`RTD-006`).
  - Hardened Camera2 PPG lock hierarchy (`lock -> frameLock -> lumaLock`), `pendingOpen` thread lifecycle, honest `lumaFrame`/`greenMean`/`blueMean` KDoc, `KeyStore` AAD upgrade with legacy fallback, `ReminderSlotCryptoStore` KeyStore alias deletion on wipe, NDK `-fstack-protector-strong -D_FORTIFY_SOURCE=2 -Wl,-z,relro,-z,now`, `enableV3Signing = true`, explicit `useLegacyPackaging = false`, excluded `DebugProbesKt.bin` / VCS proto, and Gradle Privacy Gate v3 (APK + `.aab` via `bundletool`).
- **Module 8 (`M8`) — Windows C++/WebView2 Isolation, Sandboxes, Compliance & Release Gate v3 (`27 IDs`)**:
  - Hardened Windows Win32/WebView2 (`InPrivate`, offline/background flags, disabled autosave/autofill/SmartScreen, `SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32)`, `/guard:cf` CFG, `ZeroAndDeleteFile` reparse-safe bool return, `LocalBlobGuard` DPAPI entropy upgrade, modal reentrancy guard, Release removal of `MENSTRUAL_DB_PATH`), rewrote `native_assets.json` to relative `"sqlite3mc.dll"`, fixed `Runner.rc` PolyForm copyright, and added `windows/tests/` Layer-A CTest + Debug-only `%TEMP%` Layer-B sandbox smoke.
  - Added `tool/ci/verify_release_artifacts.dart` (Dual-Platform Privacy Gate v3 R1–R12 + `SHA256SUMS.txt` `HEAD`/`tree` SHA traceability + poisoned-fixture `--self-test`) and `tool/ci/verify_windows_release.ps1`; activated **17/17 (100%) `kModuleGateFlags`** (with exact single-site `_executeFivePointWipe()` guard on `_secureStore.deleteAll()`); synchronized `NOTICE`, `PRIVACY.md`, `SECURITY.md`, `README.md`, `README_zh.md`, `DECISIONS.md`, and `AGENTS.md`.
  - **Honest `unverified` notes**: Clean Windows VM cold launch without dev directories and physical finger-over-lens PPG re-verification remain `unverified` until executed in target environments.

---

## v4.1.0 (Android `versionCode 41`, split-ABI: `1041 / 2041 / 4041` / Windows x64) — 2026-12-28

Multi-signal, dual-regime on-device prediction upgrade (**PeriodIQ ML v2.0.0**), holistic Astral aesthetic & unhurried motion choreography overhaul, Android Edge-to-Edge immersion, and zero-loss 120Hz fluency optimization — preserving the 3-second minimalist core flow, strict monochrome visual language, and zero-network privacy guarantees.

### Highlights / 核心亮点

- **SQLCipher Schema v2 (`PRAGMA user_version = 2`) / 增量加密存储升级**
  - Purely additive, single-transaction forward migration (`0 -> 2`, `1 -> 2`) adding `cycles.disruptor_flags`, optional `profile.typical_cycle_days` / `profile.self_regularity` cold-start priors, `weight_logs` (relative weight trajectory only — zero height/BMI columns), and `cycle_signals` (`tz_offset_min`, `cervical_mucus`, `ppg_rhr`).
  - Backward-compatible v3/v4.0/v4.1 JSON backup import/export with DEK-encrypted rolling-15 pre-import snapshots covering `weight_logs` and `cycle_signals` (while keeping `daily_journal` physically isolated).
- **PeriodIQ ML v2.0.0 Dual-Regime Prediction Engine (`v2_layer12_cqr` default) / 端侧多信号混合推理引擎**
  - Bundled verified offline model assets under `assets/models/v2.0.0/` (`PIQB v1` pack: Log-NIG posterior, SkipTrack adherence weighting, Hawkins CUSUM drift monitor, CQR-r conformal intervals, Hermite gating, and TreeSHAP feature attributions) with 5-level Fail-Closed fallback to `AdaptiveV2` / `stat-v1`.
  - Preserved frozen v1 `StatisticalPredictionEngine` parity across all 71 golden vectors.
  - Added expandable monochrome ephemeris **Calculation Trace** telemetry ledger (`#x-trace-btn`) on Insights and an on-device model boundary statement in You → Zone 05 About.
- **6 Optional, Zero-Hardware Progressive-Disclosure Signals / 六项零外设渐进披露体征信号**
  - **S1**: Celestial logarithmic **Orbit Calibration** drawer (`18–60` days with apex crown at `28`, plus 3 Time-Cadence Star-Beat regularity glyphs) integrated into Calendar header.
  - **#1**: Collapsible 1-tap cycle disruptor flags bitmask (zero-weighted from baseline) + overdue drift prompt + Memory ruler star badge.
  - **#3**: Automatic timestamped relative weight tracking from Profile updates (zero height/BMI, zero popups).
  - **#4**: Zero-permission passive timezone jump detection (`|Δ| >= 240 min`) using integer UTC offsets only and opaque hashed dismissal tokens.
  - **#5**: Today-only inline daily **Body Observation** (`偏干` / `黏稠` / `清透拉丝`) with `ⓘ` explanation callout inside Calendar Daily Details.
  - **#6**: Default-OFF opt-in Android Camera2 rear-lens **Heart Rate Observation (PPG)** with finger-aware EV control, windowed DSP consensus (`SQI >= 0.75`, `40..110 bpm` Fail-Closed gate, 35s thermal torch cutoff, scalar-only RAM stream), 64×64 monochrome optical viewfinder, twin eccentric eclipse orbits, 18-second time-bead track, heartbeat-to-starfield wave ripples, and a 30-day monochrome Fritsch-Carlson Hermite RHR trend lens on Insights (hidden on Windows).
- **Holistic Astral Aesthetic, Unhurried Motion & Editorial Restraint / 星轨美学、舒缓动效与文案克制**
  - Unified Today **Companion Arc** satellites (`记录今天 / 今日已记` + `[♥-ECG] 心率观测`), Calendar workspace (`日记本`), de-boxed hairline star-node `.piq-callout` progressive disclosures (zero card-inside-card), and `体感星空视差` with `ⓘ` disclosure in You Zone 01.
  - Upgraded Insights Observatory Cycle ↔ RHR transition to a directional celestial focal-plane shift with monochrome meridian beam sweep (`#obs-beam`) and continuous zero-jump `grid-template-rows` height reflow (`#cap-fold`).
  - Fixed Android 15 / HyperOS **Edge-to-Edge** transparent system bar integration (living starfield edge-to-edge in both Astral Night & Astral Day) and cross-OEM Today `#sw` alignment.
  - Fixed Memory (`#pg-hist`) card expand/collapse variable-font weight/width jump via continuous damped focus weighting (`en._fCur`, `0.5 - 0.3 * oa[i]`).
  - Calibrated tiered global animation pacing (+30%–65% longer, symmetric open/close curves) and pruned redundant touch hints & duplicate microcopy across all 6 pages.
- **Zero-Loss 120Hz Fluency & Security Hardening / 120Hz 零降质流畅度与安全加固**
  - Added batched `PIQStarAtlas` fast paths, zero-GC Today ring projection with half-plane culling, O(1) `scrollDelta` rect shifting across pages, and `Float32Array` Hermite/Cycle Y-LUTs — verified on Redmi K60 at `120Hz` (`0.75%` jank, GPU p95 `4ms`).
  - Added 10 unlocked-only JSON-RPC methods (`62` total) and 3 PPG push events (`ppg:sample`, `ppg:result`, `ppg:error`); all new RPCs fail closed with `UNAUTHORIZED` while locked, and all 4 lock/wipe paths synchronously stop PPG capture, wipe optical buffers & RAM caches, and broadcast `vault:locked`.
  - Verified with **327/327** Flutter/Dart tests, `fvm flutter analyze` (0 issues), Privacy Gate v2 Debug & Release (`hits=0`), headless Edge CDP dark/light motion audits, and Redmi K60 real-device acceptance.

### Distribution / 分发产物

- `app-arm64-v8a-release.apk` (recommended for modern Android devices)
- `app-armeabi-v7a-release.apk`
- `app-x86_64-release.apk`
- `PeriodIQ-v4.1.0-windows-x64.zip`

---

## v4.0.0 (Android `versionCode 40` / Windows x64) — 2026-12-19

First unified dual-platform release built on the **Rev 2.0 dual-core decoupled architecture** (`PeriodIQ-v4`).

### Highlights / 核心亮点

- **Dual-Core Decoupled Architecture / 双核解耦架构**
  - Unified both platforms onto a single adaptive `web_frontend/` rendered by native **Android `WebView` (`WebViewAssetLoader`)** and **Windows `WebView2` (local virtual host mapping)**, paired with a **Headless Flutter/Dart encrypted kernel** (`FlutterEngine` / `flutter::FlutterEngine`) over an in-process JSON-RPC bridge (`BridgeDispatcher`, 52 methods across 9 namespaces).
  - Completely eliminated the legacy Windows Python FastAPI `127.0.0.1` loopback server — **zero local HTTP ports**, **zero `INTERNET` permission** on Android Release, and **zero remote URLs or CDNs**.
- **Full-Database Encryption & Single-User Local Vault / 全库加密与单用户保险箱**
  - Migrated persistence to `sqlite3mc` in **SQLCipher v4** mode (`PRAGMA cipher = 'sqlcipher'; PRAGMA legacy = 4;`) with fail-closed cipher assertions and post-unlock corruption quarantine (`*.corrupt-<timestamp>`).
  - Added two-layer envelope encryption using **600,000-iteration `PBKDF2-HMAC-SHA256`** accelerated by Android NDK pure C JNI (`libpiq_pbkdf2.so`, Conscrypt fallback) and Windows `bcrypt.dll` FFI in a background isolate.
  - Replaced multi-user registration/login/session tokens with a single-user vault (nickname + passcode), dual-step confirmed **passcode-free view**, `300`-second background auto-lock with synchronous RAM + DOM scrub (`vault:locked`), a fail-closed locked-state RPC allowlist, a 5-tap emergency wipe reset (no recovery backdoor), and lossless auto-migration from legacy v3 plaintext `app.db` (zero-overwrite cleanup after row-count parity verification).
- **Prediction Engine & Statistical Parity / 预测引擎与黄金向量校验**
  - Ported all 7 statistical modules (Bayesian shrinkage + EMA) to pure Dart (`lib/domain/algo/`) behind a strategy interface (`CyclePredictionEngine`), keeping `lib/domain/` strictly free of Flutter and OS imports.
  - Verified against **71 golden vectors** and **38 configuration constants** (`<= 1e-9` tolerance, exact trace parity).
  - Added read-only walk-forward backtest (`AlgoEval.buildWalkForwardBacktest()`) surfaced via `analysis.snapshot` with `actual - predicted` error-sign alignment, strict `7..90`-day valid interval filtering, and preservation of historical `actual_date` / `error_days` during import.
- **Privacy, Backups & De-Gendered UX / 隐私保护、备份与去两性化文案**
  - Upgraded the private same-day journal to **1,000 Unicode code points** (physically isolated, never exported, never overwritten on import) with floating planet mood/body tags (up to 8 per day).
  - Added v3-compatible JSON/CSV full-package import/export (`8 MiB` read guard, `G1–G5` anomaly validation) with mandatory **AES-256-GCM encrypted rolling-15 pre-import snapshots** keyed by the active Vault DEK.
  - Retired legacy "safe period" / "fertile" phrasing across `zh-CN`, `en`, and `es` in favor of restrained **ovulation window / ovulation day** markers, routine-day blank space, and non-reproductive statistical notes.
- **120Hz Optical Motion & Native Platform Integration / 120Hz 动效与双端原生能力**
  - Delivered hardware-composited **astral night / astral day** themes (`Inter` woff2 subsets bundled offline + native CJK sans-serif fallback), liquid glass surfaces, 3-band gravity waves, and `visibilitychange`-gated zero-idle power discipline.
  - **Android**: Zero-permission SAF import/export, single-URI read-only share, 3-tier tilt parallax fallback, `AndroidKeyStore`-encrypted neutral offline reminder slots (`slots.enc` + `AlarmManager.setAndAllowWhileIdle` + 4-broadcast rescheduling), R8 shrinking, `--split-per-abi` (`arm64-v8a`, `armeabi-v7a`, `x86_64`), and Android 15 **16KB ELF page alignment** across all native libraries.
  - **Windows**: Native Win32/DWM frameless 8-direction-resizable monochrome shell (0px border line), single-instance guard, `Shell_NotifyIconW` system tray resident (`exit` / `tray` modes), and in-memory neutral offline reminders recalculated on wake; distributed as a portable `PeriodIQ-v4.0.0-windows-x64.zip`.
- **Pre-Release Visual & Verification Fixes (Redmi K60 Sign-Off) / 正式版封版修复**
  - Fixed mobile Memory page transition ruler transform alignment and vertical label orientation (`#pg-hist .cl`).
  - Fixed Insights forecast track empty indicator, Android WebView touch-focus highlight persistence, and `actual - predicted` backtest sign alignment.
  - Fixed Calendar backward-month jump grid duplication and refined mobile You planet switch choreography and avatar corona continuity.
  - Verified with **247/247** Flutter/Dart tests, **71/71** golden vectors, Privacy Gate v2 (Rules 1–9), `apksigner` v2 certificate verification (3/3 ABIs), and manual Redmi K60 acceptance.

### Distribution / 分发产物

- `app-arm64-v8a-release.apk` (recommended for modern Android devices)
- `app-armeabi-v7a-release.apk`
- `app-x86_64-release.apk`
- `PeriodIQ-v4.0.0-windows-x64.zip`

---

## Architectural Evolution from Legacy Line / 自旧版架构演进

### Legacy Android `3.2.0` (`versionCode 26`) — 2026-11-26

- Pure Kotlin host + `WebView` + standalone `android/frontend/` with pure Kotlin `algo/` (replaced Python/Chaquopy).
- Unencrypted local SQLite database, legacy multi-user account model, and separate frontend codebase from Windows.
- **v4.0.0 evolution**: Unified with Windows onto `web_frontend/` + Headless Dart/Flutter kernel, upgraded to full-database `sqlite3mc` SQLCipher v4 encryption with envelope DEK and NDK pure C PBKDF2, added encrypted rolling-15 snapshots, 1,000-code-point journal, de-gendered trilingual copy, `--split-per-abi` + 16KB alignment, and Privacy Gate v2.

### Legacy Windows `3.0.8` — Frozen Release Line

- Python 3.11 + FastAPI + `aiosqlite` (bound to `127.0.0.1` loopback) wrapped in a C# WinForms + WebView2 16:9 host (`PeriodIQ-Setup-3.0.8.exe`).
- Unencrypted SQLite, separate desktop frontend, and local HTTP loopback server.
- **v4.0.0 evolution**: Eliminated Python runtime, FastAPI, C# host, and all local HTTP ports; replaced with native Win32/DWM frameless 8-direction-resizable monochrome shell + WebView2 virtual host + Headless `flutter::FlutterEngine` + `sqlite3mc` SQLCipher v4 + Win32 tray resident + `bcrypt.dll` FFI acceleration.
