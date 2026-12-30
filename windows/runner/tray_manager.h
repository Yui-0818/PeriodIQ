// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#ifndef RUNNER_TRAY_MANAGER_H_
#define RUNNER_TRAY_MANAGER_H_

#include <windows.h>
#include <shellapi.h>

#include <functional>
#include <memory>
#include <string>

#include "core/modal_guard.h"

enum class TrayAction {
  kShow,
  kLock,
  kExit,
};

// Lightweight native Win32 system tray icon, dynamic trilingual context menu,
// Explorer-restart recovery, and modern Windows 11 NIF_INFO notification host.
class TrayManager {
 public:
  static constexpr UINT kTrayCallbackMessage = WM_APP + 101;
  static constexpr UINT kTrayIconId = 1;
  static constexpr UINT kCmdShow = 41001;
  static constexpr UINT kCmdLock = 41002;
  static constexpr UINT kCmdExit = 41003;
  static constexpr wchar_t kWakeMessageName[] =
      L"PeriodIQ.v4.WakeExistingWindow";

  explicit TrayManager(
      std::shared_ptr<piq_win::ModalGuard> modal_guard = nullptr);
  ~TrayManager();

  TrayManager(const TrayManager&) = delete;
  TrayManager& operator=(const TrayManager&) = delete;

  bool Initialize(HWND hwnd);
  void Destroy();
  bool is_initialized() const noexcept { return icon_added_; }

  void SetLocale(const std::string& locale_code);
  bool ShowNotification(const std::string& title_utf8,
                        const std::string& body_utf8);

  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam,
                     const std::function<void(TrayAction)>& on_action);

 private:
  bool AddIcon();
  void ShowContextMenu(const std::function<void(TrayAction)>& on_action);

  std::shared_ptr<piq_win::ModalGuard> modal_guard_;
  HWND hwnd_ = nullptr;
  HICON icon_ = nullptr;
  bool owns_icon_ = false;
  UINT taskbar_created_msg_ = 0;
  bool icon_added_ = false;

  std::wstring show_label_ = L"Show PeriodIQ";
  std::wstring lock_label_ = L"Lock now";
  std::wstring exit_label_ = L"Exit";
};

#endif  // RUNNER_TRAY_MANAGER_H_
