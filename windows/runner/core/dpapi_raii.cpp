// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include "dpapi_raii.h"

#include <limits>

namespace piq_win {

namespace {

constexpr char kDpapiEntropyPrefix[] = "PeriodIQ.v4.SecureStore.v1:";

bool DpapiProtectRaw(const std::vector<uint8_t>& plaintext,
                     DATA_BLOB* entropy_blob,
                     std::vector<uint8_t>* out_ciphertext) {
  if (out_ciphertext == nullptr) {
    return false;
  }
  out_ciphertext->clear();
  if (plaintext.size() > static_cast<size_t>((std::numeric_limits<DWORD>::max)())) {
    return false;
  }

  uint8_t dummy = 0;
  DATA_BLOB in_blob{};
  in_blob.cbData = static_cast<DWORD>(plaintext.size());
  in_blob.pbData =
      plaintext.empty() ? &dummy : const_cast<uint8_t*>(plaintext.data());

  LocalBlobGuard out_blob;
  if (!::CryptProtectData(&in_blob, nullptr, entropy_blob, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, out_blob.get())) {
    return false;
  }
  if (out_blob.data() == nullptr && out_blob.size() > 0) {
    return false;
  }
  if (out_blob.size() > 0) {
    out_ciphertext->assign(out_blob.data(), out_blob.data() + out_blob.size());
  }
  return true;
}

bool DpapiUnprotectRaw(const std::vector<uint8_t>& ciphertext,
                       DATA_BLOB* entropy_blob,
                       std::vector<uint8_t>* out_plaintext) {
  if (out_plaintext == nullptr || ciphertext.empty() ||
      ciphertext.size() > static_cast<size_t>((std::numeric_limits<DWORD>::max)())) {
    return false;
  }
  out_plaintext->clear();

  DATA_BLOB in_blob{};
  in_blob.cbData = static_cast<DWORD>(ciphertext.size());
  in_blob.pbData = const_cast<uint8_t*>(ciphertext.data());

  LocalBlobGuard out_blob;
  if (!::CryptUnprotectData(&in_blob, nullptr, entropy_blob, nullptr, nullptr,
                            CRYPTPROTECT_UI_FORBIDDEN, out_blob.get())) {
    return false;
  }
  if (out_blob.data() == nullptr && out_blob.size() > 0) {
    return false;
  }
  if (out_blob.size() > 0) {
    out_plaintext->assign(out_blob.data(), out_blob.data() + out_blob.size());
  }
  return true;
}

}  // namespace

LocalBlobGuard::~LocalBlobGuard() noexcept {
  reset();
}

LocalBlobGuard::LocalBlobGuard(LocalBlobGuard&& other) noexcept
    : blob_(other.blob_) {
  other.blob_.cbData = 0;
  other.blob_.pbData = nullptr;
}

LocalBlobGuard& LocalBlobGuard::operator=(LocalBlobGuard&& other) noexcept {
  if (this != &other) {
    reset();
    blob_ = other.blob_;
    other.blob_.cbData = 0;
    other.blob_.pbData = nullptr;
  }
  return *this;
}

void LocalBlobGuard::reset() noexcept {
  if (blob_.pbData != nullptr) {
    if (blob_.cbData > 0) {
      ::SecureZeroMemory(blob_.pbData, blob_.cbData);
    }
    ::LocalFree(blob_.pbData);
    blob_.pbData = nullptr;
  }
  blob_.cbData = 0;
}

ByteVectorZeroGuard::~ByteVectorZeroGuard() noexcept {
  SecureClearBytes(target_);
}

StringZeroGuard::~StringZeroGuard() noexcept {
  SecureClearString(target_);
}

void SecureClearBytes(std::vector<uint8_t>* target) noexcept {
  if (target == nullptr) {
    return;
  }
  if (!target->empty()) {
    ::SecureZeroMemory(target->data(), target->size());
    target->clear();
  }
}

void SecureClearString(std::string* target) noexcept {
  if (target == nullptr) {
    return;
  }
  if (!target->empty()) {
    ::SecureZeroMemory(target->data(), target->size());
    target->clear();
  }
}

std::vector<uint8_t> BuildDpapiEntropy(const std::string& key_name) {
  std::vector<uint8_t> entropy;
  const size_t prefix_len = sizeof(kDpapiEntropyPrefix) - 1;
  entropy.reserve(prefix_len + key_name.size());
  entropy.insert(entropy.end(), kDpapiEntropyPrefix,
                 kDpapiEntropyPrefix + prefix_len);
  entropy.insert(entropy.end(), key_name.begin(), key_name.end());
  return entropy;
}

bool DpapiProtectWithEntropy(const std::vector<uint8_t>& plaintext,
                             const std::string& key_name,
                             std::vector<uint8_t>* out_ciphertext) {
  if (key_name.empty()) {
    return false;
  }
  std::vector<uint8_t> entropy = BuildDpapiEntropy(key_name);
  ByteVectorZeroGuard entropy_guard(&entropy);
  DATA_BLOB entropy_blob{};
  entropy_blob.cbData = static_cast<DWORD>(entropy.size());
  entropy_blob.pbData = entropy.data();
  return DpapiProtectRaw(plaintext, &entropy_blob, out_ciphertext);
}

bool DpapiProtectLegacyNoEntropy(const std::vector<uint8_t>& plaintext,
                                 std::vector<uint8_t>* out_ciphertext) {
  return DpapiProtectRaw(plaintext, nullptr, out_ciphertext);
}

bool DpapiUnprotectWithFallback(const std::vector<uint8_t>& ciphertext,
                                const std::string& key_name,
                                std::vector<uint8_t>* out_plaintext,
                                bool* out_used_legacy_entropy) {
  if (out_used_legacy_entropy != nullptr) {
    *out_used_legacy_entropy = false;
  }
  if (out_plaintext == nullptr || key_name.empty() || ciphertext.empty()) {
    return false;
  }
  std::vector<uint8_t> entropy = BuildDpapiEntropy(key_name);
  ByteVectorZeroGuard entropy_guard(&entropy);
  DATA_BLOB entropy_blob{};
  entropy_blob.cbData = static_cast<DWORD>(entropy.size());
  entropy_blob.pbData = entropy.data();

  if (DpapiUnprotectRaw(ciphertext, &entropy_blob, out_plaintext)) {
    return true;
  }
  // One-shot v4.1.0 upgrade fallback: attempt legacy nullptr entropy.
  if (DpapiUnprotectRaw(ciphertext, nullptr, out_plaintext)) {
    if (out_used_legacy_entropy != nullptr) {
      *out_used_legacy_entropy = true;
    }
    return true;
  }
  return false;
}

}  // namespace piq_win
