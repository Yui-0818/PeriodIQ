# Privacy Policy / 隐私政策

**Last Updated**: 2026-12-27

PeriodIQ is built on a strict **local-first, zero-telemetry** architecture. Your cycle, symptom, mood, and journal records belong exclusively to you.

## 1. Zero Data Collection

- **No servers, no cloud sync, no online accounts**: PeriodIQ does not operate any remote backend, online account registration, or username system. All data is stored locally on your device.
- **No analytics, no ads, no crash reporting**: Neither the Windows nor Android app integrates any third-party SDKs for analytics, advertising, or error telemetry.
- **No height, BMI, or GPS location data**: PeriodIQ stores zero `height_cm` or `bmi` fields and requests zero location/GPS permissions. Optional relative weight tracking stores only timestamped mass in kilograms (`weight_logs`), and passive timezone shift detection compares only integer UTC offsets in minutes (`tz_offset_min`) with opaque hashed dismissal tokens (`tz:<16-hex>`).

## 2. Single-User Local Security Vault

- **Local-only setup**: PeriodIQ operates as a single-user local vault using only a local nickname and a vault passcode, derived locally via 600,000-iteration salted PBKDF2-HMAC-SHA256.
- **Passcode-free view toggle**: An optional "免密保查看" (passcode-free view) toggle is provided. When disabled, both cold launch and returning after 5 minutes (300 seconds) in the background lock immediately and synchronously scrub RAM/DOM caches (and stop any active PPG capture). All authentication state and credentials stay 100% on-device.

## 3. Network Isolation & Optional Camera Permission

- **Android**: Release builds strip `android.permission.INTERNET`, strip all location permissions, and lock `android:allowBackup="false"` in `AndroidManifest.xml`, preventing network connections and cloud/ADB backups. All UI assets and prediction models run 100% locally on-device.
- **Opt-in Camera (Android only)**: `android.permission.CAMERA` is declared with `android.hardware.camera` and `android.hardware.camera.flash` marked `required="false"`. It is **OFF by default** and requested at runtime only when you manually enable the optional morning PPG check. Processing computes only a center `64×64` ROI red-channel scalar mean and saturation ratio in RAM, enforces a hard `35`-second thermal torch cutoff, releases the camera immediately on pause/stop/lock, and **never saves, caches, or uploads camera frames or raw waveforms** (only scalar `(recorded_date, bpm, sqi, accepted)` enters the encrypted SQLCipher database).
- **Windows**: PeriodIQ runs as a native offline desktop shell with WebView2 local virtual host mapping, zero local HTTP server, zero loopback listener, zero external CDN requests, and no camera PPG capture. All fonts and assets are bundled locally.

## 4. Data Control & Retention

- **Import / Export**: You can export your full cycle data package as JSON or CSV at any time. Importing creates an automatic DEK-encrypted AES-256-GCM snapshot before replacing data (retaining up to 15 rolling snapshots). Daily journal entries and mood tags stay strictly local and are excluded from export packages by design.
- **Uninstall**: Uninstalling the Windows application does not automatically delete your local user data directory so you do not accidentally lose records. On Android, clearing app data or uninstalling removes the app's private local storage according to standard Android OS behavior.

## 5. Medical Disclaimer

PeriodIQ performs statistical estimation based on historical cycle records. It is **not a medical device** and must not be used for medical diagnosis, treatment, or contraception.

---

## 隐私声明（中文摘要）

- **零收集、零上传、零位置/身高/BMI**：无远程服务器、无云同步、无在线账号/注册体系、无统计埋点、无广告或崩溃上报；零身高/BMI 字段、零 GPS 或城市位置权限，被动跨时区检测仅比较整数分钟 UTC 偏移（`tz_offset_min`）并以不可逆哈希令牌记录忽略状态。
- **单用户本地安全保险库**：仅使用本地昵称与保险库口令（本地 600,000 次加盐 PBKDF2-HMAC-SHA256 派生）；提供可选「免密保查看」开关，关闭时冷启动及后台超过 5 分钟（300 秒）返回立即锁定并同步清零内存/DOM 缓存（同时立即停止任何活跃 PPG 采样）。
- **物理级断网与可选相机边界**：Android Release 移除 `android.permission.INTERNET` 与全部位置权限，锁定 `android:allowBackup="false"`；`CAMERA` 搭配 `required="false"` 且严格**默认关闭（Opt-in）**，仅在用户手动开启晨起 PPG 后动态申请。原生侧仅在内存中计算中心 `64×64` ROI 标量红通道均值与饱和率，硬上限 `35` 秒自动关闭闪光灯，退后台/停止/锁屏即刻释放相机，**零图像帧与零原始波形落盘/上传**（仅标量结果写入加密主库）。Windows 端为原生离线桌面壳，零本地 HTTP 服务与零外链 CDN，且自动隐藏 PPG 功能。
- **数据自主可控**：支持兼容 v3/v4.0/v4.1 的 JSON/CSV 整包导入导出（导入前自动创建 AES-256-GCM 加密快照，滚动保留 15 份），每日日记与心情严格本地留存、永不纳入导出包；Windows 端卸载不删除用户数据目录。
- **免责声明**：本工具仅做统计推算，非医疗器械，不可用于诊断、治疗或避孕。
