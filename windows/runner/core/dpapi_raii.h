// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#ifndef RUNNER_CORE_DPAPI_RAII_H_
#define RUNNER_CORE_DPAPI_RAII_H_

#include <windows.h>
#include <wincrypt.h>

#include <cstdint>
#include <string>
#include <vector>

namespace piq_win {

// RAII owner for Win32 DPAPI DATA_BLOB buffers allocated via LocalAlloc.
// Unconditionally zeroes memory via SecureZeroMemory before calling LocalFree.
class LocalBlobGuard {
 public:
  LocalBlobGuard() noexcept = default;
  ~LocalBlobGuard() noexcept;

  LocalBlobGuard(const LocalBlobGuard&) = delete;
  LocalBlobGuard& operator=(const LocalBlobGuard&) = delete;

  LocalBlobGuard(LocalBlobGuard&& other) noexcept;
  LocalBlobGuard& operator=(LocalBlobGuard&& other) noexcept;

  DATA_BLOB* get() noexcept { return &blob_; }
  const DATA_BLOB* get() const noexcept { return &blob_; }
  uint8_t* data() const noexcept { return blob_.pbData; }
  DWORD size() const noexcept { return blob_.cbData; }

  void reset() noexcept;

 private:
  DATA_BLOB blob_{};
};

// Zeroes a std::vector<uint8_t> on scope exit.
class ByteVectorZeroGuard {
 public:
  explicit ByteVectorZeroGuard(std::vector<uint8_t>* target) noexcept
      : target_(target) {}
  ~ByteVectorZeroGuard() noexcept;

  ByteVectorZeroGuard(const ByteVectorZeroGuard&) = delete;
  ByteVectorZeroGuard& operator=(const ByteVectorZeroGuard&) = delete;

 private:
  std::vector<uint8_t>* target_ = nullptr;
};

// Zeroes a std::string's internal buffer on scope exit.
class StringZeroGuard {
 public:
  explicit StringZeroGuard(std::string* target) noexcept : target_(target) {}
  ~StringZeroGuard() noexcept;

  StringZeroGuard(const StringZeroGuard&) = delete;
  StringZeroGuard& operator=(const StringZeroGuard&) = delete;

 private:
  std::string* target_ = nullptr;
};

// Securely wipes a byte vector in-place (safe when empty).
void SecureClearBytes(std::vector<uint8_t>* target) noexcept;

// Securely wipes a std::string in-place (safe when empty).
void SecureClearString(std::string* target) noexcept;

// Builds the deterministic DPAPI optional entropy byte sequence bound to
// |key_name| (prevents cross-key blob swapping).
std::vector<uint8_t> BuildDpapiEntropy(const std::string& key_name);

// Encrypts |plaintext| using Win32 DPAPI (current user scope, UI forbidden)
// with key-name optional entropy.
bool DpapiProtectWithEntropy(const std::vector<uint8_t>& plaintext,
                             const std::string& key_name,
                             std::vector<uint8_t>* out_ciphertext);

// Encrypts |plaintext| using Win32 DPAPI with legacy nullptr entropy.
// Used ONLY by tests verifying v4.1.0 upgrade fallback compatibility.
bool DpapiProtectLegacyNoEntropy(const std::vector<uint8_t>& plaintext,
                                 std::vector<uint8_t>* out_ciphertext);

// Decrypts |ciphertext| using key-name entropy FIRST; if that fails, falls
// back ONCE to legacy nullptr entropy (v4.1.0 upgrade compatibility,
// SEAM1-003 / ERR-11). Sets |*out_used_legacy_entropy| when fallback succeeds
// so callers can transparently re-seal in-place.
bool DpapiUnprotectWithFallback(const std::vector<uint8_t>& ciphertext,
                                const std::string& key_name,
                                std::vector<uint8_t>* out_plaintext,
                                bool* out_used_legacy_entropy);

}  // namespace piq_win

#endif  // RUNNER_CORE_DPAPI_RAII_H_
