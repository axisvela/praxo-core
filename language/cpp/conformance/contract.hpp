#pragma once

#include "praxo/json.hpp"

#include <algorithm>
#include <cctype>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace praxo::conformance {

namespace fs = std::filesystem;

inline constexpr const char* kSpecVersion = "0.3.0";

inline std::string contract_read(const fs::path& path) {
    std::ifstream stream(path, std::ios::binary);
    if (!stream) throw std::runtime_error("cannot read " + path.string());
    std::ostringstream out;
    out << stream.rdbuf();
    return out.str();
}

inline fs::path contract_vectors(const fs::path& root) {
    const auto spec = root / "spec";
    const auto catalog = Json::parse(contract_read(spec / "contract-versions.json"));
    if (!catalog.at("schema").is_number() || catalog.at("schema").as_number() != 1) {
        throw std::runtime_error("unsupported contract catalog schema");
    }
    const auto& versions = catalog.at("versions").as_object();
    std::string active = contract_read(spec / "SPEC_VERSION");
    while (!active.empty() && std::isspace(static_cast<unsigned char>(active.back()))) {
        active.pop_back();
    }
    std::vector<std::string> selected;
    for (const auto& [key, value] : versions) {
        if (value.is_object() && value.at("status").is_string() &&
            value.at("status").as_string() == "active") {
            selected.push_back(key);
        }
    }
    std::sort(selected.begin(), selected.end());
    if (selected.size() != 1 || selected.front() != active) {
        throw std::runtime_error("contract catalog does not match SPEC_VERSION");
    }
    const auto entry = versions.find(kSpecVersion);
    if (entry == versions.end() || !entry->second.is_object()) {
        throw std::runtime_error("SDK contract is not active or supported");
    }
    const auto& status = entry->second.at("status");
    if (!status.is_string() ||
        (status.as_string() != "active" && status.as_string() != "supported")) {
        throw std::runtime_error("SDK contract is not active or supported");
    }
    const auto& directory = entry->second.at("vectors");
    if (!directory.is_string() || directory.as_string().empty() ||
        directory.as_string().front() == '/' || directory.as_string().front() == '\\' ||
        directory.as_string().find("..") != std::string::npos) {
        throw std::runtime_error("invalid contract vector directory");
    }
    const auto vectors = fs::weakly_canonical(spec / directory.as_string());
    const auto base = fs::weakly_canonical(spec);
    const auto relative = fs::relative(vectors, base);
    if (relative == ".." || relative.generic_string().rfind("../", 0) == 0) {
        throw std::runtime_error("invalid contract vector directory");
    }
    if (!fs::is_directory(vectors)) {
        throw std::runtime_error("invalid contract vector directory");
    }
    return vectors;
}

}  // namespace praxo::conformance
