// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include "webview2_window.h"

#include <bcrypt.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <knownfolders.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <windowsx.h>

#pragma warning(push, 3)
#include <wrl/event.h>
#include "WebView2EnvironmentOptions.h"
#pragma warning(pop)

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <variant>

#include "core/bridge_json_parser.h"
#include "core/dpapi_raii.h"
#include "core/win_path_security.h"
#include "core/win_utf.h"

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

namespace {

constexpr UINT_PTR kSubclassTimerId = 9101;
constexpr int kMaxSubclassPollTicks = 24;
constexpr UINT_PTR kDescendantSubclassId = 20263;
constexpr size_t kMaxPendingWebMessages = 64;

constexpr wchar_t kAppEntryUrl[] =
    L"https://appassets.periodiq.local/index.html";
constexpr char kWindowChannelName[] = "io.github.yui0818.periodiq/window";
constexpr char kBridgeChannelName[] = "io.github.yui0818.periodiq/bridge";

// Native HTTP response headers including `frame-ancestors 'none'` (ERR-13).
constexpr wchar_t kCspResponseHeader[] =
    L"Cache-Control: no-store\r\n"
    L"X-Content-Type-Options: nosniff\r\n"
    L"Content-Security-Policy: default-src 'self'; script-src 'self'; "
    L"style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self'; "
    L"connect-src 'none'; frame-src 'none'; child-src 'none'; "
    L"object-src 'none'; media-src 'none'; worker-src 'none'; "
    L"base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

// Offline Chromium arguments suppressing Edge background networking,
// telemetry, Crashpad, SmartScreen, spellcheck, and external DNS resolution.
constexpr wchar_t kWebViewBrowserArgs[] =
    L"--disable-background-networking "
    L"--disable-component-update "
    L"--disable-domain-reliability "
    L"--disable-sync "
    L"--no-pings "
    L"--disable-breakpad "
    L"--disable-crash-reporter "
    L"--disable-spell-checking "
    L"--disable-client-side-phishing-detection "
    L"--disable-default-apps "
    L"--disable-extensions "
    L"--disable-speech-api "
    L"--disable-translate "
    L"--host-resolver-rules=\"MAP * ~NOTFOUND, EXCLUDE appassets.periodiq.local\" "
    L"--disable-features=msSmartScreenProtection,msEdgeSync,Translate,"
    L"MediaRouter,OptimizationHints,AutofillServerCommunication,"
    L"InterestFeedContentSuggestions,NetworkPrediction";

bool QuerySystemDarkMode() noexcept {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(
          HKEY_CURRENT_USER,
          L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
          0, KEY_QUERY_VALUE, &key) != ERROR_SUCCESS) {
    return true;
  }
  DWORD value = 0;
  DWORD type = 0;
  DWORD size = sizeof(value);
  const LONG rc = ::RegQueryValueExW(key, L"AppsUseLightTheme", nullptr, &type,
                                     reinterpret_cast<LPBYTE>(&value), &size);
  ::RegCloseKey(key);
  if (rc == ERROR_SUCCESS && type == REG_DWORD && size == sizeof(value)) {
    return value == 0;
  }
  return true;
}

#ifndef PERIODIQ_TEST_ISOLATION
bool GetLocalAppDataDir(std::wstring* out_dir) {
  PWSTR raw_path = nullptr;
  const HRESULT hr =
      ::SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &raw_path);
  if (FAILED(hr) || raw_path == nullptr) {
    if (raw_path != nullptr) {
      ::CoTaskMemFree(raw_path);
    }
    return false;
  }
  *out_dir = raw_path;
  ::CoTaskMemFree(raw_path);
  return !out_dir->empty();
}
#endif

LRESULT ComputeRootBorderHitTest(HWND root, LPARAM lparam) noexcept {
  if (!root || ::IsZoomed(root)) return HTCLIENT;
  RECT rect{};
  if (!::GetWindowRect(root, &rect)) return HTCLIENT;
  const LONG x = GET_X_LPARAM(lparam);
  const LONG y = GET_Y_LPARAM(lparam);
  HMONITOR monitor = ::MonitorFromWindow(root, MONITOR_DEFAULTTONEAREST);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const int border = (std::max)(6, static_cast<int>(7.0 * (dpi / 96.0)));

  const bool left = x >= rect.left && x < rect.left + border;
  const bool right = x < rect.right && x >= rect.right - border;
  const bool top = y >= rect.top && y < rect.top + border;
  const bool bottom = y < rect.bottom && y >= rect.bottom - border;

  if (top && left) return HTTOPLEFT;
  if (top && right) return HTTOPRIGHT;
  if (bottom && left) return HTBOTTOMLEFT;
  if (bottom && right) return HTBOTTOMRIGHT;
  if (left) return HTLEFT;
  if (right) return HTRIGHT;
  if (top) return HTTOP;
  if (bottom) return HTBOTTOM;
  return HTCLIENT;
}

#ifdef PERIODIQ_TEST_ISOLATION
bool ShouldSimulateWebViewFailure() {
  wchar_t val[8]{};
  const DWORD n = ::GetEnvironmentVariableW(L"PIQ_TEST_SIMULATE_WV2_FAIL", val,
                                            ARRAYSIZE(val));
  return n > 0 && val[0] == L'1';
}
#endif

}  // namespace

WebView2Window::WebView2Window(const flutter::DartProject& project,
                               std::wstring sandbox_root,
                               std::wstring smoke_report_path)
    : project_(project),
      sandbox_root_(std::move(sandbox_root)),
      smoke_report_path_(std::move(smoke_report_path)) {}

WebView2Window::~WebView2Window() {
  *alive_ = false;
  modal_guard_->MarkDestroyed();
  ClearPendingWebMessages();
  piq_win::SecureClearString(&bridge_token_);
  CleanupDescendantSubclasses();
}

void WebView2Window::ClearPendingWebMessages() noexcept {
  for (std::string& msg : pending_web_messages_) {
    piq_win::SecureClearString(&msg);
  }
  pending_web_messages_.clear();
}

bool WebView2Window::GenerateBridgeToken() {
  return piq_win::GenerateRandomHex(16, &bridge_token_);
}

std::wstring WebView2Window::ResolveDataDirForBootPrefs() const {
#ifdef PERIODIQ_TEST_ISOLATION
  if (sandbox_root_.empty()) {
    return {};
  }
  return piq_win::JoinPath(
      piq_win::JoinPath(sandbox_root_, L"PeriodIQ-v4"), L"data");
#else
  std::wstring local_app_data;
  if (!GetLocalAppDataDir(&local_app_data)) {
    return {};
  }
  return piq_win::JoinPath(
      piq_win::JoinPath(local_app_data, L"PeriodIQ-v4"), L"data");
#endif
}

WebView2Window::BootUiPrefs WebView2Window::LoadBootUiPrefs() const {
  BootUiPrefs prefs;
  prefs.system_dark = QuerySystemDarkMode();

  const std::wstring data_dir = ResolveDataDirForBootPrefs();
  if (!data_dir.empty()) {
    const std::wstring prefs_path =
        piq_win::JoinPath(data_dir, L"ui_prefs.json");
    std::vector<uint8_t> raw_bytes;
    int64_t actual_size = 0;
    if (piq_win::StreamReadFileCapped(prefs_path, 65536, &raw_bytes,
                                      &actual_size) ==
            piq_win::StreamReadStatus::kOk &&
        !raw_bytes.empty()) {
      const std::string raw(raw_bytes.begin(), raw_bytes.end());
      std::string schema_slice;
      if (piq_win::FindUniqueTopLevelJsonField(raw, "schemaVersion",
                                               &schema_slice, nullptr, nullptr,
                                               nullptr) &&
          schema_slice == "1") {
        std::string theme_val;
        bool theme_is_str = false;
        if (piq_win::FindUniqueTopLevelJsonField(
                raw, "themeId", nullptr, &theme_val, &theme_is_str, nullptr) &&
            theme_is_str && piq_win::IsValidThemeId(theme_val)) {
          prefs.theme_id = theme_val;
        } else if (piq_win::FindUniqueTopLevelJsonField(
                       raw, "themeMode", nullptr, &theme_val, &theme_is_str,
                       nullptr) &&
                   theme_is_str) {
          if (theme_val == "dark") {
            prefs.theme_id = "astral_night";
          } else if (theme_val == "light") {
            prefs.theme_id = "astral_day";
          } else if (theme_val == "system") {
            prefs.theme_id = "system";
          }
        }

        std::string loc_val;
        bool loc_is_str = false;
        bool loc_is_null = false;
        if (piq_win::FindUniqueTopLevelJsonField(raw, "locale", nullptr,
                                                 &loc_val, &loc_is_str,
                                                 &loc_is_null) &&
            loc_is_str && !loc_is_null && piq_win::IsAllowedLocale(loc_val)) {
          prefs.locale = loc_val;
          prefs.has_locale = true;
        }
      }
    }
  }

  if (prefs.theme_id == "astral_day") {
    prefs.initial_dark = false;
  } else if (prefs.theme_id == "system") {
    prefs.initial_dark = prefs.system_dark;
  } else {
    prefs.initial_dark = true;
  }
  return prefs;
}

