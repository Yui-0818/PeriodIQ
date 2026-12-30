// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include "win_frame_calc.h"

#include <shellapi.h>

namespace piq_win {

RECT ComputeMaximizedWorkRect(const RECT& work_rect,
                              const AutoHideEdges& edges) noexcept {
  RECT adjusted = work_rect;
  const LONG width = adjusted.right - adjusted.left;
  const LONG height = adjusted.bottom - adjusted.top;
  if (width > 2) {
    if (edges.left) {
      ++adjusted.left;
    }
    if (edges.right && (adjusted.right - adjusted.left) > 1) {
      --adjusted.right;
    }
  }
  if (height > 2) {
    if (edges.top) {
      ++adjusted.top;
    }
    if (edges.bottom && (adjusted.bottom - adjusted.top) > 1) {
      --adjusted.bottom;
    }
  }
  return adjusted;
}

RECT QueryMaximizedWorkRectForMonitor(HMONITOR monitor,
                                      const RECT& work_rect) noexcept {
  AutoHideEdges edges{};
  APPBARDATA abd{};
  abd.cbSize = sizeof(abd);
  const UINT_PTR state = ::SHAppBarMessage(ABM_GETSTATE, &abd);
  if ((state & ABS_AUTOHIDE) == 0) {
    return work_rect;
  }

  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  const bool have_mi = (monitor != nullptr) && (::GetMonitorInfoW(monitor, &mi) != FALSE);
  if (have_mi) {
    abd.rc = mi.rcMonitor;
    abd.uEdge = ABE_LEFT;
    edges.left = (::SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &abd) != 0);
    abd.uEdge = ABE_TOP;
    edges.top = (::SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &abd) != 0);
    abd.uEdge = ABE_RIGHT;
    edges.right = (::SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &abd) != 0);
    abd.uEdge = ABE_BOTTOM;
    edges.bottom = (::SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &abd) != 0);
  } else {
    abd.uEdge = ABE_LEFT;
    edges.left = (::SHAppBarMessage(ABM_GETAUTOHIDEBAR, &abd) != 0);
    abd.uEdge = ABE_TOP;
    edges.top = (::SHAppBarMessage(ABM_GETAUTOHIDEBAR, &abd) != 0);
    abd.uEdge = ABE_RIGHT;
    edges.right = (::SHAppBarMessage(ABM_GETAUTOHIDEBAR, &abd) != 0);
    abd.uEdge = ABE_BOTTOM;
    edges.bottom = (::SHAppBarMessage(ABM_GETAUTOHIDEBAR, &abd) != 0);
  }

  return ComputeMaximizedWorkRect(work_rect, edges);
}

}  // namespace piq_win
