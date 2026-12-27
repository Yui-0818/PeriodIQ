# Changelog / 更新日志

## v4.1.0 (Android `versionCode 41` / Windows x64) — 2026-12-28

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
