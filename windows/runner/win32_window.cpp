// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include "win32_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter_windows.h>
#include <windowsx.h>

#include <algorithm>

#include "core/win_frame_calc.h"
#include "resource.h"
#define PIQ_WEBVIEW2_PURE_HELPERS_ONLY
#include "webview2_window.h"

namespace {

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif
#ifndef DWMWA_COLOR_NONE
#define DWMWA_COLOR_NONE 0xFFFFFFFE
#endif

constexpr UINT_PTR kChildContentSubclassId = 1;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  // Strictly load System32 User32.dll (WIN-019 / SEAM1-003).
  HMODULE user32_module = ::LoadLibraryExW(
      L"User32.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          ::GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  ::FreeLibrary(user32_module);
}

}  // namespace

Win32Window::Win32Window() {
  background_brush_ = ::CreateSolidBrush(RGB(0, 0, 0));
}

Win32Window::~Win32Window() {
  Destroy();
  if (background_brush_ != nullptr) {
    ::DeleteObject(background_brush_);
    background_brush_ = nullptr;
  }
}

void Win32Window::SetWindowClassName(const std::wstring& class_name) {
  if (!class_name.empty()) {
    window_class_name_ = class_name;
  }
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  HINSTANCE hinst = ::GetModuleHandleW(nullptr);
  WNDCLASSW existing{};
  if (!::GetClassInfoW(hinst, window_class_name_.c_str(), &existing)) {
    WNDCLASSW window_class{};
    window_class.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
    window_class.lpszClassName = window_class_name_.c_str();
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = hinst;
    window_class.hIcon =
        ::LoadIconW(hinst, MAKEINTRESOURCEW(IDI_APP_ICON));
    window_class.hbrBackground = nullptr;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    if (::RegisterClassW(&window_class) == 0 &&
        ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
      return false;
    }
    class_registered_ = true;
  }

  POINT target_point{0, 0};
  if (origin.x != 0 || origin.y != 0) {
    target_point.x = static_cast<LONG>(origin.x);
    target_point.y = static_cast<LONG>(origin.y);
  } else if (!::GetCursorPos(&target_point)) {
    target_point = {0, 0};
  }

  HMONITOR monitor = ::MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;

  int scaled_width = Scale(static_cast<int>(size.width), scale_factor);
  int scaled_height = Scale(static_cast<int>(size.height), scale_factor);
  int x = Scale(static_cast<int>(origin.x), scale_factor);
  int y = Scale(static_cast<int>(origin.y), scale_factor);

  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (::GetMonitorInfoW(monitor, &mi)) {
    const RECT& work = mi.rcWork;
    const int work_width = work.right - work.left;
    const int work_height = work.bottom - work.top;
    scaled_width = (std::min)(scaled_width, work_width);
    scaled_height = (std::min)(scaled_height, work_height);
    x = work.left + (work_width - scaled_width) / 2;
    y = work.top + (work_height - scaled_height) / 2;
  }

  HWND window = ::CreateWindowW(
      window_class_name_.c_str(), title.c_str(), WS_OVERLAPPEDWINDOW,
      x, y, scaled_width, scaled_height,
      nullptr, nullptr, hinst, this);

  if (!window) {
    return false;
  }

  ApplyFrameAttributes(window);
  return OnCreate();
}

bool Win32Window::Show() {
  if (window_handle_ == nullptr) {
    return false;
  }
  return ::ShowWindow(window_handle_, SW_SHOWNORMAL) != FALSE;
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCTW*>(lparam);
    ::SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return ::DefWindowProcW(window, message, wparam, lparam);
}

LRESULT Win32Window::MessageHandler(HWND hwnd,
                                    UINT const message,
                                    WPARAM const wparam,
                                    LPARAM const lparam) noexcept {
  switch (message) {
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        ::PostQuitMessage(0);
      }
      return 0;

    case WM_ERASEBKGND: {
      if (background_brush_ != nullptr) {
        HDC hdc = reinterpret_cast<HDC>(wparam);
        RECT rc{};
        ::GetClientRect(hwnd, &rc);
        ::FillRect(hdc, &rc, background_brush_);
        return 1;
      }
      break;
    }

    case WM_NCCALCSIZE: {
      if (wparam == TRUE) {
        auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
        if (::IsZoomed(hwnd)) {
          HMONITOR monitor =
              ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
          MONITORINFO mi{};
          mi.cbSize = sizeof(mi);
          if (::GetMonitorInfoW(monitor, &mi)) {
            // Preserve 1px hover edge for auto-hide taskbars (WIN-012).
            params->rgrc[0] =
                piq_win::QueryMaximizedWorkRectForMonitor(monitor, mi.rcWork);
          }
        }
        return 0;
      }
      break;
    }

    case WM_NCHITTEST:
      return HitTestResizeBorder(hwnd, lparam);

    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
      const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
      MONITORINFO mi{};
      mi.cbSize = sizeof(mi);
      const RECT* work_rect =
          (monitor != nullptr && ::GetMonitorInfoW(monitor, &mi)) ? &mi.rcWork
                                                                    : nullptr;
      info->ptMinTrackSize =
          piq_win_runner::ComputeClampedMinTrackSize(420, 600, dpi, work_rect);
      return 0;
    }

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;
      ::SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top,
                     newWidth, newHeight, SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }

    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        ::MoveWindow(child_content_, rect.left, rect.top,
                     rect.right - rect.left, rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        ::SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOMPOSITIONCHANGED:
      ApplyFrameAttributes(hwnd);
      return 0;
  }

  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

