// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include <windows.h>
#include <shlobj.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

#include "core/bridge_json_parser.h"
#include "core/dpapi_raii.h"
#include "core/modal_guard.h"
#include "core/win_frame_calc.h"
#include "core/win_path_security.h"
#include "core/win_utf.h"
#define PIQ_WEBVIEW2_PURE_HELPERS_ONLY
#include "webview2_window.h"

namespace {

int g_passed = 0;
int g_failed = 0;

void Check(bool cond, const char* expr, int line) {
  if (cond) {
    ++g_passed;
  } else {
    ++g_failed;
    std::fprintf(stderr, "FAIL line %d: %s\n", line, expr);
  }
}

#define CHECK(expr) Check((expr), #expr, __LINE__)

std::wstring GetTempRootW() {
  const DWORD needed = ::GetTempPathW(0, nullptr);
  if (needed == 0 || needed > 32768) {
    return std::wstring();
  }
  std::wstring buf(needed, L'\0');
  const DWORD n = ::GetTempPathW(needed, buf.data());
  if (n == 0 || n >= needed) {
    return std::wstring();
  }
  buf.resize(n);
  return buf;
}

void RemoveDirectoryRecursiveBestEffort(const std::wstring& dir) {
  if (dir.empty()) return;
  const DWORD attrs = ::GetFileAttributesW(dir.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) return;
  if ((attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
    // Only remove the junction itself, never recurse into its target.
    ::RemoveDirectoryW(dir.c_str());
    return;
  }
  const std::wstring pattern = piq_win::JoinPath(dir, L"*");
  WIN32_FIND_DATAW fd{};
  HANDLE h = ::FindFirstFileW(pattern.c_str(), &fd);
  if (h != INVALID_HANDLE_VALUE) {
    do {
      if (wcscmp(fd.cFileName, L".") == 0 || wcscmp(fd.cFileName, L"..") == 0) {
        continue;
      }
      const std::wstring child = piq_win::JoinPath(dir, fd.cFileName);
      if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        RemoveDirectoryRecursiveBestEffort(child);
      } else {
        if ((fd.dwFileAttributes & FILE_ATTRIBUTE_READONLY) != 0) {
          ::SetFileAttributesW(
              child.c_str(), fd.dwFileAttributes & ~FILE_ATTRIBUTE_READONLY);
        }
        ::DeleteFileW(child.c_str());
      }
    } while (::FindNextFileW(h, &fd));
    ::FindClose(h);
  }
  ::RemoveDirectoryW(dir.c_str());
}

struct ScopedTempDir {
  std::wstring path;

  explicit ScopedTempDir(const std::wstring& prefix) {
    std::string hex;
    if (!piq_win::GenerateRandomHex(8, &hex)) {
      return;
    }
    const std::wstring root = GetTempRootW();
    if (root.empty()) return;
    const std::wstring candidate =
        piq_win::JoinPath(root, prefix + std::wstring(hex.begin(), hex.end()));
    if (::CreateDirectoryW(candidate.c_str(), nullptr)) {
      path = candidate;
    }
  }

