# design/logos — 品牌标识源（PeriodIQ v4.0）

> 原创品牌标识母版目录。`design/logos/` 为**非打包品牌源**，受 Git 版本追踪；**严禁直接放入 `assets/`** 或随应用产物原文分发，两端应用图标须从本目录母版按需导出/生成至对应原生资源位置。

## 文件清单

| 文件 | 类型 / 尺寸 | SHA256 | 用途 |
|---|---|---|---|
| `periodiq-icon-1024-dark.png` | PNG 1024×1024 RGB，48,059 B | `76e266134f6ea58380745b0f12f435939fec8b624594232d6e703f618329e6d2` | **主图标**：白标黑底、完整细节；图标交付主文件 |
| `periodiq-icon-1024-light.png` | PNG 1024×1024 RGB，57,054 B | `548f8ae7848ded3625545cc40b4804056c89bc7735ba103001c2cd5088bd1cf9` | 同一图反色；浅色外观变体 |
| `periodiq-icon-1024-tinted.png` | PNG 1024×1024 RGB，48,059 B | `10c265e79c66bb7e1649b455f076307784b392c7cae5be68eda7dc42fde4e584` | 灰阶 / Tinted 变体；与 `dark` 共享 48,059 B 体积与灰阶像素，但 PNG 文件 SHA256 摘要不同（`10C265E7...` vs `76E26613...`），故保留双份原件 |
| `periodiq-icon-small-dark.png` | PNG 1024×1024 RGB，49,160 B | `98c72655dec4e5169ad9afee27e34b1d5cf64acfcfed86b6e0f1a9783808ef73` | **小尺寸加粗变体**：更重环、更粗指针、两刻度、更大星；Android / 通知 / 托盘 / 应用内小图标 |
| `periodiq-icon-small-light.png` | PNG 1024×1024 RGB，56,612 B | `c8c1def5b58429fe6207ca332b78c51f48b00c28322f921e516e8c8a166fe161` | 小尺寸变体反色 |
| `periodiq-icon-1024-dark.svg` | SVG，8,810 B | `e4ac213a882844fd5bb8c97e827bbcfb45cdc77509b8dd93fd835f830fbe1252` | 可编辑矢量母版 |
| `periodiq-icon-small-dark.svg` | SVG，8,651 B | `0ec78530793ede95729bb99f54c06b7e7c98f47e413a33878ad677e638de5f45` | 小尺寸矢量母版 |
| `PeriodIQ — launch animation.html` | HTML，7,610 B | `9bb10c15f5afb0d86ae5825d0c3038b0e3f4c1eff7fa64865e16ac94c676a039` | 启动动画评审原型；**不随产品发布**，Flutter 端需用原生 `CustomPainter` 自行实现 |

## 标志含义

- 环 = 周期（cycle）；环右上方切出的缺口同时构成刻度（scale）。
- 刻度 = 沿环自身圆周分布的日子；四角星 = 峰值（peak）。
- 双针指针 = 时钟，即“现在”（now）标记。
- 全图同一套圆头描边；标志约占画布 62%。

## 启动动画原型（HTML）

- 仅用于在浏览器里评审节奏，**不是可交付资产**。
- 时长约 1.3 s：环自绘 → 双针从 12 点扫入 → 刻度生长 → 星脉冲一次 → 标志交接给应用本体。
- 页面开关覆盖 slow-mo / hand-off / splash stars / Reduce Motion。
- Flutter 实现参考：从环起点裁剪环路径；绕支点 `(517, 508)` 旋转双针；刻度向外生长；星做 `scale-pulse`，并尊重系统 `MediaQuery.disableAnimations`。

## v4.0 Flutter 图标生成建议

- **主图标**：基于 `periodiq-icon-1024-dark.png` 生成高分辨率应用图标；**小尺寸 / 通知 / 托盘**：优先使用 `periodiq-icon-small-dark.png`（或其反色 `small-light`）。
- **Android**：Adaptive Icon 以标志作前景层、纯黑背景；按安全区规范约需内缩 10%，导出 `mipmap-*` 前确保为 RGBA 32bpp。
- **Windows**：由 `periodiq-icon-1024-dark.png` / `small-dark.png` 导出多尺寸 `.ico`（转 RGBA 32bpp）至 `windows/runner/resources/app_icon.ico`，系统托盘图标同源衍生。
- **未来 iOS 预留**：`dark` PNG 放默认槽，`tinted` PNG 放 Tinted 槽；保持无透明、无圆角。

## 交付前检查

1. 一臂距离眯眼看：环与星仍可辨认，刻度允许变淡消失。
2. 保留两份 SVG 母版作为唯一可编辑矢量源文件。
