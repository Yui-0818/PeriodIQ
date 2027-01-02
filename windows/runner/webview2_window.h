// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#ifndef RUNNER_WEBVIEW2_PURE_HELPERS_H_
#define RUNNER_WEBVIEW2_PURE_HELPERS_H_

#include <windows.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <cwchar>
#include <string>

namespace piq_win_runner {

constexpr int kMaxProcessFailedReloads = 2;

// Mirrors COREWEBVIEW2_PROCESS_FAILED_KIND values (0..9) so Layer-A CTest
// can verify exact crash recovery decisions without WebView2 SDK headers.
enum class ProcessFailedKind : int {
  kBrowserProcessExited = 0,
  kRenderProcessExited = 1,
  kRenderProcessUnresponsive = 2,
  kFrameRenderProcessExited = 3,
  kUtilityProcessExited = 4,
  kSandboxHelperProcessExited = 5,
  kGpuProcessExited = 6,
  kPpapiPluginProcessExited = 7,
  kPpapiBrokerProcessExited = 8,
  kUnknownProcessExited = 9,
};

enum class ProcessFailedAction {
  kReload,
  kFatal,
};

struct ProcessFailedDecision {
  ProcessFailedAction action = ProcessFailedAction::kFatal;
  bool lock_vault = true;
  bool clear_bridge_queue = true;
  int next_reload_count = 0;
};

// Pure WIN-002 policy: lock vault & clear stale bridge messages on every
// process failure, reload recoverable kinds within bounded budget, and fail
// closed on BROWSER_PROCESS_EXITED, unknown/unrecoverable kinds, or budget
// exhaustion.
inline ProcessFailedDecision DecideProcessFailedAction(
    int raw_kind,
    int current_reloads,
    int max_reloads = kMaxProcessFailedReloads) noexcept {
  ProcessFailedDecision decision;
  decision.lock_vault = true;
  decision.clear_bridge_queue = true;
  decision.next_reload_count = current_reloads;

  const bool recoverable =
      raw_kind == static_cast<int>(ProcessFailedKind::kRenderProcessExited) ||
      raw_kind ==
          static_cast<int>(ProcessFailedKind::kRenderProcessUnresponsive) ||
      raw_kind ==
          static_cast<int>(ProcessFailedKind::kFrameRenderProcessExited) ||
      raw_kind == static_cast<int>(ProcessFailedKind::kUtilityProcessExited) ||
      raw_kind == static_cast<int>(ProcessFailedKind::kGpuProcessExited);

  if (!recoverable || current_reloads < 0 || current_reloads >= max_reloads) {
    decision.action = ProcessFailedAction::kFatal;
    return decision;
  }

  decision.action = ProcessFailedAction::kReload;
  decision.next_reload_count = current_reloads + 1;
  return decision;
}

// Resets process-failed reload budget strictly on a healthy NavigationCompleted
// (IsSuccess == TRUE); preserves current count on failed/canceled navigations.
inline int NextReloadCountAfterNavigation(int current_reloads,
                                          bool nav_succeeded) noexcept {
  return nav_succeeded ? 0 : current_reloads;
}

// Stage-accurate trilingual failure text (WIN-002): never tells the user to
// install WebView2 Runtime when the runtime is already installed and a
// renderer/browser process or local Flutter engine crashed.
inline std::wstring FormatInitErrorMessageForStage(const char* stage,
                                                   const std::string& lang) {
  const bool is_zh = lang.rfind("zh", 0) == 0;
  const bool is_es = lang.rfind("es", 0) == 0;

  if (stage != nullptr && std::strcmp(stage, "process_failed") == 0) {
    if (is_zh) {
      return L"PeriodIQ \u7684\u6E32\u67D3\u8FDB\u7A0B\u610F\u5916\u4E2D\u6B62\u3002"
             L"\u4E3A\u4FDD\u62A4\u60A8\u7684\u9690\u79C1\uFF0C\u4FDD\u9669\u7BB1"
             L"\u5DF2\u81EA\u52A8\u9501\u5B9A\uFF0C\u5E94\u7528\u5C06\u5173\u95ED\u3002"
             L"\u8BF7\u91CD\u65B0\u542F\u52A8 PeriodIQ\u3002";
    }
    if (is_es) {
      return L"El proceso de renderizado de PeriodIQ se detuvo inesperadamente. "
             L"Tu b\u00F3veda se bloque\u00F3 para proteger tu privacidad y la "
             L"aplicaci\u00F3n se cerrar\u00E1. Reinicia PeriodIQ.";
    }
    return L"PeriodIQ's rendering process stopped unexpectedly. Your vault has "
           L"been locked to protect your privacy and the app will close. "
           L"Please restart PeriodIQ.";
  }

  if (stage != nullptr && (std::strcmp(stage, "flutter_engine") == 0 ||
                           std::strcmp(stage, "bridge_token") == 0)) {
    if (is_zh) {
      return L"PeriodIQ \u65E0\u6CD5\u542F\u52A8\u672C\u5730\u6838\u5FC3\u5F15\u64CE"
             L"\u6216\u5B89\u5168\u7EC4\u4EF6\u3002\u8BF7\u91CD\u542F\u5E94\u7528\uFF1B"
             L"\u82E5\u95EE\u9898\u6301\u7EED\uFF0C\u8BF7\u68C0\u67E5\u5E94\u7528"
             L"\u6587\u4EF6\u5B8C\u6574\u6027\u3002";
    }
    if (is_es) {
      return L"PeriodIQ no pudo iniciar el motor local o los componentes de "
             L"seguridad. Reinicia la aplicaci\u00F3n; si el problema persiste, "
             L"verifica la integridad de los archivos de la aplicaci\u00F3n.";
    }
    return L"PeriodIQ could not start its local core engine or security "
           L"components. Please restart the app; if the issue persists, verify "
           L"your application files.";
  }

  if (is_zh) {
    return L"PeriodIQ \u65E0\u6CD5\u521D\u59CB\u5316 Microsoft Edge WebView2 "
           L"\u8FD0\u884C\u65F6\u6216\u672C\u5730\u5B89\u5168\u73AF\u5883\u3002"
           L"\u8BF7\u5B89\u88C5\u6216\u66F4\u65B0 WebView2 Runtime \u540E\u91CD\u8BD5\u3002";
  }
  if (is_es) {
    return L"PeriodIQ no pudo inicializar Microsoft Edge WebView2 o el entorno "
           L"seguro local. Instala o actualiza WebView2 Runtime y vuelve a intentarlo.";
  }
  return L"PeriodIQ could not initialize the Microsoft Edge WebView2 Runtime "
         L"or local security environment. Please install or update WebView2 "
         L"Runtime and try again.";
}

// Fail-closed aggregator for critical WebView2 security settings (WIN-004).
struct WebViewSettingsCheck {
  bool core_settings_ok = false;
  bool autofill_off = false;
  bool reputation_off = false;
  bool live_in_private = false;
  bool is_release_build = false;
  bool release_devtools_locked = false;
};

inline bool AreCriticalWebViewSettingsLocked(
    const WebViewSettingsCheck& check) noexcept {
  if (!check.core_settings_ok || !check.autofill_off ||
      !check.reputation_off || !check.live_in_private) {
    return false;
  }
  if (check.is_release_build && !check.release_devtools_locked) {
    return false;
  }
  return true;
}

// ERR-17 / WIN-006: synchronous teardown MUST occur strictly in WM_ENDSESSION
// when wparam != FALSE, NEVER in WM_QUERYENDSESSION or cancelled WM_ENDSESSION.
inline bool ShouldPerformEndSessionShutdown(UINT message,
                                            WPARAM wparam) noexcept {
  return message == WM_ENDSESSION && wparam != FALSE;
}

// WIN-010: clamp DPI-scaled minimum track size to the current monitor work area
// so compact or high-DPI screens never clip the bottom of the window off-screen.
inline POINT ComputeClampedMinTrackSize(int logical_min_w,
                                        int logical_min_h,
                                        UINT dpi,
                                        const RECT* work_rect) noexcept {
  const UINT safe_dpi = dpi == 0 ? 96u : dpi;
  const double scale = static_cast<double>(safe_dpi) / 96.0;
  LONG min_w = static_cast<LONG>(logical_min_w * scale);
  LONG min_h = static_cast<LONG>(logical_min_h * scale);
  if (work_rect != nullptr) {
    const LONG work_w = work_rect->right - work_rect->left;
    const LONG work_h = work_rect->bottom - work_rect->top;
    if (work_w > 0 && min_w > work_w) {
      min_w = work_w;
    }
    if (work_h > 0 && min_h > work_h) {
      min_h = work_h;
    }
  }
  return POINT{min_w, min_h};
}

// WIN-007: dynamic growth loop for Win32 path queries (GetModuleFileNameW-style:
// returns copied length, or cap with ERROR_INSUFFICIENT_BUFFER on truncation).
template <typename QueryFn>
inline std::wstring ResolveDynamicWidePath(QueryFn&& query_fn,
                                           size_t initial_cap = MAX_PATH,
                                           size_t max_cap = 32768) {
  size_t cap = initial_cap == 0 ? static_cast<size_t>(MAX_PATH) : initial_cap;
  if (cap > max_cap) {
    cap = max_cap;
  }
  for (;;) {
    std::wstring buf(cap, L'\0');
    ::SetLastError(ERROR_SUCCESS);
    const DWORD len = query_fn(buf.data(), static_cast<DWORD>(buf.size()));
    if (len == 0) {
      return {};
    }
    if (len < buf.size()) {
      buf.resize(len);
      return buf;
    }
    const DWORD err = ::GetLastError();
    if (err != ERROR_INSUFFICIENT_BUFFER || cap >= max_cap) {
      return {};
    }
    cap = (std::min)(cap * 2, max_cap);
  }
}

inline std::wstring ResolveCurrentExecutablePath() {
  return ResolveDynamicWidePath(
      [](wchar_t* buf, DWORD cap) -> DWORD {
        return ::GetModuleFileNameW(nullptr, buf, cap);
      },
      MAX_PATH, 32768);
}

inline std::wstring BuildSiblingDllPath(const std::wstring& exe_path,
                                        const wchar_t* dll_name) {
  if (exe_path.empty() || dll_name == nullptr || dll_name[0] == L'\0') {
    return {};
  }
  const size_t sep = exe_path.find_last_of(L"\\/");
  if (sep == std::wstring::npos) {
    return {};
  }
  return exe_path.substr(0, sep + 1) + dll_name;
}

// WIN-008: SecureZeroMemory RAII scrubbers for sensitive UTF-16 strings,
// WebView2 CoTaskMemAlloc buffers, and parsed JSON field maps.
inline void SecureZeroWideBuffer(wchar_t* buf, size_t count) noexcept {
  if (buf != nullptr && count > 0) {
    ::SecureZeroMemory(buf, count * sizeof(wchar_t));
  }
}

inline void SecureClearWString(std::wstring* target) noexcept {
  if (target == nullptr) return;
  if (!target->empty()) {
    SecureZeroWideBuffer(target->data(), target->size());
  }
  target->clear();
}

class WStringZeroGuard {
 public:
  explicit WStringZeroGuard(std::wstring* target) noexcept : target_(target) {}
  ~WStringZeroGuard() noexcept { SecureClearWString(target_); }

