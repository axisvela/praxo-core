#pragma once

#include "praxo/correlation.hpp"

#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <initializer_list>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace c05 {

using praxo::Json;
using praxo::correlation::CorrelationError;

inline void check(bool value, const std::string& message) {
    if (!value) throw std::runtime_error(message);
}

inline Json object(std::initializer_list<std::pair<const char*, Json>> items) {
    Json out = Json::object();
    for (const auto& [key, value] : items) out[key] = value;
    return out;
}

inline Json array(std::initializer_list<Json> items) {
    Json out = Json::array();
    for (const auto& item : items) out.push_back(item);
    return out;
}

inline Json stringArray(const std::vector<std::string>& values) {
    Json out = Json::array();
    for (const auto& value : values) out.push_back(value);
    return out;
}

inline std::string readFile(const std::filesystem::path& path) {
    std::ifstream file(path, std::ios::binary);
    check(bool(file), "fixture missing: " + path.string());
    return {std::istreambuf_iterator<char>(file),
            std::istreambuf_iterator<char>()};
}

inline std::filesystem::path specRoot() {
    if (const char* env = std::getenv("PRAXO_SPEC_ROOT")) return env;
    return "../../spec";
}

inline std::optional<Json> optField(const Json& value, const std::string& key) {
    if (!value.is_object() || !value.contains(key)) return std::nullopt;
    return value.at(key);
}

inline bool pyTruthy(const Json& value) {
    if (value.is_null()) return false;
    if (value.is_bool()) return value.as_bool();
    if (value.is_number()) return value.as_number() != 0;
    if (value.is_string()) return !value.as_string().empty();
    if (value.is_array()) return !value.as_array().empty();
    return !value.as_object().empty();
}

inline bool boolField(const Json& value, const std::string& key,
                      bool fallback = false) {
    if (!value.is_object() || !value.contains(key)) return fallback;
    return pyTruthy(value.at(key));
}

template <typename Fn>
std::string errorCode(Fn fn) {
    try {
        fn();
    } catch (const CorrelationError& error) {
        return error.code();
    }
    return "ok";
}

inline std::string refIdentity(const Json& ref) {
    std::string out = ref.at("source").as_string() + "\x1f" +
                      ref.at("type").as_string() + "\x1f" +
                      ref.at("id").as_string();
    if (ref.contains("version")) {
        out += "\x1f" + ref.at("version").as_string();
    }
    return out;
}

void runVectorSuite();
void runCorSuite();
Json runCorScenario(const std::string& name, const Json& data);

}  // namespace c05
