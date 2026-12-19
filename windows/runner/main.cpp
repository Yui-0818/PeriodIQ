// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include <flutter/dart_project.h>
#include <windows.h>

#include <chrono>

#include "tray_manager.h"
#include "utils.h"
#include "webview2_window.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  // Single-instance guard: wake an existing (possibly tray-hidden) window and
  // unlock foreground focus before exiting the duplicate process.
  HANDLE single_instance_mutex =
      ::CreateMutexW(nullptr, TRUE, L"Local\\PeriodIQ.v4.SingleInstance");
  if (single_instance_mutex != nullptr &&
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    const UINT wake_msg =
        ::RegisterWindowMessageW(TrayManager::kWakeMessageName);
    ::AllowSetForegroundWindow(ASFW_ANY);
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"PeriodIQ");
    if (existing != nullptr && wake_msg != 0) {
      ::PostMessageW(existing, wake_msg, 0, 0);
    }
    ::CloseHandle(single_instance_mutex);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM for WebView2, shell dialogs, and DPAPI/COM hosts.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  project.set_dart_entrypoint_arguments(command_line_arguments);

  WebView2Window window(project);
  Win32Window::Point origin(0, 0);
  Win32Window::Size size(1080, 720);
  if (!window.Create(L"PeriodIQ", origin, size)) {
    ::CoUninitialize();
    if (single_instance_mutex != nullptr) {
      ::CloseHandle(single_instance_mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg{};
  bool running = true;
  while (running) {
    while (::PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE)) {
      if (msg.message == WM_QUIT) {
        running = false;
        break;
      }
      ::TranslateMessage(&msg);
      ::DispatchMessage(&msg);
    }
    if (!running) {
      break;
    }

    DWORD wait_ms = INFINITE;
    if (auto* eng = window.engine()) {
      const auto next = eng->ProcessMessages();
      if (next != std::chrono::nanoseconds::max()) {
        const auto ms =
            std::chrono::duration_cast<std::chrono::milliseconds>(next).count();
        wait_ms = ms <= 0 ? 1 : (ms > 1000 ? 1000 : static_cast<DWORD>(ms));
      }
    }
    ::MsgWaitForMultipleObjects(0, nullptr, FALSE, wait_ms, QS_ALLINPUT);
  }

  ::CoUninitialize();
  if (single_instance_mutex != nullptr) {
    ::CloseHandle(single_instance_mutex);
  }
  return EXIT_SUCCESS;
}
