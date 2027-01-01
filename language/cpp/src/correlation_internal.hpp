#pragma once

#include "praxo/correlation.hpp"

#include <initializer_list>
#include <map>
#include <optional>
#include <string>
#include <tuple>
#include <vector>

namespace praxo::correlation::detail {

[[noreturn]] void failInvalid(const std::string& detail = "");
[[noreturn]] void failConflict(const std::string& detail = "");

struct RefKey {
    std::string source;
    std::string type;
    std::string id;
    bool has_version = false;
    std::string version;

    bool operator==(const RefKey& other) const = default;
    bool operator<(const RefKey& other) const {
        return std::tie(source, type, id, has_version, version) <
               std::tie(other.source, other.type, other.id,
                        other.has_version, other.version);
    }
};

struct LinkKey {
    std::string type;
    RefKey target;

    bool operator==(const LinkKey& other) const = default;
    bool operator<(const LinkKey& other) const {
        return std::tie(type, target) < std::tie(other.type, other.target);
    }
};

RefKey refKey(const Json& ref);
LinkKey linkKey(const Json& link);

std::string canonicalJson(const Json& value);
std::size_t byteLen(const Json& value);
std::size_t byteLenString(const std::string& value);
bool hasControl(const std::string& value);
std::string pyStrip(const std::string& value);
bool isTrimmed(const std::string& value);
bool isExactInt(const Json& value);
bool isNonNegativeInt(const Json& value);
bool pyTruthy(const Json& value);
bool pyEquals(const Json& a, const Json& b);
bool isStringIn(const Json& value, std::initializer_list<const char*> values);
bool isStringIn(const Json& value, const std::vector<std::string>& values);
std::string sourceOf(const Json& ref);
Json projectRef(const Json& ref);
std::string validateId(const Json& value);
std::string validateTextField(const Json& record, const std::string& key,
                              const std::string& label = "");
std::string requireString(const Json& value, const std::string& detail);
Json snakeCamel(const Json& record, const std::string& snake,
                const std::string& camel, std::string& keyOut);
std::optional<std::vector<std::string>> expectedSingle(const char* type);
const std::vector<std::string>& refTypes();
const std::map<std::string, std::vector<std::string>>& causalEdges();

Json validateRefImpl(const Json& value,
                     const std::optional<std::vector<std::string>>& expected_types,
                     bool untrusted);
Json validateLinkImpl(const Json& value, bool untrusted);

}  // namespace praxo::correlation::detail