std::wstring WebView2Window::FormatInitErrorMessage(const char* stage) const {
  std::string lang = boot_prefs_.has_locale ? boot_prefs_.locale : "";
  if (lang.empty()) {
    const LANGID id = ::GetUserDefaultUILanguage();
    if (PRIMARYLANGID(id) == LANG_CHINESE) {
      lang = "zh-CN";
    } else if (PRIMARYLANGID(id) == LANG_SPANISH) {
      lang = "es";
    } else {
      lang = "en";
    }
  }
  return piq_win_runner::FormatInitErrorMessageForStage(stage, lang);
}

void WebView2Window::FailWebViewInit(const char* stage, HRESULT hr) {
  (void)hr;
  if (init_failed_) {
    return;
  }
  init_failed_ = true;
  exit_code_ = EXIT_FAILURE;

#ifdef PERIODIQ_TEST_ISOLATION
  if (!smoke_report_path_.empty()) {
    const std::string report =
        std::string("{\"ok\":false,\"stage\":") +
        piq_win::JsonQuoteString(stage ? stage : "unknown") +
        ",\"hresult\":" + std::to_string(static_cast<long>(hr)) + "}";
    const std::vector<uint8_t> bytes(report.begin(), report.end());
    (void)piq_win::WriteFileAtomic(smoke_report_path_, bytes);
  }
  // Suppress blocking modal dialog in unattended sandbox smoke mode.
  ::PostQuitMessage(EXIT_FAILURE);
#else
  HWND hwnd = GetHandle();
  const std::wstring msg = FormatInitErrorMessage(stage);
  ::MessageBoxW(hwnd, msg.c_str(), L"PeriodIQ",
                MB_OK | MB_ICONERROR | MB_SETFOREGROUND);
  ::PostQuitMessage(EXIT_FAILURE);
#endif
}

bool WebView2Window::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  alive_ = std::make_shared<bool>(true);
  modal_guard_->MarkAlive();
  bridge_ready_ = false;
  nav_completed_once_ = false;
  in_private_verified_ = false;
  settings_locked_verified_ = false;
  csp_header_emitted_ = false;
  blocked_external_count_ = 0;
  process_failed_reloads_ = 0;
  nav_epoch_ = 0;
  is_minimized_ = false;
  smoke_done_ = false;
  resources_shut_down_ = false;
  ClearPendingWebMessages();

  if (!GenerateBridgeToken()) {
    FailWebViewInit("bridge_token", E_FAIL);
    return false;
  }

  web_frontend_dir_ = ResolveWebFrontendDir();
  HWND hwnd = GetHandle();
  boot_prefs_ = LoadBootUiPrefs();
  current_dark_ = boot_prefs_.initial_dark;
  SetDarkAppearance(current_dark_);
  last_is_maximized_ = (::IsZoomed(hwnd) != FALSE);

  // Start headless FlutterEngine running default main() entrypoint.
  engine_ = std::make_unique<flutter::FlutterEngine>(project_);
  storage_channels_ = std::make_unique<NativeStorageChannels>(
      engine_->messenger(), hwnd, modal_guard_, sandbox_root_);

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          engine_->messenger(), kWindowChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleWindowMethodCall(call, std::move(result));
      });

  bridge_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          engine_->messenger(), kBridgeChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  bridge_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleBridgeMethodCall(call, std::move(result));
      });

  if (!engine_->Run()) {
    FailWebViewInit("flutter_engine", E_FAIL);
    return false;
  }

  wake_message_ = ::RegisterWindowMessageW(TrayManager::kWakeMessageName);
  tray_manager_ = std::make_unique<TrayManager>(modal_guard_);
  (void)tray_manager_->Initialize(hwnd);
  if (boot_prefs_.has_locale) {
    tray_manager_->SetLocale(boot_prefs_.locale);
  }

  InitializeWebView2();
#ifndef PERIODIQ_TEST_ISOLATION
  Show();
#else
  if (smoke_report_path_.empty()) {
    Show();
  }
#endif
  return true;
}

bool WebView2Window::IsTrayAvailable() const noexcept {
  return tray_manager_ != nullptr && tray_manager_->is_initialized();
}

void WebView2Window::ShutdownResources(HWND hwnd) noexcept {
  if (resources_shut_down_) {
    return;
  }
  resources_shut_down_ = true;

  *alive_ = false;
  modal_guard_->MarkDestroyed();
  ClearPendingWebMessages();
  piq_win::SecureClearString(&bridge_token_);

  if (hwnd != nullptr) {
    ::KillTimer(hwnd, kSubclassTimerId);
#ifdef PERIODIQ_TEST_ISOLATION
    ::KillTimer(hwnd, 0x5102);
#endif
  }
  CleanupDescendantSubclasses();

  if (webview_controller_) {
    webview_controller_->Close();
    webview_controller_.Reset();
  }
  webview_.Reset();
  webview_env_.Reset();

  if (tray_manager_) {
    tray_manager_->Destroy();
    tray_manager_.reset();
  }
  if (bridge_channel_) {
    bridge_channel_->SetMethodCallHandler(nullptr);
    bridge_channel_.reset();
  }
  if (window_channel_) {
    window_channel_->SetMethodCallHandler(nullptr);
    window_channel_.reset();
  }
  storage_channels_.reset();

  if (engine_) {
    engine_->ShutDown();
    engine_.reset();
  }
}

void WebView2Window::OnDestroy() {
  ShutdownResources(GetHandle());
  Win32Window::OnDestroy();
}

void WebView2Window::CleanupDescendantSubclasses() {
  for (HWND child : subclassed_children_) {
    if (::IsWindow(child)) {
      ::RemoveWindowSubclass(child, DescendantSubclassProc,
                             kDescendantSubclassId);
    }
  }
  subclassed_children_.clear();
}

std::wstring WebView2Window::ResolveWebFrontendDir() const {
  const std::wstring exe_path = piq_win_runner::ResolveCurrentExecutablePath();
  const size_t slash = exe_path.find_last_of(L"\\/");
  const std::wstring dir =
      slash == std::wstring::npos ? L"." : exe_path.substr(0, slash);
  return piq_win::JoinPath(dir, L"data\\flutter_assets\\web_frontend");
}

std::wstring WebView2Window::ResolveWebViewUserDataDir() const {
#ifdef PERIODIQ_TEST_ISOLATION
  if (sandbox_root_.empty()) {
    return {};
  }
  return piq_win::JoinPath(
      piq_win::JoinPath(sandbox_root_, L"PeriodIQ-v4"), L"webview2_data");
#else
  std::wstring local_app_data;
  if (!GetLocalAppDataDir(&local_app_data)) {
    // Fail closed — never fall back to relative .\PeriodIQ-v4 (WIN-017).
    return {};
  }
  return piq_win::JoinPath(
      piq_win::JoinPath(local_app_data, L"PeriodIQ-v4"), L"webview2_data");
#endif
}

void WebView2Window::InitializeWebView2() {
#ifdef PERIODIQ_TEST_ISOLATION
  if (ShouldSimulateWebViewFailure()) {
    FailWebViewInit("simulated_wv2_failure", E_FAIL);
    return;
  }
#endif

  const std::wstring user_data = ResolveWebViewUserDataDir();
  if (user_data.empty()) {
    FailWebViewInit("user_data_dir", E_FAIL);
    return;
  }

  auto env_options = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
  if (!env_options) {
    FailWebViewInit("env_options_alloc", E_OUTOFMEMORY);
    return;
  }
  HRESULT opt_hr = env_options->put_AllowSingleSignOnUsingOSPrimaryAccount(FALSE);
  if (FAILED(opt_hr)) {
    FailWebViewInit("env_options_sso", opt_hr);
    return;
  }
  opt_hr = env_options->put_AdditionalBrowserArguments(kWebViewBrowserArgs);
  if (FAILED(opt_hr)) {
    FailWebViewInit("env_options_args", opt_hr);
    return;
  }

  std::shared_ptr<bool> alive = alive_;
  const HRESULT hr = ::CreateCoreWebView2EnvironmentWithOptions(
      nullptr, user_data.c_str(), env_options.Get(),
      Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
          [this, alive](HRESULT result,
                        ICoreWebView2Environment* env) -> HRESULT {
            if (!*alive) return S_OK;
            OnWebViewEnvironmentCreated(result, env);
            return S_OK;
          })
          .Get());
  if (FAILED(hr)) {
    FailWebViewInit("create_env", hr);
  }
}

