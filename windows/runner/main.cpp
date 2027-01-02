// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include <flutter/dart_project.h>
#include <windows.h>

#include <chrono>
#include <cstdio>
#include <string>

#include "core/win_path_security.h"
#include "tray_manager.h"
#include "utils.h"
#include "webview2_window.h"

namespace {

#ifdef PERIODIQ_TEST_ISOLATION
bool ResolveTempDir(std::wstring* out_dir) {
  if (out_dir == nullptr) return false;
  out_dir->clear();
  const DWORD needed = ::GetTempPathW(0, nullptr);
  if (needed == 0 || needed > 32768) {
    return false;
  }
  std::wstring buf(needed, L'\0');
  const DWORD len = ::GetTempPathW(needed, buf.data());
  if (len == 0 || len >= needed) {
    return false;
  }
  buf.resize(len);
  *out_dir = std::move(buf);
  return true;
}

bool ReadEnvVarW(const wchar_t* name, std::wstring* out_value) {
  if (out_value == nullptr) return false;
  out_value->clear();
  const DWORD needed = ::GetEnvironmentVariableW(name, nullptr, 0);
  if (needed <= 1) {
    return false;
  }
  std::wstring value(needed, L'\0');
  const DWORD written = ::GetEnvironmentVariableW(name, value.data(), needed);
  if (written == 0 || written >= needed) {
    return false;
  }
  value.resize(written);
  *out_value = value;
  return true;
}

std::wstring ParseSmokeReportArg(const std::wstring& sandbox_root) {
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) return {};
  constexpr wchar_t kFlag[] = L"--piq-smoke-report=";
  constexpr size_t kFlagLen = (sizeof(kFlag) / sizeof(wchar_t)) - 1;
  std::wstring result;
  for (int i = 1; i < argc; ++i) {
    if (wcsncmp(argv[i], kFlag, kFlagLen) == 0) {
      std::wstring candidate = argv[i] + kFlagLen;
      std::wstring canon_cand;
      std::wstring canon_root;
      if (piq_win::IsAbsoluteLocalDrivePath(candidate) &&
          piq_win::CanonicalizePathLexical(candidate, &canon_cand) &&
          piq_win::CanonicalizePathLexical(sandbox_root, &canon_root) &&
          piq_win::IsPathWithinRoot(canon_cand, canon_root, false) &&
          !piq_win::IsReparsePointPath(canon_cand)) {
        result = canon_cand;
      }
      break;
    }
  }
  ::LocalFree(argv);
  return result;
}
#endif

struct ScopedComApartment {
  HRESULT hr = E_FAIL;
  bool should_uninit = false;

  ScopedComApartment() noexcept {
    hr = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    should_uninit = (hr == S_OK || hr == S_FALSE);
  }