void Win32Window::Destroy() {
  DetachChildContentSubclass();
  OnDestroy();

  if (window_handle_ != nullptr) {
    HWND handle_to_destroy = window_handle_;
    window_handle_ = nullptr;
    ::DestroyWindow(handle_to_destroy);
  }
  if (class_registered_) {
    ::UnregisterClassW(window_class_name_.c_str(), ::GetModuleHandleW(nullptr));
    class_registered_ = false;
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      ::GetWindowLongPtrW(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  DetachChildContentSubclass();
  child_content_ = content;
  ::SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  ::MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
               frame.bottom - frame.top, TRUE);
  ::SetFocus(child_content_);
  if (child_content_ != nullptr) {
    ::SetWindowSubclass(child_content_, ChildContentSubclassProc,
                        kChildContentSubclassId,
                        reinterpret_cast<DWORD_PTR>(this));
  }
}

RECT Win32Window::GetClientArea() {
  RECT frame{};
  if (window_handle_ != nullptr) {
    ::GetClientRect(window_handle_, &frame);
  }
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

void Win32Window::SetDarkAppearance(bool is_dark) {
  dark_appearance_ = is_dark;
  HBRUSH next_brush =
      ::CreateSolidBrush(is_dark ? RGB(0, 0, 0) : RGB(255, 255, 255));
  if (next_brush != nullptr) {
    if (background_brush_ != nullptr) {
      ::DeleteObject(background_brush_);
    }
    background_brush_ = next_brush;
  }
  if (window_handle_ != nullptr) {
    BOOL enable_dark_mode = is_dark ? TRUE : FALSE;
    (void)::DwmSetWindowAttribute(window_handle_, DWMWA_USE_IMMERSIVE_DARK_MODE,
                                  &enable_dark_mode, sizeof(enable_dark_mode));
    ::InvalidateRect(window_handle_, nullptr, TRUE);
  }
}

bool Win32Window::OnCreate() {
  return true;
}

void Win32Window::OnDestroy() {}

void Win32Window::ApplyFrameAttributes(HWND window) {
  BOOL enable_dark_mode = dark_appearance_ ? TRUE : FALSE;
  (void)::DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                                &enable_dark_mode, sizeof(enable_dark_mode));

  DWORD corner_preference = DWMWCP_ROUND;
  (void)::DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE,
                                &corner_preference, sizeof(corner_preference));

  COLORREF border_color = DWMWA_COLOR_NONE;
  (void)::DwmSetWindowAttribute(window, DWMWA_BORDER_COLOR, &border_color,
                                sizeof(border_color));

  // Extend DWM frame by bottom 1px only (cyTopHeight = 0) to keep native shadow
  // without rendering a top 1px bright/white non-client line.
  const MARGINS margins = {0, 0, 0, 1};
  (void)::DwmExtendFrameIntoClientArea(window, &margins);

  ::SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                     SWP_FRAMECHANGED);
}

LRESULT Win32Window::HitTestResizeBorder(HWND hwnd,
                                         LPARAM lparam) const noexcept {
  if (hwnd == nullptr || ::IsZoomed(hwnd)) {
    return HTCLIENT;
  }
  RECT rc{};
  if (!::GetWindowRect(hwnd, &rc)) {
    return HTCLIENT;
  }
  const LONG x = GET_X_LPARAM(lparam);
  const LONG y = GET_Y_LPARAM(lparam);
  HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const int border = (std::max)(6, Scale(7, dpi / 96.0));

  const bool on_left = x >= rc.left && x < rc.left + border;
  const bool on_right = x < rc.right && x >= rc.right - border;
  const bool on_top = y >= rc.top && y < rc.top + border;
  const bool on_bottom = y < rc.bottom && y >= rc.bottom - border;

  if (on_top && on_left) return HTTOPLEFT;
  if (on_top && on_right) return HTTOPRIGHT;
  if (on_bottom && on_left) return HTBOTTOMLEFT;
  if (on_bottom && on_right) return HTBOTTOMRIGHT;
  if (on_left) return HTLEFT;
  if (on_right) return HTRIGHT;
  if (on_top) return HTTOP;
  if (on_bottom) return HTBOTTOM;
  return HTCLIENT;
}

void Win32Window::DetachChildContentSubclass() noexcept {
  if (child_content_ != nullptr) {
    ::RemoveWindowSubclass(child_content_, ChildContentSubclassProc,
                           kChildContentSubclassId);
    child_content_ = nullptr;
  }
}

// static
LRESULT CALLBACK Win32Window::ChildContentSubclassProc(
    HWND hwnd,
    UINT message,
    WPARAM wparam,
    LPARAM lparam,
    UINT_PTR subclass_id,
    DWORD_PTR ref_data) noexcept {
  auto* self = reinterpret_cast<Win32Window*>(ref_data);
  switch (message) {
    case WM_NCHITTEST:
      if (self != nullptr && self->window_handle_ != nullptr &&
          self->HitTestResizeBorder(self->window_handle_, lparam) != HTCLIENT) {
        return HTTRANSPARENT;
      }
      break;

    case WM_NCDESTROY:
      ::RemoveWindowSubclass(hwnd, ChildContentSubclassProc, subclass_id);
      if (self != nullptr && self->child_content_ == hwnd) {
        self->child_content_ = nullptr;
      }
      break;
  }
  return ::DefSubclassProc(hwnd, message, wparam, lparam);
}