  WStringZeroGuard(const WStringZeroGuard&) = delete;
  WStringZeroGuard& operator=(const WStringZeroGuard&) = delete;

 private:
  std::wstring* target_ = nullptr;
};

class CoTaskMemWStringZeroGuard {
 public:
  explicit CoTaskMemWStringZeroGuard(LPWSTR* ptr) noexcept : ptr_(ptr) {}
  ~CoTaskMemWStringZeroGuard() noexcept { Reset(); }

  CoTaskMemWStringZeroGuard(const CoTaskMemWStringZeroGuard&) = delete;
  CoTaskMemWStringZeroGuard& operator=(const CoTaskMemWStringZeroGuard&) =
      delete;

  void Reset() noexcept {
    if (ptr_ != nullptr && *ptr_ != nullptr) {
      const size_t len = std::wcslen(*ptr_);
      SecureZeroWideBuffer(*ptr_, len);
      ::CoTaskMemFree(*ptr_);
      *ptr_ = nullptr;
    }
  }

 private:
  LPWSTR* ptr_ = nullptr;
};

template <typename FieldMap>
class JsonFieldMapZeroGuard {
 public:
  explicit JsonFieldMapZeroGuard(FieldMap* target) noexcept : target_(target) {}
  ~JsonFieldMapZeroGuard() noexcept { ClearNow(); }

