<div align="center">

<img src="assets/banner_zh.png" alt="PeriodIQ v4.1.4 Banner" width="100%" />

<br />

# PeriodIQ

**私密、离线、全库加密。**
一款面向 **Android** 与 **Windows** 的本地优先、零联网经期节律时计与双体制预测工具。

[![Release](https://img.shields.io/badge/版本-v4.1.4-111111)](#下载与校验)
[![Android](https://img.shields.io/badge/Android-4.1.4%20(API%2026%2B)-3DDC84?logo=android&logoColor=white)](#下载与校验)
[![Windows](https://img.shields.io/badge/Windows-4.1.4%20(x64)-0078D6?logo=windows&logoColor=white)](#下载与校验)
[![Encryption](https://img.shields.io/badge/加密-SQLCipher%20v4%20(sqlite3mc)-0F766E)](#安全与架构)
[![Network](https://img.shields.io/badge/网络-零%20INTERNET%20权限-18181B)](PRIVACY.md)
[![License](https://img.shields.io/badge/协议-PolyForm%20Noncommercial%201.0.0-E11D48)](LICENSE)

[English](README.md) · **简体中文** · [更新日志](CHANGELOG.md) · [隐私政策](PRIVACY.md) · [商业授权说明](COMMERCIAL.md)

</div>

---

## 界面预览

<div align="center">
  <img src="assets/demo_zh.gif" alt="PeriodIQ v4.1.4 升级亮点演示" width="820" />
</div>

### Android 端

<div align="center">
<table>
  <tr>
    <td align="center"><img src="assets/screenshots/android-today-dark.png" width="210" alt="今日 · 星穹夜" /><br /><sub><b>今日 · 星穹夜</b></sub></td>
    <td align="center"><img src="assets/screenshots/android-today-light.png" width="210" alt="今日 · 星穹昼" /><br /><sub><b>今日 · 星穹昼</b></sub></td>
    <td align="center"><img src="assets/screenshots/android-calendar-dark.png" width="210" alt="日历 · 轨道校准" /><br /><sub><b>日历 · 轨道校准</b></sub></td>
  </tr>
  <tr>
    <td align="center"><img src="assets/screenshots/android-ppg-dark.png" width="210" alt="心率观测 · 光学 PPG" /><br /><sub><b>心率观测 · 光学 PPG</b></sub></td>
    <td align="center"><img src="assets/screenshots/android-insights-dark.png" width="210" alt="洞察 · 静息心率趋势" /><br /><sub><b>洞察 · 静息心率趋势</b></sub></td>
    <td align="center"><img src="assets/screenshots/android-insights-trace-dark.png" width="210" alt="洞察 · 算法推算轨迹" /><br /><sub><b>洞察 · 算法推算轨迹</b></sub></td>
  </tr>
</table>
</div>

### Windows 桌面端

<div align="center">
<table>
  <tr>
    <td align="center"><img src="assets/screenshots/win-desktop-dark.png" width="420" alt="Windows 桌面 · 星穹夜" /><br /><sub><b>自适应桌面壳 · 星穹夜</b></sub></td>
    <td align="center"><img src="assets/screenshots/win-desktop-light.png" width="420" alt="Windows 桌面 · 星穹昼" /><br /><sub><b>自适应桌面壳 · 星穹昼</b></sub></td>
  </tr>
</table>
</div>

> 以上界面均基于本地合成演示数据生成，不含任何真实个人记录。

---

## 为什么选择 PeriodIQ？

市面上绝大多数经期工具将最私密的健康记录上传至云端服务器，夹带广告或行为追踪，并要求强制登录。**PeriodIQ v4.1.4 从底层架构确保你的数据始终加密留在自己的设备上，彻底脱离网络。**

| 隐私与安全承诺 | PeriodIQ v4.1.4 | 常见云端经期应用 |
|---|---|---|
| **存储与加密** | 100% 本机 SQLite，`sqlite3mc` SQLCipher v4 全库加密 + `VaultMeta v2` AAD/HMAC + `Schema v3` 防回滚（`600,000` 次 PBKDF2-HMAC-SHA256） | 远程云端服务器（通常对服务商可见） |
| **Android 联网权限** | **无**（不声明 `INTERNET`，`usesCleartextTraffic="false"`，`allowBackup="false"`，全域 D2D XML 排除，Privacy Gate v3 核验） | 完整联网与后台同步 |
| **Windows 网络与端口** | **零**出站请求、**零**本地 HTTP / 回环端口监听（WebView2 InPrivate `WebResourceRequested` 离线拦截 + 内存桥接，启用 PE CFG） | 云端接口、第三方 CDN 或本地监听端口 |
| **账号 / 遥测 / 广告** | 单用户本地保险箱；零账号、零统计埋点、零广告 | 强制注册与数据追踪 SDK |
| **数据自主权** | 兼容 v3 的 JSON/CSV 导入导出，导入前自动写入 AES-256-GCM 加密快照（滚动保留 15 份） | 平台锁定、难以迁移 |

> **医学免责声明**：PeriodIQ 仅基于历史周期数据进行统计推算，**不是医疗器械**，输出仅供参考，不能用于医学诊断、治疗或避孕依据。

---

## 核心特性

- **双核解耦架构**：将唯一一套自适应单色前端（`web_frontend/`，Android 走原生 `WebView` + `WebViewAssetLoader`，Windows 走原生 `WebView2` `WebResourceRequested` 离线 HTTP 拦截）与 **Headless Flutter/Dart 全加密内核** 通过进程内 JSON-RPC 内存桥直连 —— **零本地端口、零远程外链、零 CDN**。
- **全库物理加密与单用户本地保险箱**：
  - 基于 `sqlite3mc` 的 **SQLCipher v4** 兼容模式全库加密（`PRAGMA cipher = 'sqlcipher'; PRAGMA legacy = 4;`），配 Fail-Closed 加密断言与损坏库改名隔离自愈（`*.corrupt-<timestamp>`）。
  - 两层信封密钥派生采用 **600,000 次 PBKDF2-HMAC-SHA256**（Android 端由 NDK 纯 C JNI `libpiq_pbkdf2.so` 加速并保留 Conscrypt 兜底；Windows 端在后台 Isolate 内经 `bcrypt.dll` FFI 加速）。
  - 彻底移除注册、用户名与云端 Token，仅需本地昵称与密保口令；「免密保查看」开启须经双步强确认，关闭时冷启动即锁、切后台满 `300` 秒自动上锁并经 `vault:locked` 同步清零内核 RAM 与 WebView DOM。
  - 锁屏态提供高门槛 5 点清空重置逃生口（零找回后门），并支持旧版 v3 明文 `app.db` 自动无损迁移（校验一致后覆零销毁旧库）。
- **PeriodIQ ML v2.0.0 双体制多信号预测引擎（`lib/domain/algo/`）**：
  - 默认采用经校准验证的双体制引擎（`v2_layer12_cqr`），离线模型资产随包置于 `assets/models/v2.0.0/`，支持五级 Fail-Closed 自动回退至 `AdaptiveV2` / `stat-v1`。
  - 冻结的 v1 统计基线仍通过全部 **71 组黄金向量** 与 **38 项配置常量**（`<= 1e-9`）；同时通过 **500 组 `adaptive_v2`**、**500 组 `hybrid` + 104 组 TreeSHAP**、**500 组 `v2_multimodal`** 与 **100 组 PPG** 黄金向量回归。
  - 在死守 3 秒极简主流程前提下，提供 **6 项零硬件可选渐进式披露信号**：可一键跳过冷启动先验（`S1`）、折叠式 1-tap 周期干扰标记（`#1`）、静默相对体重轨迹（`#3`，零身高/BMI 列）、零权限被动整数时区偏移跳变提示（`#4`，零 GPS）、默认关闭的三档日常自然观察（`#5`），以及默认关闭且仅 Android 可用的 Camera2 后置镜头晨起 PPG 采样（`#6`，`SQI >= 0.75` 与 `40..110 bpm` Fail-Closed 门禁、35s 热保护断电、纯内存标量 ROI、严格单色星盘环、Windows 自动隐藏）。
  - 严格过滤 `7..90` 天范围外的异常周期以免污染统计均值，导入备份时完整保留既有历史回测结果。
- **克制、去两性化的表达边界**：
  - 三语全量清退「安全期 / 易孕期」等表述，统一收敛为克制的 **排卵期 / 排卵日** 标记，常规日期留白，统计详情保持非生殖导向。
- **当日私密日记**：
  - 单日支持最多 **1,000 个 Unicode 码点** 与受控心境/体感标签。
  - 物理级隔离：**永不进入 JSON/CSV 导出包**，导入恢复时亦不会被覆盖。
- **安全导入导出与加密快照**：
  - 支持向下兼容 v3 的 JSON/CSV 整包导入导出，内置 `8 MiB` 读前预检与 `G1–G5` 异常门禁。
  - 任何覆写导入前强制写入以当前 Vault DEK 加密的 **AES-256-GCM 快照**（滚动保留最新 **15 份**，磁盘零明文旁路）。
- **60/120Hz 硬件光学合成、舒缓星轨节律与原生端体验**：
  - 极简黑白 **星穹·夜 / 昼** 双主题（本地打包 4 个 `Inter` woff2 子集 + 系统原生 CJK 无衬线回退），真硬件 `backdrop-filter` 液态玻璃、刻度标尺、行星系设置（**零透明奇点交接**）、单布局 GPU FLIP 卡片与锁步 44% 光学回中、对称**舒缓星轨节律（`660–780ms`）**及三段引力波转场，兼顾 4GB–6GB 运存手机 `>=60fps` 稳定流畅度与旗舰/桌面端 `120Hz` 丝滑体验；页面隐藏/锁屏时立即暂停 `rAF` 并注销体感传感器。
  - **Android 端**：零存储权限 SAF 导入导出与单 URI 只读分享、冷启动确定性握手体感微视差（`window.syncTiltPort` + 三级传感器降级 + 余弦预热防跳变单点滤波）、三层无打扰防窥护盾（API 33+ `setRecentsScreenshotEnabled(false)` + `onPause` 纯黑白遮罩 + API 26–32 动态 `FLAG_SECURE`，保留用户手动截屏）、全域 D2D 备份阻断、`AndroidKeyStore` 独立加密中性离线提醒槽位（`slots.enc` + `AlarmManager.setAndAllowWhileIdle` + 四广播重挂）、R8 压缩、`--split-per-abi` 分架构瘦身、v2+v3 签名与 Android 15 **16KB 页对齐**。
  - **Windows 端**：原生 Win32/DWM 无边框八向自由缩放纯黑白壳（零系统白线）、WebView2 **InPrivate** 离线隔离、PE `/guard:cf` 控制流防护、单实例保护、`Shell_NotifyIconW` 系统托盘常驻（`exit` / `tray` 二态关闭策略）与睡眠唤醒重算的进程内中性离线提醒。
- **三语即时切换（`简体中文` / `English` / `Español`）**：
  - 支持运行期热切换，并内置 6 重自动化 i18n 门禁（键集一致、占位符一致、E 层品牌词锁定、中文混排空格规范、去两性化禁词拦截及领域错误码全覆盖）。

---

## 下载与校验

官方正式构建产物仅通过 **[GitHub Releases](https://github.com/Yui-0818/PeriodIQ/releases)** 分发：

| 平台 | 版本 | 成品文件 | 系统要求 |
|---|---|---|---|
| **Android（armeabi-v7a）** | `4.1.4`（`versionCode 1045`） | `app-armeabi-v7a-release.apk` | Android 8.0+（API 26+），32 位 ARM |
| **Android（arm64-v8a）** | `4.1.4`（`versionCode 2045`） | `app-arm64-v8a-release.apk` | Android 8.0+（API 26+），64 位 ARM（推荐） |
| **Android（x86_64）** | `4.1.4`（`versionCode 4045`） | `app-x86_64-release.apk` | Android 8.0+（API 26+），x86_64 / 模拟器 |
| **Windows（x64 绿色包）** | `4.1.4` | `PeriodIQ-v4.1.4-windows-x64.zip` | Windows 10/11 x64 + WebView2 Runtime + VC++ 2015–2022 x64 运行库 |

> Android 分架构 APK 的 `versionCode` 遵循 `abiBase + pubspecBuildNumber`（`1000` armeabi-v7a / `2000` arm64-v8a / `4000` x86_64；例如 `v4.1.3+44` 为 `1044` / `2044` / `4044`，`v4.1.4+45` 为 `1045` / `2045` / `4045`）。

### 完整性校验

下载后请务必对照 Release 附带的 `SHA256SUMS.txt` 校验文件哈希：

```powershell
# Windows（PowerShell）
Get-FileHash .\PeriodIQ-v4.1.4-windows-x64.zip -Algorithm SHA256
```

```bash
# Linux / macOS / Git Bash
sha256sum -c SHA256SUMS.txt
```

- **Android 正式签名证书 SHA-256 指纹**：`b91d5070906b8326ed8603f84f4f55c195fd58699ae29dabd71edb265f57080a`
- **Windows 运行库与 SmartScreen 提示说明**：Windows 绿色包链接动态 MSVC 运行库（`MSVCP140.dll`、`VCRUNTIME140(_1).dll`），请确保系统已安装 **Microsoft Visual C++ 2015–2022 x64 Redistributable** 与 **WebView2 Runtime**。产品为独立非商用分发（未购买商业代码签名证书），首次启动 `periodiq.exe` 若出现 SmartScreen 提示，核对 SHA-256 与 `SHA256SUMS.txt` 一致后再运行。加密数据位于 `%LOCALAPPDATA%`，删除或替换程序解压目录**不会丢失你的本机数据**。
- **第三方开源声明**：`Inter`（SIL OFL 1.1）、`sqlite3mc`（MIT）、`package:sqlite3`（MIT）与 `Microsoft.Web.WebView2` SDK 完整声明均汇总于 [`THIRD_PARTY_NOTICES.txt`](THIRD_PARTY_NOTICES.txt)（随 Windows ZIP 根目录与 `LICENSE`/`NOTICE` 一同分发，Android 打入 `assets/notices/THIRD_PARTY_NOTICES.txt`，亦可在应用内 **You → Zone 05** 离线查阅）。

---

## 安全与架构

```text
Web 渲染层（web_frontend/ · Android WebView / Windows WebView2）
        │  进程内 JSON-RPC 内存桥接（零本地 HTTP 端口、零 CDN）
        ▼
Bridge 与应用内核（lib/bridge/ + lib/app/ · Headless FlutterEngine）
        │  Fail-Closed 锁定态白名单 + vault:locked 内存同步清零
        ▼
lib/domain/（纯 Dart 禁区）  ◄────  lib/data/（sqlite3mc SQLCipher v4、信封密钥、快照、v3 迁移器）
                                            │
                                            ▼
                                    lib/platform/ + android/ + windows/
```

```text
PeriodIQ-v4/
├─ web_frontend/            # 统一 HTML/CSS/ES Module/Canvas 前端 + 本地 Inter woff2 子集字体
├─ lib/
│  ├─ main.dart             # Headless 内核入口
│  ├─ core/                 # CalendarDate、对齐 Python 的数值基元、SHA-256 与纯 Dart PPG 解算器
│  ├─ domain/               # 纯 Dart 实体、业务门禁、提醒排程与 algo/（v1 + ML v2.0.0）
│  ├─ data/                 # SQLCipher Schema v3、VaultMeta v2 AAD/HMAC、JSON/CSV 编解码、PIQ1 v2 快照、两阶段 v3 迁移器
│  ├─ platform/             # 原生抽象层（secure_store、crypto、file_io、ppg、reminder、sensor、storage、window、app_info）
│  ├─ app/                  # 无头 Riverpod 内核依赖、状态管理与三语本地化
│  └─ bridge/               # 进程内 BridgeDispatcher（65 RPC 方法 / 5 事件）与 HeadlessBridgeHost
├─ assets/models/v2.0.0/    # 离线验证的 ML v2.0.0 运行时资产（SHA-256 锁定；weights_v2.piqb 休眠留存待 v4.2.0）
├─ assets/notices/          # 随包分发的 THIRD_PARTY_NOTICES.txt（Inter OFL 1.1、sqlite3mc MIT、WebView2 SDK）
├─ tool/ci/                 # 入库追踪的策略清单、双端 Privacy Gate v3 校验器与沙箱编排脚本
├─ android/                 # Kotlin WebViewAssetLoader 宿主、可选 Camera2 PPG（CAMERA required=false）、NDK libpiq_pbkdf2.so、D2D XML、三层防窥与 Privacy Gate v3
├─ windows/                 # Win32/DWM 无边框壳、WebView2 InPrivate WebResourceRequested 离线拦截宿主、托盘常驻、BCrypt FFI 与 CTest 纯 C++ 核心
├─ design/logos/            # 品牌图标母版源
└─ test/                    # 架构（17/17 全激活）、安全、Web 运行时（node --test）、三语、Bridge、数据、平台及 1,671 组黄金向量测试
```

---

## 从源码构建

工具链由 **FVM** 锁定（`.fvmrc`：Flutter `3.50.2` / Dart `3.14.2`），请统一使用 `fvm flutter` 与 `fvm dart`。

### 环境要求

- **通用**：FVM 与 Flutter `3.50.2`（Dart `3.14.2`）
- **Android**：JDK 17+、Android SDK（`minSdk 26`、`targetSdk 36`）、Android NDK `r28c`（`28.2.13676358`）、CMake `3.22.1`
- **Windows**：Windows 10/11 x64、Visual Studio Build Tools（MSVC + CMake）、WebView2 Runtime

### 检查与测试

```bash
# 静态分析
fvm flutter analyze

# 全量 PR 质量门禁（与 GitHub Actions 1:1 同源：analyze、Gate 1 17/17、Gate 2 Dart + Node、Gate 3 黄金向量/算法/PPG/C11、Gate 4B --self-test）
powershell -NoProfile -ExecutionPolicy Bypass -File tool/ci/run_quality_gate.ps1 -Mode PR

# 独立 Privacy Gate v3 投毒夹具自测
fvm dart run tool/ci/verify_release_artifacts.dart --self-test

# 全量单测（含架构、隐私、Bridge、三语门禁与黄金向量）
fvm flutter test -r compact

# 独立纯 Dart 统计黄金向量门禁（71 组向量 + 38 项常量）
fvm dart run test/algo/golden_vector_cli.dart
```

### 构建 Release 成品

```powershell
# Windows x64 Release AOT
fvm flutter build windows --release

# Android Release 分架构 APK 与 AAB（需通过 PIQ_KEYSTORE_PROPERTIES 或 -Ppiq.keystore.properties 指定正式签名；缺失即 Fail-Closed 中止）
fvm flutter build apk --release --split-per-abi
fvm flutter build appbundle --release
```

每次 Android 与 Windows 发布构建均受统一策略 **`tool/ci/privacy_gate_policy.json` 驱动的 Privacy Gate v3（Rules R1–R12）** 审查，确保零 `INTERNET` 权限、`usesCleartextTraffic="false"`、`allowBackup="false"`、全域 D2D XML 排除、`.aab` `bundletool` 校验、`apksigner` v2+v3 指纹锁定、`zipalign -P 16`、Windows `native_assets.json` 零本机路径、PE CFG/HEVA/ASLR/NX、零测试宏残留及 `THIRD_PARTY_NOTICES.txt` 完整随包。

---

## 开源协议与防商用保护声明

PeriodIQ 采用 **[PolyForm Noncommercial License 1.0.0](LICENSE)** 协议公开源码。

- **允许**：个人自用、本地自行编译、学术研究、学习及非商业性质的修改（须保留版权与协议声明）。
- **严禁未经授权的商业使用**：**任何个人、团队或企业，未经作者事先书面授权，不得将 PeriodIQ 的任何部分（源码、预测算法、UI/UX 资源、编译产物或衍生作品）直接或间接用于任何商业用途。**

如需申请商业授权，请阅读 **[COMMERCIAL.md](COMMERCIAL.md)** 并联系作者 **Yui_0818**：`aaaj6719@gmail.com`。

---

## 隐私、安全与贡献

- **隐私政策**：[PRIVACY.md](PRIVACY.md)
- **安全漏洞报告**：[SECURITY.md](SECURITY.md)
- **更新日志**：[CHANGELOG.md](CHANGELOG.md)
- **贡献指南**：[CONTRIBUTING.md](CONTRIBUTING.md)（提交 PR 前请阅读双重许可贡献条款）
- **版权、品牌与第三方声明**：[NOTICE](NOTICE) · [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt)
