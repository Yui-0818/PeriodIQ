// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include "tray_manager.h"

#include "core/win_utf.h"
#include "resource.h"

TrayManager::TrayManager(std::shared_ptr<piq_win::ModalGuard> modal_guard)
    : modal_guard_(modal_guard ? std::move(modal_guard)
                               : std::make_shared<piq_win::ModalGuard>()) {}

TrayManager::~TrayManager() {
  Destroy();
}

bool TrayManager::Initialize(HWND hwnd) {
  if (hwnd == nullptr) {
    return false;
  }
  hwnd_ = hwnd;
  taskbar_created_msg_ = ::RegisterWindowMessageW(L"TaskbarCreated");

#ifdef PERIODIQ_TEST_ISOLATION
  // Skip Shell_NotifyIconW inside isolated test runs to prevent orphan icons.
  icon_added_ = false;
  return true;
#else
  const int cx = ::GetSystemMetrics(SM_CXSMICON);
  const int cy = ::GetSystemMetrics(SM_CYSMICON);
  icon_ = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      cx, cy, LR_DEFAULTCOLOR));
  owns_icon_ = (icon_ != nullptr);
  if (icon_ == nullptr) {
    icon_ = ::LoadIconW(nullptr, IDI_APPLICATION);
    owns_icon_ = false;
  }
  return AddIcon();
#endif
}

void TrayManager::Destroy() {
  if (icon_added_ && hwnd_ != nullptr) {
    NOTIFYICONDATAW nid{};
    nid.cbSize = sizeof(NOTIFYICONDATAW);
    nid.hWnd = hwnd_;
    nid.uID = kTrayIconId;
    ::Shell_NotifyIconW(NIM_DELETE, &nid);
    icon_added_ = false;
  }
  if (icon_ != nullptr) {
    if (owns_icon_) {
      ::DestroyIcon(icon_);
    }
    icon_ = nullptr;
    owns_icon_ = false;
  }
  hwnd_ = nullptr;
}

void TrayManager::SetLocale(const std::string& locale_code) {
  std::string norm;
  norm.reserve(locale_code.size());
  for (char c : locale_code) {
    if (c >= 'A' && c <= 'Z') {
      norm.push_back(static_cast<char>(c - 'A' + 'a'));
    } else {
      norm.push_back(c);
    }
  }
  if (norm.rfind("zh", 0) == 0) {
    show_label_ = L"\u663E\u793A PeriodIQ";
    lock_label_ = L"\u7ACB\u5373\u9501\u5B9A";
    exit_label_ = L"\u9000\u51FA";
  } else if (norm.rfind("es", 0) == 0) {
    show_label_ = L"Mostrar PeriodIQ";
    lock_label_ = L"Bloquear ahora";
    exit_label_ = L"Salir";
  } else {
    show_label_ = L"Show PeriodIQ";
    lock_label_ = L"Lock now";
    exit_label_ = L"Exit";
  }
}

bool TrayManager::ShowNotification(const std::string& title_utf8,
                                   const std::string& body_utf8) {
#ifdef PERIODIQ_TEST_ISOLATION
  (void)title_utf8;
  (void)body_utf8;
  return false;
#else
  if (hwnd_ == nullptr) {
    return false;
  }
  if (!icon_added_ && !AddIcon()) {
    return false;
  }
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_INFO;
  nid.dwInfoFlags = NIIF_NONE | NIIF_RESPECT_QUIET_TIME;

  const std::wstring title = piq_win::Utf8ToWideStrict(title_utf8);
  const std::wstring body = piq_win::Utf8ToWideStrict(body_utf8);
  piq_win::CopyWideTruncatedSafe(nid.szInfoTitle, ARRAYSIZE(nid.szInfoTitle),
                                 title);
  piq_win::CopyWideTruncatedSafe(nid.szInfo, ARRAYSIZE(nid.szInfo), body);

  return ::Shell_NotifyIconW(NIM_MODIFY, &nid) != FALSE;
#endif
}

bool TrayManager::HandleMessage(
    UINT message, WPARAM wparam, LPARAM lparam,
    const std::function<void(TrayAction)>& on_action) {
  (void)wparam;
#ifdef PERIODIQ_TEST_ISOLATION
  (void)message;
  (void)lparam;
  (void)on_action;
  return false;
#else
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    icon_added_ = false;
    AddIcon();
    return true;
  }
  if (message != kTrayCallbackMessage) {
    return false;
  }

  const UINT event = LOWORD(lparam);
  switch (event) {
    case WM_LBUTTONDBLCLK:
    case WM_LBUTTONUP:
    case NIN_SELECT:
    case NIN_KEYSELECT:
    case NIN_BALLOONUSERCLICK:
      if (on_action) {
        on_action(TrayAction::kShow);
      }
      return true;
    case WM_RBUTTONUP:
    case WM_CONTEXTMENU:
      ShowContextMenu(on_action);
      return true;
    default:
      return false;
  }
#endif
}

bool TrayManager::AddIcon() {
#ifdef PERIODIQ_TEST_ISOLATION
  return false;
#else
  if (hwnd_ == nullptr) {
    return false;
  }
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = kTrayCallbackMessage;
  nid.hIcon = icon_;
  piq_win::CopyWideTruncatedSafe(nid.szTip, ARRAYSIZE(nid.szTip), L"PeriodIQ");

  if (!::Shell_NotifyIconW(NIM_ADD, &nid)) {
    return false;
  }
  nid.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &nid);
  icon_added_ = true;
  return true;
#endif
}

void TrayManager::ShowContextMenu(
    const std::function<void(TrayAction)>& on_action) {
  if (hwnd_ == nullptr) {
    return;
  }
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  ::AppendMenuW(menu, MF_STRING, kCmdShow, show_label_.c_str());
  ::AppendMenuW(menu, MF_STRING, kCmdLock, lock_label_.c_str());
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kCmdExit, exit_label_.c_str());

  POINT pt{};
  ::GetCursorPos(&pt);
  HWND hwnd = hwnd_;
  std::shared_ptr<piq_win::ModalGuard> guard = modal_guard_;

  UINT selected = 0;
  {
    piq_win::ModalScope modal_scope(guard.get());
    ::SetForegroundWindow(hwnd);
    selected = ::TrackPopupMenuEx(
        menu, TPM_RIGHTBUTTON | TPM_BOTTOMALIGN | TPM_NONOTIFY | TPM_RETURNCMD,
        pt.x, pt.y, hwnd, nullptr);
    ::PostMessageW(hwnd, WM_NULL, 0, 0);
  }
  ::DestroyMenu(menu);

  // If teardown was requested while the menu modal loop was active, replay
  // WM_CLOSE safely now that the nested loop has unwound (WIN-005).
  if (guard->ConsumeDeferredClose()) {
    if (::IsWindow(hwnd)) {
      ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
    }
    return;
  }
  if (!guard->is_alive() || !on_action) {
    return;
  }

  switch (selected) {
    case kCmdShow:
      on_action(TrayAction::kShow);
      break;
    case kCmdLock:
      guard->BumpLockEpoch();
      on_action(TrayAction::kLock);
      break;
    case kCmdExit:
      on_action(TrayAction::kExit);
      break;
    default:
      break;
  }
}