void WebView2Window::OnWebViewEnvironmentCreated(
    HRESULT result, ICoreWebView2Environment* env) {
  HWND hwnd = GetHandle();
  if (FAILED(result) || env == nullptr || hwnd == nullptr) {
    FailWebViewInit("env_callback", FAILED(result) ? result : E_FAIL);
    return;
  }
  webview_env_ = env;

  // Enforce InPrivate mode via ICoreWebView2Environment10 + ControllerOptions
  // (WIN-001). Fail closed if unavailable.
  ComPtr<ICoreWebView2Environment10> env10;
  HRESULT hr = webview_env_.As(&env10);
  if (FAILED(hr) || !env10) {
    FailWebViewInit("env10_qi", FAILED(hr) ? hr : E_NOINTERFACE);
    return;
  }
  ComPtr<ICoreWebView2ControllerOptions> ctrl_opts;
  hr = env10->CreateCoreWebView2ControllerOptions(&ctrl_opts);
  if (FAILED(hr) || !ctrl_opts) {
    FailWebViewInit("controller_options", FAILED(hr) ? hr : E_FAIL);
    return;
  }
  hr = ctrl_opts->put_IsInPrivateModeEnabled(TRUE);
  if (FAILED(hr)) {
    FailWebViewInit("in_private", hr);
    return;
  }
  BOOL in_private_check = FALSE;
  hr = ctrl_opts->get_IsInPrivateModeEnabled(&in_private_check);
  if (FAILED(hr) || in_private_check != TRUE) {
    FailWebViewInit("in_private", FAILED(hr) ? hr : E_FAIL);
    return;
  }

  std::shared_ptr<bool> alive = alive_;
  hr = env10->CreateCoreWebView2ControllerWithOptions(
      hwnd, ctrl_opts.Get(),
      Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
          [this, alive](HRESULT ctrl_hr,
                        ICoreWebView2Controller* controller) -> HRESULT {
            if (!*alive) return S_OK;
            OnWebViewControllerCreated(ctrl_hr, controller);
            return S_OK;
          })
          .Get());
  if (FAILED(hr)) {
    FailWebViewInit("create_controller", hr);
  }
}

bool WebView2Window::ConfigureWebViewSettings() {
  if (!webview_) return false;
  ComPtr<ICoreWebView2Settings> settings;
  HRESULT hr = webview_->get_Settings(&settings);
  if (FAILED(hr) || !settings) {
    FailWebViewInit("get_settings", FAILED(hr) ? hr : E_FAIL);
    return false;
  }

  piq_win_runner::WebViewSettingsCheck check;
  check.core_settings_ok =
      SUCCEEDED(settings->put_IsScriptEnabled(TRUE)) &&
      SUCCEEDED(settings->put_IsWebMessageEnabled(TRUE)) &&
      SUCCEEDED(settings->put_AreDefaultScriptDialogsEnabled(FALSE)) &&
      SUCCEEDED(settings->put_IsStatusBarEnabled(FALSE)) &&
      SUCCEEDED(settings->put_AreDefaultContextMenusEnabled(FALSE)) &&
      SUCCEEDED(settings->put_AreHostObjectsAllowed(FALSE)) &&
      SUCCEEDED(settings->put_IsZoomControlEnabled(FALSE)) &&
      SUCCEEDED(settings->put_IsBuiltInErrorPageEnabled(FALSE));

#ifdef NDEBUG
  check.is_release_build = true;
  bool devtools_off = SUCCEEDED(settings->put_AreDevToolsEnabled(FALSE));
  bool accel_keys_off = false;
  ComPtr<ICoreWebView2Settings3> settings3;
  if (SUCCEEDED(settings.As(&settings3)) && settings3) {
    accel_keys_off =
        SUCCEEDED(settings3->put_AreBrowserAcceleratorKeysEnabled(FALSE));
  }
  check.release_devtools_locked = devtools_off && accel_keys_off;
#else
  check.is_release_build = false;
  check.release_devtools_locked = true;
#endif

  // WIN-004: Disable password autosave and general autofill (fail closed).
  ComPtr<ICoreWebView2Settings4> settings4;
  if (SUCCEEDED(settings.As(&settings4)) && settings4) {
    const HRESULT hr_pw = settings4->put_IsPasswordAutosaveEnabled(FALSE);
    const HRESULT hr_af = settings4->put_IsGeneralAutofillEnabled(FALSE);
    check.autofill_off = SUCCEEDED(hr_pw) && SUCCEEDED(hr_af);
  }

  // WIN-012: Disable touch pinch-zoom and touchpad swipe navigation when
  // supported by the installed WebView2 Runtime.
  ComPtr<ICoreWebView2Settings5> settings5;
  if (SUCCEEDED(settings.As(&settings5)) && settings5) {
    (void)settings5->put_IsPinchZoomEnabled(FALSE);
  }
  ComPtr<ICoreWebView2Settings6> settings6;
  if (SUCCEEDED(settings.As(&settings6)) && settings6) {
    (void)settings6->put_IsSwipeNavigationEnabled(FALSE);
  }

  // WIN-004: Verify live ICoreWebView2Profile confirms InPrivate mode is active
  // (not merely the requested controller option).
  ComPtr<ICoreWebView2_13> webview13;
  if (SUCCEEDED(webview_.As(&webview13)) && webview13) {
    ComPtr<ICoreWebView2Profile> profile;
    if (SUCCEEDED(webview13->get_Profile(&profile)) && profile) {
      BOOL actual_in_private = FALSE;
      if (SUCCEEDED(profile->get_IsInPrivateModeEnabled(&actual_in_private)) &&
          actual_in_private == TRUE) {
        check.live_in_private = true;
      }
      ComPtr<ICoreWebView2Profile6> profile6;
      if (SUCCEEDED(profile.As(&profile6)) && profile6) {
        (void)profile6->put_IsPasswordAutosaveEnabled(FALSE);
        (void)profile6->put_IsGeneralAutofillEnabled(FALSE);
      }
    }
  }
  in_private_verified_ = check.live_in_private;

  // WIN-004: Disable SmartScreen URL reputation checks (fail closed).
  ComPtr<ICoreWebView2Settings8> settings8;
  if (SUCCEEDED(settings.As(&settings8)) && settings8) {
    check.reputation_off =
        SUCCEEDED(settings8->put_IsReputationCheckingRequired(FALSE));
  }

  settings_locked_verified_ =
      piq_win_runner::AreCriticalWebViewSettingsLocked(check);
  if (!settings_locked_verified_) {
    FailWebViewInit(check.live_in_private ? "settings_lock"
                                          : "in_private_profile",
                    E_FAIL);
    return false;
  }
  return true;
}

