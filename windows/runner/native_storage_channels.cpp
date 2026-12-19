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
#include <wincrypt.h>

#include <algorithm>
#include <cstdint>
#include <string>
#include <variant>
#include <vector>

#include "utils.h"

namespace {

constexpr wchar_t kV4RootDir[] = L"PeriodIQ-v4";
constexpr wchar_t kV3RootDir[] = L"PeriodIQ";
constexpr wchar_t kDataSubdir[] = L"data";
constexpr wchar_t kSnapshotsSubdir[] = L"snapshots";
constexpr wchar_t kSecureStoreSubdir[] = L".secure_store";
constexpr wchar_t kLegacyDbFile[] = L"app.db";
constexpr wchar_t kEnvLegacyDbPath[] = L"MENSTRUAL_DB_PATH";

std::wstring JoinPath(const std::wstring& base, const std::wstring& child) {
  if (base.empty()) {
    return child;
  }
  if (base.back() == L'\\' || base.back() == L'/') {
    return base + child;
  }
  return base + L"\\" + child;
}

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

bool EnsureDirectoryTree(const std::wstring& dir_path) {
  const int rc = ::SHCreateDirectoryExW(nullptr, dir_path.c_str(), nullptr);
  return rc == ERROR_SUCCESS || rc == ERROR_ALREADY_EXISTS ||
         rc == ERROR_FILE_EXISTS;
}

bool IsSimpleSafeKey(const std::string& key) {
  if (key.empty() || key.size() > 64) {
    return false;
  }
  return std::all_of(key.begin(), key.end(), [](unsigned char ch) {
    return (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') ||
           (ch >= '0' && ch <= '9') || ch == '_' || ch == '-';
  });
}

std::wstring SanitizeKeyToWideStem(const std::string& key) {
  if (IsSimpleSafeKey(key)) {
    return std::wstring(key.begin(), key.end());
  }
  static constexpr wchar_t kHexDigits[] = L"0123456789abcdef";
  std::wstring encoded = L"h_";
  encoded.reserve(2 + key.size() * 2);
  for (unsigned char ch : key) {
    encoded.push_back(kHexDigits[(ch >> 4) & 0x0F]);
    encoded.push_back(kHexDigits[ch & 0x0F]);
  }
  return encoded;
}

bool GetSecureStoreDir(std::wstring* out_dir) {
  std::wstring local_app_data;
  if (!GetLocalAppDataDir(&local_app_data)) {
    return false;
  }
  const std::wstring v4_data =
      JoinPath(JoinPath(local_app_data, kV4RootDir), kDataSubdir);
  *out_dir = JoinPath(v4_data, kSecureStoreSubdir);
  return true;
}

bool WriteAllBytes(HANDLE file_handle, const uint8_t* data, DWORD total_bytes) {
  DWORD offset = 0;
  while (offset < total_bytes) {
    DWORD written = 0;
    if (!::WriteFile(file_handle, data + offset, total_bytes - offset, &written,
                     nullptr) ||
        written == 0) {
      return false;
    }
    offset += written;
  }
  return true;
}

void ZeroAndDeleteFile(const std::wstring& path) {
  HANDLE handle = ::CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                                OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle != INVALID_HANDLE_VALUE) {
    LARGE_INTEGER file_size{};
    if (::GetFileSizeEx(handle, &file_size) && file_size.QuadPart > 0) {
      std::vector<uint8_t> zeros(4096, 0);
      LONGLONG remaining = file_size.QuadPart;
      while (remaining > 0) {
        const DWORD chunk = static_cast<DWORD>(
            std::min<LONGLONG>(remaining, static_cast<LONGLONG>(zeros.size())));
        if (!WriteAllBytes(handle, zeros.data(), chunk)) {
          break;
        }
        remaining -= chunk;
      }
      ::FlushFileBuffers(handle);
    }
    ::CloseHandle(handle);
  }
  ::DeleteFileW(path.c_str());
}

bool DpapiProtect(const std::vector<uint8_t>& plaintext,
                  std::vector<uint8_t>* out_ciphertext) {
  uint8_t dummy = 0;
  DATA_BLOB in_blob{};
  in_blob.cbData = static_cast<DWORD>(plaintext.size());
  in_blob.pbData =
      plaintext.empty() ? &dummy : const_cast<uint8_t*>(plaintext.data());

  DATA_BLOB out_blob{};
  if (!::CryptProtectData(&in_blob, nullptr, nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &out_blob)) {
    return false;
  }
  out_ciphertext->assign(out_blob.pbData, out_blob.pbData + out_blob.cbData);
  ::LocalFree(out_blob.pbData);
  return true;
}

bool DpapiUnprotect(const std::vector<uint8_t>& ciphertext,
                    std::vector<uint8_t>* out_plaintext) {
  if (ciphertext.empty()) {
    return false;
  }
  DATA_BLOB in_blob{};
  in_blob.cbData = static_cast<DWORD>(ciphertext.size());
  in_blob.pbData = const_cast<uint8_t*>(ciphertext.data());

  DATA_BLOB out_blob{};
  if (!::CryptUnprotectData(&in_blob, nullptr, nullptr, nullptr, nullptr,
                            CRYPTPROTECT_UI_FORBIDDEN, &out_blob)) {
    return false;
  }
  out_plaintext->assign(out_blob.pbData, out_blob.pbData + out_blob.cbData);
  if (out_blob.pbData != nullptr && out_blob.cbData > 0) {
    ::SecureZeroMemory(out_blob.pbData, out_blob.cbData);
  }
  ::LocalFree(out_blob.pbData);
  return true;
}

bool WriteFileAtomic(const std::wstring& target_path,
                     const std::vector<uint8_t>& data) {
  const std::wstring tmp_path = target_path + L".tmp";
  HANDLE handle = ::CreateFileW(tmp_path.c_str(), GENERIC_WRITE, 0, nullptr,
                                CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  const bool wrote =
      data.empty() || WriteAllBytes(handle, data.data(),
                                    static_cast<DWORD>(data.size()));
  const bool flushed = wrote && (::FlushFileBuffers(handle) != FALSE);
  ::CloseHandle(handle);

  if (!flushed) {
    ::DeleteFileW(tmp_path.c_str());
    return false;
  }
  if (!::MoveFileExW(tmp_path.c_str(), target_path.c_str(),
                     MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    ::DeleteFileW(tmp_path.c_str());
    return false;
  }
  return true;
}

bool ReadWholeFile(const std::wstring& path,
                   std::vector<uint8_t>* out_bytes,
                   bool* out_not_found) {
  *out_not_found = false;
  HANDLE handle =
      ::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                    OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    const DWORD err = ::GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      *out_not_found = true;
    }
    return false;
  }

  LARGE_INTEGER size_li{};
  if (!::GetFileSizeEx(handle, &size_li) || size_li.QuadPart < 0 ||
      size_li.QuadPart > 64 * 1024 * 1024) {
    ::CloseHandle(handle);
    return false;
  }

  const DWORD total = static_cast<DWORD>(size_li.QuadPart);
  out_bytes->resize(total);
  DWORD offset = 0;
  bool ok = true;
  while (offset < total) {
    DWORD read_now = 0;
    if (!::ReadFile(handle, out_bytes->data() + offset, total - offset,
                    &read_now, nullptr) ||
        read_now == 0) {
      ok = false;
      break;
    }
    offset += read_now;
  }
  ::CloseHandle(handle);
  return ok;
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

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int needed = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) {
    return std::wstring();
  }
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  const int written = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), wide.data(),
      needed);
  if (written <= 0) {
    return std::wstring();
  }
  return wide;
}

