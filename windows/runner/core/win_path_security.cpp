// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include "win_path_security.h"

#include <windows.h>
#include <bcrypt.h>

#include <algorithm>
#include <cstdio>
#include <cwctype>
#include <limits>
#include <vector>

#include "dpapi_raii.h"
#include "win_utf.h"

namespace piq_win {

namespace {

constexpr DWORD kWriteChunkMax = 16U * 1024U * 1024U;
constexpr DWORD kReadChunkSize = 64U * 1024U;
constexpr size_t kZeroBufferSize = 64U * 1024U;
constexpr int kMaxTempRetries = 4;

bool IsAsciiAlpha(wchar_t c) noexcept {
  return (c >= L'a' && c <= L'z') || (c >= L'A' && c <= L'Z');
}

bool IsAsciiAlphaNumOrDash(wchar_t c) noexcept {
  return (c >= L'a' && c <= L'z') || (c >= L'A' && c <= L'Z') ||
         (c >= L'0' && c <= L'9') || c == L'-';
}

bool WriteAllBytesChunked(HANDLE handle, const uint8_t* data, size_t total) {
  size_t offset = 0;
  while (offset < total) {
    const size_t rem = total - offset;
    const DWORD to_write =
        rem > static_cast<size_t>(kWriteChunkMax)
            ? kWriteChunkMax
            : static_cast<DWORD>(rem);
    DWORD written = 0;
    if (!::WriteFile(handle, data + offset, to_write, &written, nullptr) ||
        written == 0) {
      return false;
    }
    offset += static_cast<size_t>(written);
  }
  return true;
}

std::wstring StripTrailingSeparators(const std::wstring& path) {
  std::wstring out = path;
  while (out.size() > 3 && (out.back() == L'\\' || out.back() == L'/')) {
    out.pop_back();
  }
  return out;
}

bool IsSimpleV410SafeKey(const std::string& key) noexcept {
  if (key.empty() || key.size() > 64) {
    return false;
  }
  for (unsigned char ch : key) {
    const bool ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
                    ch == '_' || ch == '-';
    if (!ok) {
      return false;
    }
  }
  return !IsWindowsReservedDeviceName(key);
}

bool HasDotDotSegment(const std::wstring& path) noexcept {
  size_t start = 0;
  while (start < path.size()) {
    size_t end = path.find_first_of(L"\\/", start);
    if (end == std::wstring::npos) {
      end = path.size();
    }
    if (end - start == 2 && path[start] == L'.' && path[start + 1] == L'.') {
      return true;
    }
    start = end + 1;
  }
  return false;
}

bool HasAnyReparsePointInChain(const std::wstring& full_path,
                               const std::wstring& stop_root) noexcept {
  std::wstring cur = StripTrailingSeparators(full_path);
  const std::wstring root = StripTrailingSeparators(stop_root);
  for (;;) {
    const DWORD attrs = ::GetFileAttributesW(ToLongPathIfNeeded(cur).c_str());
    if (attrs != INVALID_FILE_ATTRIBUTES &&
        (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
      return true;
    }
    if (!root.empty() && _wcsicmp(cur.c_str(), root.c_str()) == 0) {
      break;
    }
    const size_t slash = cur.find_last_of(L"\\/");
    if (slash == std::wstring::npos || slash <= 2) {
      break;
    }
    cur = cur.substr(0, slash);
  }
  return false;
}

bool DecodeHexNibble(wchar_t c, unsigned int* out) noexcept {
  if (c >= L'0' && c <= L'9') {
    *out = static_cast<unsigned int>(c - L'0');
    return true;
  }
  if (c >= L'a' && c <= L'f') {
    *out = static_cast<unsigned int>(c - L'a' + 10);
    return true;
  }
  if (c >= L'A' && c <= L'F') {
    *out = static_cast<unsigned int>(c - L'A' + 10);
    return true;
  }
  return false;
}

bool DecodePercentPath(const std::wstring& raw_path, std::wstring* out) {
  std::string utf8_bytes;
  utf8_bytes.reserve(raw_path.size());
  for (size_t i = 0; i < raw_path.size(); ++i) {
    const wchar_t c = raw_path[i];
    if (c == L'%') {
      if (i + 2 >= raw_path.size()) {
        return false;
      }
      unsigned int hi = 0;
      unsigned int lo = 0;
      if (!DecodeHexNibble(raw_path[i + 1], &hi) ||
          !DecodeHexNibble(raw_path[i + 2], &lo)) {
        return false;
      }
      const unsigned char b = static_cast<unsigned char>((hi << 4) | lo);
      if (b == 0 || b < 0x20 || b == '\\') {
        return false;
      }
      utf8_bytes.push_back(static_cast<char>(b));
      i += 2;
    } else if (c < 0x20 || c > 0x7F || c == L'\\') {
      return false;
    } else {
      utf8_bytes.push_back(static_cast<char>(c));
    }
  }
  *out = Utf8ToWideStrict(utf8_bytes);
  return !utf8_bytes.empty() && !out->empty();
}

std::wstring LowerAsciiCopy(const std::wstring& s) {
  std::wstring out = s;
  for (wchar_t& c : out) {
    if (c >= L'A' && c <= L'Z') {
      c = static_cast<wchar_t>(c - L'A' + L'a');
    }
  }
  return out;
}

std::wstring MimeTypeForPath(const std::wstring& path) {
  const size_t dot = path.find_last_of(L'.');
  if (dot == std::wstring::npos) {
    return L"application/octet-stream";
  }
  const std::wstring ext = LowerAsciiCopy(path.substr(dot));
  if (ext == L".html" || ext == L".htm") return L"text/html; charset=utf-8";
  if (ext == L".css") return L"text/css; charset=utf-8";
  if (ext == L".js" || ext == L".mjs") {
    return L"application/javascript; charset=utf-8";
  }
  if (ext == L".json") return L"application/json; charset=utf-8";
  if (ext == L".woff2") return L"font/woff2";
  if (ext == L".woff") return L"font/woff";
  if (ext == L".ttf") return L"font/ttf";
  if (ext == L".svg") return L"image/svg+xml";
  if (ext == L".png") return L"image/png";
  if (ext == L".jpg" || ext == L".jpeg") return L"image/jpeg";
  if (ext == L".webp") return L"image/webp";
  if (ext == L".ico") return L"image/x-icon";
  if (ext == L".txt") return L"text/plain; charset=utf-8";
  return L"application/octet-stream";
}

bool CleanupMatchingOrphanTempFiles(const std::wstring& target_path) {
  // Best-effort cleanup of `<target>.<16hex>.tmp` files created by prior runs
  // is left to explicit callers; ZeroAndDeleteFile handles exact targets.
  (void)target_path;
  return true;
}

}  // namespace

std::wstring JoinPath(const std::wstring& base, const std::wstring& child) {
  if (base.empty()) {
    return child;
  }
  if (base.back() == L'\\' || base.back() == L'/') {
    return base + child;
  }
  return base + L"\\" + child;
}

std::wstring BaseFileName(const std::wstring& path) {
  const size_t pos = path.find_last_of(L"\\/");
  return pos == std::wstring::npos ? path : path.substr(pos + 1);
}

std::wstring ToLongPathIfNeeded(const std::wstring& path) {
  if (path.rfind(L"\\\\?\\", 0) == 0) {
    return path;
  }
  if (path.size() >= 240 && IsAbsoluteLocalDrivePath(path)) {
    std::wstring normalized = path;
    std::replace(normalized.begin(), normalized.end(), L'/', L'\\');
    return L"\\\\?\\" + normalized;
  }
  return path;
}

bool GenerateRandomHex(size_t byte_count, std::string* out_hex) {
  if (out_hex == nullptr || byte_count == 0 ||
      byte_count > static_cast<size_t>((std::numeric_limits<ULONG>::max)())) {
    return false;
  }
  std::vector<uint8_t> buf(byte_count, 0);
  ByteVectorZeroGuard guard(&buf);
  const NTSTATUS status = ::BCryptGenRandom(
      nullptr, buf.data(), static_cast<ULONG>(buf.size()),
      BCRYPT_USE_SYSTEM_PREFERRED_RNG);
  if (status < 0) {
    return false;
  }
  static constexpr char kHex[] = "0123456789abcdef";
  std::string hex;
  hex.reserve(byte_count * 2);
  for (uint8_t b : buf) {
    hex.push_back(kHex[(b >> 4) & 0x0F]);
    hex.push_back(kHex[b & 0x0F]);
  }
  *out_hex = std::move(hex);
  return true;
}

bool Sha256HexLower(const std::string& input, std::string* out_hex) {
  if (out_hex == nullptr) {
    return false;
  }
  BCRYPT_ALG_HANDLE alg = nullptr;
  if (::BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, nullptr, 0) <
      0) {
    return false;
  }