bool WebView2Window::RegisterWebViewHandlers() {
  std::shared_ptr<bool> alive = alive_;
  EventRegistrationToken tok{};

  HRESULT hr = webview_->AddWebResourceRequestedFilter(
      L"*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
  if (FAILED(hr)) {
    FailWebViewInit("wrr_filter", hr);
    return false;
  }

  hr = webview_->add_WebResourceRequested(
      Callback<ICoreWebView2WebResourceRequestedEventHandler>(
          [this, alive](
              ICoreWebView2*,
              ICoreWebView2WebResourceRequestedEventArgs* args) -> HRESULT {
            if (!*alive || !webview_env_ || args == nullptr) {
              return E_ABORT;
            }
            ComPtr<ICoreWebView2WebResourceRequest> req;
            HRESULT req_hr = args->get_Request(&req);
            if (FAILED(req_hr) || !req) {
              ComPtr<ICoreWebView2WebResourceResponse> deny;
              if (SUCCEEDED(webview_env_->CreateWebResourceResponse(
                      nullptr, 403, L"Blocked Offline",
                      L"Cache-Control: no-store\r\n"
                      L"X-Content-Type-Options: nosniff",
                      &deny))) {
                (void)args->put_Response(deny.Get());
              }
              return S_OK;
            }
            LPWSTR raw_uri = nullptr;
            const HRESULT uri_hr = req->get_Uri(&raw_uri);
            const std::wstring uri =
                (SUCCEEDED(uri_hr) && raw_uri != nullptr) ? raw_uri : L"";
            if (raw_uri != nullptr) ::CoTaskMemFree(raw_uri);

            if (uri == piq_win::kAppFaviconUrl) {
              ComPtr<ICoreWebView2WebResourceResponse> resp;
              const HRESULT ch = webview_env_->CreateWebResourceResponse(
                  nullptr, 204, L"No Content",
                  L"Cache-Control: no-store\r\n"
                  L"X-Content-Type-Options: nosniff",
                  &resp);
              if (FAILED(ch) || !resp || FAILED(args->put_Response(resp.Get()))) {
                return E_FAIL;
              }
              return S_OK;
            }

            if (!piq_win::IsAllowedAppUri(uri)) {
              ++blocked_external_count_;
              ComPtr<ICoreWebView2WebResourceResponse> resp;
              const HRESULT ch = webview_env_->CreateWebResourceResponse(
                  nullptr, 403, L"Blocked Offline",
                  L"Cache-Control: no-store\r\n"
                  L"X-Content-Type-Options: nosniff",
                  &resp);
              if (FAILED(ch) || !resp || FAILED(args->put_Response(resp.Get()))) {
                return E_FAIL;
              }
              return S_OK;
            }

            // Serve local assets with explicit HTTP CSP (`frame-ancestors 'none'`)
            // and `X-Content-Type-Options: nosniff` headers (SEAM3-001 / ERR-13).
            std::wstring asset_path;
            std::wstring mime_type;
            if (!piq_win::ResolveStaticWebAssetPath(web_frontend_dir_, uri,
                                                    &asset_path, &mime_type)) {
              ComPtr<ICoreWebView2WebResourceResponse> nf;
              if (SUCCEEDED(webview_env_->CreateWebResourceResponse(
                      nullptr, 404, L"Not Found",
                      L"Cache-Control: no-store\r\n"
                      L"X-Content-Type-Options: nosniff",
                      &nf)) &&
                  nf) {
                (void)args->put_Response(nf.Get());
              }
              return S_OK;
            }

            ComPtr<IStream> stream;
            const std::wstring long_asset =
                piq_win::ToLongPathIfNeeded(asset_path);
            if (FAILED(::SHCreateStreamOnFileEx(
                    long_asset.c_str(), STGM_READ | STGM_SHARE_DENY_NONE,
                    FILE_ATTRIBUTE_NORMAL, FALSE, nullptr, &stream)) ||
                !stream) {
              ComPtr<ICoreWebView2WebResourceResponse> deny;
              if (SUCCEEDED(webview_env_->CreateWebResourceResponse(
                      nullptr, 404, L"Not Found",
                      L"Cache-Control: no-store\r\n"
                      L"X-Content-Type-Options: nosniff",
                      &deny)) &&
                  deny) {
                (void)args->put_Response(deny.Get());
              }
              return S_OK;
            }

            const std::wstring headers =
                L"Content-Type: " + mime_type + L"\r\n" + kCspResponseHeader;
            ComPtr<ICoreWebView2WebResourceResponse> resp;
            const HRESULT ch = webview_env_->CreateWebResourceResponse(
                stream.Get(), 200, L"OK", headers.c_str(), &resp);
            if (FAILED(ch) || !resp) {
              return E_FAIL;
            }
            const HRESULT pr = args->put_Response(resp.Get());
            if (FAILED(pr)) {
              return E_FAIL;
            }
            csp_header_emitted_ = true;
            return S_OK;
          })
          .Get(),
      &tok);
  if (FAILED(hr)) {
    FailWebViewInit("add_wrr", hr);
    return false;
  }

  // Top-level navigation guard + navEpoch bump (SEAM3-004).
  hr = webview_->add_NavigationStarting(
      Callback<ICoreWebView2NavigationStartingEventHandler>(
          [this, alive](
              ICoreWebView2*,
              ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
            if (!*alive || args == nullptr) return S_OK;
            LPWSTR raw_uri = nullptr;
            args->get_Uri(&raw_uri);
            const std::wstring uri = raw_uri ? raw_uri : L"";
            if (raw_uri != nullptr) ::CoTaskMemFree(raw_uri);
            if (!piq_win::IsAllowedAppUri(uri)) {
              args->put_Cancel(TRUE);
              return S_OK;
            }
            ++nav_epoch_;
            ClearPendingWebMessages();
            return S_OK;
          })
          .Get(),
      &tok);
  if (FAILED(hr)) {
    FailWebViewInit("add_nav_starting", hr);
    return false;
  }

  // WIN-006: Block any non-origin subframe navigation.
  hr = webview_->add_FrameNavigationStarting(
      Callback<ICoreWebView2NavigationStartingEventHandler>(
          [](ICoreWebView2*,
             ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
            if (args == nullptr) return S_OK;
            LPWSTR raw_uri = nullptr;
            args->get_Uri(&raw_uri);
            const std::wstring uri = raw_uri ? raw_uri : L"";
            if (raw_uri != nullptr) ::CoTaskMemFree(raw_uri);
            if (!piq_win::IsAllowedAppUri(uri)) {
              args->put_Cancel(TRUE);
            }
            return S_OK;
          })
          .Get(),
      &tok);
  if (FAILED(hr)) {
    FailWebViewInit("add_frame_nav", hr);
    return false;
  }

  hr = webview_->add_NewWindowRequested(
      Callback<ICoreWebView2NewWindowRequestedEventHandler>(
          [](ICoreWebView2*,
             ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
            if (args != nullptr) {
              args->put_Handled(TRUE);
            }
            return S_OK;
          })
          .Get(),
      &tok);
  if (FAILED(hr)) {
    FailWebViewInit("add_new_window", hr);
    return false;
  }

  // WIN-006: Cancel all WebView2 downloads.
  ComPtr<ICoreWebView2_4> webview4;
  if (SUCCEEDED(webview_.As(&webview4)) && webview4) {
    hr = webview4->add_DownloadStarting(
        Callback<ICoreWebView2DownloadStartingEventHandler>(
            [](ICoreWebView2*,
               ICoreWebView2DownloadStartingEventArgs* args) -> HRESULT {
              if (args != nullptr) {
                args->put_Cancel(TRUE);
                args->put_Handled(TRUE);
              }
              return S_OK;
            })
            .Get(),
        &tok);
    if (FAILED(hr)) {
      FailWebViewInit("add_download", hr);
      return false;
    }
  } else {
    FailWebViewInit("webview4_qi", E_NOINTERFACE);
    return false;
  }

  // WIN-006: Deny all web permissions (camera/mic/geo/notifications/clipboard).
  hr = webview_->add_PermissionRequested(
      Callback<ICoreWebView2PermissionRequestedEventHandler>(
          [](ICoreWebView2*,
             ICoreWebView2PermissionRequestedEventArgs* args) -> HRESULT {
            if (args != nullptr) {
              args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
            }
            return S_OK;
          })
          .Get(),
      &tok);
  if (FAILED(hr)) {
    FailWebViewInit("add_permission", hr);
    return false;
  }

  // WIN-002 / ERR-17: Handle WebView2 process failures by kind, clear stale
  // bridge epoch/queue synchronously, check Reload() HRESULT, and fail closed
  // on fatal kinds or exhausted reload budget.
  hr = webview_->add_ProcessFailed(
      Callback<ICoreWebView2ProcessFailedEventHandler>(
          [this, alive](
              ICoreWebView2*,
              ICoreWebView2ProcessFailedEventArgs* args) -> HRESULT {
            if (!*alive) return S_OK;
            COREWEBVIEW2_PROCESS_FAILED_KIND kind =
                COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED;
            if (args != nullptr && FAILED(args->get_ProcessFailedKind(&kind))) {
              kind = COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED;
            }
            const piq_win_runner::ProcessFailedDecision decision =
                piq_win_runner::DecideProcessFailedAction(
                    static_cast<int>(kind), process_failed_reloads_);
            if (decision.lock_vault) {
              modal_guard_->BumpLockEpoch();
              if (window_channel_) {
                window_channel_->InvokeMethod(
                    "onTrayLockRequested",
                    std::make_unique<flutter::EncodableValue>());
              }
            }
            if (decision.clear_bridge_queue) {
              ++nav_epoch_;
              ClearPendingWebMessages();
            }
            if (decision.action ==
                    piq_win_runner::ProcessFailedAction::kFatal ||
                !webview_) {
              FailWebViewInit("process_failed", E_FAIL);
              return S_OK;
            }
            process_failed_reloads_ = decision.next_reload_count;
            const HRESULT reload_hr = webview_->Reload();
            if (FAILED(reload_hr)) {
              FailWebViewInit("process_failed", reload_hr);
            }
            return S_OK;
          })
          .Get(),
      &tok);
  if (FAILED(hr)) {
    FailWebViewInit("add_process_failed", hr);
    return false;
  }

  hr = webview_->add_NavigationCompleted(
      Callback<ICoreWebView2NavigationCompletedEventHandler>(
          [this, alive](
              ICoreWebView2*,
              ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
            if (!*alive) return S_OK;
            BOOL is_success = FALSE;
            if (args != nullptr && FAILED(args->get_IsSuccess(&is_success))) {
              is_success = FALSE;
            }
            process_failed_reloads_ =
                piq_win_runner::NextReloadCountAfterNavigation(
                    process_failed_reloads_, is_success == TRUE);
            if (is_success != TRUE) {
#ifdef PERIODIQ_TEST_ISOLATION
              if (!nav_completed_once_ && !smoke_report_path_.empty()) {
                FailWebViewInit("nav_failed", E_FAIL);
              }
#endif
              return S_OK;
            }
            nav_completed_once_ = true;
            SubclassWebViewDescendants();
#ifdef PERIODIQ_TEST_ISOLATION
            MaybeRunSmokeChecks();
#endif
            return S_OK;
          })
          .Get(),
      &tok);
  if (FAILED(hr)) {
    FailWebViewInit("add_nav_completed", hr);
    return false;
  }

  hr = webview_->add_WebMessageReceived(
      Callback<ICoreWebView2WebMessageReceivedEventHandler>(
          [this, alive](
              ICoreWebView2*,
              ICoreWebView2WebMessageReceivedEventArgs* args) -> HRESULT {
            if (!*alive || args == nullptr) return S_OK;
            LPWSTR raw_source = nullptr;
            std::wstring source;
            if (SUCCEEDED(args->get_Source(&raw_source)) &&
                raw_source != nullptr) {
              source = raw_source;
              ::CoTaskMemFree(raw_source);
            }
            LPWSTR raw_msg = nullptr;
            if (SUCCEEDED(args->TryGetWebMessageAsString(&raw_msg)) &&
                raw_msg != nullptr) {
              piq_win_runner::CoTaskMemWStringZeroGuard raw_msg_guard(&raw_msg);
              std::wstring message_w(raw_msg);
              piq_win_runner::WStringZeroGuard message_w_guard(&message_w);
              raw_msg_guard.Reset();
              HandleWebMessage(source, message_w);
            }
            return S_OK;
          })
          .Get(),
      &tok);
  if (FAILED(hr)) {
    FailWebViewInit("add_web_message", hr);
    return false;
  }

  return true;
}

void WebView2Window::ApplyWebViewBackgroundColor() {
  if (!webview_controller_) return;
  ComPtr<ICoreWebView2Controller2> ctrl2;
  if (SUCCEEDED(webview_controller_.As(&ctrl2)) && ctrl2) {
    const COREWEBVIEW2_COLOR bg = current_dark_
                                      ? COREWEBVIEW2_COLOR{255, 0, 0, 0}
                                      : COREWEBVIEW2_COLOR{255, 255, 255, 255};
    ctrl2->put_DefaultBackgroundColor(bg);
  }
}

void WebView2Window::OnWebViewControllerCreated(
    HRESULT result, ICoreWebView2Controller* controller) {
  if (FAILED(result) || controller == nullptr) {
    FailWebViewInit("controller_callback", FAILED(result) ? result : E_FAIL);
    return;
  }
  webview_controller_ = controller;
  const HRESULT gw_hr = controller->get_CoreWebView2(&webview_);
  if (FAILED(gw_hr) || !webview_) {
    FailWebViewInit("get_webview", FAILED(gw_hr) ? gw_hr : E_FAIL);
    return;
  }

  UpdateWebViewBounds();
  ApplyWebViewBackgroundColor();
  controller->put_IsVisible(hidden_to_tray_ ? FALSE : TRUE);

  if (!ConfigureWebViewSettings()) {
    return;
  }

  // Verify web_frontend directory exists before registering asset handlers
  // (fail closed). Note: we intentionally serve https://appassets.periodiq.local/*
  // through WebResourceRequested instead of SetVirtualHostNameToFolderMapping
  // because WebView2 bypasses WebResourceRequested for virtual-host mappings,
  // which would prevent injecting HTTP CSP (`frame-ancestors 'none'`) and
  // `X-Content-Type-Options: nosniff` headers (SEAM3-001 / ERR-13).
  const DWORD web_dir_attrs =
      ::GetFileAttributesW(piq_win::ToLongPathIfNeeded(web_frontend_dir_).c_str());
  if (web_dir_attrs == INVALID_FILE_ATTRIBUTES ||
      (web_dir_attrs & FILE_ATTRIBUTE_DIRECTORY) == 0 ||
      (web_dir_attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
    FailWebViewInit("web_frontend_dir", E_FAIL);
    return;
  }

  if (!RegisterWebViewHandlers()) {
    return;
  }

  const std::string locale_json =
      boot_prefs_.has_locale ? piq_win::JsonQuoteString(boot_prefs_.locale)
                             : "null";
  const std::string boot_prefs_json =
      "{\"themeId\":" + piq_win::JsonQuoteString(boot_prefs_.theme_id) +
      ",\"locale\":" + locale_json + ",\"systemDark\":" +
      (boot_prefs_.system_dark ? "true" : "false") + "}";

  // Top-frame + exact origin guard (WIN-014 / SEAM3-001). Define token as
  // non-writable, non-enumerable, configurable so bridge.js can capture &
  // immediately delete it. Scrub all transient token/script buffers (WIN-008).
  std::string quoted_token = piq_win::JsonQuoteString(bridge_token_);
  piq_win::StringZeroGuard quoted_token_guard(&quoted_token);
  std::wstring wide_token = piq_win::Utf8ToWideStrict(quoted_token);
  piq_win_runner::WStringZeroGuard wide_token_guard(&wide_token);
  std::wstring init_script =
      L"(function(){"
      L"if(window.top!==window||location.origin!=='https://appassets.periodiq.local')return;"
      L"if(document.documentElement){document.documentElement.classList.add('piq-shell');}"
      L"if(document.body){document.body.classList.add('piq-shell');}"
      L"else{window.addEventListener('DOMContentLoaded',function(){if(document.body)document.body.classList.add('piq-shell');});}"
      L"window.__piqBootPrefs=" +
      piq_win::Utf8ToWideStrict(boot_prefs_json) +
      L";"
      L"Object.defineProperty(window,'__piqBridgeToken',{value:" +
      wide_token +
      L",configurable:true,writable:false,enumerable:false});"
      L"})();";
  piq_win_runner::WStringZeroGuard init_script_guard(&init_script);
  const HRESULT script_hr =
      webview_->AddScriptToExecuteOnDocumentCreated(init_script.c_str(),
                                                    nullptr);
  if (FAILED(script_hr)) {
    FailWebViewInit("init_script", script_hr);
    return;
  }

  SubclassWebViewDescendants();
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    subclass_poll_ticks_ = 0;
    ::SetTimer(hwnd, kSubclassTimerId, 150, nullptr);
#ifndef PERIODIQ_TEST_ISOLATION
    if (!hidden_to_tray_) {
      ::SetForegroundWindow(hwnd);
    }
#endif
  }

  const HRESULT nav_hr = webview_->Navigate(kAppEntryUrl);
  if (FAILED(nav_hr)) {
    FailWebViewInit("navigate", nav_hr);
  }
}

void WebView2Window::UpdateWebViewBounds() {
  HWND hwnd = GetHandle();
  if (!webview_controller_ || hwnd == nullptr) return;
  RECT bounds{};
  ::GetClientRect(hwnd, &bounds);
  webview_controller_->put_Bounds(bounds);
}

void WebView2Window::SubclassWebViewDescendants() {
  HWND root = GetHandle();
  if (root == nullptr) return;
  ::EnumChildWindows(root, EnumSubclassChildProc,
                     reinterpret_cast<LPARAM>(this));
}

// static
BOOL CALLBACK WebView2Window::EnumSubclassChildProc(HWND hwnd,
                                                    LPARAM lparam) noexcept {
  auto* self = reinterpret_cast<WebView2Window*>(lparam);
  if (self == nullptr) return FALSE;
  if (std::find(self->subclassed_children_.begin(),
                self->subclassed_children_.end(),
                hwnd) == self->subclassed_children_.end()) {
    if (::SetWindowSubclass(hwnd, DescendantSubclassProc, kDescendantSubclassId,
                            reinterpret_cast<DWORD_PTR>(self))) {
      self->subclassed_children_.push_back(hwnd);
    }
  }
  return TRUE;
}

// static
LRESULT CALLBACK WebView2Window::DescendantSubclassProc(
    HWND hwnd,
    UINT message,
    WPARAM wparam,
    LPARAM lparam,
    UINT_PTR subclass_id,
    DWORD_PTR ref_data) noexcept {
  auto* self = reinterpret_cast<WebView2Window*>(ref_data);
  if (message == WM_NCHITTEST && self != nullptr &&
      self->GetHandle() != nullptr) {
    if (ComputeRootBorderHitTest(self->GetHandle(), lparam) != HTCLIENT) {
      return HTTRANSPARENT;
    }
  } else if (message == WM_NCDESTROY) {
    ::RemoveWindowSubclass(hwnd, DescendantSubclassProc, subclass_id);
    if (self != nullptr) {
      auto& children = self->subclassed_children_;
      children.erase(std::remove(children.begin(), children.end(), hwnd),
                     children.end());
    }
  }
  return ::DefSubclassProc(hwnd, message, wparam, lparam);
}

void WebView2Window::HandleWebMessage(const std::wstring& source_uri,
                                      const std::wstring& message_w) {
  if (!piq_win::IsAllowedAppUri(source_uri)) {
    return;
  }

  // Enforce 32 MiB UTF-8 byte cap BEFORE allocating UTF-8 string (WIN-014).
  size_t utf8_len = 0;
  if (!piq_win::MeasureUtf8LengthCapped(
          message_w, piq_win::kMaxBridgeMessageUtf8Bytes, &utf8_len)) {
    return;
  }

  std::string raw_json = piq_win::WideToUtf8Strict(message_w);
  piq_win::StringZeroGuard raw_guard(&raw_json);
  if (raw_json.empty()) {
    return;
  }

  std::map<std::string, piq_win::JsonTopLevelField> fields;
  piq_win_runner::JsonFieldMapZeroGuard<decltype(fields)> fields_guard(&fields);
  if (!piq_win::ParseTopLevelJsonObject(raw_json, &fields,
                                        piq_win::kMaxBridgeMessageUtf8Bytes)) {
    return;
  }

  std::string req_id;
  const auto id_it = fields.find("id");
  if (id_it != fields.end() && id_it->second.is_string) {
    req_id = id_it->second.string_value;
  }

  std::string token;
  const auto tok_it = fields.find("bridgeToken");
  if (tok_it != fields.end() && tok_it->second.is_string) {
    token = tok_it->second.string_value;
  }
  piq_win::StringZeroGuard tok_guard(&token);

  if (!piq_win::ConstantTimeEquals(token, bridge_token_)) {
    if (!req_id.empty()) {
      ExecutePiqCallback(
          L"__onNativeResponse",
          piq_win::MakeSyntheticBridgeErrorJson(req_id, "UNAUTHORIZED",
                                                "Invalid bridge token."));
    }
    return;
  }

  if (!bridge_ready_) {
    if (pending_web_messages_.size() < kMaxPendingWebMessages) {
      pending_web_messages_.push_back(std::move(raw_json));
    } else if (!req_id.empty()) {
      ExecutePiqCallback(
          L"__onNativeResponse",
          piq_win::MakeSyntheticBridgeErrorJson(
              req_id, "BRIDGE_UNAVAILABLE", "Bridge startup queue overflow."));
    }
    return;
  }

  DispatchJsonToDart(raw_json, nav_epoch_);
}

void WebView2Window::DispatchJsonToDart(const std::string& raw_json,
                                        uint64_t captured_epoch) {
  if (!bridge_channel_) return;

  std::string req_id;
  bool id_is_str = false;
  if (!piq_win::FindUniqueTopLevelJsonField(raw_json, "id", nullptr, &req_id,
                                            &id_is_str, nullptr) ||
      !id_is_str) {
    req_id.clear();
  }

  std::shared_ptr<bool> alive = alive_;
  bridge_channel_->InvokeMethod(
      "dispatchJson", std::make_unique<flutter::EncodableValue>(raw_json),
      std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
          [this, alive, captured_epoch](
              const flutter::EncodableValue* success_val) {
            // Drop stale replies from prior navigations (SEAM3-004).
            if (!*alive || captured_epoch != nav_epoch_ ||
                success_val == nullptr) {
              return;
            }
            if (const auto* response_json =
                    std::get_if<std::string>(success_val)) {
              ExecutePiqCallback(L"__onNativeResponse", *response_json);
            }
          },
          [this, alive, captured_epoch, req_id](
              const std::string& code,
              const std::string& message,
              const flutter::EncodableValue*) {
            if (!*alive || captured_epoch != nav_epoch_ || req_id.empty()) {
              return;
            }
            ExecutePiqCallback(
                L"__onNativeResponse",
                piq_win::MakeSyntheticBridgeErrorJson(
                    req_id, code.empty() ? "INTERNAL_ERROR" : code,
                    message.empty() ? "Bridge dispatch failed." : message));
          },
          [this, alive, captured_epoch, req_id]() {
            if (!*alive || captured_epoch != nav_epoch_ || req_id.empty()) {
              return;
            }
            ExecutePiqCallback(
                L"__onNativeResponse",
                piq_win::MakeSyntheticBridgeErrorJson(
                    req_id, "BRIDGE_UNAVAILABLE",
                    "Bridge method not implemented."));
          }));
}