  JsonFieldMapZeroGuard(const JsonFieldMapZeroGuard&) = delete;
  JsonFieldMapZeroGuard& operator=(const JsonFieldMapZeroGuard&) = delete;

  void ClearNow() noexcept {
    if (target_ == nullptr) return;
    for (auto& kv : *target_) {
      if (!kv.second.raw_slice.empty()) {
        ::SecureZeroMemory(kv.second.raw_slice.data(),
                           kv.second.raw_slice.size());
        kv.second.raw_slice.clear();
      }
      if (!kv.second.string_value.empty()) {
        ::SecureZeroMemory(kv.second.string_value.data(),
                           kv.second.string_value.size());
        kv.second.string_value.clear();
      }
    }
    target_->clear();
  }

 private:
  FieldMap* target_ = nullptr;
};

}  // namespace piq_win_runner

#endif  // RUNNER_WEBVIEW2_PURE_HELPERS_H_

#ifndef PIQ_WEBVIEW2_PURE_HELPERS_ONLY
#ifndef RUNNER_WEBVIEW2_WINDOW_H_
#define RUNNER_WEBVIEW2_WINDOW_H_

#include <windows.h>

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>

#pragma warning(push, 3)
#include <wrl/client.h>
#include "WebView2.h"
#pragma warning(pop)

