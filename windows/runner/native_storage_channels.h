// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#ifndef RUNNER_NATIVE_STORAGE_CHANNELS_H_
#define RUNNER_NATIVE_STORAGE_CHANNELS_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

// Hosts native Windows MethodChannels for application storage path resolution,
// Win32 DPAPI-backed secret blob persistence, package version info, and COM
// file open/save dialogs.
class NativeStorageChannels {
 public:
  NativeStorageChannels(flutter::BinaryMessenger* messenger,
                        HWND owner_window = nullptr);
  ~NativeStorageChannels();

  NativeStorageChannels(const NativeStorageChannels&) = delete;
  NativeStorageChannels& operator=(const NativeStorageChannels&) = delete;

 private:
  void HandleStorageCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void HandleSecureStoreCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void HandleAppInfoCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void HandleFileIoCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  HWND owner_window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      storage_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      secure_store_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      app_info_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      file_io_channel_;
};

#endif  // RUNNER_NATIVE_STORAGE_CHANNELS_H_
