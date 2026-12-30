// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include "native_storage_channels.h"

#include <windows.h>

#include <flutter/standard_method_codec.h>
#include <knownfolders.h>
#include <shlobj.h>
#include <shobjidl.h>

#include <algorithm>
#include <cstdint>
#include <string>
#include <variant>
#include <vector>

#include "core/dpapi_raii.h"
#include "core/win_path_security.h"
#include "core/win_utf.h"
#include "utils.h"

namespace {

constexpr wchar_t kV4RootDir[] = L"PeriodIQ-v4";
constexpr wchar_t kV3RootDir[] = L"PeriodIQ";
constexpr wchar_t kDataSubdir[] = L"data";
constexpr wchar_t kSnapshotsSubdir[] = L"snapshots";
constexpr wchar_t kSecureStoreSubdir[] = L".secure_store";
constexpr wchar_t kLegacyDbFile[] = L"app.db";
constexpr int64_t kMaxSecureStoreBlobBytes = 16LL * 1024 * 1024;

#ifdef PERIODIQ_TEST_ISOLATION
constexpr wchar_t kEnvLegacyDbPath[] = L"MENSTRUAL_DB_PATH";

std::wstring ReadTrimmedEnvVar(const wchar_t* name) {
  const DWORD needed = ::GetEnvironmentVariableW(name, nullptr, 0);
  if (needed <= 1) {
    return std::wstring();
  }
  std::wstring value(needed, L'\0');
  const DWORD written = ::GetEnvironmentVariableW(name, value.data(), needed);
  if (written == 0 || written >= needed) {
    return std::wstring();
  }
  value.resize(written);
  const size_t first = value.find_first_not_of(L" \t\r\n");
  if (first == std::wstring::npos) {
    return std::wstring();
  }
  const size_t last = value.find_last_not_of(L" \t\r\n");
  return value.substr(first, last - first + 1);
}
#else
bool GetLocalAppDataDir(std::wstring* out_dir) {
  PWSTR raw_path = nullptr;
  const HRESULT hr = ::SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr,
                                            &raw_path);
  if (FAILED(hr) || raw_path == nullptr) {
    if (raw_path != nullptr) {
      ::CoTaskMemFree(raw_path);
    }
    return false;
  }
  *out_dir = std::wstring(raw_path);
  ::CoTaskMemFree(raw_path);
  return !out_dir->empty();
}
#endif

bool EnsureDirectoryTree(const std::wstring& dir_path) {
  const int rc = ::SHCreateDirectoryExW(nullptr, dir_path.c_str(), nullptr);
  return rc == ERROR_SUCCESS || rc == ERROR_ALREADY_EXISTS ||
         rc == ERROR_FILE_EXISTS;
}