  ~ScopedComApartment() noexcept {
    if (should_uninit) {
      ::CoUninitialize();
    }
  }
};

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  // Remove CWD from the default DLL search order (SEAM1-003) without calling
  // SetDefaultDllDirectories(), which makes Dart VM's FFI native-assets loader
  // (LoadLibraryExW(..., LOAD_WITH_ALTERED_SEARCH_PATH)) fail with Win32
  // ERROR_INVALID_PARAMETER (87). Linker /DEPENDENTLOADFLAG:0xA00 continues to
  // restrict load-time dependencies to ApplicationDir | System32.
  ::SetDllDirectoryW(L"");

  // Pin sqlite3mc.dll strictly to the executable's own directory before the
  // headless Dart isolate resolves native assets, supporting >MAX_PATH install
  // paths via dynamic GetModuleFileNameW buffer growth (WIN-007 / ERR-13 / L-01).
  {
    const std::wstring exe_path =
        piq_win_runner::ResolveCurrentExecutablePath();
    const std::wstring sqlite_path =
        piq_win_runner::BuildSiblingDllPath(exe_path, L"sqlite3mc.dll");
    if (!sqlite_path.empty()) {
      (void)::LoadLibraryExW(
          sqlite_path.c_str(), nullptr,
          LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    }
  }

  (void)instance;
  (void)prev;
  (void)command_line;
  (void)show_command;

  std::wstring sandbox_root;
  std::wstring smoke_report_path;
  std::wstring mutex_name = L"Local\\PeriodIQ.v4.SingleInstance";
  std::wstring window_class_name = Win32Window::kDefaultWindowClassName;

#ifdef PERIODIQ_TEST_ISOLATION
  std::wstring raw_sandbox;
  std::wstring temp_root;
  if (!ReadEnvVarW(L"PIQ_TEST_SANDBOX_ROOT", &raw_sandbox) ||
      !ResolveTempDir(&temp_root) ||
      !piq_win::ValidateSandboxRoot(raw_sandbox, temp_root, &sandbox_root)) {
    std::fprintf(
        stderr,
        "PERIODIQ_TEST_ISOLATION requires a valid PIQ_TEST_SANDBOX_ROOT "
        "strictly inside GetTempPathW().\n");
    return 2;
  }
  std::string root_hash;
  if (!piq_win::Sha256HexLower(Utf8FromUtf16(sandbox_root.c_str()),
                               &root_hash)) {
    return 2;
  }
  const std::wstring suffix(root_hash.begin(), root_hash.begin() + 16);
  mutex_name = L"Local\\PeriodIQ.v4.Sandbox." + suffix;
  window_class_name = L"PeriodIQ.v4.SandboxWindow." + suffix;
  smoke_report_path = ParseSmokeReportArg(sandbox_root);
#endif

  // Single-instance guard: fail closed if mutex creation fails (WIN-016).
  HANDLE single_instance_mutex =
      ::CreateMutexW(nullptr, TRUE, mutex_name.c_str());
  if (single_instance_mutex == nullptr) {
#ifndef PERIODIQ_TEST_ISOLATION
    ::MessageBoxW(nullptr,
                  L"PeriodIQ failed to initialize its single-instance guard.",
                  L"PeriodIQ", MB_OK | MB_ICONERROR);
#endif
    return EXIT_FAILURE;
  }
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    const UINT wake_msg =
        ::RegisterWindowMessageW(TrayManager::kWakeMessageName);
    HWND existing = ::FindWindowW(window_class_name.c_str(), L"PeriodIQ");
    if (existing != nullptr) {
      DWORD existing_pid = 0;
      ::GetWindowThreadProcessId(existing, &existing_pid);
      if (existing_pid != 0) {
        ::AllowSetForegroundWindow(existing_pid);
      }
      if (wake_msg != 0) {
        ::PostMessageW(existing, wake_msg, 0, 0);
      }
    }
    ::CloseHandle(single_instance_mutex);
    return EXIT_SUCCESS;
  }

  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  int exit_code = EXIT_SUCCESS;
  {
    // COM apartment MUST outlive WebView2Window so every ComPtr releases
    // cleanly BEFORE ::CoUninitialize() (WIN-003).
    ScopedComApartment com;
    if (FAILED(com.hr) && com.hr != RPC_E_CHANGED_MODE) {
      ::CloseHandle(single_instance_mutex);
      return EXIT_FAILURE;
    }

    flutter::DartProject project(L"data");
    std::vector<std::string> command_line_arguments = GetCommandLineArguments();
    project.set_dart_entrypoint_arguments(command_line_arguments);

    {
      WebView2Window window(project, sandbox_root, smoke_report_path);
      window.SetWindowClassName(window_class_name);
      Win32Window::Point origin(0, 0);
      Win32Window::Size size(1080, 720);
      if (!window.Create(L"PeriodIQ", origin, size)) {
        exit_code = EXIT_FAILURE;
      } else {
        window.SetQuitOnClose(true);

        ::MSG msg{};
        bool running = true;
        while (running) {
          while (::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) {
              exit_code = static_cast<int>(msg.wParam);
              running = false;
              break;
            }
            ::TranslateMessage(&msg);
            ::DispatchMessageW(&msg);
          }
          if (!running) {
            break;
          }

          DWORD wait_ms = INFINITE;
          if (auto* eng = window.engine()) {
            const auto next = eng->ProcessMessages();
            if (next != std::chrono::nanoseconds::max()) {
              const auto ms =
                  std::chrono::duration_cast<std::chrono::milliseconds>(next)
                      .count();
              wait_ms =
                  ms <= 0 ? 1 : (ms > 1000 ? 1000 : static_cast<DWORD>(ms));
            }
          }
          ::MsgWaitForMultipleObjects(0, nullptr, FALSE, wait_ms, QS_ALLINPUT);
        }

        if (window.init_failed() && exit_code == EXIT_SUCCESS) {
          exit_code = window.exit_code();
        }
        window.Destroy();
      }
      // ~WebView2Window() runs right here, strictly BEFORE ~ScopedComApartment().
    }
  }

  ::CloseHandle(single_instance_mutex);
  return exit_code;
}