void WebView2Window::ExecutePiqCallback(const wchar_t* method_name,
                                        const std::string& payload_json) {
  if (!webview_ || method_name == nullptr) return;
  std::string quoted_payload = piq_win::JsonQuoteString(payload_json);
  piq_win::StringZeroGuard quoted_guard(&quoted_payload);
  std::wstring wide_payload = piq_win::Utf8ToWideStrict(quoted_payload);
  piq_win_runner::WStringZeroGuard wide_guard(&wide_payload);
  std::wstring script =
      std::wstring(
          L"(function(){var p=window.PIQCore||globalThis.PIQCore;if(p&&typeof p.") +
      method_name + L"==='function'){p." + method_name + L"(" + wide_payload +
      L");}})();";
  piq_win_runner::WStringZeroGuard script_guard(&script);
  webview_->ExecuteScript(script.c_str(), nullptr);
}

void WebView2Window::DispatchSystemThemeEvent(bool is_dark) {
  if (!webview_) return;
  const std::wstring script =
      std::wstring(
          L"document.dispatchEvent(new CustomEvent('piq-system-theme',{detail:{dark:") +
      (is_dark ? L"true" : L"false") + L"}}));";
  webview_->ExecuteScript(script.c_str(), nullptr);
}

void WebView2Window::EmitHostLifecycle(const char* state) {
  if (!bridge_channel_ || state == nullptr) return;
  bridge_channel_->InvokeMethod(
      "hostLifecycle",
      std::make_unique<flutter::EncodableValue>(std::string(state)));
}

