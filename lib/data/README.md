# lib/data — 本地存储、加密与备份层

- **单向边界**：实现 `domain/` 仓库契约，可按需调用 `platform/`；严禁反向依赖 `presentation/`、`app/` 或引入 Flutter UI 组件库（`material` / `widgets` / `cupertino`）。
- **职责**：本地 `sqlite3mc` SQLCipher v4 FFI 9 表加密内核（Schema v3、WAL + `user_version` 迁移）、损坏改名隔离自愈、导入前滚动 15 份 AES-256-GCM 快照、JSON/CSV 兼容编解码及后台 `Worker Isolate`（60 万次 PBKDF2）。