std::wstring BaseFileName(const std::wstring& path) {
  const size_t pos = path.find_last_of(L"\\/");
  return pos == std::wstring::npos ? path : path.substr(pos + 1);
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

NativeStorageChannels::NativeStorageChannels(flutter::BinaryMessenger* messenger,
                                             HWND owner_window)
    : owner_window_(owner_window) {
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

void NativeStorageChannels::HandleStorageCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() != "resolveLocations") {
    result->NotImplemented();
    return;
  }

  std::wstring local_app_data;
  if (!GetLocalAppDataDir(&local_app_data)) {
    result->Error("storage_resolve_failed",
                  "Unable to resolve FOLDERID_LocalAppData.");
    return;
  }

  const std::wstring data_dir =
      JoinPath(JoinPath(local_app_data, kV4RootDir), kDataSubdir);
  const std::wstring snapshots_dir = JoinPath(data_dir, kSnapshotsSubdir);

  std::wstring legacy_v3_db = ReadTrimmedEnvVar(kEnvLegacyDbPath);
  if (legacy_v3_db.empty()) {
    legacy_v3_db = JoinPath(
        JoinPath(JoinPath(local_app_data, kV3RootDir), kDataSubdir),
        kLegacyDbFile);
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
  if (!GetSecureStoreDir(&store_dir)) {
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
    if (!EnsureDirectoryTree(store_dir)) {
      result->Error("secure_store_write_failed",
                    "Unable to create secure store directory.");
      return;
    }
    std::vector<uint8_t> protected_blob;
    if (!DpapiProtect(*bytes, &protected_blob)) {
      result->Error("secure_store_write_failed",
                    "DPAPI encryption failed.");
      return;
    }
    const std::wstring target_path =
        JoinPath(store_dir, SanitizeKeyToWideStem(*key) + L".bin");
    if (!WriteFileAtomic(target_path, protected_blob)) {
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
        JoinPath(store_dir, SanitizeKeyToWideStem(*key) + L".bin");
    std::vector<uint8_t> protected_blob;
    bool not_found = false;
    if (!ReadWholeFile(target_path, &protected_blob, &not_found)) {
      if (not_found) {
        result->Success();
      } else {
        result->Error("secure_store_read_failed",
                      "Failed to read encrypted blob.");
      }
      return;
    }
    std::vector<uint8_t> plaintext;
    if (!DpapiUnprotect(protected_blob, &plaintext)) {
      result->Error("secure_store_read_failed",
                    "DPAPI decryption failed.");
      return;
    }
    result->Success(flutter::EncodableValue(plaintext));
    if (!plaintext.empty()) {
      ::SecureZeroMemory(plaintext.data(), plaintext.size());
    }
    return;
  }

  if (method == "delete") {
    const std::string* key = GetStringArg(args, "key");
    if (key == nullptr || IsWhitespaceOnly(*key)) {
      result->Error("invalid_args", "Expected non-empty 'key'.");
      return;
    }
    const std::wstring target_path =
        JoinPath(store_dir, SanitizeKeyToWideStem(*key) + L".bin");
    ZeroAndDeleteFile(target_path + L".tmp");
    ZeroAndDeleteFile(target_path);
    result->Success();
    return;
  }

  if (method == "deleteAll") {
    const std::wstring pattern = JoinPath(store_dir, L"*");
    WIN32_FIND_DATAW find_data{};
    HANDLE find_handle = ::FindFirstFileW(pattern.c_str(), &find_data);
    if (find_handle != INVALID_HANDLE_VALUE) {
      do {
        if ((find_data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
          continue;
        }
        const std::wstring file_path = JoinPath(store_dir, find_data.cFileName);
        ZeroAndDeleteFile(file_path);
      } while (::FindNextFileW(find_handle, &find_data));
      ::FindClose(find_handle);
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

  if (method == "pickBackupFile") {
    const std::string* format_ptr = GetStringArg(args, "format");
    const bool is_csv = (format_ptr != nullptr && *format_ptr == "csv");
    const int64_t max_bytes =
        std::max<int64_t>(0, GetInt64Arg(args, "maxBytes", 8LL * 1024 * 1024));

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
      dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST |
                         FOS_PATHMUSTEXIST);
    }

    const COMDLG_FILTERSPEC filters[] = {
        {is_csv ? L"CSV (*.csv)" : L"JSON (*.json)",
         is_csv ? L"*.csv" : L"*.json"},
        {L"All files (*.*)", L"*.*"},
    };
    dialog->SetFileTypes(2, filters);
    dialog->SetFileTypeIndex(1);

    hr = dialog->Show(owner_window_);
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

    HANDLE handle = ::CreateFileW(full_path.c_str(), GENERIC_READ,
                                  FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                                  FILE_ATTRIBUTE_NORMAL, nullptr);
    if (handle == INVALID_HANDLE_VALUE) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Unable to open selected file.")));
      return;
    }

    LARGE_INTEGER size_li{};
    if (!::GetFileSizeEx(handle, &size_li) || size_li.QuadPart < 0) {
      ::CloseHandle(handle);
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Unable to inspect file size.")));
      return;
    }

    if (size_li.QuadPart > max_bytes) {
      ::CloseHandle(handle);
      flutter::EncodableMap too_large = MakeFileIoStatusMap("tooLarge");
      too_large[flutter::EncodableValue("sizeBytes")] =
          flutter::EncodableValue(static_cast<int64_t>(size_li.QuadPart));
      result->Success(flutter::EncodableValue(too_large));
      return;
    }

    const DWORD total = static_cast<DWORD>(size_li.QuadPart);
    std::vector<uint8_t> bytes(total);
    DWORD offset = 0;
    bool read_ok = true;
    while (offset < total) {
      DWORD read_now = 0;
      if (!::ReadFile(handle, bytes.data() + offset, total - offset, &read_now,
                      nullptr) ||
          read_now == 0) {
        read_ok = false;
        break;
      }
      offset += read_now;
    }
    ::CloseHandle(handle);

    if (!read_ok) {
      result->Success(flutter::EncodableValue(
          MakeFileIoFailureMap("Failed while reading file bytes.")));
      return;
    }

    const std::wstring file_name_w = BaseFileName(full_path);
    flutter::EncodableMap response = MakeFileIoStatusMap("ok");
    response[flutter::EncodableValue("fileName")] =
        flutter::EncodableValue(Utf8FromUtf16(file_name_w.c_str()));
    response[flutter::EncodableValue("sizeBytes")] =
        flutter::EncodableValue(static_cast<int64_t>(bytes.size()));
    response[flutter::EncodableValue("bytes")] =
        flutter::EncodableValue(bytes);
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
      dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_OVERWRITEPROMPT |
                         FOS_PATHMUSTEXIST);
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

    hr = dialog->Show(owner_window_);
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

    const std::vector<uint8_t> payload(content->begin(), content->end());
    if (!WriteFileAtomic(target_path, payload)) {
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
