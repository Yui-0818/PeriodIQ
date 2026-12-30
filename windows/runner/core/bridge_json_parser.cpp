// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#include "bridge_json_parser.h"

#include <cstdio>
#include <unordered_set>

#include "win_utf.h"

namespace piq_win {

namespace {

void SkipWs(const std::string& s, size_t* pos) noexcept {
  while (*pos < s.size()) {
    const char c = s[*pos];
    if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
      ++(*pos);
    } else {
      break;
    }
  }
}

bool ParseHex4(const std::string& s, size_t pos, unsigned int* out) noexcept {
  if (pos + 4 > s.size()) {
    return false;
  }
  unsigned int code = 0;
  for (size_t k = 0; k < 4; ++k) {
    const char h = s[pos + k];
    code <<= 4;
    if (h >= '0' && h <= '9') {
      code |= static_cast<unsigned int>(h - '0');
    } else if (h >= 'a' && h <= 'f') {
      code |= static_cast<unsigned int>(h - 'a' + 10);
    } else if (h >= 'A' && h <= 'F') {
      code |= static_cast<unsigned int>(h - 'A' + 10);
    } else {
      return false;
    }
  }
  *out = code;
  return true;
}

bool MatchLiteral(const std::string& s,
                  size_t* pos,
                  const char* lit,
                  size_t len) noexcept {
  if (*pos + len > s.size()) {
    return false;
  }
  for (size_t i = 0; i < len; ++i) {
    if (s[*pos + i] != lit[i]) {
      return false;
    }
  }
  *pos += len;
  return true;
}

bool ParseNumberStrict(const std::string& s, size_t* pos) noexcept {
  const size_t start = *pos;
  if (*pos < s.size() && s[*pos] == '-') {
    ++(*pos);
  }
  if (*pos >= s.size()) {
    return false;
  }
  if (s[*pos] == '0') {
    ++(*pos);
  } else if (s[*pos] >= '1' && s[*pos] <= '9') {
    while (*pos < s.size() && s[*pos] >= '0' && s[*pos] <= '9') {
      ++(*pos);
    }
  } else {
    return false;
  }
  if (*pos < s.size() && s[*pos] == '.') {
    ++(*pos);
    if (*pos >= s.size() || s[*pos] < '0' || s[*pos] > '9') {
      return false;
    }
    while (*pos < s.size() && s[*pos] >= '0' && s[*pos] <= '9') {
      ++(*pos);
    }
  }
  if (*pos < s.size() && (s[*pos] == 'e' || s[*pos] == 'E')) {
    ++(*pos);
    if (*pos < s.size() && (s[*pos] == '+' || s[*pos] == '-')) {
      ++(*pos);
    }
    if (*pos >= s.size() || s[*pos] < '0' || s[*pos] > '9') {
      return false;
    }
    while (*pos < s.size() && s[*pos] >= '0' && s[*pos] <= '9') {
      ++(*pos);
    }
  }
  return *pos > start;
}

bool ValidateJsonValue(const std::string& s, size_t* pos, int depth) {
  if (depth > kMaxJsonNestingDepth) {
    return false;
  }
  SkipWs(s, pos);
  if (*pos >= s.size()) {
    return false;
  }
  const char c = s[*pos];
  if (c == '"') {
    return ParseJsonStringStrict(s, pos, nullptr);
  }
  if (c == 't') {
    return MatchLiteral(s, pos, "true", 4);
  }
  if (c == 'f') {
    return MatchLiteral(s, pos, "false", 5);
  }
  if (c == 'n') {
    return MatchLiteral(s, pos, "null", 4);
  }
  if (c == '-' || (c >= '0' && c <= '9')) {
    return ParseNumberStrict(s, pos);
  }
  if (c == '[') {
    ++(*pos);
    SkipWs(s, pos);
    if (*pos < s.size() && s[*pos] == ']') {
      ++(*pos);
      return true;
    }
    for (;;) {
      if (!ValidateJsonValue(s, pos, depth + 1)) {
        return false;
      }
      SkipWs(s, pos);
      if (*pos >= s.size()) {
        return false;
      }
      if (s[*pos] == ']') {
        ++(*pos);
        return true;
      }
      if (s[*pos] != ',') {
        return false;
      }
      ++(*pos);
    }
  }
  if (c == '{') {
    ++(*pos);
    SkipWs(s, pos);
    if (*pos < s.size() && s[*pos] == '}') {
      ++(*pos);
      return true;
    }
    std::unordered_set<std::string> seen_keys;
    for (;;) {
      SkipWs(s, pos);
      std::string key;
      if (!ParseJsonStringStrict(s, pos, &key)) {
        return false;
      }
      if (!seen_keys.insert(key).second) {
        return false;  // Duplicate key rejected!
      }
      SkipWs(s, pos);
      if (*pos >= s.size() || s[*pos] != ':') {
        return false;
      }
      ++(*pos);
      if (!ValidateJsonValue(s, pos, depth + 1)) {
        return false;
      }
      SkipWs(s, pos);
      if (*pos >= s.size()) {
        return false;
      }
      if (s[*pos] == '}') {
        ++(*pos);
        return true;
      }
      if (s[*pos] != ',') {
        return false;
      }
      ++(*pos);
    }
  }
  return false;
}

}  // namespace