bool CleanupOrphanTempFilesForStem(const std::wstring& store_dir,
                                   const std::wstring& stem) {
  const std::wstring pattern = piq_win::JoinPath(store_dir, stem + L".bin.*.tmp");
  WIN32_FIND_DATAW find_data{};
  HANDLE find_handle = ::FindFirstFileW(pattern.c_str(), &find_data);
  if (find_handle == INVALID_HANDLE_VALUE) {
    return true;
  }
  bool all_ok = true;
  do {
    if ((find_data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
      continue;
    }
    const std::wstring full =
        piq_win::JoinPath(store_dir, find_data.cFileName);
    if ((find_data.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
      all_ok = false;
      continue;
    }
    if (!piq_win::ZeroAndDeleteFile(full, /*treat_missing_as_ok=*/true)) {
      all_ok = false;
    }
  } while (::FindNextFileW(find_handle, &find_data));
  ::FindClose(find_handle);
  return all_ok;
}

const std::string* GetStringArg(const flutter::EncodableMap* args,
                                const char* field) {
  if (args == nullptr) {
    return nullptr;
  }
  const auto it = args->find(flutter::EncodableValue(field));
  if (it == args->end()) {
    return nullptr;
  }
  return std::get_if<std::string>(&it->second);
}

const std::vector<uint8_t>* GetBytesArg(const flutter::EncodableMap* args,
                                        const char* field) {
  if (args == nullptr) {
    return nullptr;
  }
  const auto it = args->find(flutter::EncodableValue(field));
  if (it == args->end()) {
    return nullptr;
  }
  return std::get_if<std::vector<uint8_t>>(&it->second);
}

bool IsWhitespaceOnly(const std::string& s) {
  return std::all_of(s.begin(), s.end(), [](unsigned char ch) {
    return ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n';
  });
}

int64_t GetInt64Arg(const flutter::EncodableMap* args,
                    const char* field,
                    int64_t fallback) {
  if (args == nullptr) {
    return fallback;
  }
  const auto it = args->find(flutter::EncodableValue(field));
  if (it == args->end()) {
    return fallback;
  }
  if (const auto* val32 = std::get_if<int32_t>(&it->second)) {
    return static_cast<int64_t>(*val32);
  }
  if (const auto* val64 = std::get_if<int64_t>(&it->second)) {
    return *val64;
  }
  return fallback;
}

struct ScopedComInit {
  HRESULT hr = E_FAIL;
  bool should_uninit = false;

  ScopedComInit() {
    hr = ::CoInitializeEx(
        nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    should_uninit = (hr == S_OK || hr == S_FALSE);
  }

  ~ScopedComInit() {
    if (should_uninit) {
      ::CoUninitialize();
    }
  }

  bool ok() const {
    return hr == S_OK || hr == S_FALSE || hr == RPC_E_CHANGED_MODE;
  }
};

template <typename T>
struct ScopedComPtr {
  T* ptr = nullptr;

  ~ScopedComPtr() { Reset(); }

  void Reset() {
    if (ptr != nullptr) {
      ptr->Release();
      ptr = nullptr;
    }
  }

  T** Put() {
    Reset();
    return &ptr;
  }

  T* operator->() const { return ptr; }
  explicit operator bool() const { return ptr != nullptr; }
};

flutter::EncodableMap MakeFileIoStatusMap(const char* status) {
  flutter::EncodableMap map;
  map[flutter::EncodableValue("status")] = flutter::EncodableValue(status);
  return map;
}

flutter::EncodableMap MakeFileIoFailureMap(const char* message) {
  flutter::EncodableMap map = MakeFileIoStatusMap("failed");
  map[flutter::EncodableValue("errorMessage")] =
      flutter::EncodableValue(message);
  return map;
}

}  // namespace

NativeStorageChannels::NativeStorageChannels(
    flutter::BinaryMessenger* messenger,
    HWND owner_window,
    std::shared_ptr<piq_win::ModalGuard> modal_guard,
    std::wstring sandbox_root)
    : owner_window_(owner_window),
      modal_guard_(modal_guard ? std::move(modal_guard)
                               : std::make_shared<piq_win::ModalGuard>()),
      sandbox_root_(std::move(sandbox_root)) {
  storage_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "io.github.yui0818.periodiq/storage",
          &flutter::StandardMethodCodec::GetInstance());
  storage_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleStorageCall(call, std::move(result));
      });

  secure_store_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "io.github.yui0818.periodiq/secure_store",
          &flutter::StandardMethodCodec::GetInstance());
  secure_store_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleSecureStoreCall(call, std::move(result));
      });

  app_info_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "io.github.yui0818.periodiq/app_info",
          &flutter::StandardMethodCodec::GetInstance());
  app_info_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleAppInfoCall(call, std::move(result));
      });

  file_io_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "io.github.yui0818.periodiq/file_io",
          &flutter::StandardMethodCodec::GetInstance());
  file_io_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleFileIoCall(call, std::move(result));
      });
}

NativeStorageChannels::~NativeStorageChannels() {
  if (storage_channel_) {
    storage_channel_->SetMethodCallHandler(nullptr);
    storage_channel_.reset();
  }
  if (secure_store_channel_) {
    secure_store_channel_->SetMethodCallHandler(nullptr);
    secure_store_channel_.reset();
  }
  if (app_info_channel_) {
    app_info_channel_->SetMethodCallHandler(nullptr);
    app_info_channel_.reset();
  }
  if (file_io_channel_) {
    file_io_channel_->SetMethodCallHandler(nullptr);
    file_io_channel_.reset();
  }
}