  ~ScopedTempDir() { RemoveDirectoryRecursiveBestEffort(path); }
};

bool WriteRawFile(const std::wstring& path, const std::vector<uint8_t>& data) {
  HANDLE h = ::CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                           CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  const bool ok =
      data.empty() ||
      (::WriteFile(h, data.data(), static_cast<DWORD>(data.size()), &written,
                   nullptr) != FALSE &&
       written == data.size());
  ::CloseHandle(h);
  return ok;
}

bool CreateDirectoryJunctionViaCmd(const std::wstring& link_dir,
                                   const std::wstring& target_dir) {
  std::wstring cmd = L"cmd.exe /c mklink /J \"" + link_dir + L"\" \"" +
                     target_dir + L"\" >nul 2>nul";
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  if (!::CreateProcessW(nullptr, cmd.data(), nullptr, nullptr, FALSE,
                        CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
    return false;
  }
  ::WaitForSingleObject(pi.hProcess, 5000);
  DWORD exit_code = 1;
  ::GetExitCodeProcess(pi.hProcess, &exit_code);
  ::CloseHandle(pi.hThread);
  ::CloseHandle(pi.hProcess);
  return exit_code == 0;
}

void TestUtfStrictAndTruncation() {
  // Valid round-trip including CJK and 4-byte emoji.
  const std::wstring sample = L"PeriodIQ-\u5468\u671F-\U0001F600";
  const std::string utf8 = piq_win::WideToUtf8Strict(sample);
  CHECK(!utf8.empty());
  CHECK(piq_win::Utf8ToWideStrict(utf8) == sample);

  size_t measured = 0;
  CHECK(piq_win::MeasureUtf8LengthCapped(sample, utf8.size(), &measured));
  CHECK(measured == utf8.size());
  CHECK(!piq_win::MeasureUtf8LengthCapped(sample, utf8.size() - 1, &measured));

  // Lone surrogates must fail strict UTF-16 validation.
  std::wstring lone_hi(1, static_cast<wchar_t>(0xD83D));
  CHECK(piq_win::WideToUtf8Strict(lone_hi).empty());
  CHECK(!piq_win::MeasureUtf8LengthCapped(lone_hi, 64, &measured));

  // Invalid UTF-8 sequence must fail strict UTF-8 validation.
  const std::string bad_cesu8 = "\xED\xA0\xBD\xED\xB8\x80";
  CHECK(piq_win::Utf8ToWideStrict(bad_cesu8).empty());

  // CopyWideTruncatedSafe must never bisect a surrogate pair.
  std::wstring emoji_pair = L"a\U0001F600";  // length 3: 'a', 0xD83D, 0xDE00
  wchar_t dest[3]{};  // room for 2 code units + NUL -> must drop high surrogate
  piq_win::CopyWideTruncatedSafe(dest, 3, emoji_pair);
  CHECK(wcslen(dest) == 1);
  CHECK(dest[0] == L'a');
}

void TestJsonDuplicateKeysAndSurrogates() {
  // WIN-014: duplicate top-level key MUST be rejected (eliminates differential).
  const std::string dup_top =
      "{\"event\":\"noop\",\"event\":\"vault:locked\"}";
  std::string val;
  bool is_str = false;
  CHECK(!piq_win::FindUniqueTopLevelJsonField(dup_top, "event", nullptr, &val,
                                              &is_str, nullptr));

  // Duplicate nested key MUST also be rejected.
  const std::string dup_nested =
      "{\"id\":\"r1\",\"params\":{\"a\":1,\"a\":2}}";
  std::map<std::string, piq_win::JsonTopLevelField> fields;
  CHECK(!piq_win::ParseTopLevelJsonObject(dup_nested, &fields));

  // UTF-16 surrogate pair decodes to valid 4-byte UTF-8 (NOT CESU-8).
  const std::string emoji_json = "{\"id\":\"\\uD83D\\uDE00\"}";
  CHECK(piq_win::FindUniqueTopLevelJsonField(emoji_json, "id", nullptr, &val,
                                             &is_str, nullptr));
  CHECK(is_str);
  CHECK(val.size() == 4);
  CHECK(static_cast<unsigned char>(val[0]) == 0xF0);
  CHECK(static_cast<unsigned char>(val[1]) == 0x9F);
  CHECK(static_cast<unsigned char>(val[2]) == 0x98);
  CHECK(static_cast<unsigned char>(val[3]) == 0x80);

  // Unpaired surrogates, unknown escapes, and raw control chars MUST fail.
  CHECK(!piq_win::ParseTopLevelJsonObject("{\"id\":\"\\uD83D\"}", &fields));
  CHECK(!piq_win::ParseTopLevelJsonObject("{\"id\":\"\\uDE00\"}", &fields));
  CHECK(!piq_win::ParseTopLevelJsonObject("{\"id\":\"\\x41\"}", &fields));
  CHECK(!piq_win::ParseTopLevelJsonObject("{\"id\":\"a\nb\"}", &fields));
  CHECK(!piq_win::ParseTopLevelJsonObject("{\"id\":\"ok\"} trailing", &fields));

  // Nesting depth cap (>128) rejected.
  std::string deep(140, '[');
  deep += std::string(140, ']');
  CHECK(!piq_win::ParseTopLevelJsonObject("{\"p\":" + deep + "}", &fields));

  // Byte cap enforced (test custom small cap and verify 32 MiB constant).
  CHECK(piq_win::kMaxBridgeMessageUtf8Bytes == 32U * 1024U * 1024U);
  const std::string small_obj = "{\"a\":\"123456\"}";
  CHECK(piq_win::ParseTopLevelJsonObject(small_obj, &fields, small_obj.size()));
  CHECK(!piq_win::ParseTopLevelJsonObject(small_obj, &fields,
                                          small_obj.size() - 1));

  // Constant-time equality.
  CHECK(piq_win::ConstantTimeEquals("abc123", "abc123"));
  CHECK(!piq_win::ConstantTimeEquals("abc123", "abc124"));
  CHECK(!piq_win::ConstantTimeEquals("abc123", "abc12"));
  CHECK(!piq_win::ConstantTimeEquals("", ""));
}

void TestKeyStemCompatAndReservedNames() {
  // v4.1.0 upgrade compatibility: periodiq_vault_dek stays verbatim!
  CHECK(piq_win::SanitizeKeyToWideStem("periodiq_vault_dek") ==
        L"periodiq_vault_dek");
  CHECK(piq_win::SanitizeKeyToWideStem("simple_key-01") == L"simple_key-01");

  // Windows reserved device names MUST be hashed.
  const char* reserved[] = {"con",  "CON",  "prn",  "aux",  "nul",
                            "com1", "COM9", "lpt1", "LPT9", "con.txt"};
  for (const char* name : reserved) {
    const std::wstring stem = piq_win::SanitizeKeyToWideStem(name);
    CHECK(stem.rfind(L"k_", 0) == 0);
    CHECK(stem.size() == 66);
  }

  // Old h_612e vs "a." collision eliminated.
  const std::wstring safe_h = piq_win::SanitizeKeyToWideStem("h_612e");
  const std::wstring dot_key = piq_win::SanitizeKeyToWideStem("a.");
  CHECK(safe_h == L"h_612e");
  CHECK(dot_key.rfind(L"k_", 0) == 0);
  CHECK(dot_key.size() == 66);
  CHECK(safe_h != dot_key);

  // Uppercase and >64 chars hashed.
  const std::wstring upper = piq_win::SanitizeKeyToWideStem("VaultKey");
  CHECK(upper.rfind(L"k_", 0) == 0 && upper.size() == 66);
  const std::string long_key(65, 'a');
  const std::wstring long_stem = piq_win::SanitizeKeyToWideStem(long_key);
  CHECK(long_stem.rfind(L"k_", 0) == 0 && long_stem.size() == 66);
}

void TestPathSecurityAndSandboxValidation() {
  CHECK(!piq_win::IsAbsoluteLocalDrivePath(L"\\\\server\\share\\app.db"));
  CHECK(!piq_win::IsAbsoluteLocalDrivePath(L"\\\\?\\UNC\\server\\share\\a"));
  CHECK(!piq_win::IsAbsoluteLocalDrivePath(L"relative\\app.db"));
  CHECK(!piq_win::IsAbsoluteLocalDrivePath(L"C:app.db"));
  CHECK(!piq_win::IsAbsoluteLocalDrivePath(L"C:\\dir\\app.db:stream"));
  CHECK(piq_win::IsAbsoluteLocalDrivePath(L"C:\\dir\\app.db"));

  const std::wstring temp_root = GetTempRootW();
  CHECK(!temp_root.empty());

  const std::wstring valid_sb =
      piq_win::JoinPath(temp_root, L"piq_win_test_12345678-abcd-ef01-234567");
  std::wstring canon_sb;
  CHECK(piq_win::ValidateSandboxRoot(valid_sb, temp_root, &canon_sb));
  CHECK(!piq_win::ValidateSandboxRoot(L"C:\\not_temp\\piq_win_test_12345678",
                                      temp_root, &canon_sb));
  CHECK(!piq_win::ValidateSandboxRoot(
      piq_win::JoinPath(temp_root, L"wrong_prefix_12345678"), temp_root,
      &canon_sb));
  CHECK(!piq_win::ValidateSandboxRoot(
      piq_win::JoinPath(temp_root, L"sub\\piq_win_test_12345678"), temp_root,
      &canon_sb));
  CHECK(!piq_win::ValidateSandboxRoot(
      piq_win::JoinPath(temp_root, L"piq_win_test_short"), temp_root,
      &canon_sb));

  // WIN-013 legacy override checks.
  const std::wstring ok_db =
      piq_win::JoinPath(piq_win::JoinPath(valid_sb, L"PeriodIQ"),
                        L"data\\app.db");
  CHECK(piq_win::IsValidLegacyDbOverridePath(ok_db, valid_sb));
  CHECK(!piq_win::IsValidLegacyDbOverridePath(
      L"\\\\evil\\share\\app.db", valid_sb));
  CHECK(!piq_win::IsValidLegacyDbOverridePath(
      piq_win::JoinPath(valid_sb, L"other.db"), valid_sb));
  CHECK(!piq_win::IsValidLegacyDbOverridePath(
      L"C:\\Windows\\System32\\app.db", valid_sb));
  CHECK(!piq_win::IsValidLegacyDbOverridePath(
      piq_win::JoinPath(valid_sb, L"..\\escape\\app.db"), valid_sb));

  // Offline URI checks.
  CHECK(piq_win::IsAllowedAppUri(L"https://appassets.periodiq.local/index.html"));
  CHECK(!piq_win::IsAllowedAppUri(L"https://example.com/"));
  CHECK(!piq_win::IsAllowedAppUri(
      L"https://appassets.periodiq.local.evil.com/index.html"));
  CHECK(!piq_win::IsAllowedAppUri(
      L"https://user@appassets.periodiq.local/index.html"));
  CHECK(!piq_win::IsAllowedAppUri(
      L"https://appassets.periodiq.local\\index.html"));

  // Static asset path traversal defense.
  ScopedTempDir web_dir(L"piq_ut_web_");
  CHECK(!web_dir.path.empty());
  const std::wstring index_file = piq_win::JoinPath(web_dir.path, L"index.html");
  CHECK(WriteRawFile(index_file, {'o', 'k'}));
  std::wstring resolved;
  std::wstring mime;
  CHECK(piq_win::ResolveStaticWebAssetPath(
      web_dir.path, L"https://appassets.periodiq.local/index.html", &resolved,
      &mime));
  CHECK(mime == L"text/html; charset=utf-8");
  CHECK(!piq_win::ResolveStaticWebAssetPath(
      web_dir.path, L"https://appassets.periodiq.local/../secret.txt",
      &resolved, &mime));
  CHECK(!piq_win::ResolveStaticWebAssetPath(
      web_dir.path, L"https://appassets.periodiq.local/%2e%2e/secret.txt",
      &resolved, &mime));

  CHECK(piq_win::IsValidThemeId("astral_night"));
  CHECK(!piq_win::IsValidThemeId("../bad"));
  CHECK(piq_win::IsAllowedLocale("zh-CN"));
  CHECK(!piq_win::IsAllowedLocale("fr-FR"));
}

void TestZeroAndDeleteHardLinkAndJunction() {
  ScopedTempDir tmp(L"piq_ut_wipe_");
  CHECK(!tmp.path.empty());

  // Hard-link physical zero-overwrite proof (WIN-004).
  const std::wstring file_a = piq_win::JoinPath(tmp.path, L"secret_a.bin");
  const std::wstring file_b = piq_win::JoinPath(tmp.path, L"secret_b.bin");
  const std::vector<uint8_t> secret(4096, 0xA5);
  CHECK(WriteRawFile(file_a, secret));
  CHECK(::CreateHardLinkW(file_b.c_str(), file_a.c_str(), nullptr) != FALSE);

  CHECK(piq_win::ZeroAndDeleteFile(file_a, false));
  CHECK(::GetFileAttributesW(file_a.c_str()) == INVALID_FILE_ATTRIBUTES);

  std::vector<uint8_t> b_after;
  int64_t b_size = 0;
  CHECK(piq_win::StreamReadFileCapped(file_b, 8192, &b_after, &b_size) ==
        piq_win::StreamReadStatus::kOk);
  CHECK(b_size == static_cast<int64_t>(secret.size()));
  bool all_zero = true;
  for (uint8_t byte : b_after) {
    if (byte != 0) all_zero = false;
  }
  CHECK(all_zero);

  // Read-only regular file must still zero and delete cleanly.
  const std::wstring ro_file = piq_win::JoinPath(tmp.path, L"ro.bin");
  CHECK(WriteRawFile(ro_file, {1, 2, 3, 4}));
  CHECK(::SetFileAttributesW(ro_file.c_str(), FILE_ATTRIBUTE_READONLY) != FALSE);
  CHECK(piq_win::ZeroAndDeleteFile(ro_file, false));
  CHECK(::GetFileAttributesW(ro_file.c_str()) == INVALID_FILE_ATTRIBUTES);

  // Missing file return semantics.
  const std::wstring missing = piq_win::JoinPath(tmp.path, L"nope.bin");
  CHECK(piq_win::ZeroAndDeleteFile(missing, true));
  CHECK(!piq_win::ZeroAndDeleteFile(missing, false));

  // Junction / reparse point MUST be refused without touching target!
  const std::wstring target_dir = piq_win::JoinPath(tmp.path, L"real_target");
  const std::wstring junction_dir = piq_win::JoinPath(tmp.path, L"junc_link");
  CHECK(::CreateDirectoryW(target_dir.c_str(), nullptr) != FALSE);
  const std::wstring victim_file = piq_win::JoinPath(target_dir, L"app.db");
  CHECK(WriteRawFile(victim_file, {'k', 'e', 'e', 'p'}));
  if (CreateDirectoryJunctionViaCmd(junction_dir, target_dir)) {
    CHECK(piq_win::IsReparsePointPath(junction_dir));
    CHECK(!piq_win::ZeroAndDeleteFile(junction_dir, false));
    CHECK(!piq_win::WriteFileAtomic(junction_dir, {'x'}));
    // Legacy DB override through junction parent MUST be rejected (WIN-013).
    const std::wstring via_junction =
        piq_win::JoinPath(junction_dir, L"app.db");
    CHECK(!piq_win::IsValidLegacyDbOverridePath(via_junction, tmp.path));
    CHECK(::GetFileAttributesW(victim_file.c_str()) != INVALID_FILE_ATTRIBUTES);
    ::RemoveDirectoryW(junction_dir.c_str());
  }
}

void TestWriteFileAtomicAndStreamCap() {
  ScopedTempDir tmp(L"piq_ut_io_");
  CHECK(!tmp.path.empty());

  const std::wstring target = piq_win::JoinPath(tmp.path, L"atomic.bin");
  const std::vector<uint8_t> first = {'h', 'e', 'l', 'l', 'o'};
  const std::vector<uint8_t> second = {'w', 'o', 'r', 'l', 'd', '!'};
  CHECK(piq_win::WriteFileAtomic(target, first));
  CHECK(piq_win::WriteFileAtomic(target, second));

  std::vector<uint8_t> read_back;
  int64_t actual = 0;
  CHECK(piq_win::StreamReadFileCapped(target, 64, &read_back, &actual) ==
        piq_win::StreamReadStatus::kOk);
  CHECK(read_back == second);

  // Confirm ZERO leftover .tmp files in directory.
  WIN32_FIND_DATAW fd{};
  HANDLE h = ::FindFirstFileW(
      piq_win::JoinPath(tmp.path, L"*.tmp").c_str(), &fd);
  CHECK(h == INVALID_HANDLE_VALUE);
  if (h != INVALID_HANDLE_VALUE) ::FindClose(h);

  // Enforce strict cap on streaming reader.
  CHECK(piq_win::StreamReadFileCapped(target, 5, &read_back, &actual) ==
        piq_win::StreamReadStatus::kTooLarge);
  CHECK(read_back.empty());
  CHECK(actual == 6);
  CHECK(piq_win::StreamReadFileCapped(
            piq_win::JoinPath(tmp.path, L"absent.bin"), 64, &read_back,
            &actual) == piq_win::StreamReadStatus::kNotFound);
}

void TestDpapiEntropyFallbackAndRaii() {
  const std::vector<uint8_t> secret = {0x11, 0x22, 0x33, 0x44, 0x55, 0x66};
  std::vector<uint8_t> ct;
  CHECK(piq_win::DpapiProtectWithEntropy(secret, "periodiq_vault_dek", &ct));
  CHECK(!ct.empty());

  // Right key decrypts without legacy fallback.
  std::vector<uint8_t> pt;
  bool used_legacy = true;
  CHECK(piq_win::DpapiUnprotectWithFallback(ct, "periodiq_vault_dek", &pt,
                                            &used_legacy));
  CHECK(!used_legacy);
  CHECK(pt == secret);

  // Wrong key MUST fail (cross-key swap blocked).
  std::vector<uint8_t> wrong_pt;
  CHECK(!piq_win::DpapiUnprotectWithFallback(ct, "other_key", &wrong_pt,
                                             &used_legacy));
  CHECK(wrong_pt.empty());

  // Legacy v4.1.0 blob (nullptr entropy) falls back cleanly and flags re-seal.
  std::vector<uint8_t> legacy_ct;
  CHECK(piq_win::DpapiProtectLegacyNoEntropy(secret, &legacy_ct));
  std::vector<uint8_t> legacy_pt;
  used_legacy = false;
  CHECK(piq_win::DpapiUnprotectWithFallback(legacy_ct, "periodiq_vault_dek",
                                            &legacy_pt, &used_legacy));
  CHECK(used_legacy);
  CHECK(legacy_pt == secret);

  // Re-sealed blob opens without fallback.
  std::vector<uint8_t> resealed_ct;
  CHECK(piq_win::DpapiProtectWithEntropy(legacy_pt, "periodiq_vault_dek",
                                         &resealed_ct));
  used_legacy = true;
  CHECK(piq_win::DpapiUnprotectWithFallback(resealed_ct, "periodiq_vault_dek",
                                            &pt, &used_legacy));
  CHECK(!used_legacy);
  CHECK(pt == secret);

  // RAII SecureClear helpers wipe buffers.
  piq_win::SecureClearBytes(&pt);
  CHECK(pt.empty());
  std::string s = "top-secret";
  piq_win::SecureClearString(&s);
  CHECK(s.empty());
}

void TestModalGuardReentrancy() {
  piq_win::ModalGuard guard;
  CHECK(guard.is_alive());
  CHECK(!guard.is_modal_active());
  const uint64_t e0 = guard.lock_epoch();
  CHECK(guard.CanCommitExport(e0));

  {
    piq_win::ModalScope outer(&guard);
    CHECK(guard.is_modal_active());
    CHECK(guard.modal_depth() == 1);
    {
      piq_win::ModalScope inner(&guard);
      CHECK(guard.modal_depth() == 2);
      CHECK(guard.DeferCloseIfModal());
      // Lock occurs while modal Save dialog is open.
      guard.BumpLockEpoch();
      CHECK(!guard.CanCommitExport(e0));
    }
    CHECK(guard.modal_depth() == 1);
    CHECK(!guard.ConsumeDeferredClose());
  }
  CHECK(guard.modal_depth() == 0);
  CHECK(guard.ConsumeDeferredClose());
  CHECK(!guard.ConsumeDeferredClose());

  guard.MarkDestroyed();
  CHECK(!guard.CanCommitExport(guard.lock_epoch()));
}

void TestFrameCalcAutoHideMargins() {
  const RECT full{0, 0, 1920, 1080};
  RECT r = piq_win::ComputeMaximizedWorkRect(full, {false, false, false, false});
  CHECK(r.left == 0 && r.top == 0 && r.right == 1920 && r.bottom == 1080);

  r = piq_win::ComputeMaximizedWorkRect(full, {true, false, false, false});
  CHECK(r.left == 1 && r.top == 0 && r.right == 1920 && r.bottom == 1080);

  r = piq_win::ComputeMaximizedWorkRect(full, {false, true, false, false});
  CHECK(r.left == 0 && r.top == 1 && r.right == 1920 && r.bottom == 1080);

  r = piq_win::ComputeMaximizedWorkRect(full, {false, false, true, false});
  CHECK(r.left == 0 && r.top == 0 && r.right == 1919 && r.bottom == 1080);

  r = piq_win::ComputeMaximizedWorkRect(full, {false, false, false, true});
  CHECK(r.left == 0 && r.top == 0 && r.right == 1920 && r.bottom == 1079);

  r = piq_win::ComputeMaximizedWorkRect(full, {true, true, true, true});
  CHECK(r.left == 1 && r.top == 1 && r.right == 1919 && r.bottom == 1079);

  const RECT tiny{10, 10, 12, 12};
  r = piq_win::ComputeMaximizedWorkRect(tiny, {true, true, true, true});
  CHECK(r.left <= r.right && r.top <= r.bottom);
}

void TestProcessFailedPolicyAndErrorMessages() {
  using piq_win_runner::DecideProcessFailedAction;
  using piq_win_runner::FormatInitErrorMessageForStage;
  using piq_win_runner::NextReloadCountAfterNavigation;
  using piq_win_runner::ProcessFailedAction;
  using piq_win_runner::ProcessFailedKind;

  // Browser process exit is ALWAYS fatal, locks vault, and clears queue.
  {
    const auto d = DecideProcessFailedAction(
        static_cast<int>(ProcessFailedKind::kBrowserProcessExited), 0);
    CHECK(d.action == ProcessFailedAction::kFatal);
    CHECK(d.lock_vault);
    CHECK(d.clear_bridge_queue);
  }

  // Recoverable kinds reload within bounded budget [0, 1] and fail closed at 2.
  const ProcessFailedKind recoverable[] = {
      ProcessFailedKind::kRenderProcessExited,
      ProcessFailedKind::kRenderProcessUnresponsive,
      ProcessFailedKind::kFrameRenderProcessExited,
      ProcessFailedKind::kUtilityProcessExited,
      ProcessFailedKind::kGpuProcessExited,
  };
  for (ProcessFailedKind k : recoverable) {
    const auto d0 = DecideProcessFailedAction(static_cast<int>(k), 0);
    CHECK(d0.action == ProcessFailedAction::kReload);
    CHECK(d0.lock_vault && d0.clear_bridge_queue);
    CHECK(d0.next_reload_count == 1);

    const auto d1 = DecideProcessFailedAction(static_cast<int>(k), 1);
    CHECK(d1.action == ProcessFailedAction::kReload);
    CHECK(d1.next_reload_count == 2);

    const auto d2 = DecideProcessFailedAction(static_cast<int>(k), 2);
    CHECK(d2.action == ProcessFailedAction::kFatal);
    CHECK(d2.next_reload_count == 2);
  }

  // Unrecoverable / unknown kinds fail closed immediately even at 0 reloads.
  const int fatal_kinds[] = {
      static_cast<int>(ProcessFailedKind::kSandboxHelperProcessExited),
      static_cast<int>(ProcessFailedKind::kPpapiPluginProcessExited),
      static_cast<int>(ProcessFailedKind::kPpapiBrokerProcessExited),
      static_cast<int>(ProcessFailedKind::kUnknownProcessExited),
      999,
  };
  for (int k : fatal_kinds) {
    const auto d = DecideProcessFailedAction(k, 0);
    CHECK(d.action == ProcessFailedAction::kFatal);
    CHECK(d.lock_vault && d.clear_bridge_queue);
  }

  // NavigationCompleted resets reload counter ONLY when IsSuccess == TRUE.
  CHECK(NextReloadCountAfterNavigation(2, true) == 0);
  CHECK(NextReloadCountAfterNavigation(2, false) == 2);
  CHECK(NextReloadCountAfterNavigation(1, false) == 1);

  // Stage-accurate trilingual error dialog text: never blame missing WebView2
  // Runtime on process_failed or flutter_engine crashes.
  for (const std::string& lang :
       std::vector<std::string>{"en", "zh-CN", "es"}) {
    const std::wstring proc_msg =
        FormatInitErrorMessageForStage("process_failed", lang);
    CHECK(!proc_msg.empty());
    CHECK(proc_msg.find(L"WebView2") == std::wstring::npos);
    CHECK(proc_msg.find(L"Runtime") == std::wstring::npos);

    const std::wstring eng_msg =
        FormatInitErrorMessageForStage("flutter_engine", lang);
    CHECK(!eng_msg.empty());
    CHECK(eng_msg.find(L"WebView2") == std::wstring::npos);
    CHECK(eng_msg.find(L"Runtime") == std::wstring::npos);

    const std::wstring init_msg =
        FormatInitErrorMessageForStage("create_env", lang);
    CHECK(init_msg.find(L"WebView2") != std::wstring::npos);
  }
}

void TestWebViewSettingsFailClosed() {
  using piq_win_runner::AreCriticalWebViewSettingsLocked;
  using piq_win_runner::WebViewSettingsCheck;

  WebViewSettingsCheck healthy_debug;
  healthy_debug.core_settings_ok = true;
  healthy_debug.autofill_off = true;
  healthy_debug.reputation_off = true;
  healthy_debug.live_in_private = true;
  healthy_debug.is_release_build = false;
  healthy_debug.release_devtools_locked = false;
  CHECK(AreCriticalWebViewSettingsLocked(healthy_debug));

  // Any single missing critical flag MUST fail closed.
  {
    auto c = healthy_debug;
    c.core_settings_ok = false;
    CHECK(!AreCriticalWebViewSettingsLocked(c));
  }
  {
    auto c = healthy_debug;
    c.autofill_off = false;
    CHECK(!AreCriticalWebViewSettingsLocked(c));
  }
  {
    auto c = healthy_debug;
    c.reputation_off = false;
    CHECK(!AreCriticalWebViewSettingsLocked(c));
  }
  {
    auto c = healthy_debug;
    c.live_in_private = false;
    CHECK(!AreCriticalWebViewSettingsLocked(c));
  }

  // Release build additionally requires DevTools + accelerator keys locked.
  WebViewSettingsCheck release = healthy_debug;
  release.is_release_build = true;
  release.release_devtools_locked = false;
  CHECK(!AreCriticalWebViewSettingsLocked(release));
  release.release_devtools_locked = true;
  CHECK(AreCriticalWebViewSettingsLocked(release));
}

void TestEndSessionShutdownPolicy() {
  using piq_win_runner::ShouldPerformEndSessionShutdown;

  // NEVER tear down in WM_QUERYENDSESSION or cancelled WM_ENDSESSION.
  CHECK(!ShouldPerformEndSessionShutdown(WM_QUERYENDSESSION, TRUE));
  CHECK(!ShouldPerformEndSessionShutdown(WM_QUERYENDSESSION, FALSE));
  CHECK(!ShouldPerformEndSessionShutdown(WM_ENDSESSION, FALSE));
  CHECK(!ShouldPerformEndSessionShutdown(WM_CLOSE, TRUE));
  // Teardown strictly in confirmed WM_ENDSESSION (wparam != FALSE).
  CHECK(ShouldPerformEndSessionShutdown(WM_ENDSESSION, TRUE));
}

void TestDynamicLongPathAndSiblingDll() {
  using piq_win_runner::BuildSiblingDllPath;
  using piq_win_runner::ResolveCurrentExecutablePath;
  using piq_win_runner::ResolveDynamicWidePath;

  // Simulate a 310-char (> MAX_PATH) executable path requiring buffer growth.
  std::wstring deep_dir = L"C:\\";
  for (int i = 0; i < 15; ++i) {
    deep_dir += L"segment_0123456789\\";
  }
  const std::wstring fake_exe = deep_dir + L"periodiq.exe";
  CHECK(fake_exe.size() > MAX_PATH);

  int attempts = 0;
  const std::wstring resolved = ResolveDynamicWidePath(
      [&](wchar_t* buf, DWORD cap) -> DWORD {
        ++attempts;
        if (cap <= fake_exe.size()) {
          std::wmemcpy(buf, fake_exe.c_str(), cap - 1);
          buf[cap - 1] = L'\0';
          ::SetLastError(ERROR_INSUFFICIENT_BUFFER);
          return cap;
        }
        std::wmemcpy(buf, fake_exe.c_str(), fake_exe.size() + 1);
        return static_cast<DWORD>(fake_exe.size());
      },
      MAX_PATH, 32768);
  CHECK(attempts >= 2);
  CHECK(resolved == fake_exe);

  const std::wstring dll_path = BuildSiblingDllPath(resolved, L"sqlite3mc.dll");
  CHECK(dll_path == deep_dir + L"sqlite3mc.dll");
  CHECK(dll_path.size() > MAX_PATH);

  CHECK(BuildSiblingDllPath(L"", L"sqlite3mc.dll").empty());
  CHECK(BuildSiblingDllPath(L"no_slash.exe", L"sqlite3mc.dll").empty());

  // Live executable path resolution on this CTest binary succeeds.
  const std::wstring live_exe = ResolveCurrentExecutablePath();
  CHECK(!live_exe.empty());
  CHECK(!BuildSiblingDllPath(live_exe, L"sqlite3mc.dll").empty());
}

void TestSecureZeroGuards() {
  using piq_win_runner::CoTaskMemWStringZeroGuard;
  using piq_win_runner::JsonFieldMapZeroGuard;
  using piq_win_runner::SecureZeroWideBuffer;
  using piq_win_runner::WStringZeroGuard;

  // Direct buffer scrub proof (UB-free verification that every wchar_t is 0).
  wchar_t raw_buf[16] = L"SecretPass#2026";
  SecureZeroWideBuffer(raw_buf, 15);
  bool all_zero = true;
  for (size_t i = 0; i < 15; ++i) {
    if (raw_buf[i] != L'\0') all_zero = false;
  }
  CHECK(all_zero);

  // WStringZeroGuard clears wide string on scope exit.
  std::wstring secret_w = L"bridge-token-and-passphrase-payload-0123456789";
  {
    WStringZeroGuard guard(&secret_w);
    CHECK(!secret_w.empty());
  }
  CHECK(secret_w.empty());

  // CoTaskMemWStringZeroGuard zeroes, frees, and nulls out COM string pointer.
  const wchar_t kSample[] = L"{\"passphrase\":\"Luna#Smoke2026!\"}";
  const size_t bytes = sizeof(kSample);
  LPWSTR co_str = static_cast<LPWSTR>(::CoTaskMemAlloc(bytes));
  CHECK(co_str != nullptr);
  if (co_str != nullptr) {
    std::memcpy(co_str, kSample, bytes);
    {
      CoTaskMemWStringZeroGuard co_guard(&co_str);
      CHECK(co_str != nullptr);
    }
    CHECK(co_str == nullptr);
  }

  // JsonFieldMapZeroGuard scrubs every parsed field's raw_slice & string_value.
  std::map<std::string, piq_win::JsonTopLevelField> fields;
  CHECK(piq_win::ParseTopLevelJsonObject(
      "{\"id\":\"r1\",\"bridgeToken\":\"tok-secret\",\"params\":{\"p\":\"pw\"}}",
      &fields));
  CHECK(fields.size() == 3);
  {
    JsonFieldMapZeroGuard<decltype(fields)> map_guard(&fields);
    CHECK(fields["bridgeToken"].string_value == "tok-secret");
  }
  CHECK(fields.empty());
}

void TestMinTrackSizeWorkAreaClamp() {
  using piq_win_runner::ComputeClampedMinTrackSize;

  // 1366x768 @ 150% DPI (work height 720 < scaled 900) MUST clamp Y to 720.
  {
    const RECT work{0, 0, 1366, 720};
    const POINT pt = ComputeClampedMinTrackSize(420, 600, 144, &work);
    CHECK(pt.x == 630);
    CHECK(pt.y == 720);
  }

  // 1920x1080 @ 200% DPI (work height 1000 < scaled 1200) MUST clamp Y to 1000.
  {
    const RECT work{0, 0, 1920, 1000};
    const POINT pt = ComputeClampedMinTrackSize(420, 600, 192, &work);
    CHECK(pt.x == 840);
    CHECK(pt.y == 1000);
  }

  // 1920x1080 @ 100% DPI (work 1920x1040) keeps exact (420, 600).
  {
    const RECT work{0, 0, 1920, 1040};
    const POINT pt = ComputeClampedMinTrackSize(420, 600, 96, &work);
    CHECK(pt.x == 420);
    CHECK(pt.y == 600);
  }

  // Tiny monitor (320x480 @ 100%) clamps both X and Y.
  {
    const RECT work{100, 50, 420, 530};
    const POINT pt = ComputeClampedMinTrackSize(420, 600, 96, &work);
    CHECK(pt.x == 320);
    CHECK(pt.y == 480);
  }

  // Null work rect and zero DPI degrade safely to 96 DPI unclamped.
  {
    const POINT pt = ComputeClampedMinTrackSize(420, 600, 0, nullptr);
    CHECK(pt.x == 420);
    CHECK(pt.y == 600);
  }
}

}  // namespace

int main() {
  TestUtfStrictAndTruncation();
  TestJsonDuplicateKeysAndSurrogates();
  TestKeyStemCompatAndReservedNames();
  TestPathSecurityAndSandboxValidation();
  TestZeroAndDeleteHardLinkAndJunction();
  TestWriteFileAtomicAndStreamCap();
  TestDpapiEntropyFallbackAndRaii();
  TestModalGuardReentrancy();
  TestFrameCalcAutoHideMargins();
  TestProcessFailedPolicyAndErrorMessages();
  TestWebViewSettingsFailClosed();
  TestEndSessionShutdownPolicy();
  TestDynamicLongPathAndSiblingDll();
  TestSecureZeroGuards();
  TestMinTrackSizeWorkAreaClamp();

  std::printf("periodiq_win_native_tests: %d checks passed, %d failed\n",
              g_passed, g_failed);
  return g_failed == 0 ? 0 : 1;
}