  bool ok = false;
  DWORD obj_len = 0;
  DWORD res_len = 0;
  DWORD hash_len = 0;
  if (::BCryptGetProperty(alg, BCRYPT_OBJECT_LENGTH,
                          reinterpret_cast<PUCHAR>(&obj_len), sizeof(obj_len),
                          &res_len, 0) >= 0 &&
      ::BCryptGetProperty(alg, BCRYPT_HASH_LENGTH,
                          reinterpret_cast<PUCHAR>(&hash_len), sizeof(hash_len),
                          &res_len, 0) >= 0 &&
      obj_len > 0 && hash_len == 32) {
    std::vector<uint8_t> hash_obj(obj_len, 0);
    std::vector<uint8_t> digest(hash_len, 0);
    BCRYPT_HASH_HANDLE hash = nullptr;
    if (::BCryptCreateHash(alg, &hash, hash_obj.data(), obj_len, nullptr, 0,
                           0) >= 0) {
      NTSTATUS st = 0;
      if (!input.empty()) {
        if (input.size() <=
            static_cast<size_t>((std::numeric_limits<ULONG>::max)())) {
          st = ::BCryptHashData(
              hash,
              reinterpret_cast<PUCHAR>(const_cast<char*>(input.data())),
              static_cast<ULONG>(input.size()), 0);
        } else {
          st = -1;
        }
      }
      if (st >= 0 &&
          ::BCryptFinishHash(hash, digest.data(), hash_len, 0) >= 0) {
        static constexpr char kHex[] = "0123456789abcdef";
        std::string hex;
        hex.reserve(64);
        for (uint8_t b : digest) {
          hex.push_back(kHex[(b >> 4) & 0x0F]);
          hex.push_back(kHex[b & 0x0F]);
        }
        *out_hex = std::move(hex);
        ok = true;
      }
      ::BCryptDestroyHash(hash);
    }
    SecureClearBytes(&hash_obj);
    SecureClearBytes(&digest);
  }
  ::BCryptCloseAlgorithmProvider(alg, 0);
  return ok;
}

bool IsWindowsReservedDeviceName(const std::string& name) noexcept {
  if (name.empty()) {
    return false;
  }
  // Check base segment before any optional dot extension.
  std::string base;
  for (char c : name) {
    if (c == '.') {
      break;
    }
    if (c >= 'A' && c <= 'Z') {
      base.push_back(static_cast<char>(c - 'A' + 'a'));
    } else {
      base.push_back(c);
    }
  }
  if (base == "con" || base == "prn" || base == "aux" || base == "nul") {
    return true;
  }
  if (base.size() == 4) {
    const bool is_com = (base[0] == 'c' && base[1] == 'o' && base[2] == 'm');
    const bool is_lpt = (base[0] == 'l' && base[1] == 'p' && base[2] == 't');
    if ((is_com || is_lpt) && base[3] >= '1' && base[3] <= '9') {
      return true;
    }
  }
  return false;
}

std::wstring SanitizeKeyToWideStem(const std::string& key) {
  if (IsSimpleV410SafeKey(key)) {
    return std::wstring(key.begin(), key.end());
  }
  std::string hex;
  if (Sha256HexLower(key, &hex)) {
    return L"k_" + std::wstring(hex.begin(), hex.end());
  }
  // Fail-closed deterministic fallback should CNG ever fail unexpectedly.
  return L"k_invalid";
}

bool IsAbsoluteLocalDrivePath(const std::wstring& path) noexcept {
  if (path.size() < 3) {
    return false;
  }
  if (path[0] == L'\\' || path[0] == L'/') {
    return false;
  }
  if (!IsAsciiAlpha(path[0]) || path[1] != L':' ||
      (path[2] != L'\\' && path[2] != L'/')) {
    return false;
  }
  // Reject NUL, control characters, and secondary ':' (ADS stream syntax).
  for (size_t i = 2; i < path.size(); ++i) {
    const wchar_t c = path[i];
    if (c < 0x20 || c == L':') {
      return false;
    }
  }
  return true;
}

bool IsReparsePointPath(const std::wstring& path) noexcept {
  if (path.empty()) {
    return false;
  }
  const DWORD attrs = ::GetFileAttributesW(ToLongPathIfNeeded(path).c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
}

bool CanonicalizePathLexical(const std::wstring& path,
                             std::wstring* out_canonical) {
  if (out_canonical == nullptr || path.empty()) {
    return false;
  }
  const DWORD needed = ::GetFullPathNameW(path.c_str(), 0, nullptr, nullptr);
  if (needed == 0) {
    return false;
  }
  std::wstring buf(static_cast<size_t>(needed), L'\0');
  const DWORD written =
      ::GetFullPathNameW(path.c_str(), needed, buf.data(), nullptr);
  if (written == 0 || written >= needed) {
    return false;
  }
  buf.resize(written);
  std::replace(buf.begin(), buf.end(), L'/', L'\\');
  *out_canonical = StripTrailingSeparators(buf);
  return !out_canonical->empty();
}

bool IsPathWithinRoot(const std::wstring& candidate,
                      const std::wstring& root,
                      bool allow_equal) noexcept {
  const std::wstring cand_norm = StripTrailingSeparators(candidate);
  const std::wstring root_norm = StripTrailingSeparators(root);
  if (cand_norm.empty() || root_norm.empty()) {
    return false;
  }
  if (_wcsicmp(cand_norm.c_str(), root_norm.c_str()) == 0) {
    return allow_equal;
  }
  if (cand_norm.size() <= root_norm.size()) {
    return false;
  }
  if (_wcsnicmp(cand_norm.c_str(), root_norm.c_str(), root_norm.size()) != 0) {
    return false;
  }
  return root_norm.back() == L'\\' || cand_norm[root_norm.size()] == L'\\';
}

bool IsValidLegacyDbOverridePath(const std::wstring& candidate,
                                 const std::wstring& sandbox_root) {
  if (!IsAbsoluteLocalDrivePath(candidate) || HasDotDotSegment(candidate)) {
    return false;
  }
  std::wstring canonical;
  if (!CanonicalizePathLexical(candidate, &canonical)) {
    return false;
  }
  if (!IsAbsoluteLocalDrivePath(canonical)) {
    return false;
  }
  const wchar_t root_drive[4] = {canonical[0], L':', L'\\', L'\0'};
  if (::GetDriveTypeW(root_drive) != DRIVE_FIXED) {
    return false;
  }
  const std::wstring leaf = BaseFileName(canonical);
  if (_wcsicmp(leaf.c_str(), L"app.db") != 0) {
    return false;
  }
  if (!sandbox_root.empty()) {
    std::wstring canon_root;
    if (!CanonicalizePathLexical(sandbox_root, &canon_root)) {
      return false;
    }
    if (!IsPathWithinRoot(canonical, canon_root, /*allow_equal=*/false)) {
      return false;
    }
    if (HasAnyReparsePointInChain(canonical, canon_root)) {
      return false;
    }
  } else {
    if (IsReparsePointPath(canonical)) {
      return false;
    }
  }
  return true;
}

bool ValidateSandboxRoot(const std::wstring& candidate,
                         const std::wstring& temp_root,
                         std::wstring* out_canonical) {
  if (out_canonical != nullptr) {
    out_canonical->clear();
  }
  if (!IsAbsoluteLocalDrivePath(candidate) || HasDotDotSegment(candidate) ||
      !IsAbsoluteLocalDrivePath(temp_root)) {
    return false;
  }
  std::wstring canon_cand;
  std::wstring canon_temp;
  if (!CanonicalizePathLexical(candidate, &canon_cand) ||
      !CanonicalizePathLexical(temp_root, &canon_temp)) {
    return false;
  }
  if (!IsPathWithinRoot(canon_cand, canon_temp, /*allow_equal=*/false)) {
    return false;
  }
  // Ensure leaf strictly matches ^piq_win_test_[A-Fa-f0-9-]{8,}$.
  const std::wstring leaf = BaseFileName(canon_cand);
  constexpr wchar_t kPrefix[] = L"piq_win_test_";
  constexpr size_t kPrefixLen = (sizeof(kPrefix) / sizeof(wchar_t)) - 1;
  if (leaf.size() < kPrefixLen + 8) {
    return false;
  }
  if (_wcsnicmp(leaf.c_str(), kPrefix, kPrefixLen) != 0) {
    return false;
  }
  for (size_t i = kPrefixLen; i < leaf.size(); ++i) {
    if (!IsAsciiAlphaNumOrDash(leaf[i])) {
      return false;
    }
    const wchar_t c = leaf[i];
    const bool ok = (c >= L'0' && c <= L'9') || (c >= L'a' && c <= L'f') ||
                    (c >= L'A' && c <= L'F') || c == L'-';
    if (!ok) {
      return false;
    }
  }
  // Require direct child of temp root so nested arbitrary paths cannot sneak in.
  const size_t slash = canon_cand.find_last_of(L'\\');
  if (slash == std::wstring::npos ||
      _wcsicmp(canon_cand.substr(0, slash).c_str(),
               StripTrailingSeparators(canon_temp).c_str()) != 0) {
    return false;
  }
  if (HasAnyReparsePointInChain(canon_cand, canon_temp)) {
    return false;
  }
  if (out_canonical != nullptr) {
    *out_canonical = canon_cand;
  }
  return true;
}

bool ZeroAndDeleteFile(const std::wstring& path, bool treat_missing_as_ok) {
  if (path.empty()) {
    return false;
  }
  const std::wstring long_path = ToLongPathIfNeeded(path);
  DWORD attrs = ::GetFileAttributesW(long_path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    const DWORD err = ::GetLastError();
    return treat_missing_as_ok &&
           (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND);
  }
  // Strictly refuse directories and NTFS symlinks/junctions/reparse points.
  if ((attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0 ||
      (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    return false;
  }
  if ((attrs & FILE_ATTRIBUTE_READONLY) != 0) {
    if (!::SetFileAttributesW(long_path.c_str(),
                              attrs & ~FILE_ATTRIBUTE_READONLY)) {
      return false;
    }
  }

  HANDLE handle = ::CreateFileW(
      long_path.c_str(), GENERIC_WRITE, 0, nullptr, OPEN_EXISTING,
      FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return false;
  }

  BY_HANDLE_FILE_INFORMATION info{};
  if (!::GetFileInformationByHandle(handle, &info) ||
      (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0 ||
      (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0 ||
      ::GetFileType(handle) != FILE_TYPE_DISK) {
    ::CloseHandle(handle);
    return false;
  }

  bool ok = true;
  LARGE_INTEGER file_size{};
  if (!::GetFileSizeEx(handle, &file_size) || file_size.QuadPart < 0) {
    ok = false;
  } else if (file_size.QuadPart > 0) {
    std::vector<uint8_t> zeros(kZeroBufferSize, 0);
    LONGLONG remaining = file_size.QuadPart;
    while (remaining > 0) {
      const size_t chunk = static_cast<size_t>(
          (std::min<LONGLONG>)(remaining,
                               static_cast<LONGLONG>(zeros.size())));
      if (!WriteAllBytesChunked(handle, zeros.data(), chunk)) {
        ok = false;
        break;
      }
      remaining -= static_cast<LONGLONG>(chunk);
    }
    if (ok && !::FlushFileBuffers(handle)) {
      ok = false;
    }
  }
  ::CloseHandle(handle);
  if (!ok) {
    return false;
  }
  if (!::DeleteFileW(long_path.c_str())) {
    return false;
  }
  (void)CleanupMatchingOrphanTempFiles(path);
  return true;
}

bool WriteFileAtomic(const std::wstring& target_path,
                     const std::vector<uint8_t>& data) {
  if (target_path.empty()) {
    return false;
  }
  const std::wstring long_target = ToLongPathIfNeeded(target_path);
  // Refuse overwriting an existing symlink/junction/directory.
  const DWORD existing_attrs = ::GetFileAttributesW(long_target.c_str());
  if (existing_attrs != INVALID_FILE_ATTRIBUTES &&
      ((existing_attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0 ||
       (existing_attrs & FILE_ATTRIBUTE_DIRECTORY) != 0)) {
    return false;
  }

  HANDLE handle = INVALID_HANDLE_VALUE;
  std::wstring tmp_path;
  for (int attempt = 0; attempt < kMaxTempRetries; ++attempt) {
    std::string suffix_hex;
    if (!GenerateRandomHex(8, &suffix_hex)) {
      return false;
    }
    const std::wstring candidate =
        target_path + L"." +
        std::wstring(suffix_hex.begin(), suffix_hex.end()) + L".tmp";
    const std::wstring long_candidate = ToLongPathIfNeeded(candidate);
    handle = ::CreateFileW(
        long_candidate.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
        FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (handle != INVALID_HANDLE_VALUE) {
      tmp_path = long_candidate;
      break;
    }
    if (::GetLastError() != ERROR_FILE_EXISTS) {
      return false;
    }
  }
  if (handle == INVALID_HANDLE_VALUE) {
    return false;
  }

  const bool wrote =
      data.empty() || WriteAllBytesChunked(handle, data.data(), data.size());
  const bool flushed = wrote && (::FlushFileBuffers(handle) != FALSE);
  ::CloseHandle(handle);

  if (!flushed) {
    ::DeleteFileW(tmp_path.c_str());
    return false;
  }
  if (!::MoveFileExW(tmp_path.c_str(), long_target.c_str(),
                     MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    ::DeleteFileW(tmp_path.c_str());
    return false;
  }
  return true;
}

StreamReadStatus StreamReadFileCapped(const std::wstring& path,
                                      int64_t max_bytes,
                                      std::vector<uint8_t>* out_bytes,
                                      int64_t* out_actual_size) {
  if (out_bytes != nullptr) {
    out_bytes->clear();
  }
  if (out_actual_size != nullptr) {
    *out_actual_size = 0;
  }
  if (path.empty() || out_bytes == nullptr || max_bytes < 0) {
    return StreamReadStatus::kIoError;
  }
  const std::wstring long_path = ToLongPathIfNeeded(path);
  const DWORD attrs = ::GetFileAttributesW(long_path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    const DWORD err = ::GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      return StreamReadStatus::kNotFound;
    }
    return StreamReadStatus::kIoError;
  }
  if ((attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    return StreamReadStatus::kIoError;
  }
  if ((attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
    return StreamReadStatus::kIoError;
  }

  HANDLE handle = ::CreateFileW(
      long_path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
      FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    const DWORD err = ::GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      return StreamReadStatus::kNotFound;
    }
    return StreamReadStatus::kIoError;
  }

  BY_HANDLE_FILE_INFORMATION info{};
  if (!::GetFileInformationByHandle(handle, &info) ||
      (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0 ||
      (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    ::CloseHandle(handle);
    return StreamReadStatus::kIoError;
  }
  if (::GetFileType(handle) != FILE_TYPE_DISK) {
    ::CloseHandle(handle);
    return StreamReadStatus::kNotDiskFile;
  }

  LARGE_INTEGER size_li{};
  if (!::GetFileSizeEx(handle, &size_li) || size_li.QuadPart < 0) {
    ::CloseHandle(handle);
    return StreamReadStatus::kIoError;
  }
  if (out_actual_size != nullptr) {
    *out_actual_size = size_li.QuadPart;
  }
  if (size_li.QuadPart > max_bytes) {
    ::CloseHandle(handle);
    return StreamReadStatus::kTooLarge;
  }

  std::vector<uint8_t> chunk(kReadChunkSize, 0);
  ByteVectorZeroGuard chunk_guard(&chunk);
  std::vector<uint8_t> accum;
  accum.reserve(static_cast<size_t>(size_li.QuadPart));

  for (;;) {
    DWORD read_now = 0;
    if (!::ReadFile(handle, chunk.data(), static_cast<DWORD>(chunk.size()),
                    &read_now, nullptr)) {
      ::CloseHandle(handle);
      SecureClearBytes(&accum);
      return StreamReadStatus::kIoError;
    }
    if (read_now == 0) {
      break;
    }
    const int64_t next_size =
        static_cast<int64_t>(accum.size()) + static_cast<int64_t>(read_now);
    if (next_size > max_bytes) {
      ::CloseHandle(handle);
      if (out_actual_size != nullptr) {
        *out_actual_size = next_size;
      }
      SecureClearBytes(&accum);
      return StreamReadStatus::kTooLarge;
    }
    accum.insert(accum.end(), chunk.begin(),
                 chunk.begin() + static_cast<std::ptrdiff_t>(read_now));
  }

  ::CloseHandle(handle);
  if (out_actual_size != nullptr) {
    *out_actual_size = static_cast<int64_t>(accum.size());
  }
  *out_bytes = std::move(accum);
  return StreamReadStatus::kOk;
}

bool IsAllowedAppUri(const std::wstring& uri) noexcept {
  constexpr size_t kPrefixLen =
      (sizeof(kAppOriginPrefix) / sizeof(wchar_t)) - 1;
  if (uri.size() < kPrefixLen) {
    return false;
  }
  // Exact scheme + host + trailing slash match (case-insensitive origin).
  if (_wcsnicmp(uri.c_str(), kAppOriginPrefix, kPrefixLen) != 0) {
    return false;
  }
  for (wchar_t c : uri) {
    if (c < 0x20 || c == L'\\') {
      return false;
    }
  }
  // Reject any '@' before the end of authority (userinfo spoofing). Already
  // impossible since char[kPrefixLen-1] is '/', so origin is strictly locked.
  return true;
}

bool ResolveStaticWebAssetPath(const std::wstring& web_root,
                               const std::wstring& uri,
                               std::wstring* out_file_path,
                               std::wstring* out_mime_type) {
  if (out_file_path != nullptr) out_file_path->clear();
  if (out_mime_type != nullptr) out_mime_type->clear();
  if (!IsAllowedAppUri(uri) || web_root.empty() || out_file_path == nullptr ||
      out_mime_type == nullptr) {
    return false;
  }

  constexpr size_t kPrefixLen =
      (sizeof(kAppOriginPrefix) / sizeof(wchar_t)) - 1;
  std::wstring rel = uri.substr(kPrefixLen);
  const size_t q_pos = rel.find_first_of(L"?#");
  if (q_pos != std::wstring::npos) {
    rel = rel.substr(0, q_pos);
  }
  if (rel.empty()) {
    rel = L"index.html";
  }

  std::wstring decoded;
  if (!DecodePercentPath(rel, &decoded)) {
    return false;
  }
  // Reject colon (drive/ADS), leading slash, backslashes, and ".." traversal.
  if (decoded.empty() || decoded[0] == L'/' || decoded[0] == L'\\' ||
      decoded.find(L':') != std::wstring::npos ||
      decoded.find(L'\\') != std::wstring::npos ||
      HasDotDotSegment(decoded)) {
    return false;
  }

  std::replace(decoded.begin(), decoded.end(), L'/', L'\\');
  std::wstring canon_root;
  std::wstring canon_target;
  if (!CanonicalizePathLexical(web_root, &canon_root) ||
      !CanonicalizePathLexical(JoinPath(canon_root, decoded), &canon_target)) {
    return false;
  }
  if (!IsPathWithinRoot(canon_target, canon_root, /*allow_equal=*/false)) {
    return false;
  }
  if (HasAnyReparsePointInChain(canon_target, canon_root)) {
    return false;
  }

  const DWORD attrs =
      ::GetFileAttributesW(ToLongPathIfNeeded(canon_target).c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES ||
      (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0 ||
      (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
    return false;
  }

  *out_file_path = canon_target;
  *out_mime_type = MimeTypeForPath(canon_target);
  return true;
}

bool IsValidThemeId(const std::string& s) noexcept {
  if (s.empty() || s.size() > 32) {
    return false;
  }
  for (unsigned char c : s) {
    const bool ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
                    c == '_' || c == '-';
    if (!ok) {
      return false;
    }
  }
  return true;
}

bool IsAllowedLocale(const std::string& s) noexcept {
  return s == "zh-CN" || s == "en" || s == "es";
}

}  // namespace piq_win