void WebView2Window::ClearWebViewBrowsingData(
    std::function<void(HRESULT)> on_complete) {
  if (!webview_) {
    if (on_complete) on_complete(S_OK);
    return;
  }
  ComPtr<ICoreWebView2_13> webview13;
  if (FAILED(webview_.As(&webview13)) || !webview13) {
    if (on_complete) on_complete(S_OK);
    return;
  }
  ComPtr<ICoreWebView2Profile> profile;
  if (FAILED(webview13->get_Profile(&profile)) || !profile) {
    if (on_complete) on_complete(S_OK);
    return;
  }
  ComPtr<ICoreWebView2Profile2> profile2;
  if (FAILED(profile.As(&profile2)) || !profile2) {
    if (on_complete) on_complete(S_OK);
    return;
  }

  if (!on_complete) {
    // Best-effort clear; tolerates E_INVALIDARG in InPrivate mode (ERR-11).
    (void)profile2->ClearBrowsingDataAll(nullptr);
    return;
  }

  std::shared_ptr<bool> alive = alive_;
  const HRESULT hr = profile2->ClearBrowsingDataAll(
      Callback<ICoreWebView2ClearBrowsingDataCompletedHandler>(
          [alive, on_complete](HRESULT error_code) -> HRESULT {
            if (*alive) {
              // Tolerate E_INVALIDARG returned by InPrivate profiles (ERR-11).
              const HRESULT normalized =
                  (error_code == E_INVALIDARG) ? S_OK : error_code;
              on_complete(normalized);
            }
            return S_OK;
          })
          .Get());
  if (FAILED(hr)) {
    // Synchronous E_INVALIDARG (InPrivate) or unsupported runtime: continue.
    on_complete(hr == E_INVALIDARG ? S_OK : hr);
  }
}

