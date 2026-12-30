// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include "win_utf.h"

#include <windows.h>

#include <cwchar>
#include <limits>

namespace piq_win {

bool MeasureUtf8LengthCapped(const std::wstring& wide,
                             size_t max_bytes,
                             size_t* out_utf8_bytes) {
  if (out_utf8_bytes != nullptr) {
    *out_utf8_bytes = 0;
  }
  if (wide.empty()) {
    return true;
  }
  // Each UTF-16 code unit produces at most 3 UTF-8 bytes (surrogate pairs:
  // 2 code units -> 4 bytes). Avoid passing huge lengths exceeding int max.
  if (wide.size() > static_cast<size_t>((std::numeric_limits<int>::max)()) ||
      wide.size() > max_bytes) {
    // Even if all ASCII, |wide.size()| bytes exceeds |max_bytes| only when
    // wide has >= max_bytes + 1 BMP chars (surrogates yield 2 bytes per unit).
    // Only reject unconditionally when even 2 bytes/unit? Wait: BMP is >=1 byte
    // per code unit and surrogate pair is 4 bytes per 2 code units = 2 B/unit.
    // So UTF-8 byte length is always >= wide.size()!
    return false;
  }
  const int needed = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, wide.data(), static_cast<int>(wide.size()),
      nullptr, 0, nullptr, nullptr);
  if (needed <= 0) {
    return false;
  }
  const size_t byte_len = static_cast<size_t>(needed);
  if (byte_len > max_bytes) {
    return false;
  }
  if (out_utf8_bytes != nullptr) {
    *out_utf8_bytes = byte_len;
  }
  return true;
}

std::string WideToUtf8Strict(const std::wstring& wide) {
  if (wide.empty() ||
      wide.size() > static_cast<size_t>((std::numeric_limits<int>::max)())) {
    return {};
  }
  const int in_len = static_cast<int>(wide.size());
  const int needed = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, wide.data(), in_len, nullptr, 0, nullptr,
      nullptr);
  if (needed <= 0) {
    return {};
  }
  std::string out(static_cast<size_t>(needed), '\0');
  const int written = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, wide.data(), in_len, out.data(), needed,
      nullptr, nullptr);
  if (written != needed) {
    return {};
  }
  return out;
}

std::string WideToUtf8Strict(const wchar_t* wide, size_t max_chars) {
  if (wide == nullptr || max_chars == 0) {
    return {};
  }
  const size_t bounded = (max_chars >
                          static_cast<size_t>((std::numeric_limits<int>::max)()))
                             ? static_cast<size_t>((std::numeric_limits<int>::max)())
                             : max_chars;
  const size_t len = wcsnlen(wide, bounded);
  if (len == 0) {
    return {};
  }
  const int in_len = static_cast<int>(len);
  const int needed = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, wide, in_len, nullptr, 0, nullptr,
      nullptr);
  if (needed <= 0) {
    return {};
  }
  std::string out(static_cast<size_t>(needed), '\0');
  const int written = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, wide, in_len, out.data(), needed, nullptr,
      nullptr);
  if (written != needed) {
    return {};
  }
  return out;
}

std::wstring Utf8ToWideStrict(const std::string& utf8) {
  if (utf8.empty() ||
      utf8.size() > static_cast<size_t>((std::numeric_limits<int>::max)())) {
    return {};
  }
  const int in_len = static_cast<int>(utf8.size());
  const int needed = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), in_len, nullptr, 0);
  if (needed <= 0) {
    return {};
  }
  std::wstring out(static_cast<size_t>(needed), L'\0');
  const int written = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(), in_len, out.data(), needed);
  if (written != needed) {
    return {};
  }
  return out;
}

void CopyWideTruncatedSafe(wchar_t* dest,
                           size_t dest_count,
                           const std::wstring& src) noexcept {
  if (dest == nullptr || dest_count == 0) {
    return;
  }
  const size_t max_copy = dest_count - 1;
  size_t copy_len = src.size() < max_copy ? src.size() : max_copy;
  // Never bisect a UTF-16 surrogate pair at the truncation boundary.
  if (copy_len > 0 && copy_len < src.size()) {
    const wchar_t last = src[copy_len - 1];
    if (last >= 0xD800 && last <= 0xDBFF) {
      --copy_len;
    }
  }
  if (copy_len > 0) {
    std::wmemcpy(dest, src.data(), copy_len);
  }
  dest[copy_len] = L'\0';
}

bool AppendUnicodeScalarUtf8(unsigned int codepoint, std::string* out) {
  if (out == nullptr) {
    return false;
  }
  if (codepoint > 0x10FFFFu ||
      (codepoint >= 0xD800u && codepoint <= 0xDFFFu)) {
    return false;
  }
  if (codepoint <= 0x7Fu) {
    out->push_back(static_cast<char>(codepoint));
  } else if (codepoint <= 0x7FFu) {
    out->push_back(static_cast<char>(0xC0u | ((codepoint >> 6) & 0x1Fu)));
    out->push_back(static_cast<char>(0x80u | (codepoint & 0x3Fu)));
  } else if (codepoint <= 0xFFFFu) {
    out->push_back(static_cast<char>(0xE0u | ((codepoint >> 12) & 0x0Fu)));
    out->push_back(static_cast<char>(0x80u | ((codepoint >> 6) & 0x3Fu)));
    out->push_back(static_cast<char>(0x80u | (codepoint & 0x3Fu)));
  } else {
    out->push_back(static_cast<char>(0xF0u | ((codepoint >> 18) & 0x07u)));
    out->push_back(static_cast<char>(0x80u | ((codepoint >> 12) & 0x3Fu)));
    out->push_back(static_cast<char>(0x80u | ((codepoint >> 6) & 0x3Fu)));
    out->push_back(static_cast<char>(0x80u | (codepoint & 0x3Fu)));
  }
  return true;
}

}  // namespace piq_win
