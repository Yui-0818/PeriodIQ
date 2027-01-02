<div align="center">

<img src="assets/banner.png" alt="PeriodIQ v4.1.4 Banner" width="100%" />

<br />

# PeriodIQ

**Private. Offline. Encrypted.**
A local-first, zero-network cycle timepiece and dual-regime prediction app for **Android** and **Windows**.

[![Release](https://img.shields.io/badge/Release-v4.1.4-111111)](#download)
[![Android](https://img.shields.io/badge/Android-4.1.4%20(API%2026%2B)-3DDC84?logo=android&logoColor=white)](#download)
[![Windows](https://img.shields.io/badge/Windows-4.1.4%20(x64)-0078D6?logo=windows&logoColor=white)](#download)
[![Encryption](https://img.shields.io/badge/Encryption-SQLCipher%20v4%20(sqlite3mc)-0F766E)](#security-and-architecture)
[![Network](https://img.shields.io/badge/Network-Zero%20INTERNET%20Permission-18181B)](PRIVACY.md)
[![License](https://img.shields.io/badge/License-PolyForm%20Noncommercial%201.0.0-E11D48)](LICENSE)

**English** · [简体中文](README_zh.md) · [Changelog](CHANGELOG.md) · [Privacy Policy](PRIVACY.md) · [Commercial Licensing](COMMERCIAL.md)

</div>

---

## Preview

<div align="center">
  <img src="assets/demo.gif" alt="PeriodIQ v4.1.4 Showcase Demo" width="820" />
</div>

### Android

<div align="center">
<table>
  <tr>
    <td align="center"><img src="assets/screenshots/android-today-dark.png" width="210" alt="Today · Astral Night" /><br /><sub><b>Today · Astral Night</b></sub></td>
    <td align="center"><img src="assets/screenshots/android-today-light.png" width="210" alt="Today · Astral Day" /><br /><sub><b>Today · Astral Day</b></sub></td>
    <td align="center"><img src="assets/screenshots/android-calendar-dark.png" width="210" alt="Calendar · Orbit Calibration" /><br /><sub><b>Calendar · Orbit Calibration</b></sub></td>
  </tr>
  <tr>
    <td align="center"><img src="assets/screenshots/android-ppg-dark.png" width="210" alt="Heart Rate · Optical PPG" /><br /><sub><b>Heart Rate · Optical PPG</b></sub></td>
    <td align="center"><img src="assets/screenshots/android-insights-dark.png" width="210" alt="Insights · Hermite RHR" /><br /><sub><b>Insights · Hermite RHR</b></sub></td>
    <td align="center"><img src="assets/screenshots/android-insights-trace-dark.png" width="210" alt="Insights · Prediction Trace" /><br /><sub><b>Insights · Prediction Trace</b></sub></td>
  </tr>
</table>
</div>

### Windows Desktop

<div align="center">
<table>
  <tr>
    <td align="center"><img src="assets/screenshots/win-desktop-dark.png" width="420" alt="Windows Desktop · Astral Night" /><br /><sub><b>Adaptive Desktop Shell · Astral Night</b></sub></td>
    <td align="center"><img src="assets/screenshots/win-desktop-light.png" width="420" alt="Windows Desktop · Astral Day" /><br /><sub><b>Adaptive Desktop Shell · Astral Day</b></sub></td>
  </tr>
</table>
</div>

> All previews above are rendered using 100% synthetic local demo data with no real personal records.

---

## Why PeriodIQ?

Most cycle trackers store sensitive health records on remote servers, bundle behavioral analytics, or require online accounts. **PeriodIQ v4.1.4 is engineered from the ground up so your data stays encrypted on your own device and never touches the network.**

| Guarantee | PeriodIQ v4.1.4 | Typical Cloud Trackers |
|---|---|---|
| **Storage & Encryption** | 100% local SQLite encrypted at rest via `sqlite3mc` SQLCipher v4 + `VaultMeta v2` AAD/HMAC + `Schema v3` anti-rollback (`600,000` PBKDF2-HMAC-SHA256 rounds) | Remote cloud servers (often vendor-accessible) |
| **Android Network Permission** | **None** (`INTERNET` omitted, `usesCleartextTraffic="false"`, `allowBackup="false"`, full D2D XML exclusions, verified by Privacy Gate v3) | Full network & background sync |
| **Windows Network & Ports** | **Zero** outbound requests and **zero** local HTTP / loopback ports (WebView2 InPrivate `WebResourceRequested` HTTP interception + memory bridge, PE CFG enabled) | Cloud APIs, CDNs, or local listeners |
| **Accounts / Telemetry / Ads** | Single-user local vault; zero accounts, zero analytics, zero ads | Mandatory login & tracking SDKs |
| **Data Ownership** | v3-compatible JSON/CSV import & export with rolling-15 AES-256-GCM pre-import snapshots | Vendor lock-in |

> **Medical Disclaimer**: PeriodIQ is a statistical estimation tool based solely on historical cycle data. It is **not** a medical device and must not be used for medical diagnosis, treatment, or contraception.

---

## Key Features

- **Dual-Core Decoupled Architecture**: Pairs a single adaptive monochrome web interface (`web_frontend/`, rendered via hardware-composited Android `WebView` + `WebViewAssetLoader` and Windows `WebView2` `WebResourceRequested` offline HTTP interception) with a **Headless Flutter/Dart encrypted kernel** over an in-process JSON-RPC bridge — **zero local ports, zero remote URLs, zero CDNs**.
- **Full-Database Encryption & Single-User Vault**:
  - Whole-database `sqlite3mc` encryption in **SQLCipher v4** mode (`PRAGMA cipher = 'sqlcipher'; PRAGMA legacy = 4;`) with fail-closed cipher assertions and corruption quarantine (`*.corrupt-<timestamp>`).
  - Envelope key derivation powered by **600,000-iteration PBKDF2-HMAC-SHA256** (Android NDK pure C JNI `libpiq_pbkdf2.so` with Conscrypt fallback; Windows `bcrypt.dll` FFI inside a background isolate).
  - No registration, usernames, or cloud tokens — just a local nickname and vault passcode. Optional **passcode-free view** requires dual-step strong confirmation; when disabled, cold launches and 300-second background timeouts lock immediately and synchronously scrub both kernel RAM and WebView DOM via `vault:locked`.
  - High-threshold 5-tap emergency wipe reset when locked (zero backdoor recovery) and lossless auto-migration from legacy v3 plaintext `app.db` (zero-overwrites and deletes legacy files after parity verification).
- **PeriodIQ ML v2.0.0 Dual-Regime Prediction Engine (`lib/domain/algo/`)**:
  - Dual-regime multi-signal architecture (`v2_layer12_cqr` default champion) with verified offline assets bundled under `assets/models/v2.0.0/` and 5-level Fail-Closed fallback to `AdaptiveV2` / `stat-v1`.
  - Frozen v1 statistical parity preserved across **71 golden vectors** and **38 configuration constants** (`<= 1e-9` tolerance), plus **500 `adaptive_v2`**, **500 `hybrid` + 104 TreeSHAP**, **500 `v2_multimodal`**, and **100 PPG** golden vectors.
  - Supports **6 optional, zero-hardware progressive-disclosure signals** protecting the 3-second core flow: skippable cold-start prior (`S1`), collapsible 1-tap disruptor flags (`#1`), silent relative weight shift (`#3`, zero height/BMI), zero-permission passive integer-offset timezone jump (`#4`, zero GPS), default-OFF 3-tier daily natural observation (`#5`), and default-OFF Android-only Camera2 rear-lens PPG morning check (`#6`, `SQI >= 0.75`, `40..110 bpm` Fail-Closed gate, 35s thermal cutoff, RAM-only scalar ROI, strict monochrome ring, hidden on Windows).
  - Strictly excludes abnormal intervals outside `7..90` days from summary statistics and preserves historical prediction actuals during import.
- **Restrained, De-Gendered Cycle Language**:
  - Replaces legacy "safe period" / "fertile window" terminology across all three languages with restrained **ovulation window / ovulation day** markers, leaving routine days unmarked and keeping statistical descriptions non-reproductive.
- **Private Same-Day Journal**:
  - Supports up to **1,000 Unicode code points** per day alongside controlled mood and physical tags.
  - Physically isolated on device: **never included in JSON/CSV exports** and never overwritten by imports.
- **Safe Import & Export**:
  - Full-package JSON and CSV import/export compatible with legacy v3 backups, protected by an `8 MiB` read guard and `G1–G5` anomaly validation gates.
  - Automatically writes a DEK-encrypted **AES-256-GCM pre-import snapshot** before replacing data (rolling retention of the latest **15 snapshots**).
- **60/120Hz Optical Motion, Unhurried Celestial Pacing & Native Platform Integration**:
  - Strict monochrome **astral night / astral day** themes (`Inter` woff2 subsets bundled offline + native system CJK sans-serif fallback), hardware `backdrop-filter` liquid glass, calibrated rulers, planetary system settings (**Celestial Singularity Handoff**), single-layout GPU FLIP cards with lockstep 44% optical auto-centering, symmetric **Unhurried Celestial Pacing** (`660–780ms`), and 3-band gravity waves engineered for a flat `>=60fps` floor on 4GB–6GB RAM phones and silky `120Hz` on flagship/desktop displays — pausing `rAF` and unregistering tilt sensors immediately when hidden or locked (`visibilitychange`).
  - **Android**: Zero-permission SAF import/export, single-URI read-only share, deterministic cold-start tilt parallax handshake (`window.syncTiltPort` + 3-tier fallback + cosine warmup & slew-capped single-owner smoothing), 3-layer screen privacy shield (API 33+ `setRecentsScreenshotEnabled(false)` + `onPause` monochrome curtain + API 26–32 dynamic `FLAG_SECURE` keeping manual screenshots intact), full D2D backup blocking, `AndroidKeyStore`-encrypted neutral offline reminder slots (`slots.enc` + `AlarmManager.setAndAllowWhileIdle` + 4-broadcast rescheduling), R8 shrinking, `--split-per-abi`, v2+v3 signing, and Android 15 **16KB page alignment**.
  - **Windows**: Native Win32/DWM frameless 8-direction-resizable monochrome shell (no system border line), WebView2 **InPrivate** offline isolation, PE `/guard:cf` Control Flow Guard, single-instance guard, `Shell_NotifyIconW` system tray resident (`exit` / `tray` close modes), and in-memory neutral offline reminders recalculated on wake.
- **Trilingual UI (`简体中文` / `English` / `Español`)**:
  - Instant runtime switching with 6 automated i18n integrity gates (key parity, placeholder parity, brand-term lock, CJK spacing, de-gendered terminology, and full domain error coverage).

---

## Download

Official pre-built binaries are distributed exclusively via **[GitHub Releases](https://github.com/Yui-0818/PeriodIQ/releases)**:

| Platform | Version | Artifact | Requirements |
|---|---|---|---|
| **Android (armeabi-v7a)** | `4.1.4` (`versionCode 1045`) | `app-armeabi-v7a-release.apk` | Android 8.0+ (API 26+), 32-bit ARM |
| **Android (arm64-v8a)** | `4.1.4` (`versionCode 2045`) | `app-arm64-v8a-release.apk` | Android 8.0+ (API 26+), 64-bit ARM (recommended) |
| **Android (x86_64)** | `4.1.4` (`versionCode 4045`) | `app-x86_64-release.apk` | Android 8.0+ (API 26+), x86_64 / emulators |
| **Windows (x64 portable)** | `4.1.4` | `PeriodIQ-v4.1.4-windows-x64.zip` | Windows 10/11 x64 + WebView2 Runtime + VC++ 2015–2022 x64 Redistributable |

> Split-per-ABI Android `versionCode` follows `abiBase + pubspecBuildNumber` (`1000` armeabi-v7a / `2000` arm64-v8a / `4000` x86_64; e.g., `v4.1.3+44` shipped as `1044` / `2044` / `4044`, `v4.1.4+45` ships as `1045` / `2045` / `4045`).

### Verify Integrity

Always verify downloaded artifacts against `SHA256SUMS.txt` attached to the release:

```powershell
# Windows (PowerShell)
Get-FileHash .\PeriodIQ-v4.1.4-windows-x64.zip -Algorithm SHA256
```

```bash
# Linux / macOS / Git Bash
sha256sum -c SHA256SUMS.txt
```

- **Android Release Signing Certificate SHA-256**: `b91d5070906b8326ed8603f84f4f55c195fd58699ae29dabd71edb265f57080a`
- **Windows Runtime & SmartScreen Note**: Windows portable builds use dynamic MSVC CRT (`MSVCP140.dll`, `VCRUNTIME140(_1).dll`) — ensure the Microsoft Visual C++ 2015–2022 x64 Redistributable and WebView2 Runtime are installed. Windows binaries are distributed unsigned (standard for independent noncommercial releases); verify the SHA-256 hash against `SHA256SUMS.txt` before launching `periodiq.exe`. Your encrypted data is stored under `%LOCALAPPDATA%`, so deleting or replacing the extracted program folder **never deletes your database**.
- **Third-Party Open Source Notices**: Full attributions for `Inter` (SIL OFL 1.1), `sqlite3mc` (MIT), `package:sqlite3` (MIT), and `Microsoft.Web.WebView2` SDK are distributed in [`THIRD_PARTY_NOTICES.txt`](THIRD_PARTY_NOTICES.txt) (shipped in the Windows ZIP root alongside `LICENSE` and `NOTICE`, bundled at `assets/notices/THIRD_PARTY_NOTICES.txt` in Android APK/AAB, and viewable offline in **You → Zone 05**).

---

## Security and Architecture

```text
Web Rendering Layer (web_frontend/ · Android WebView / Windows WebView2)
        │  in-process JSON-RPC bridge (zero local HTTP ports, zero CDN)
        ▼
Bridge & App Kernel (lib/bridge/ + lib/app/ · Headless FlutterEngine)
        │  fail-closed locked-state allowlist + vault:locked memory scrub
        ▼
lib/domain/ (pure Dart)  ◄────  lib/data/ (sqlite3mc SQLCipher v4, envelope DEK, snapshots, v3 migrator)
                                        │
                                        ▼
                                lib/platform/ + android/ + windows/
```

```text
PeriodIQ-v4/
├─ web_frontend/            # Unified HTML/CSS/ES Module/Canvas UI + bundled Inter woff2 subsets
├─ lib/
│  ├─ main.dart             # Headless kernel entrypoint
│  ├─ core/                 # CalendarDate, Python-parity math, SHA-256 & pure-Dart PPG processor
│  ├─ domain/               # Pure Dart entities, business gates, reminder planner & algo/ (v1 + ML v2.0.0)
│  ├─ data/                 # SQLCipher Schema v3, VaultMeta v2 AAD/HMAC, JSON/CSV codec, PIQ1 v2 snapshots, 2-phase v3 migrator
│  ├─ platform/             # Native abstractions (secure_store, crypto, file_io, ppg, reminder, sensor, storage, window, app_info)
│  ├─ app/                  # Headless Riverpod kernel providers, state notifiers & trilingual localizations
│  └─ bridge/               # In-process BridgeDispatcher (65 RPC methods / 5 events) & HeadlessBridgeHost
├─ assets/models/v2.0.0/    # Verified offline ML v2.0.0 runtime assets (SHA-256 locked; weights_v2.piqb dormant pending v4.2.0)
├─ assets/notices/          # Bundled THIRD_PARTY_NOTICES.txt (Inter OFL 1.1, sqlite3mc MIT, WebView2 SDK)
├─ tool/ci/                 # Tracked CI policy manifest, dual-platform Privacy Gate v3 verifier & sandbox runners
├─ android/                 # Kotlin WebViewAssetLoader host, Camera2 opt-in PPG (CAMERA required=false), NDK libpiq_pbkdf2.so, D2D XML, 3-layer shield & Privacy Gate v3
├─ windows/                 # Win32/DWM frameless shell, WebView2 InPrivate WebResourceRequested host, tray resident, BCrypt FFI & CTest core
├─ design/logos/            # Brand master icon assets
└─ test/                    # Architecture (17/17 active), security, web runtime (node --test), i18n, bridge, data, platform & 1,671 golden vector tests
```

---

## Build from Source

Toolchain is pinned via **FVM** (`.fvmrc`: Flutter `3.50.2` / Dart `3.14.2`). Always invoke `fvm flutter` and `fvm dart`.

### Prerequisites

- **Common**: FVM with Flutter `3.50.2` (Dart `3.14.2`)
- **Android**: JDK 17+, Android SDK (`minSdk 26`, `targetSdk 36`), Android NDK `r28c` (`28.2.13676358`), CMake `3.22.1`
- **Windows**: Windows 10/11 x64, Visual Studio Build Tools (MSVC + CMake), WebView2 Runtime

### Verify & Test

```bash
# Static analysis
fvm flutter analyze

# Full PR quality gate (mirrors GitHub Actions: analyze, Gate 1 17/17, Gate 2 Dart + Node, Gate 3 golden/algo/PPG/C11, Gate 4B --self-test)
powershell -NoProfile -ExecutionPolicy Bypass -File tool/ci/run_quality_gate.ps1 -Mode PR

# Standalone Privacy Gate v3 poisoned-fixture self-test
fvm dart run tool/ci/verify_release_artifacts.dart --self-test

# Full unit, architecture, bridge, i18n, and golden vector suite
fvm flutter test -r compact

# Standalone pure-Dart statistical golden vector gate (71 vectors + 38 constants)
fvm dart run test/algo/golden_vector_cli.dart
```

### Build Release Artifacts

```powershell
# Windows x64 Release AOT
fvm flutter build windows --release

# Android Release split-per-abi APKs & AAB (requires PIQ_KEYSTORE_PROPERTIES or -Ppiq.keystore.properties; fails closed otherwise)
fvm flutter build apk --release --split-per-abi
fvm flutter build appbundle --release
```

Every Android and Windows release build is validated by **Privacy Gate v3 (Rules R1–R12)** driven by `tool/ci/privacy_gate_policy.json`, enforcing zero `INTERNET` permission, `usesCleartextTraffic="false"`, `allowBackup="false"`, full D2D XML exclusions, `.aab` `bundletool` audit, `apksigner` v2+v3 pinned cert, `zipalign -P 16`, Windows `native_assets.json` zero absolute paths, PE CFG/HEVA/ASLR/NX, zero test-macro binary strings, and bundled `THIRD_PARTY_NOTICES.txt`.

---

## License & Commercial Use Policy

PeriodIQ is source-available under the **[PolyForm Noncommercial License 1.0.0](LICENSE)**.

- **Permitted**: Personal use, local self-builds, academic research, learning, and noncommercial modifications (with attribution and notice retention).
- **Strictly Prohibited Without Authorization**: **Any commercial use of any part of PeriodIQ** — including source code, prediction algorithms, UI/UX assets, compiled binaries, or derivative works — is strictly forbidden without a separate written commercial license from the author.

To request a commercial license, see **[COMMERCIAL.md](COMMERCIAL.md)** or contact **Yui_0818** at `aaaj6719@gmail.com`.

---

## Security, Privacy & Contributing

- **Privacy Policy**: [PRIVACY.md](PRIVACY.md)
- **Security Policy**: [SECURITY.md](SECURITY.md)
- **Changelog**: [CHANGELOG.md](CHANGELOG.md)
- **Contributing**: [CONTRIBUTING.md](CONTRIBUTING.md) (please review the dual-license contributor terms before opening a PR)
- **Notices**: [NOTICE](NOTICE) · [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt)
