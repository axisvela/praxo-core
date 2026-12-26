#pragma once

#include <cstddef>
#include <initializer_list>
#include <optional>
#include <string>
#include <vector>

#include "praxo/contract04_config.hpp"
#include "praxo/json.hpp"

namespace praxo::contract04::detail {

inline constexpr std::size_t kMaxConfigInputBytes = 1048576;
inline constexpr int kMaxConfigDepth = 512;
inline constexpr std::size_t kMaxObjectMembers = 16384;
inline constexpr const char* kConfigApiVersion = "praxo.config/v1";
inline constexpr const char* kConfigContractVersion = "0.4.0";
inline constexpr const char* kEmptyScopeSentinel =
    "\x01praxo.config04.empty-scope";

struct StrictParseResult {
    bool ok = false;
    Json root = Json(nullptr);
    std::string code;
};

StrictParseResult parse_strict_json(const std::string& text);

bool utf8_valid(const std::string& text);
bool only_keys(const Json& object,
               std::initializer_list<const char*> keys);
std::string text_at(const Json& object, const std::string& key);
bool text_field(const Json& object, const char* key);
bool nonempty_field(const Json& object, const char* key);
std::optional<long long> int_at(const Json& object, const std::string& key);
bool int_range(const Json& value, long long min_value, long long max_value,
               long long& out);
bool semver_text(const std::string& text);
bool env_name(const std::string& text);
bool requirement_id(const std::string& text);
bool config_id_pattern(const std::string& text, bool extension);
bool uri_ok(const std::string& text);
bool binding_safe(const std::string& text);
bool contains_string(const std::vector<std::string>& values,
                     const std::string& needle);
std::vector<std::string> string_list(const Json& value);

void schema_check(const Json& root, std::vector<ConfigDiagnostic>& out);
void semantics_check(const Json& root, bool host_allow_no_policy,
                     std::vector<ConfigDiagnostic>& out);
void sort_validation(std::vector<ConfigDiagnostic>& diagnostics);

}
