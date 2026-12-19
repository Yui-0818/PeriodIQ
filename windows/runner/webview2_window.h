// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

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

#include <deque>
#include <memory>
#include <string>
#include <vector>

#include "native_storage_channels.h"
#include "tray_manager.h"
#include "win32_window.h"

// Native Win32/DWM frameless host running WebView2 for web_frontend/ alongside
// a headless flutter::FlutterEngine hosting BridgeDispatcher and the encrypted
// PeriodIQ kernel.
class WebView2Window : public Win32Window {
 public:
  explicit WebView2Window(const flutter::DartProject& project);
  ~WebView2Window() override;

  WebView2Window(const WebView2Window&) = delete;
  WebView2Window& operator=(const WebView2Window&) = delete;

  flutter::FlutterEngine* engine() const noexcept { return engine_.get(); }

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
  void OnWebViewEnvironmentCreated(HRESULT result,
                                   ICoreWebView2Environment* env);
  void OnWebViewControllerCreated(HRESULT result,
                                  ICoreWebView2Controller* controller);
  void ConfigureWebViewSettings();
  void ApplyWebViewBackgroundColor();
  void UpdateWebViewBounds();
  void SubclassWebViewDescendants();
  void CleanupDescendantSubclasses();
  void ClearWebViewBrowsingData();

  void HandleWindowMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleBridgeMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleWebMessage(const std::wstring& source_uri,
                        const std::wstring& message_w);
  void DispatchJsonToDart(const std::string& raw_json);
  void ExecutePiqCallback(const wchar_t* fn_expression,
                          const std::string& payload_json);
  void DispatchSystemThemeEvent(bool is_dark);

  void HideWindowToTray();
  void RestoreWindowFromTray();
  void ForceQuitApp();

  std::wstring ResolveWebFrontendDir() const;
  std::wstring ResolveWebViewUserDataDir() const;

  static LRESULT CALLBACK DescendantSubclassProc(HWND hwnd,
                                                   UINT message,
                                                   WPARAM wparam,
                                                   LPARAM lparam,
                                                   UINT_PTR subclass_id,
                                                   DWORD_PTR ref_data) noexcept;
  static BOOL CALLBACK EnumSubclassChildProc(HWND hwnd, LPARAM lparam) noexcept;

  flutter::DartProject project_;
  std::shared_ptr<bool> alive_ = std::make_shared<bool>(true);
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
  bool bridge_ready_ = false;
  int subclass_poll_ticks_ = 0;

  UINT wake_message_ = 0;
  bool last_is_maximized_ = false;
  bool minimize_to_tray_on_close_ = false;
  bool force_quit_ = false;
  bool hidden_to_tray_ = false;
};

#endif  // RUNNER_WEBVIEW2_WINDOW_H_