std::string EscapeJsonStringContents(const std::string& raw) {
  std::string out;
  out.reserve(raw.size() + 16);
  for (size_t i = 0; i < raw.size(); ++i) {
    const unsigned char c = static_cast<unsigned char>(raw[i]);
    switch (c) {
      case '"':
        out += "\\\"";
        break;
      case '\\':
        out += "\\\\";
        break;
      case '\b':
        out += "\\b";
        break;
      case '\f':
        out += "\\f";
        break;
      case '\n':
        out += "\\n";
        break;
      case '\r':
        out += "\\r";
        break;
      case '\t':
        out += "\\t";
        break;
      case '<':
        out += "\\u003c";
        break;
      case '>':
        out += "\\u003e";
        break;
      case '&':
        out += "\\u0026";
        break;
      default:
        // Escape UTF-8 U+2028 (E2 80 A8) and U+2029 (E2 80 A9) for JS safety.
        if (c == 0xE2 && i + 2 < raw.size() &&
            static_cast<unsigned char>(raw[i + 1]) == 0x80) {
          const unsigned char b2 = static_cast<unsigned char>(raw[i + 2]);
          if (b2 == 0xA8) {
            out += "\\u2028";
            i += 2;
            break;
          }
          if (b2 == 0xA9) {
            out += "\\u2029";
            i += 2;
            break;
          }
        }
        if (c < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned>(c));
          out += buf;
        } else {
          out += static_cast<char>(c);
        }
        break;
    }
  }
  return out;
}

std::string JsonQuoteString(const std::string& raw) {
  return "\"" + EscapeJsonStringContents(raw) + "\"";
}

std::string MakeSyntheticBridgeErrorJson(const std::string& req_id,
                                         const std::string& code,
                                         const std::string& message) {
  return "{\"id\":" + JsonQuoteString(req_id) +
         ",\"ok\":false,\"error\":{\"code\":" + JsonQuoteString(code) +
         ",\"message\":" + JsonQuoteString(message) + "}}";
}

bool ConstantTimeEquals(const std::string& a, const std::string& b) noexcept {
  if (a.size() != b.size() || a.empty()) {
    return false;
  }
  volatile unsigned char diff = 0;
  for (size_t i = 0; i < a.size(); ++i) {
    diff |= static_cast<unsigned char>(a[i]) ^
            static_cast<unsigned char>(b[i]);
  }
  return diff == 0;
}

bool ParseJsonStringStrict(const std::string& s,
                           size_t* pos,
                           std::string* out) {
  if (pos == nullptr || *pos >= s.size() || s[*pos] != '"') {
    return false;
  }
  ++(*pos);
  std::string result;
  while (*pos < s.size()) {
    const unsigned char c = static_cast<unsigned char>(s[(*pos)++]);
    if (c == '"') {
      if (out != nullptr) {
        *out = std::move(result);
      }
      return true;
    }
    if (c < 0x20) {
      return false;  // RFC-8259 forbids unescaped control characters.
    }
    if (c == '\\') {
      if (*pos >= s.size()) {
        return false;
      }
      const char esc = s[(*pos)++];
      switch (esc) {
        case '"':
          result.push_back('"');
          break;
        case '\\':
          result.push_back('\\');
          break;
        case '/':
          result.push_back('/');
          break;
        case 'b':
          result.push_back('\b');
          break;
        case 'f':
          result.push_back('\f');
          break;
        case 'n':
          result.push_back('\n');
          break;
        case 'r':
          result.push_back('\r');
          break;
        case 't':
          result.push_back('\t');
          break;
        case 'u': {
          unsigned int code = 0;
          if (!ParseHex4(s, *pos, &code)) {
            return false;
          }
          *pos += 4;
          if (code >= 0xD800u && code <= 0xDBFFu) {
            // High surrogate MUST be immediately followed by \uXXXX low pair.
            if (*pos + 6 > s.size() || s[*pos] != '\\' || s[*pos + 1] != 'u') {
              return false;
            }
            unsigned int low = 0;
            if (!ParseHex4(s, *pos + 2, &low) || low < 0xDC00u ||
                low > 0xDFFFu) {
              return false;
            }
            *pos += 6;
            const unsigned int scalar =
                0x10000u + (((code - 0xD800u) << 10) | (low - 0xDC00u));
            if (!AppendUnicodeScalarUtf8(scalar, &result)) {
              return false;
            }
          } else if (code >= 0xDC00u && code <= 0xDFFFu) {
            return false;  // Unpaired low surrogate rejected.
          } else {
            if (!AppendUnicodeScalarUtf8(code, &result)) {
              return false;
            }
          }
          break;
        }
        default:
          return false;  // Unknown escape sequence rejected per RFC-8259.
      }
    } else {
      result.push_back(static_cast<char>(c));
    }
  }
  return false;
}