bool NativeStorageChannels::ResolveBaseRoots(
    std::wstring* out_v4_data_dir,
    std::wstring* out_snapshots_dir,
    std::wstring* out_secure_store_dir,
    std::wstring* out_legacy_v3_db) const {
  std::wstring root_dir;
#ifdef PERIODIQ_TEST_ISOLATION
  if (sandbox_root_.empty()) {
    return false;
  }
  root_dir = sandbox_root_;
#else
  if (!GetLocalAppDataDir(&root_dir)) {
    return false;
  }
#endif

  const std::wstring v4_data = piq_win::JoinPath(
      piq_win::JoinPath(root_dir, kV4RootDir), kDataSubdir);
  const std::wstring snapshots = piq_win::JoinPath(v4_data, kSnapshotsSubdir);
  const std::wstring secure_store =
      piq_win::JoinPath(v4_data, kSecureStoreSubdir);
  std::wstring legacy_db = piq_win::JoinPath(
      piq_win::JoinPath(piq_win::JoinPath(root_dir, kV3RootDir), kDataSubdir),
      kLegacyDbFile);

#ifdef PERIODIQ_TEST_ISOLATION
  const std::wstring env_legacy = ReadTrimmedEnvVar(kEnvLegacyDbPath);
  if (!env_legacy.empty()) {
    if (piq_win::IsValidLegacyDbOverridePath(env_legacy, sandbox_root_)) {
      legacy_db = env_legacy;
    } else {
      return false;
    }
  }
#endif

  if (out_v4_data_dir != nullptr) *out_v4_data_dir = v4_data;
  if (out_snapshots_dir != nullptr) *out_snapshots_dir = snapshots;
  if (out_secure_store_dir != nullptr) *out_secure_store_dir = secure_store;
  if (out_legacy_v3_db != nullptr) *out_legacy_v3_db = legacy_db;
  return true;
}

void NativeStorageChannels::HandleStorageCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() != "resolveLocations") {
    result->NotImplemented();
    return;
  }

  std::wstring data_dir;
  std::wstring snapshots_dir;
  std::wstring legacy_v3_db;
  if (!ResolveBaseRoots(&data_dir, &snapshots_dir, nullptr, &legacy_v3_db)) {
    result->Error("storage_resolve_failed",
                  "Unable to resolve application storage locations.");
    return;
  }

  flutter::EncodableMap response;
  response[flutter::EncodableValue("dataDirPath")] =
      flutter::EncodableValue(Utf8FromUtf16(data_dir.c_str()));
  response[flutter::EncodableValue("legacyV3DbPath")] =
      flutter::EncodableValue(Utf8FromUtf16(legacy_v3_db.c_str()));
  response[flutter::EncodableValue("snapshotsDirPath")] =
      flutter::EncodableValue(Utf8FromUtf16(snapshots_dir.c_str()));
  result->Success(flutter::EncodableValue(response));
}

