// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#ifndef RUNNER_CORE_WIN_FRAME_CALC_H_
#define RUNNER_CORE_WIN_FRAME_CALC_H_

#include <windows.h>

namespace piq_win {

struct AutoHideEdges {
  bool left = false;
  bool top = false;
  bool right = false;
  bool bottom = false;
};

// Pure calculation: insets each edge that has an auto-hide taskbar by 1px so
// maximized frameless windows never block the hover trigger zone (WIN-012).
RECT ComputeMaximizedWorkRect(const RECT& work_rect,
                              const AutoHideEdges& edges) noexcept;

// Queries Windows shell auto-hide taskbar bars for |monitor| and applies
// ComputeMaximizedWorkRect.
RECT QueryMaximizedWorkRectForMonitor(HMONITOR monitor,
                                      const RECT& work_rect) noexcept;

}  // namespace piq_win

#endif  // RUNNER_CORE_WIN_FRAME_CALC_H_