void WebView2Window::HandleBridgeMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();

  if (method == "bridgeReady") {
    bridge_ready_ = true;
    result->Success();
    const uint64_t epoch = nav_epoch_;
    while (!pending_web_messages_.empty()) {
      std::string next = std::move(pending_web_messages_.front());
      pending_web_messages_.pop_front();
      piq_win::StringZeroGuard next_guard(&next);
      DispatchJsonToDart(next, epoch);
    }
#ifdef PERIODIQ_TEST_ISOLATION
    MaybeRunSmokeChecks();
#endif
    return;
  }

  if (method == "onEvent") {
    const auto* event_json =
        call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
    if (event_json == nullptr) {
      result->Error("invalid_args", "Expected JSON string event payload.");
      return;
    }

    bool is_vault_locked = false;
    bool is_wipe_lock = false;
    std::string event_name;
    bool ev_is_str = false;
    if (piq_win::FindUniqueTopLevelJsonField(*event_json, "event", nullptr,
                                             &event_name, &ev_is_str,
                                             nullptr) &&
        ev_is_str && event_name == "vault:locked") {
      is_vault_locked = true;
      modal_guard_->BumpLockEpoch();
      std::string payload_slice;
      if (piq_win::FindUniqueTopLevelJsonField(
              *event_json, "payload", &payload_slice, nullptr, nullptr,
              nullptr)) {
        std::string reason;
        bool reason_is_str = false;
        if (piq_win::FindUniqueTopLevelJsonField(payload_slice, "reason",
                                                 nullptr, &reason,
                                                 &reason_is_str, nullptr) &&
            reason_is_str && reason == "wipe") {
          is_wipe_lock = true;
        }
      }
    }

    ExecutePiqCallback(L"__onNativeEvent", *event_json);

    if (is_wipe_lock) {
      // Await volatile browsing-data wipe completion before answering Dart
      // (WIN-001; tolerates InPrivate E_INVALIDARG per ERR-11).
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>
          shared_result(std::move(result));
      std::shared_ptr<bool> alive = alive_;
      ClearWebViewBrowsingData([shared_result, alive](HRESULT) {
        if (*alive) {
          shared_result->Success();
        }
      });
      return;
    }
    if (is_vault_locked) {
      ClearWebViewBrowsingData(nullptr);
    }
    result->Success();
    return;
  }

  if (method == "setTiltEnabled") {
    result->Success();
    return;
  }

  result->NotImplemented();
}

void WebView2Window::HandleWindowMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    result->Error("no_window", "Native window handle is not available.");
    return;
  }

  if (method == "startDragging") {
    result->Success();
    if ((::GetKeyState(VK_LBUTTON) & 0x8000) != 0) {
      ::ReleaseCapture();
      ::SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
    }
    return;
  }
  if (method == "minimize") {
    ::ShowWindow(hwnd, SW_MINIMIZE);
    result->Success();
    return;
  }
  if (method == "toggleMaximize") {
    ::ShowWindow(hwnd, ::IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
    result->Success();
    return;
  }
  if (method == "isMaximized") {
    result->Success(flutter::EncodableValue(::IsZoomed(hwnd) != FALSE));
    return;
  }
  if (method == "close") {
    ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
    result->Success();
    return;
  }
  if (method == "setDarkAppearance") {
    if (const auto* is_dark =
            call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr) {
      current_dark_ = *is_dark;
      SetDarkAppearance(current_dark_);
      ApplyWebViewBackgroundColor();
      result->Success();
    } else {
      result->Error("invalid_args", "Expected boolean dark appearance flag.");
    }
    return;
  }
  if (method == "setBackInterceptEnabled") {
    result->Success();
    return;
  }
  if (method == "setCloseAction") {
    if (const auto* action = call.arguments()
                                 ? std::get_if<std::string>(call.arguments())
                                 : nullptr) {
      // Never hide to tray if tray is not currently initialized (WIN-005).
      minimize_to_tray_on_close_ = (*action == "tray" && IsTrayAvailable());
      result->Success();
    } else {
      result->Error("invalid_args", "Expected close action string.");
    }
    return;
  }
  if (method == "setTrayLocale") {
    if (const auto* locale = call.arguments()
                                 ? std::get_if<std::string>(call.arguments())
                                 : nullptr) {
      if (tray_manager_) {
        tray_manager_->SetLocale(*locale);
      }
      result->Success();
    } else {
      result->Error("invalid_args", "Expected locale string.");
    }
    return;
  }
  if (method == "showNotification") {
    const auto* args = call.arguments()
                           ? std::get_if<flutter::EncodableMap>(call.arguments())
                           : nullptr;
    if (args == nullptr) {
      result->Error("invalid_args", "Expected notification payload map.");
      return;
    }
    std::string title;
    std::string body;
    auto title_it = args->find(flutter::EncodableValue("title"));
    if (title_it != args->end()) {
      if (const auto* val = std::get_if<std::string>(&title_it->second)) {
        title = *val;
      }
    }
    auto body_it = args->find(flutter::EncodableValue("body"));
    if (body_it != args->end()) {
      if (const auto* val = std::get_if<std::string>(&body_it->second)) {
        body = *val;
      }
    }
    if (tray_manager_) {
      (void)tray_manager_->ShowNotification(title, body);
    }
    result->Success();
    return;
  }
  if (method == "restoreFromTray") {
    RestoreWindowFromTray();
    result->Success();
    return;
  }
  if (method == "exitApp") {
    ForceQuitApp();
    result->Success();
    return;
  }

  result->NotImplemented();
}

void WebView2Window::HideWindowToTray() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || !IsTrayAvailable()) return;
  if (webview_controller_) {
    webview_controller_->put_IsVisible(FALSE);
  }
  ::ShowWindow(hwnd, SW_HIDE);
  if (!hidden_to_tray_) {
    hidden_to_tray_ = true;
    if (window_channel_) {
      window_channel_->InvokeMethod(
          "onTrayHiddenChanged",
          std::make_unique<flutter::EncodableValue>(true));
    }
  }
}

void WebView2Window::RestoreWindowFromTray() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  if (webview_controller_) {
    webview_controller_->put_IsVisible(TRUE);
  }
  ::ShowWindow(hwnd, ::IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  UpdateWebViewBounds();
  SubclassWebViewDescendants();
  ::SetForegroundWindow(hwnd);
  if (hidden_to_tray_) {
    hidden_to_tray_ = false;
    if (window_channel_) {
      window_channel_->InvokeMethod(
          "onTrayHiddenChanged",
          std::make_unique<flutter::EncodableValue>(false));
    }
  }
}

void WebView2Window::ForceQuitApp() {
  force_quit_ = true;
  if (modal_guard_->DeferCloseIfModal()) {
    return;
  }
  if (tray_manager_) {
    tray_manager_->Destroy();
  }
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
  }
}

