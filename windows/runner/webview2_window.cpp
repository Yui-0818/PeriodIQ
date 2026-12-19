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
#include <windowsx.h>

#pragma warning(push, 3)
#include <wrl/event.h>
#pragma warning(pop)

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <variant>

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

namespace {

constexpr UINT_PTR kSubclassTimerId = 9101;
constexpr int kMaxSubclassPollTicks = 24;
constexpr UINT_PTR kDescendantSubclassId = 20263;
constexpr size_t kMaxPendingWebMessages = 64;

constexpr wchar_t kAppOriginPrefix[] = L"https://appassets.periodiq.local/";
constexpr wchar_t kAppHost[] = L"appassets.periodiq.local";
constexpr wchar_t kAppEntryUrl[] =
    L"https://appassets.periodiq.local/index.html";
constexpr char kWindowChannelName[] = "io.github.yui0818.periodiq/window";
constexpr char kBridgeChannelName[] = "io.github.yui0818.periodiq/bridge";

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return {};
  const int needed = ::WideCharToMultiByte(
      CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), nullptr, 0,
      nullptr, nullptr);
  if (needed <= 0) return {};
  std::string out(static_cast<size_t>(needed), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                        static_cast<int>(wide.size()), &out[0], needed, nullptr,
                        nullptr);
  return out;
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return {};
  const int needed = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) return {};
  std::wstring out(static_cast<size_t>(needed), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                        &out[0], needed);
  return out;
}

std::string EscapeJsonStringContents(const std::string& raw) {
  std::string out;
  out.reserve(raw.size() + 16);
  for (size_t i = 0; i < raw.size(); ++i) {
    const unsigned char c = static_cast<unsigned char>(raw[i]);
    switch (c) {
      case '"':
        out += "\\\"";
        break;
      case '\\':
        out += "\\\\";
        break;
      case '\b':
        out += "\\b";
        break;
      case '\f':
        out += "\\f";
        break;
      case '\n':
        out += "\\n";
        break;
      case '\r':
        out += "\\r";
        break;
      case '\t':
        out += "\\t";
        break;
      case '<':
        out += "\\u003c";
        break;
      case '>':
        out += "\\u003e";
        break;
      case '&':
        out += "\\u0026";
        break;
      default:
        // Escape UTF-8 U+2028 (E2 80 A8) and U+2029 (E2 80 A9) for JS safety.
        if (c == 0xE2 && i + 2 < raw.size() &&
            static_cast<unsigned char>(raw[i + 1]) == 0x80) {
          const unsigned char b2 = static_cast<unsigned char>(raw[i + 2]);
          if (b2 == 0xA8) {
            out += "\\u2028";
            i += 2;
            break;
          }
          if (b2 == 0xA9) {
            out += "\\u2029";
            i += 2;
            break;
          }
        }
        if (c < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned>(c));
          out += buf;
        } else {
          out += static_cast<char>(c);
        }
        break;
    }
  }
  return out;
}

std::string JsonQuoteString(const std::string& raw) {
  return "\"" + EscapeJsonStringContents(raw) + "\"";
}

bool ConstantTimeEquals(const std::string& a, const std::string& b) noexcept {
  if (a.size() != b.size() || a.empty()) {
    return false;
  }
  volatile unsigned char diff = 0;
  for (size_t i = 0; i < a.size(); ++i) {
    diff |= static_cast<unsigned char>(a[i]) ^
            static_cast<unsigned char>(b[i]);
  }
  return diff == 0;
}

void SkipJsonWhitespace(const std::string& s, size_t* pos) noexcept {
  while (*pos < s.size()) {
    const char c = s[*pos];
    if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
      ++(*pos);
    } else {
      break;
    }
  }
}

