# lib/platform — 多端原生差异隔离层

- **单向边界**：允许 `package:flutter/services.dart` 与 `package:flutter/foundation.dart`；严禁依赖 `data/`、`presentation/`、`app/` 或 `material` / `widgets` / `cupertino`。
- **职责**：按能力隔离 Android 与 Windows 原生实现（`window` / `reminder` / `sensor` / `file_io` / `secure_store`），并为未来 **iOS / 鸿蒙 NEXT** 预留零侵入手口与 `inference/` FFI 槽位。
