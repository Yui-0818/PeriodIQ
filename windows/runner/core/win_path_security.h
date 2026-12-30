// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#ifndef RUNNER_CORE_WIN_PATH_SECURITY_H_
#define RUNNER_CORE_WIN_PATH_SECURITY_H_

#include <cstdint>
#include <string>
#include <vector>

namespace piq_win {

constexpr int64_t kMaxBackupImportBytes = 8LL * 1024 * 1024;
constexpr wchar_t kAppOriginPrefix[] = L"https://appassets.periodiq.local/";
constexpr wchar_t kAppFaviconUrl[] =
    L"https://appassets.periodiq.local/favicon.ico";

enum class StreamReadStatus {
  kOk,
  kNotFound,
  kTooLarge,
  kNotDiskFile,
  kIoError,
};

// Joins two Windows path segments cleanly.
std::wstring JoinPath(const std::wstring& base, const std::wstring& child);

// Returns the file basename after the last '/' or '\\'.
std::wstring BaseFileName(const std::wstring& path);

// Returns a Win32 extended-length path ("\\?\...") when |path| is an absolute
// drive-letter path long enough to risk MAX_PATH failures.
std::wstring ToLongPathIfNeeded(const std::wstring& path);

// Generates |byte_count| CSPRNG bytes formatted as lowercase hex using CNG.
bool GenerateRandomHex(size_t byte_count, std::string* out_hex);

// Computes lowercase hex SHA-256 of |input| using Windows CNG (BCrypt).
bool Sha256HexLower(const std::string& input, std::string* out_hex);

// Checks Windows reserved device names (CON, PRN, AUX, NUL, COM1..9, LPT1..9),
// case-insensitive, including before an optional dot extension.
bool IsWindowsReservedDeviceName(const std::string& name) noexcept;

// v4.1.0-compatible secure-store filename stem sanitizer (SEAM1-003 / WIN-007):
// preserves lowercase safe keys matching [a-z0-9_-]{1,64} (excluding reserved
// device names) so existing `periodiq_vault_dek.bin` stays upgrade-compatible;
// hashes all other keys via SHA-256 to `k_<64-hex>`.
std::wstring SanitizeKeyToWideStem(const std::string& key);

// Returns true when |path| is an absolute local drive-letter path (e.g. C:\...)
// with no UNC prefix, device prefix, or alternate data stream colon.
bool IsAbsoluteLocalDrivePath(const std::wstring& path) noexcept;

// Returns true if |path| exists and carries FILE_ATTRIBUTE_REPARSE_POINT.
bool IsReparsePointPath(const std::wstring& path) noexcept;

// Canonicalizes an existing directory path via GetFullPathNameW (removing any
// trailing separator except drive roots like "C:\").
bool CanonicalizePathLexical(const std::wstring& path,
                             std::wstring* out_canonical);

// Checks case-insensitively whether |candidate| equals |root| or lies strictly
// beneath |root| along a directory separator boundary.
bool IsPathWithinRoot(const std::wstring& candidate,
                      const std::wstring& root,
                      bool allow_equal) noexcept;

// Validates a legacy DB override path (WIN-013): must be absolute local fixed
// drive, non-UNC, non-reparse, strictly inside |sandbox_root| (when non-empty),
// and have leaf filename exactly "app.db" (case-insensitive).
bool IsValidLegacyDbOverridePath(const std::wstring& candidate,
                                 const std::wstring& sandbox_root);

// Validates a test sandbox root: must be non-empty, absolute local drive path,
// canonical, non-reparse, strictly inside |temp_root|, and leaf matching
// `^piq_win_test_[A-Fa-f0-9-]{8,}$`.
bool ValidateSandboxRoot(const std::wstring& candidate,
                         const std::wstring& temp_root,
                         std::wstring* out_canonical);

// Overwrites regular disk file contents with zeros, flushes, and deletes it
// while refusing directories and NTFS reparse points (WIN-004). Returns true
// only if overwrite, flush, and deletion all succeed (or file is absent when
// |treat_missing_as_ok| is true).
bool ZeroAndDeleteFile(const std::wstring& path,
                       bool treat_missing_as_ok = true);

// Atomically writes |data| to |target_path| via a CSPRNG random `.tmp` file
// created with CREATE_NEW | FILE_FLAG_OPEN_REPARSE_POINT, refusing reparse
// targets, flushing, and moving into place (SEAM1-003 / WIN-008).
bool WriteFileAtomic(const std::wstring& target_path,
                     const std::vector<uint8_t>& data);

// Reads a local regular disk file using 64 KiB streaming chunks enforcing
// |max_bytes| strictly (WIN-009). Rejects non-disk handles (pipes/devices).
StreamReadStatus StreamReadFileCapped(const std::wstring& path,
                                      int64_t max_bytes,
                                      std::vector<uint8_t>* out_bytes,
                                      int64_t* out_actual_size);

// Validates an offline WebView2 URI strictly belongs to
// `https://appassets.periodiq.local/` with no userinfo or backslash tricks.
bool IsAllowedAppUri(const std::wstring& uri) noexcept;

// Resolves an allowed appassets URI into a canonical file path strictly under
// |web_root| and selects the appropriate Content-Type header.
bool ResolveStaticWebAssetPath(const std::wstring& web_root,
                               const std::wstring& uri,
                               std::wstring* out_file_path,
                               std::wstring* out_mime_type);

// Validates theme slug (`^[a-z0-9_-]{1,32}$`).
bool IsValidThemeId(const std::string& s) noexcept;

// Validates supported UI locale tags (`zh-CN`, `en`, `es`).
bool IsAllowedLocale(const std::string& s) noexcept;

}  // namespace piq_win

#endif  // RUNNER_CORE_WIN_PATH_SECURITY_H_