bool ParseJsonString(const std::string& s, size_t* pos, std::string* out) {
  if (*pos >= s.size() || s[*pos] != '"') {
    return false;
  }
  ++(*pos);
  std::string result;
  while (*pos < s.size()) {
    const char c = s[(*pos)++];
    if (c == '"') {
      if (out != nullptr) {
        *out = result;
      }
      return true;
    }
    if (c == '\\') {
      if (*pos >= s.size()) {
        return false;
      }
      const char esc = s[(*pos)++];
      switch (esc) {
        case '"':
          result.push_back('"');
          break;
        case '\\':
          result.push_back('\\');
          break;
        case '/':
          result.push_back('/');
          break;
        case 'b':
          result.push_back('\b');
          break;
        case 'f':
          result.push_back('\f');
          break;
        case 'n':
          result.push_back('\n');
          break;
        case 'r':
          result.push_back('\r');
          break;
        case 't':
          result.push_back('\t');
          break;
        case 'u': {
          if (*pos + 4 > s.size()) {
            return false;
          }
          unsigned int code = 0;
          for (int k = 0; k < 4; ++k) {
            const char h = s[*pos + static_cast<size_t>(k)];
            code <<= 4;
            if (h >= '0' && h <= '9') {
              code |= static_cast<unsigned int>(h - '0');
            } else if (h >= 'a' && h <= 'f') {
              code |= static_cast<unsigned int>(h - 'a' + 10);
            } else if (h >= 'A' && h <= 'F') {
              code |= static_cast<unsigned int>(h - 'A' + 10);
            } else {
              return false;
            }
          }
          *pos += 4;
          if (code <= 0x7F) {
            result.push_back(static_cast<char>(code));
          } else if (code <= 0x7FF) {
            result.push_back(static_cast<char>(0xC0 | ((code >> 6) & 0x1F)));
            result.push_back(static_cast<char>(0x80 | (code & 0x3F)));
          } else {
            result.push_back(static_cast<char>(0xE0 | ((code >> 12) & 0x0F)));
            result.push_back(static_cast<char>(0x80 | ((code >> 6) & 0x3F)));
            result.push_back(static_cast<char>(0x80 | (code & 0x3F)));
          }
          break;
        }
        default:
          result.push_back(esc);
          break;
      }
    } else {
      result.push_back(c);
    }
  }
  return false;
}

bool SkipJsonValue(const std::string& s, size_t* pos) {
  SkipJsonWhitespace(s, pos);
  if (*pos >= s.size()) return false;
  const char c = s[*pos];
  if (c == '"') {
    return ParseJsonString(s, pos, nullptr);
  }
  if (c == '{' || c == '[') {
    const char open_ch = c;
    const char close_ch = (c == '{') ? '}' : ']';
    int depth = 0;
    while (*pos < s.size()) {
      const char cur = s[*pos];
      if (cur == '"') {
        if (!ParseJsonString(s, pos, nullptr)) return false;
        continue;
      }
      if (cur == open_ch) {
        ++depth;
      } else if (cur == close_ch) {
        --depth;
        if (depth == 0) {
          ++(*pos);
          return true;
        }
      }
      ++(*pos);
    }
    return false;
  }
  while (*pos < s.size()) {
    const char cur = s[*pos];
    if (cur == ',' || cur == '}' || cur == ']' || cur == ' ' || cur == '\t' ||
        cur == '\r' || cur == '\n') {
      return true;
    }
    ++(*pos);
  }
  return true;
}

// Finds a top-level field inside a JSON object string and returns its raw slice
// (including quotes for strings) or unescaped string if |out_string| is set.
bool FindTopLevelJsonField(const std::string& json,
                           const std::string& target_key,
                           std::string* out_raw_slice,
                           std::string* out_string_val,
                           bool* out_is_string,
                           bool* out_is_null) {
  size_t pos = 0;
  SkipJsonWhitespace(json, &pos);
  if (pos >= json.size() || json[pos] != '{') {
    return false;
  }
  ++pos;
  while (pos < json.size()) {
    SkipJsonWhitespace(json, &pos);
    if (pos >= json.size()) return false;
    if (json[pos] == '}') return false;
    if (json[pos] == ',') {
      ++pos;
      continue;
    }
    std::string key;
    if (!ParseJsonString(json, &pos, &key)) return false;
    SkipJsonWhitespace(json, &pos);
    if (pos >= json.size() || json[pos] != ':') return false;
    ++pos;
    SkipJsonWhitespace(json, &pos);
    if (pos >= json.size()) return false;

    const size_t val_start = pos;
    if (key == target_key) {
      if (out_is_null) *out_is_null = false;
      if (out_is_string) *out_is_string = false;
      if (json[pos] == '"') {
        std::string parsed;
        if (!ParseJsonString(json, &pos, &parsed)) return false;
        if (out_is_string) *out_is_string = true;
        if (out_string_val) *out_string_val = parsed;
        if (out_raw_slice) {
          *out_raw_slice = json.substr(val_start, pos - val_start);
        }
        return true;
      }
      if (!SkipJsonValue(json, &pos)) return false;
      const std::string slice = json.substr(val_start, pos - val_start);
      if (out_raw_slice) *out_raw_slice = slice;
      if (out_is_null && slice == "null") *out_is_null = true;
      return true;
    }
    if (!SkipJsonValue(json, &pos)) return false;
  }
  return false;
}

