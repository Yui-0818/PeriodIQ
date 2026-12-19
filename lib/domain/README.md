# lib/domain — 纯 Dart 领域核心层（绝对禁区）

- **单向边界**：仅允许依赖 `lib/core/`、同层 `lib/domain/` 及纯 Dart 标准库。
- **严禁引入**：`package:flutter/*`、`dart:ui`、`dart:io`、`dart:html`、任何原生插件，以及 `data/`、`platform/`、`presentation/`、`app/`。
- **职责**：强类型领域实体、`CyclePredictionEngine` 策略接口、统计学算法（71 组黄金向量 1:1 对齐）与业务铁律，由 `test/architecture/layer_dependency_test.dart` 自动化强守。