void NativeStorageChannels::HandleSecureStoreCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args = call.arguments()
                         ? std::get_if<flutter::EncodableMap>(call.arguments())
                         : nullptr;

  std::wstring store_dir;
  if (!ResolveBaseRoots(nullptr, nullptr, &store_dir, nullptr)) {
    result->Error("secure_store_path_failed",
                  "Unable to resolve secure store directory.");
    return;
  }

  if (method == "writeBytes") {
    const std::string* key = GetStringArg(args, "key");
    const std::vector<uint8_t>* bytes = GetBytesArg(args, "bytes");
    if (key == nullptr || IsWhitespaceOnly(*key) || bytes == nullptr) {
      result->Error("invalid_args", "Expected non-empty 'key' and 'bytes'.");
      return;
    }
    if (!EnsureDirectoryTree(store_dir) ||
        piq_win::IsReparsePointPath(store_dir)) {
      result->Error("secure_store_write_failed",
                    "Unable to prepare secure store directory.");
      return;
    }
    std::vector<uint8_t> protected_blob;
    piq_win::ByteVectorZeroGuard protected_guard(&protected_blob);
    if (!piq_win::DpapiProtectWithEntropy(*bytes, *key, &protected_blob)) {
      result->Error("secure_store_write_failed", "DPAPI encryption failed.");
      return;
    }
    const std::wstring target_path =
        piq_win::JoinPath(store_dir,
                          piq_win::SanitizeKeyToWideStem(*key) + L".bin");
    if (!piq_win::WriteFileAtomic(target_path, protected_blob)) {
      result->Error("secure_store_write_failed",
                    "Failed to persist encrypted blob.");
      return;
    }
    result->Success();
    return;
  }

  if (method == "readBytes") {
    const std::string* key = GetStringArg(args, "key");
    if (key == nullptr || IsWhitespaceOnly(*key)) {
      result->Error("invalid_args", "Expected non-empty 'key'.");
      return;
    }
    const std::wstring target_path =
        piq_win::JoinPath(store_dir,
                          piq_win::SanitizeKeyToWideStem(*key) + L".bin");
    std::vector<uint8_t> protected_blob;
    piq_win::ByteVectorZeroGuard protected_guard(&protected_blob);
    int64_t actual_size = 0;
    const piq_win::StreamReadStatus read_status = piq_win::StreamReadFileCapped(
        target_path, kMaxSecureStoreBlobBytes, &protected_blob, &actual_size);
    if (read_status == piq_win::StreamReadStatus::kNotFound) {
      result->Success();
      return;
    }
    if (read_status != piq_win::StreamReadStatus::kOk) {
      result->Error("secure_store_read_failed",
                    "Failed to read encrypted blob.");
      return;
    }

    std::vector<uint8_t> plaintext;
    piq_win::ByteVectorZeroGuard plaintext_guard(&plaintext);
    bool used_legacy_entropy = false;
    if (!piq_win::DpapiUnprotectWithFallback(
            protected_blob, *key, &plaintext, &used_legacy_entropy)) {
      result->Error("secure_store_read_failed", "DPAPI decryption failed.");
      return;
    }

    // Transparently re-seal v4.1.0 legacy nullptr-entropy blobs in-place
    // (SEAM1-003 / ERR-11). Never fail a valid legacy read if re-seal fails.
    if (used_legacy_entropy) {
      std::vector<uint8_t> resealed;
      piq_win::ByteVectorZeroGuard resealed_guard(&resealed);
      if (piq_win::DpapiProtectWithEntropy(plaintext, *key, &resealed)) {
        (void)piq_win::WriteFileAtomic(target_path, resealed);
      }
    }

    result->Success(flutter::EncodableValue(plaintext));
    return;
  }

  if (method == "delete") {
    const std::string* key = GetStringArg(args, "key");
    if (key == nullptr || IsWhitespaceOnly(*key)) {
      result->Error("invalid_args", "Expected non-empty 'key'.");
      return;
    }
    const std::wstring stem = piq_win::SanitizeKeyToWideStem(*key);
    const std::wstring target_path =
        piq_win::JoinPath(store_dir, stem + L".bin");
    const bool ok_legacy_tmp =
        piq_win::ZeroAndDeleteFile(target_path + L".tmp",
                                   /*treat_missing_as_ok=*/true);
    const bool ok_rand_tmp = CleanupOrphanTempFilesForStem(store_dir, stem);
    const bool ok_target =
        piq_win::ZeroAndDeleteFile(target_path, /*treat_missing_as_ok=*/true);
    if (!ok_legacy_tmp || !ok_rand_tmp || !ok_target) {
      result->Error("secure_store_delete_failed",
                    "Failed to securely erase secret blob.");
      return;
    }
    result->Success();
    return;
  }

  if (method == "deleteAll") {
    const DWORD dir_attrs =
        ::GetFileAttributesW(piq_win::ToLongPathIfNeeded(store_dir).c_str());
    if (dir_attrs == INVALID_FILE_ATTRIBUTES) {
      const DWORD err = ::GetLastError();
      if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
        result->Success();
        return;
      }
      result->Error("secure_store_delete_failed",
                    "Unable to inspect secure store directory.");
      return;
    }
    if ((dir_attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0 ||
        (dir_attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) {
      result->Error("secure_store_delete_failed",
                    "Refusing to traverse non-directory or reparse point.");
      return;
    }

    const std::wstring pattern = piq_win::JoinPath(store_dir, L"*");
    WIN32_FIND_DATAW find_data{};
    HANDLE find_handle = ::FindFirstFileW(pattern.c_str(), &find_data);
    bool all_ok = true;
    if (find_handle != INVALID_HANDLE_VALUE) {
      do {
        if (wcscmp(find_data.cFileName, L".") == 0 ||
            wcscmp(find_data.cFileName, L"..") == 0) {
          continue;
        }
        if ((find_data.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
          // Never follow symlinks or junctions during wipe (WIN-004).
          all_ok = false;
          continue;
        }
        if ((find_data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
          continue;
        }
        const std::wstring file_path =
            piq_win::JoinPath(store_dir, find_data.cFileName);
        if (!piq_win::ZeroAndDeleteFile(file_path,
                                        /*treat_missing_as_ok=*/false)) {
          all_ok = false;
        }
      } while (::FindNextFileW(find_handle, &find_data));
      ::FindClose(find_handle);
    } else if (::GetLastError() != ERROR_FILE_NOT_FOUND) {
      all_ok = false;
    }

    if (!all_ok) {
      result->Error("secure_store_delete_failed",
                    "Failed to securely erase one or more secret blobs.");
      return;
    }
    result->Success();
    return;
  }

  result->NotImplemented();
}

void NativeStorageChannels::HandleAppInfoCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() != "getVersionName") {
    result->NotImplemented();
    return;
  }
#ifdef FLUTTER_VERSION
  result->Success(flutter::EncodableValue(std::string(FLUTTER_VERSION)));
#else
  result->Success();
#endif
}