bool IsValidThemeId(const std::string& s) noexcept {
  if (s.empty() || s.size() > 32) {
    return false;
  }
  for (unsigned char c : s) {
    const bool ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
                    c == '_' || c == '-';
    if (!ok) return false;
  }
  return true;
}

bool IsAllowedLocale(const std::string& s) noexcept {
  return s == "zh-CN" || s == "en" || s == "es";
}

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

std::string MakeSyntheticBridgeErrorJson(const std::string& req_id,
                                         const std::string& code,
                                         const std::string& message) {
  return "{\"id\":" + JsonQuoteString(req_id) +
         ",\"ok\":false,\"error\":{\"code\":" + JsonQuoteString(code) +
         ",\"message\":" + JsonQuoteString(message) + "}}";
}

}  // namespace

WebView2Window::WebView2Window(const flutter::DartProject& project)
    : project_(project) {}

WebView2Window::~WebView2Window() {
  *alive_ = false;
  CleanupDescendantSubclasses();
}

bool WebView2Window::GenerateBridgeToken() {
  BYTE rnd[16]{};
  const NTSTATUS status = ::BCryptGenRandom(
      nullptr, rnd, static_cast<ULONG>(sizeof(rnd)),
      BCRYPT_USE_SYSTEM_PREFERRED_RNG);
  if (status < 0) {
    return false;
  }
  char hex[33]{};
  for (int i = 0; i < 16; ++i) {
    std::snprintf(hex + i * 2, 3, "%02x", static_cast<unsigned>(rnd[i]));
  }
  ::SecureZeroMemory(rnd, sizeof(rnd));
  bridge_token_ = hex;
  return true;
}

