// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#ifndef RUNNER_CORE_WIN_UTF_H_
#define RUNNER_CORE_WIN_UTF_H_

#include <cstddef>
#include <string>

namespace piq_win {

// Computes the exact UTF-8 byte count for |wide| without allocating.
// Returns false on invalid UTF-16 (lone surrogates) or when the required size
// exceeds |max_bytes|.
bool MeasureUtf8LengthCapped(const std::wstring& wide,
                             size_t max_bytes,
                             size_t* out_utf8_bytes);

// Strict UTF-16 -> UTF-8 conversion using WC_ERR_INVALID_CHARS.
// Returns empty string on invalid input or failure.
std::string WideToUtf8Strict(const std::wstring& wide);

// Strict UTF-16 -> UTF-8 conversion for null-terminated strings bounded by
// |max_chars| (defaults to UNICODE_STRING_MAX_CHARS / 32767).
std::string WideToUtf8Strict(const wchar_t* wide,
                             size_t max_chars = 32767);

// Strict UTF-8 -> UTF-16 conversion using MB_ERR_INVALID_CHARS.
// Returns empty string on invalid input or failure.
std::wstring Utf8ToWideStrict(const std::string& utf8);

// Copies |src| into fixed buffer |dest| (size |dest_count| wchar_ts), always
// null-terminating and never bisecting a UTF-16 surrogate pair.
void CopyWideTruncatedSafe(wchar_t* dest,
                           size_t dest_count,
                           const std::wstring& src) noexcept;

// Encodes a single Unicode scalar value (0x0000..0x10FFFF, excluding
// surrogates 0xD800..0xDFFF) as UTF-8 bytes appended to |out|.
// Returns false if |codepoint| is not a valid Unicode scalar value.
bool AppendUnicodeScalarUtf8(unsigned int codepoint, std::string* out);

}  // namespace piq_win

#endif  // RUNNER_CORE_WIN_UTF_H_
