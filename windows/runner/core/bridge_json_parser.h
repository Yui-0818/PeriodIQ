// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#ifndef RUNNER_CORE_BRIDGE_JSON_PARSER_H_
#define RUNNER_CORE_BRIDGE_JSON_PARSER_H_

#include <cstddef>
#include <map>
#include <string>

namespace piq_win {

constexpr size_t kMaxBridgeMessageUtf8Bytes = 32U * 1024U * 1024U;
constexpr int kMaxJsonNestingDepth = 128;

struct JsonTopLevelField {
  std::string raw_slice;
  std::string string_value;
  bool is_string = false;
  bool is_null = false;
};

std::string EscapeJsonStringContents(const std::string& raw);
std::string JsonQuoteString(const std::string& raw);
std::string MakeSyntheticBridgeErrorJson(const std::string& req_id,
                                         const std::string& code,
                                         const std::string& message);

bool ConstantTimeEquals(const std::string& a, const std::string& b) noexcept;

// Strict RFC-8259 string parser decoding UTF-16 surrogate pairs into valid
// 4-byte UTF-8, rejecting lone surrogates, unescaped control chars, and
// unknown escape sequences (WIN-014).
bool ParseJsonStringStrict(const std::string& s,
                           size_t* pos,
                           std::string* out);

// Strictly parses a top-level JSON object:
// - enforces UTF-8 byte cap (|max_utf8_bytes|, default 32 MiB)
// - enforces nesting depth cap (|kMaxJsonNestingDepth|)
// - rejects duplicate keys at every object scope (eliminates first-wins vs
//   last-wins differential attacks, WIN-014)
// - rejects trailing garbage after the closing '}'
bool ParseTopLevelJsonObject(
    const std::string& json,
    std::map<std::string, JsonTopLevelField>* out_fields,
    size_t max_utf8_bytes = kMaxBridgeMessageUtf8Bytes);

// Convenience lookup backed by ParseTopLevelJsonObject so duplicate keys and
// malformed JSON always fail closed (return false).
bool FindUniqueTopLevelJsonField(const std::string& json,
                                 const std::string& target_key,
                                 std::string* out_raw_slice,
                                 std::string* out_string_val,
                                 bool* out_is_string,
                                 bool* out_is_null);

}  // namespace piq_win

#endif  // RUNNER_CORE_BRIDGE_JSON_PARSER_H_