#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "core/modal_guard.h"
#include "native_storage_channels.h"
#include "tray_manager.h"
#include "win32_window.h"

// Native Win32/DWM frameless host running WebView2 (InPrivate, offline-locked)
// alongside a headless flutter::FlutterEngine hosting BridgeDispatcher and the
// encrypted PeriodIQ kernel.
class WebView2Window : public Win32Window {
 public:
  explicit WebView2Window(const flutter::DartProject& project,
                          std::wstring sandbox_root = std::wstring(),
                          std::wstring smoke_report_path = std::wstring());
  ~WebView2Window() override;

  WebView2Window(const WebView2Window&) = delete;
  WebView2Window& operator=(const WebView2Window&) = delete;

  flutter::FlutterEngine* engine() const noexcept { return engine_.get(); }
  bool init_failed() const noexcept { return init_failed_; }
  int exit_code() const noexcept { return exit_code_; }

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window,
                         UINT const message,
                         WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  struct BootUiPrefs {
    std::string theme_id = "astral_night";
    std::string locale;
    bool has_locale = false;
    bool system_dark = true;
    bool initial_dark = true;
  };

  bool GenerateBridgeToken();
  BootUiPrefs LoadBootUiPrefs() const;
  void InitializeWebView2();
  void FailWebViewInit(const char* stage, HRESULT hr);
  void OnWebViewEnvironmentCreated(HRESULT result,
                                   ICoreWebView2Environment* env);
  void OnWebViewControllerCreated(HRESULT result,
                                  ICoreWebView2Controller* controller);
  bool ConfigureWebViewSettings();
  bool RegisterWebViewHandlers();
  void ApplyWebViewBackgroundColor();
  void UpdateWebViewBounds();
  void SubclassWebViewDescendants();
  void CleanupDescendantSubclasses();
  void ClearPendingWebMessages() noexcept;
  void ClearWebViewBrowsingData(std::function<void(HRESULT)> on_complete);
  void EmitHostLifecycle(const char* state);

