# lib — PeriodIQ v4.0 双核四层单向架构

> 依赖方向：`web_frontend/ (presentation) → bridge/ & app/ → domain ← data → platform`。

- `core/`：纯 Dart 基础设施（颜色 Token、银行家舍入等，零外部依赖）。
- `domain/`：纯 Dart 领域实体、预测策略接口与业务规则（禁止 Flutter / `dart:io`）。
- `data/`：本地 `sqlite3mc` 加密引擎、后台 Isolate 密码学与备份快照。
- `platform/`：多端原生隔离层（Window / 托盘 / 提醒 / 传感器 / SAF / Keystore / PBKDF2）。
- `app/`：Headless Riverpod DI 容器、纯 Dart 状态编排与三语本地化内核。
- `bridge/`：进程内内存 JSON-RPC 中枢（Fail-Closed 锁定态白名单与双端清零广播）。

> 仅边界目录保留 `README.md`；`core/`、`app/`、`bridge/` 及二级子目录严禁新建 `README.md`。
