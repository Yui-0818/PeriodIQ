# Privacy Policy / 隐私政策

**Last Updated**: 2026-12-10

PeriodIQ is built on a strict **local-first, zero-telemetry** architecture. Your cycle, symptom, mood, and journal records belong exclusively to you.

## 1. Zero Data Collection

- **No servers, no cloud sync, no online accounts**: PeriodIQ does not operate any remote backend, online account registration, or username system. All data is stored locally on your device.
- **No analytics, no ads, no crash reporting**: Neither the Windows nor Android app integrates any third-party SDKs for analytics, advertising, or error telemetry.

## 2. Single-User Local Security Vault

- **Local-only setup**: PeriodIQ operates as a single-user local vault using only a local nickname and a vault passcode, stored locally as a salted PBKDF2-HMAC-SHA256 hash.
- **Passcode-free view toggle**: An optional "免密保查看" (passcode-free view) toggle is provided. When disabled, both cold launch and returning after 5 minutes (300 seconds) in the background lock immediately. All authentication state and credentials stay 100% on-device.

## 3. Network Isolation

- **Android**: Release builds strip `android.permission.INTERNET` and lock `android:allowBackup="false"` in `AndroidManifest.xml`, preventing network connections and cloud/ADB backups. All UI assets and prediction algorithms run 100% locally on-device.
- **Windows**: PeriodIQ runs as a native Flutter offline executable with zero local HTTP server, zero loopback listener, and zero external CDN requests. All fonts and visual assets are bundled locally.

## 4. Data Control & Retention

- **Import / Export**: You can export your full cycle data package as JSON or CSV at any time. Importing creates an automatic local `pre-import-*.json` snapshot before replacing data (retaining up to 15 rolling snapshots). Daily journal entries and mood tags stay strictly local and are excluded from export packages by design.
- **Uninstall**: Uninstalling the Windows application does not automatically delete your local user data directory so you do not accidentally lose records. On Android, clearing app data or uninstalling removes the app's private local storage according to standard Android OS behavior.

## 5. Medical Disclaimer

PeriodIQ performs statistical estimation based on historical cycle records. It is **not a medical device** and must not be used for medical diagnosis, treatment, or contraception.

---

## 隐私声明（中文摘要）

- **零收集、零上传**：无远程服务器、无云同步、无在线账号/注册体系、无统计埋点、无广告或崩溃上报；所有周期、症状、心情与日记仅保存在本机。
- **单用户本地安全保险库**：仅使用本地昵称与保险库密码（本地加盐 PBKDF2-HMAC-SHA256 哈希存储）；提供可选「免密保查看」开关，关闭时冷启动及后台超过 5 分钟（300 秒）返回立即锁定，全部鉴权与凭证 100% 留在本机。
- **物理级断网**：Android Release 移除 `android.permission.INTERNET` 并锁定 `android:allowBackup="false"`；Windows 为原生 Flutter 离线可执行程序，无本地 HTTP 服务、无回环监听、无外链 CDN 请求，字体与资源全部本地打包。
- **数据自主可控**：支持 JSON/CSV 整包导入导出（导入前自动创建 `pre-import-*.json` 本地快照，滚动保留 15 份），每日日记与心情严格本地留存、默认不纳入导出包；Windows 端卸载不删除用户数据目录。
- **免责声明**：本工具仅做统计推算，非医疗器械，不可用于诊断、治疗或避孕。