void NativeStorageChannels::HandleFileIoCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args = call.arguments()
                         ? std::get_if<flutter::EncodableMap>(call.arguments())
                         : nullptr;
  std::shared_ptr<piq_win::ModalGuard> guard = modal_guard_;
  HWND owner = owner_window_;

  if (method == "pickBackupFile") {
    const std::string* format_ptr = GetStringArg(args, "format");
    const bool is_csv = (format_ptr != nullptr && *format_ptr == "csv");
    const int64_t requested_max =
        GetInt64Arg(args, "maxBytes", piq_win::kMaxBackupImportBytes);
    // Enforce native 8 MiB ceiling regardless of caller input (WIN-009).
    const int64_t max_bytes =
        (std::max<int64_t>)(0,
                            (std::min<int64_t>)(requested_max,
                                                piq_win::kMaxBackupImportBytes));

    ScopedComInit com;
    if (!com.ok()) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("COM initialization failed.")));
      return;
    }

    ScopedComPtr<IFileOpenDialog> dialog;
    HRESULT hr = ::CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                    CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(dialog.Put()));
    if (FAILED(hr) || !dialog) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Unable to open file dialog.")));
      return;
    }

    DWORD options = 0;
    if (SUCCEEDED(dialog->GetOptions(&options))) {
      // Do not record backup paths in Windows Recent Items / Jump Lists (WIN-010).
      dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST |
                         FOS_PATHMUSTEXIST | FOS_DONTADDTORECENT);
    }

    const COMDLG_FILTERSPEC filters[] = {
        {is_csv ? L"CSV (*.csv)" : L"JSON (*.json)",
         is_csv ? L"*.csv" : L"*.json"},
        {L"All files (*.*)", L"*.*"},
    };
    dialog->SetFileTypes(2, filters);
    dialog->SetFileTypeIndex(1);

    {
      piq_win::ModalScope modal_scope(guard.get());
      hr = dialog->Show(owner);
    }
    if (guard->ConsumeDeferredClose() && ::IsWindow(owner)) {
      ::PostMessageW(owner, WM_CLOSE, 0, 0);
    }
    if (!guard->is_alive()) {
      return;
    }
    if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
      result->Success(
          flutter::EncodableValue(MakeFileIoStatusMap("cancelled")));
      return;
    }
    if (FAILED(hr)) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("File open dialog failed.")));
      return;
    }

    ScopedComPtr<IShellItem> item;
    hr = dialog->GetResult(item.Put());
    if (FAILED(hr) || !item) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Unable to read selected file.")));
      return;
    }

    PWSTR raw_path = nullptr;
    hr = item->GetDisplayName(SIGDN_FILESYSPATH, &raw_path);
    if (FAILED(hr) || raw_path == nullptr) {
      if (raw_path != nullptr) {
        ::CoTaskMemFree(raw_path);
      }
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Unable to resolve selected file path.")));
      return;
    }
    const std::wstring full_path(raw_path);
    ::CoTaskMemFree(raw_path);

    std::vector<uint8_t> bytes;
    piq_win::ByteVectorZeroGuard bytes_guard(&bytes);
    int64_t actual_size = 0;
    const piq_win::StreamReadStatus status =
        piq_win::StreamReadFileCapped(full_path, max_bytes, &bytes,
                                      &actual_size);
    if (status == piq_win::StreamReadStatus::kTooLarge) {
      flutter::EncodableMap too_large = MakeFileIoStatusMap("tooLarge");
      too_large[flutter::EncodableValue("sizeBytes")] =
          flutter::EncodableValue(actual_size);
      result->Success(flutter::EncodableValue(too_large));
      return;
    }
    if (status != piq_win::StreamReadStatus::kOk) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Failed while reading file bytes.")));
      return;
    }

    const std::wstring file_name_w = piq_win::BaseFileName(full_path);
    flutter::EncodableMap response = MakeFileIoStatusMap("ok");
    response[flutter::EncodableValue("fileName")] =
        flutter::EncodableValue(Utf8FromUtf16(file_name_w.c_str()));
    response[flutter::EncodableValue("sizeBytes")] =
        flutter::EncodableValue(static_cast<int64_t>(bytes.size()));
    response[flutter::EncodableValue("bytes")] = flutter::EncodableValue(bytes);
    result->Success(flutter::EncodableValue(response));
    return;
  }

  if (method == "saveExportFile") {
    const std::string* suggested_name = GetStringArg(args, "suggestedFileName");
    const std::string* content = GetStringArg(args, "content");
    const std::string* format_ptr = GetStringArg(args, "format");
    if (suggested_name == nullptr || content == nullptr) {
      result->Error("invalid_args",
                    "Expected 'suggestedFileName' and 'content'.");
      return;
    }
    const bool is_csv = (format_ptr != nullptr && *format_ptr == "csv");
    const uint64_t start_lock_epoch = guard->lock_epoch();

    ScopedComInit com;
    if (!com.ok()) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("COM initialization failed.")));
      return;
    }

    ScopedComPtr<IFileSaveDialog> dialog;
    HRESULT hr = ::CoCreateInstance(CLSID_FileSaveDialog, nullptr,
                                    CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(dialog.Put()));
    if (FAILED(hr) || !dialog) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Unable to open save dialog.")));
      return;
    }

    DWORD options = 0;
    if (SUCCEEDED(dialog->GetOptions(&options))) {
      // Do not record export paths in Windows Recent Items / Jump Lists (WIN-010).
      dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_OVERWRITEPROMPT |
                         FOS_PATHMUSTEXIST | FOS_DONTADDTORECENT);
    }

    const COMDLG_FILTERSPEC filters[] = {
        {is_csv ? L"CSV (*.csv)" : L"JSON (*.json)",
         is_csv ? L"*.csv" : L"*.json"},
        {L"All files (*.*)", L"*.*"},
    };
    dialog->SetFileTypes(2, filters);
    dialog->SetFileTypeIndex(1);
    dialog->SetDefaultExtension(is_csv ? L"csv" : L"json");

    const std::wstring suggested_wide = Utf16FromUtf8(*suggested_name);
    if (!suggested_wide.empty()) {
      dialog->SetFileName(suggested_wide.c_str());
    }

    {
      piq_win::ModalScope modal_scope(guard.get());
      hr = dialog->Show(owner);
    }
    if (guard->ConsumeDeferredClose() && ::IsWindow(owner)) {
      ::PostMessageW(owner, WM_CLOSE, 0, 0);
    }
    if (!guard->is_alive()) {
      return;
    }
    if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
      result->Success(
          flutter::EncodableValue(MakeFileIoStatusMap("cancelled")));
      return;
    }
    if (FAILED(hr)) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Save file dialog failed.")));
      return;
    }

    // Refuse plaintext export write if the vault locked while the modal Save
    // dialog was open (WIN-005).
    if (!guard->CanCommitExport(start_lock_epoch)) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Vault locked before export completed.")));
      return;
    }

    ScopedComPtr<IShellItem> item;
    hr = dialog->GetResult(item.Put());
    if (FAILED(hr) || !item) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Unable to resolve save destination.")));
      return;
    }

    PWSTR raw_path = nullptr;
    hr = item->GetDisplayName(SIGDN_FILESYSPATH, &raw_path);
    if (FAILED(hr) || raw_path == nullptr) {
      if (raw_path != nullptr) {
        ::CoTaskMemFree(raw_path);
      }
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Unable to resolve save destination path.")));
      return;
    }
    const std::wstring target_path(raw_path);
    ::CoTaskMemFree(raw_path);

    std::vector<uint8_t> payload(content->begin(), content->end());
    piq_win::ByteVectorZeroGuard payload_guard(&payload);
    if (!piq_win::WriteFileAtomic(target_path, payload)) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Failed to write export file.")));
      return;
    }

    flutter::EncodableMap response = MakeFileIoStatusMap("ok");
    response[flutter::EncodableValue("savedPath")] =
        flutter::EncodableValue(Utf8FromUtf16(target_path.c_str()));
    result->Success(flutter::EncodableValue(response));
    return;
  }

  result->NotImplemented();
}