  void HandleWindowMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleBridgeMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleWebMessage(const std::wstring& source_uri,
                        const std::wstring& message_w);
  void DispatchJsonToDart(const std::string& raw_json, uint64_t captured_epoch);
  void ExecutePiqCallback(const wchar_t* method_name,
                          const std::string& payload_json);
  void DispatchSystemThemeEvent(bool is_dark);

  void HideWindowToTray();
  void RestoreWindowFromTray();
  void ForceQuitApp();
  bool IsTrayAvailable() const noexcept;
  void ShutdownResources(HWND hwnd) noexcept;

  std::wstring ResolveWebFrontendDir() const;
  std::wstring ResolveWebViewUserDataDir() const;
  std::wstring ResolveDataDirForBootPrefs() const;
  std::wstring FormatInitErrorMessage(const char* stage) const;

#ifdef PERIODIQ_TEST_ISOLATION
  void MaybeRunSmokeChecks();
  void PollSmokeResult();
  int smoke_poll_ticks_ = 0;
  bool smoke_poll_in_flight_ = false;
#endif

  static LRESULT CALLBACK DescendantSubclassProc(HWND hwnd,
                                                   UINT message,
                                                   WPARAM wparam,
                                                   LPARAM lparam,
                                                   UINT_PTR subclass_id,
                                                   DWORD_PTR ref_data) noexcept;
  static BOOL CALLBACK EnumSubclassChildProc(HWND hwnd, LPARAM lparam) noexcept;

  flutter::DartProject project_;
  std::wstring sandbox_root_;
  std::wstring smoke_report_path_;
  std::shared_ptr<bool> alive_ = std::make_shared<bool>(true);
  std::shared_ptr<piq_win::ModalGuard> modal_guard_ =
      std::make_shared<piq_win::ModalGuard>();
  std::string bridge_token_;
  BootUiPrefs boot_prefs_;
  bool current_dark_ = true;

  std::unique_ptr<flutter::FlutterEngine> engine_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      bridge_channel_;
  std::unique_ptr<NativeStorageChannels> storage_channels_;
  std::unique_ptr<TrayManager> tray_manager_;

  Microsoft::WRL::ComPtr<ICoreWebView2Environment> webview_env_;
  Microsoft::WRL::ComPtr<ICoreWebView2Controller> webview_controller_;
  Microsoft::WRL::ComPtr<ICoreWebView2> webview_;

  std::vector<HWND> subclassed_children_;
  std::deque<std::string> pending_web_messages_;
  std::wstring web_frontend_dir_;
  uint64_t nav_epoch_ = 0;
  int process_failed_reloads_ = 0;
  bool bridge_ready_ = false;
  bool nav_completed_once_ = false;
  bool in_private_verified_ = false;
  bool settings_locked_verified_ = false;
  bool csp_header_emitted_ = false;
  uint32_t blocked_external_count_ = 0;
  int subclass_poll_ticks_ = 0;
  bool init_failed_ = false;
  bool resources_shut_down_ = false;
  int exit_code_ = EXIT_SUCCESS;

  UINT wake_message_ = 0;
  bool last_is_maximized_ = false;
  bool is_minimized_ = false;
  bool minimize_to_tray_on_close_ = false;
  bool force_quit_ = false;
  bool hidden_to_tray_ = false;
  bool smoke_done_ = false;
};

#endif  // RUNNER_WEBVIEW2_WINDOW_H_
#endif  // PIQ_WEBVIEW2_PURE_HELPERS_ONLY