LRESULT WebView2Window::MessageHandler(HWND hwnd,
                                       UINT const message,
                                       WPARAM const wparam,
                                       LPARAM const lparam) noexcept {
  if (wake_message_ != 0 && message == wake_message_) {
    RestoreWindowFromTray();
    return 0;
  }

  if (message == TrayManager::kTrayCallbackMessage &&
      LOWORD(lparam) == NIN_BALLOONUSERCLICK) {
    RestoreWindowFromTray();
    if (webview_) {
      webview_->ExecuteScript(
          L"window.__piqNavigate&&window.__piqNavigate('calendar');", nullptr);
    }
    return 0;
  }

  if (tray_manager_ &&
      tray_manager_->HandleMessage(
          message, wparam, lparam, [this](TrayAction action) {
            switch (action) {
              case TrayAction::kShow:
                RestoreWindowFromTray();
                break;
              case TrayAction::kLock:
                if (window_channel_) {
                  window_channel_->InvokeMethod(
                      "onTrayLockRequested",
                      std::make_unique<flutter::EncodableValue>());
                }
                break;
              case TrayAction::kExit:
                ForceQuitApp();
                break;
            }
          })) {
    return 0;
  }

  switch (message) {
    case WM_CLOSE:
      if (modal_guard_->DeferCloseIfModal()) {
        return 0;
      }
      if (!force_quit_ && minimize_to_tray_on_close_ && IsTrayAvailable()) {
        HideWindowToTray();
        return 0;
      }
      if (tray_manager_) {
        tray_manager_->Destroy();
      }
      break;

    case WM_QUERYENDSESSION:
      // ERR-17 / WIN-006: never tear down live session in WM_QUERYENDSESSION
      // because OS shutdown can still be cancelled by the user or another app.
      return TRUE;

    case WM_ENDSESSION:
      if (piq_win_runner::ShouldPerformEndSessionShutdown(message, wparam)) {
        force_quit_ = true;
        ::EndMenu();
        ShutdownResources(hwnd);
      }
      return 0;

    case WM_MOVE:
    case WM_MOVING:
      // WIN-003: keep WebView2 popups and CJK IME candidate windows anchored.
      if (webview_controller_) {
        (void)webview_controller_->NotifyParentWindowPositionChanged();
      }
      break;

    case WM_DPICHANGED: {
      const LRESULT res =
          Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      UpdateWebViewBounds();
      if (webview_controller_) {
        (void)webview_controller_->NotifyParentWindowPositionChanged();
      }
      return res;
    }

    case WM_POWERBROADCAST:
      // SEAM1-004: notify headless Dart kernel on system suspend & resume so
      // 300s idle auto-lock is enforced accurately across sleep cycles.
      if (wparam == PBT_APMSUSPEND) {
        modal_guard_->BumpLockEpoch();
        EmitHostLifecycle("paused");
      } else if (wparam == PBT_APMRESUMEAUTOMATIC ||
                 wparam == PBT_APMRESUMESUSPEND) {
        if (window_channel_) {
          window_channel_->InvokeMethod(
              "onSystemResumed", std::make_unique<flutter::EncodableValue>());
        }
        if (is_minimized_) {
          EmitHostLifecycle("paused");
        }
      }
      break;

    case WM_SETTINGCHANGE:
      if (lparam != 0 &&
          _wcsicmp(reinterpret_cast<const wchar_t*>(lparam),
                   L"ImmersiveColorSet") == 0) {
        DispatchSystemThemeEvent(QuerySystemDarkMode());
      }
      break;

    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE && webview_controller_) {
        webview_controller_->MoveFocus(
            COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
      }
      break;

    case WM_SIZE:
      UpdateWebViewBounds();
      if (wparam == SIZE_MINIMIZED) {
        if (!is_minimized_) {
          is_minimized_ = true;
          EmitHostLifecycle("paused");
        }
      } else if (wparam == SIZE_MAXIMIZED || wparam == SIZE_RESTORED) {
        if (is_minimized_) {
          is_minimized_ = false;
          if (!hidden_to_tray_) {
            EmitHostLifecycle("resumed");
          }
        }
        const bool is_maximized = (wparam == SIZE_MAXIMIZED);
        if (is_maximized != last_is_maximized_) {
          last_is_maximized_ = is_maximized;
          if (window_channel_) {
            window_channel_->InvokeMethod(
                "onMaximizedChanged",
                std::make_unique<flutter::EncodableValue>(is_maximized));
          }
        }
      }
      break;

    case WM_TIMER:
      if (wparam == kSubclassTimerId) {
        SubclassWebViewDescendants();
        ++subclass_poll_ticks_;
        if (subclass_poll_ticks_ >= kMaxSubclassPollTicks) {
          ::KillTimer(hwnd, kSubclassTimerId);
        }
        return 0;
      }
#ifdef PERIODIQ_TEST_ISOLATION
      if (wparam == 0x5102) {
        PollSmokeResult();
        return 0;
      }
#endif
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

#ifdef PERIODIQ_TEST_ISOLATION
void WebView2Window::MaybeRunSmokeChecks() {
  if (smoke_done_ || smoke_report_path_.empty() || !bridge_ready_ ||
      !nav_completed_once_ || !webview_) {
    return;
  }
  smoke_done_ = true;
  smoke_poll_ticks_ = 0;
  smoke_poll_in_flight_ = false;

  // Kick off async DOM + end-to-end vault.setup/lock/unlock verification
  // (proves sqlite3mc.dll side-by-side loading under SetDllDirectoryW(L"") +
  // /DEPENDENTLOADFLAG:0xA00, System32 bcrypt.dll PBKDF2, SQLCipher v4,
  // VaultMeta v2, and SchemaV3).
  const wchar_t* start_js =
      L"(async function(){"
      L"var c=document.querySelector('meta[http-equiv=\"Content-Security-Policy\"]');"
      L"var out={"
      L"origin:location.origin,"
      L"tokenUndefined:(typeof window.__piqBridgeToken==='undefined'),"
      L"hasCspMeta:!!c,"
      L"hasPiqCore:!!window.PIQCore,"
      L"vaultSetupOk:false,"
      L"vaultLockOk:false,"
      L"vaultUnlockOk:false"
      L"};"
      L"try{"
      L"if(window.PIQCore&&typeof window.PIQCore.invoke==='function'){"
      L"await window.PIQCore.invoke('vault.bootstrap',{});"
      L"var s=await window.PIQCore.invoke('vault.setup',{nickname:'Luna',passphrase:'Luna#Smoke2026!'});"
      L"out.vaultSetupOk=!!(s&&s.ok&&s.result&&s.result.vaultState==='unlocked');"
      L"if(!out.vaultSetupOk&&s&&s.error){out.setupError=s.error.code||String(s.error.message||'');}"
      L"if(out.vaultSetupOk){"
      L"var l=await window.PIQCore.invoke('vault.lock',{});"
      L"out.vaultLockOk=!!(l&&l.ok&&l.result&&l.result.locked===true);"
      L"var u=await window.PIQCore.invoke('vault.unlock',{passphrase:'Luna#Smoke2026!'});"
      L"out.vaultUnlockOk=!!(u&&u.ok&&u.result&&u.result.vaultState==='unlocked');"
      L"if(!out.vaultUnlockOk&&u&&u.error){out.unlockError=u.error.code||String(u.error.message||'');}"
      L"}"
      L"}"
      L"}catch(e){out.exception=String(e&&e.message?e.message:e);}"
      L"window.__piqSmokeResultJson=JSON.stringify(out);"
      L"})();";

  const HRESULT hr = webview_->ExecuteScript(start_js, nullptr);
  if (FAILED(hr)) {
    FailWebViewInit("smoke_probe_script", hr);
    return;
  }
  ::SetTimer(GetHandle(), 0x5102, 200, nullptr);
}

void WebView2Window::PollSmokeResult() {
  if (!webview_ || smoke_poll_in_flight_) {
    return;
  }
  ++smoke_poll_ticks_;
  if (smoke_poll_ticks_ > 120) {
    ::KillTimer(GetHandle(), 0x5102);
    FailWebViewInit("smoke_probe_timeout", E_FAIL);
    return;
  }
  smoke_poll_in_flight_ = true;
  std::shared_ptr<bool> alive = alive_;
  const HRESULT hr = webview_->ExecuteScript(
      L"window.__piqSmokeResultJson || ''",
      Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
          [this, alive](HRESULT err, LPCWSTR raw_result) -> HRESULT {
            if (!*alive) return S_OK;
            smoke_poll_in_flight_ = false;
            std::string inner_json;
            if (SUCCEEDED(err) && raw_result != nullptr) {
              const std::string quoted = piq_win::WideToUtf8Strict(raw_result);
              size_t pos = 0;
              std::string unquoted;
              if (piq_win::ParseJsonStringStrict(quoted, &pos, &unquoted)) {
                inner_json = unquoted;
              }
            }
            if (inner_json.empty()) {
              return S_OK;
            }
            ::KillTimer(GetHandle(), 0x5102);
            const std::string report =
                "{\"ok\":true"
                ",\"inPrivate\":" +
                std::string(in_private_verified_ ? "true" : "false") +
                ",\"settingsLocked\":" +
                std::string(settings_locked_verified_ ? "true" : "false") +
                ",\"cspHeaderEmitted\":" +
                std::string(csp_header_emitted_ ? "true" : "false") +
                ",\"bridgeReady\":" +
                std::string(bridge_ready_ ? "true" : "false") +
                ",\"blockedExternalCount\":" +
                std::to_string(blocked_external_count_) +
                ",\"dom\":" + inner_json + "}";
            const std::vector<uint8_t> bytes(report.begin(), report.end());
            (void)piq_win::WriteFileAtomic(smoke_report_path_, bytes);
            ForceQuitApp();
            return S_OK;
          })
          .Get());
  if (FAILED(hr)) {
    smoke_poll_in_flight_ = false;
    ::KillTimer(GetHandle(), 0x5102);
    FailWebViewInit("smoke_poll_script", hr);
  }
}
#endif
