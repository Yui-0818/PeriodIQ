// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include "tray_manager.h"

#include <algorithm>
#include <cstring>

#include "resource.h"

namespace {

void CopyWideTruncated(wchar_t* dest, size_t dest_count,
                       const std::wstring& src) {
  if (dest == nullptr || dest_count == 0) {
    return;
  }
  const size_t copy_len = (std::min)(src.size(), dest_count - 1);
  if (copy_len > 0) {
    std::wmemcpy(dest, src.data(), copy_len);
  }
  dest[copy_len] = L'\0';
}

}  // namespace

TrayManager::TrayManager() = default;

TrayManager::~TrayManager() {
  Destroy();
}

bool TrayManager::Initialize(HWND hwnd) {
  if (hwnd == nullptr) {
    return false;
  }
  hwnd_ = hwnd;
  taskbar_created_msg_ = ::RegisterWindowMessageW(L"TaskbarCreated");

  const int cx = ::GetSystemMetrics(SM_CXSMICON);
  const int cy = ::GetSystemMetrics(SM_CYSMICON);
  icon_ = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      cx, cy, LR_DEFAULTCOLOR));
  if (icon_ == nullptr) {
    icon_ = ::LoadIconW(nullptr, IDI_APPLICATION);
  }
  return AddIcon();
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
    ::DestroyIcon(icon_);
    icon_ = nullptr;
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

  const std::wstring title = Utf8ToWide(title_utf8);
  const std::wstring body = Utf8ToWide(body_utf8);
  CopyWideTruncated(nid.szInfoTitle, ARRAYSIZE(nid.szInfoTitle), title);
  CopyWideTruncated(nid.szInfo, ARRAYSIZE(nid.szInfo), body);

  return ::Shell_NotifyIconW(NIM_MODIFY, &nid) != FALSE;
}

bool TrayManager::HandleMessage(
    UINT message, WPARAM wparam, LPARAM lparam,
    const std::function<void(TrayAction)>& on_action) {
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
}

bool TrayManager::AddIcon() {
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
  CopyWideTruncated(nid.szTip, ARRAYSIZE(nid.szTip), L"PeriodIQ");

  if (!::Shell_NotifyIconW(NIM_ADD, &nid)) {
    return false;
  }
  nid.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &nid);
  icon_added_ = true;
  return true;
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
  ::SetForegroundWindow(hwnd_);
  const UINT selected = ::TrackPopupMenuEx(
      menu, TPM_RIGHTBUTTON | TPM_BOTTOMALIGN | TPM_NONOTIFY | TPM_RETURNCMD,
      pt.x, pt.y, hwnd_, nullptr);
  ::PostMessageW(hwnd_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);

  if (!on_action) {
    return;
  }
  switch (selected) {
    case kCmdShow:
      on_action(TrayAction::kShow);
      break;
    case kCmdLock:
      on_action(TrayAction::kLock);
      break;
    case kCmdExit:
      on_action(TrayAction::kExit);
      break;
    default:
      break;
  }
}

std::wstring TrayManager::Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int required = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (required <= 0) {
    return std::wstring();
  }
  std::wstring out(static_cast<size_t>(required), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        out.data(), required);
  return out;
}