bool ParseTopLevelJsonObject(
    const std::string& json,
    std::map<std::string, JsonTopLevelField>* out_fields,
    size_t max_utf8_bytes) {
  if (out_fields != nullptr) {
    out_fields->clear();
  }
  if (json.size() > max_utf8_bytes) {
    return false;
  }
  size_t pos = 0;
  SkipWs(json, &pos);
  if (pos >= json.size() || json[pos] != '{') {
    return false;
  }
  ++pos;
  SkipWs(json, &pos);

  std::map<std::string, JsonTopLevelField> parsed;
  if (pos < json.size() && json[pos] == '}') {
    ++pos;
    SkipWs(json, &pos);
    if (pos != json.size()) {
      return false;
    }
    if (out_fields != nullptr) {
      *out_fields = std::move(parsed);
    }
    return true;
  }

  for (;;) {
    SkipWs(json, &pos);
    std::string key;
    if (!ParseJsonStringStrict(json, &pos, &key)) {
      return false;
    }
    if (parsed.find(key) != parsed.end()) {
      return false;  // Duplicate top-level key rejected!
    }
    SkipWs(json, &pos);
    if (pos >= json.size() || json[pos] != ':') {
      return false;
    }
    ++pos;
    SkipWs(json, &pos);
    if (pos >= json.size()) {
      return false;
    }

    JsonTopLevelField field;
    const size_t val_start = pos;
    if (json[pos] == '"') {
      std::string str_val;
      if (!ParseJsonStringStrict(json, &pos, &str_val)) {
        return false;
      }
      field.is_string = true;
      field.string_value = std::move(str_val);
      field.raw_slice = json.substr(val_start, pos - val_start);
    } else {
      if (!ValidateJsonValue(json, &pos, 1)) {
        return false;
      }
      field.raw_slice = json.substr(val_start, pos - val_start);
      field.is_null = (field.raw_slice == "null");
    }
    parsed.emplace(std::move(key), std::move(field));

    SkipWs(json, &pos);
    if (pos >= json.size()) {
      return false;
    }
    if (json[pos] == '}') {
      ++pos;
      break;
    }
    if (json[pos] != ',') {
      return false;
    }
    ++pos;
  }

  SkipWs(json, &pos);
  if (pos != json.size()) {
    return false;
  }
  if (out_fields != nullptr) {
    *out_fields = std::move(parsed);
  }
  return true;
}

bool FindUniqueTopLevelJsonField(const std::string& json,
                                 const std::string& target_key,
                                 std::string* out_raw_slice,
                                 std::string* out_string_val,
                                 bool* out_is_string,
                                 bool* out_is_null) {
  std::map<std::string, JsonTopLevelField> fields;
  if (!ParseTopLevelJsonObject(json, &fields)) {
    return false;
  }
  const auto it = fields.find(target_key);
  if (it == fields.end()) {
    return false;
  }
  if (out_raw_slice != nullptr) {
    *out_raw_slice = it->second.raw_slice;
  }
  if (out_string_val != nullptr) {
    *out_string_val = it->second.string_value;
  }
  if (out_is_string != nullptr) {
    *out_is_string = it->second.is_string;
  }
  if (out_is_null != nullptr) {
    *out_is_null = it->second.is_null;
  }
  return true;
}

}  // namespace piq_win