WebView2Window::BootUiPrefs WebView2Window::LoadBootUiPrefs() const {
  BootUiPrefs prefs;
  prefs.system_dark = QuerySystemDarkMode();

  std::wstring local_app_data;
  if (GetLocalAppDataDir(&local_app_data)) {
    const std::wstring prefs_path =
        local_app_data + L"\\PeriodIQ-v4\\data\\ui_prefs.json";
    HANDLE file = ::CreateFileW(prefs_path.c_str(), GENERIC_READ,
                                FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                                FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file != INVALID_HANDLE_VALUE) {
      LARGE_INTEGER size_li{};
      if (::GetFileSizeEx(file, &size_li) && size_li.QuadPart > 0 &&
          size_li.QuadPart <= 65536) {
        std::string raw(static_cast<size_t>(size_li.QuadPart), '\0');
        DWORD read_bytes = 0;
        if (::ReadFile(file, &raw[0], static_cast<DWORD>(raw.size()),
                       &read_bytes, nullptr) &&
            read_bytes > 0) {
          raw.resize(read_bytes);
          std::string schema_slice;
          if (FindTopLevelJsonField(raw, "schemaVersion", &schema_slice,
                                    nullptr, nullptr, nullptr) &&
              schema_slice == "1") {
            std::string theme_val;
            bool theme_is_str = false;
            if (FindTopLevelJsonField(raw, "themeId", nullptr, &theme_val,
                                      &theme_is_str, nullptr) &&
                theme_is_str && IsValidThemeId(theme_val)) {
              prefs.theme_id = theme_val;
            } else if (FindTopLevelJsonField(raw, "themeMode", nullptr,
                                             &theme_val, &theme_is_str,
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
            if (FindTopLevelJsonField(raw, "locale", nullptr, &loc_val,
                                      &loc_is_str, &loc_is_null) &&
                loc_is_str && !loc_is_null && IsAllowedLocale(loc_val)) {
              prefs.locale = loc_val;
              prefs.has_locale = true;
            }
          }
        }
      }
      ::CloseHandle(file);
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

bool WebView2Window::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // Win32Window::Create() invokes Destroy() -> OnDestroy() before creating the
  // window, which sets the initial *alive_ flag to false. Issue a fresh
  // lifecycle token for this window instance so async WebView2/Flutter callbacks
  // remain active until this window is actually destroyed.
  alive_ = std::make_shared<bool>(true);
  bridge_ready_ = false;
  pending_web_messages_.clear();

  if (!GenerateBridgeToken()) {
    return false;
  }

  HWND hwnd = GetHandle();
  boot_prefs_ = LoadBootUiPrefs();
  current_dark_ = boot_prefs_.initial_dark;
  SetDarkAppearance(current_dark_);

  last_is_maximized_ = (::IsZoomed(hwnd) != FALSE);

  // Start headless FlutterEngine running default main() entrypoint.
  engine_ = std::make_unique<flutter::FlutterEngine>(project_);
  storage_channels_ =
      std::make_unique<NativeStorageChannels>(engine_->messenger(), hwnd);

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
    return false;
  }

  wake_message_ = ::RegisterWindowMessageW(TrayManager::kWakeMessageName);
  tray_manager_ = std::make_unique<TrayManager>();
  tray_manager_->Initialize(hwnd);
  if (boot_prefs_.has_locale) {
    tray_manager_->SetLocale(boot_prefs_.locale);
  }

  InitializeWebView2();
  Show();
  return true;
}

void WebView2Window::OnDestroy() {
  *alive_ = false;
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::KillTimer(hwnd, kSubclassTimerId);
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
  std::wstring exe_path(MAX_PATH, L'\0');
  DWORD len = ::GetModuleFileNameW(nullptr, &exe_path[0], MAX_PATH);
  while (len == exe_path.size() &&
         ::GetLastError() == ERROR_INSUFFICIENT_BUFFER) {
    exe_path.resize(exe_path.size() * 2);
    len = ::GetModuleFileNameW(nullptr, &exe_path[0],
                               static_cast<DWORD>(exe_path.size()));
  }
  exe_path.resize(len);
  const size_t slash = exe_path.find_last_of(L"\\/");
  const std::wstring dir =
      slash == std::wstring::npos ? L"." : exe_path.substr(0, slash);
  return dir + L"\\data\\flutter_assets\\web_frontend";
}

std::wstring WebView2Window::ResolveWebViewUserDataDir() const {
  std::wstring local_app_data;
  if (GetLocalAppDataDir(&local_app_data)) {
    return local_app_data + L"\\PeriodIQ-v4\\webview2_data";
  }
  return L".\\PeriodIQ-v4\\webview2_data";
}

void WebView2Window::InitializeWebView2() {
  const std::wstring user_data = ResolveWebViewUserDataDir();
  std::shared_ptr<bool> alive = alive_;

  const HRESULT hr = ::CreateCoreWebView2EnvironmentWithOptions(
      nullptr, user_data.c_str(), nullptr,
      Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
          [this, alive](HRESULT result,
                        ICoreWebView2Environment* env) -> HRESULT {
            if (!*alive) return S_OK;
            OnWebViewEnvironmentCreated(result, env);
            return S_OK;
          })
          .Get());
  if (FAILED(hr)) {
    ::PostQuitMessage(EXIT_FAILURE);
  }
}

void WebView2Window::OnWebViewEnvironmentCreated(
    HRESULT result, ICoreWebView2Environment* env) {
  HWND hwnd = GetHandle();
  if (FAILED(result) || env == nullptr || hwnd == nullptr) {
    ::PostQuitMessage(EXIT_FAILURE);
    return;
  }
  webview_env_ = env;
  std::shared_ptr<bool> alive = alive_;
  env->CreateCoreWebView2Controller(
      hwnd,
      Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
          [this, alive](HRESULT ctrl_hr,
                        ICoreWebView2Controller* controller) -> HRESULT {
            if (!*alive) return S_OK;
            OnWebViewControllerCreated(ctrl_hr, controller);
            return S_OK;
          })
          .Get());
}

void WebView2Window::ConfigureWebViewSettings() {
  if (!webview_) return;
  ComPtr<ICoreWebView2Settings> settings;
  if (SUCCEEDED(webview_->get_Settings(&settings)) && settings) {
    settings->put_IsScriptEnabled(TRUE);
    settings->put_AreDefaultScriptDialogsEnabled(FALSE);
    settings->put_IsStatusBarEnabled(FALSE);
    settings->put_AreDefaultContextMenusEnabled(FALSE);
    settings->put_AreHostObjectsAllowed(FALSE);
    settings->put_IsZoomControlEnabled(FALSE);
#ifdef NDEBUG
    settings->put_AreDevToolsEnabled(FALSE);
    ComPtr<ICoreWebView2Settings3> settings3;
    if (SUCCEEDED(settings.As(&settings3)) && settings3) {
      settings3->put_AreBrowserAcceleratorKeysEnabled(FALSE);
    }
#endif
  }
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
    ::PostQuitMessage(EXIT_FAILURE);
    return;
  }
  webview_controller_ = controller;
  controller->get_CoreWebView2(&webview_);
  if (!webview_) {
    ::PostQuitMessage(EXIT_FAILURE);
    return;
  }

  UpdateWebViewBounds();
  ApplyWebViewBackgroundColor();
  controller->put_IsVisible(hidden_to_tray_ ? FALSE : TRUE);

  ConfigureWebViewSettings();

  const std::wstring web_dir = ResolveWebFrontendDir();
  ComPtr<ICoreWebView2_3> webview3;
  if (SUCCEEDED(webview_.As(&webview3)) && webview3) {
    webview3->SetVirtualHostNameToFolderMapping(
        kAppHost, web_dir.c_str(),
        COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND_ALLOW);
  }

  std::shared_ptr<bool> alive = alive_;
  EventRegistrationToken tok{};

  webview_->AddWebResourceRequestedFilter(L"*",
                                          COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
  webview_->add_WebResourceRequested(
      Callback<ICoreWebView2WebResourceRequestedEventHandler>(
          [this, alive](
              ICoreWebView2*,
              ICoreWebView2WebResourceRequestedEventArgs* args) -> HRESULT {
            if (!*alive || !webview_env_ || args == nullptr) return S_OK;
            ComPtr<ICoreWebView2WebResourceRequest> req;
            if (FAILED(args->get_Request(&req)) || !req) return S_OK;
            LPWSTR raw_uri = nullptr;
            req->get_Uri(&raw_uri);
            const std::wstring uri = raw_uri ? raw_uri : L"";
            if (raw_uri != nullptr) ::CoTaskMemFree(raw_uri);

            if (uri == L"https://appassets.periodiq.local/favicon.ico") {
              ComPtr<ICoreWebView2WebResourceResponse> resp;
              webview_env_->CreateWebResourceResponse(
                  nullptr, 204, L"No Content", L"Cache-Control: no-store", &resp);
              args->put_Response(resp.Get());
              return S_OK;
            }
            if (uri.rfind(kAppOriginPrefix, 0) != 0) {
              ComPtr<ICoreWebView2WebResourceResponse> resp;
              webview_env_->CreateWebResourceResponse(
                  nullptr, 403, L"Blocked Offline", L"Cache-Control: no-store",
                  &resp);
              args->put_Response(resp.Get());
            }
            return S_OK;
          })
          .Get(),
      &tok);

  webview_->add_NavigationStarting(
      Callback<ICoreWebView2NavigationStartingEventHandler>(
          [](ICoreWebView2*,
             ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
            if (args == nullptr) return S_OK;
            LPWSTR raw_uri = nullptr;
            args->get_Uri(&raw_uri);
            const std::wstring uri = raw_uri ? raw_uri : L"";
            if (raw_uri != nullptr) ::CoTaskMemFree(raw_uri);
            if (uri.rfind(kAppOriginPrefix, 0) != 0) {
              args->put_Cancel(TRUE);
            }
            return S_OK;
          })
          .Get(),
      &tok);

  webview_->add_NewWindowRequested(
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

  webview_->add_NavigationCompleted(
      Callback<ICoreWebView2NavigationCompletedEventHandler>(
          [this, alive](ICoreWebView2*,
                        ICoreWebView2NavigationCompletedEventArgs*) -> HRESULT {
            if (!*alive) return S_OK;
            SubclassWebViewDescendants();
            return S_OK;
          })
          .Get(),
      &tok);

  const std::string locale_json =
      boot_prefs_.has_locale ? JsonQuoteString(boot_prefs_.locale) : "null";
  const std::string boot_prefs_json =
      "{\"themeId\":" + JsonQuoteString(boot_prefs_.theme_id) +
      ",\"locale\":" + locale_json + ",\"systemDark\":" +
      (boot_prefs_.system_dark ? "true" : "false") + "}";

  const std::wstring init_script =
      L"(function(){"
      L"if(document.documentElement){document.documentElement.classList.add('piq-shell');}"
      L"if(document.body){document.body.classList.add('piq-shell');}"
      L"else{window.addEventListener('DOMContentLoaded',function(){if(document.body)document.body.classList.add('piq-shell');});}"
      L"window.__piqBootPrefs=" + Utf8ToWide(boot_prefs_json) + L";"
      L"window.__piqBridgeToken=" +
      Utf8ToWide(JsonQuoteString(bridge_token_)) + L";"
      L"})();";
  webview_->AddScriptToExecuteOnDocumentCreated(init_script.c_str(), nullptr);

  webview_->add_WebMessageReceived(
      Callback<ICoreWebView2WebMessageReceivedEventHandler>(
          [this, alive](
              ICoreWebView2*,
              ICoreWebView2WebMessageReceivedEventArgs* args) -> HRESULT {
            if (!*alive || args == nullptr) return S_OK;
            LPWSTR raw_source = nullptr;
            std::wstring source;
            if (SUCCEEDED(args->get_Source(&raw_source)) && raw_source != nullptr) {
              source = raw_source;
              ::CoTaskMemFree(raw_source);
            }
            LPWSTR raw_msg = nullptr;
            if (SUCCEEDED(args->TryGetWebMessageAsString(&raw_msg)) &&
                raw_msg != nullptr) {
              const std::wstring message_w(raw_msg);
              ::CoTaskMemFree(raw_msg);
              HandleWebMessage(source, message_w);
            }
            return S_OK;
          })
          .Get(),
      &tok);

  SubclassWebViewDescendants();
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    subclass_poll_ticks_ = 0;
    ::SetTimer(hwnd, kSubclassTimerId, 150, nullptr);
    if (!hidden_to_tray_) {
      ::SetForegroundWindow(hwnd);
    }
  }

  webview_->Navigate(kAppEntryUrl);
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
  if (message == WM_NCHITTEST && self != nullptr && self->GetHandle() != nullptr) {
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
  if (source_uri.rfind(kAppOriginPrefix, 0) != 0) {
    return;
  }

  const std::string raw_json = WideToUtf8(message_w);
  std::string req_id;
  bool id_is_str = false;
  if (!FindTopLevelJsonField(raw_json, "id", nullptr, &req_id, &id_is_str,
                             nullptr) ||
      !id_is_str) {
    req_id.clear();
  }

  std::string token;
  bool token_is_str = false;
  if (!FindTopLevelJsonField(raw_json, "bridgeToken", nullptr, &token,
                             &token_is_str, nullptr) ||
      !token_is_str || !ConstantTimeEquals(token, bridge_token_)) {
    if (!req_id.empty()) {
      ExecutePiqCallback(
          L"__onNativeResponse",
          MakeSyntheticBridgeErrorJson(req_id, "UNAUTHORIZED",
                                       "Invalid bridge token."));
    }
    return;
  }

  if (!bridge_ready_) {
    if (pending_web_messages_.size() < kMaxPendingWebMessages) {
      pending_web_messages_.push_back(raw_json);
    } else if (!req_id.empty()) {
      ExecutePiqCallback(
          L"__onNativeResponse",
          MakeSyntheticBridgeErrorJson(req_id, "BRIDGE_UNAVAILABLE",
                                       "Bridge startup queue overflow."));
    }
    return;
  }

  DispatchJsonToDart(raw_json);
}

void WebView2Window::DispatchJsonToDart(const std::string& raw_json) {
  if (!bridge_channel_) return;

  std::string req_id;
  bool id_is_str = false;
  if (!FindTopLevelJsonField(raw_json, "id", nullptr, &req_id, &id_is_str,
                             nullptr) ||
      !id_is_str) {
    req_id.clear();
  }

  std::shared_ptr<bool> alive = alive_;
  bridge_channel_->InvokeMethod(
      "dispatchJson", std::make_unique<flutter::EncodableValue>(raw_json),
      std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
          [this, alive](const flutter::EncodableValue* success_val) {
            if (!*alive || success_val == nullptr) return;
            if (const auto* response_json =
                    std::get_if<std::string>(success_val)) {
              ExecutePiqCallback(L"__onNativeResponse", *response_json);
            }
          },
          [this, alive, req_id](const std::string& code,
                                const std::string& message,
                                const flutter::EncodableValue*) {
            if (!*alive || req_id.empty()) return;
            ExecutePiqCallback(
                L"__onNativeResponse",
                MakeSyntheticBridgeErrorJson(
                    req_id, code.empty() ? "INTERNAL_ERROR" : code,
                    message.empty() ? "Bridge dispatch failed." : message));
          },
          [this, alive, req_id]() {
            if (!*alive || req_id.empty()) return;
            ExecutePiqCallback(
                L"__onNativeResponse",
                MakeSyntheticBridgeErrorJson(req_id, "BRIDGE_UNAVAILABLE",
                                             "Bridge method not implemented."));
          }));
}

void WebView2Window::ExecutePiqCallback(const wchar_t* method_name,
                                        const std::string& payload_json) {
  if (!webview_ || method_name == nullptr) return;
  const std::wstring script =
      std::wstring(
          L"(function(){var p=window.PIQCore||globalThis.PIQCore;if(p&&typeof p.") +
      method_name + L"==='function'){p." + method_name + L"(" +
      Utf8ToWide(JsonQuoteString(payload_json)) + L");}})();";
  webview_->ExecuteScript(script.c_str(), nullptr);
}

void WebView2Window::DispatchSystemThemeEvent(bool is_dark) {
  if (!webview_) return;
  const std::wstring script =
      std::wstring(L"document.dispatchEvent(new CustomEvent('piq-system-theme',{detail:{dark:") +
      (is_dark ? L"true" : L"false") + L"}}));";
  webview_->ExecuteScript(script.c_str(), nullptr);
}

void WebView2Window::ClearWebViewBrowsingData() {
  if (!webview_) return;
  ComPtr<ICoreWebView2_13> webview13;
  if (FAILED(webview_.As(&webview13)) || !webview13) {
    return;
  }
  ComPtr<ICoreWebView2Profile> profile;
  if (FAILED(webview13->get_Profile(&profile)) || !profile) {
    return;
  }
  ComPtr<ICoreWebView2Profile2> profile2;
  if (FAILED(profile.As(&profile2)) || !profile2) {
    return;
  }
  profile2->ClearBrowsingDataAll(nullptr);
}

void WebView2Window::HandleBridgeMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();

  if (method == "bridgeReady") {
    bridge_ready_ = true;
    result->Success();
    while (!pending_web_messages_.empty()) {
      std::string next = std::move(pending_web_messages_.front());
      pending_web_messages_.pop_front();
      DispatchJsonToDart(next);
    }
    return;
  }

  if (method == "onEvent") {
    const auto* event_json =
        call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
    if (event_json == nullptr) {
      result->Error("invalid_args", "Expected JSON string event payload.");
      return;
    }

    std::string event_name;
    bool ev_is_str = false;
    if (FindTopLevelJsonField(*event_json, "event", nullptr, &event_name,
                              &ev_is_str, nullptr) &&
        ev_is_str && event_name == "vault:locked") {
      std::string payload_slice;
      if (FindTopLevelJsonField(*event_json, "payload", &payload_slice, nullptr,
                                nullptr, nullptr)) {
        std::string reason;
        bool reason_is_str = false;
        if (FindTopLevelJsonField(payload_slice, "reason", nullptr, &reason,
                                  &reason_is_str, nullptr) &&
            reason_is_str && reason == "wipe") {
          ClearWebViewBrowsingData();
        }
      }
    }

    ExecutePiqCallback(L"__onNativeEvent", *event_json);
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
    // Bit 15 (< 0) indicates the left mouse button is currently pressed.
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
  if (method == "setCloseAction") {
    if (const auto* action = call.arguments()
                                 ? std::get_if<std::string>(call.arguments())
                                 : nullptr) {
      minimize_to_tray_on_close_ = (*action == "tray");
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
      tray_manager_->ShowNotification(title, body);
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
  if (hwnd == nullptr) return;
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
      if (!force_quit_ && minimize_to_tray_on_close_) {
        HideWindowToTray();
        return 0;
      }
      if (tray_manager_) {
        tray_manager_->Destroy();
      }
      break;

    case WM_QUERYENDSESSION:
      return TRUE;

    case WM_ENDSESSION:
      if (wparam != FALSE) {
        force_quit_ = true;
        if (tray_manager_) {
          tray_manager_->Destroy();
        }
      }
      break;

    case WM_POWERBROADCAST:
      if ((wparam == PBT_APMRESUMEAUTOMATIC ||
           wparam == PBT_APMRESUMESUSPEND) &&
          window_channel_) {
        window_channel_->InvokeMethod(
            "onSystemResumed", std::make_unique<flutter::EncodableValue>());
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
      if (wparam == SIZE_MAXIMIZED || wparam == SIZE_RESTORED) {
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
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
