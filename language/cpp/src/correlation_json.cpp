#include "correlation_internal.hpp"

#include <algorithm>
#include <cmath>
#include <map>
#include <regex>

namespace praxo::correlation::detail {

void failInvalid(const std::string& detail) {
    throw CorrelationError(kErrorInvalid, detail);
}

void failConflict(const std::string& detail) {
    throw CorrelationError(kErrorConflict, detail);
}

RefKey refKey(const Json& ref) {
    RefKey key;
    key.source = ref.at("source").as_string();
    key.type = ref.at("type").as_string();
    key.id = ref.at("id").as_string();
    if (ref.contains("version")) {
        key.has_version = true;
        key.version = ref.at("version").as_string();
    }
    return key;
}

LinkKey linkKey(const Json& link) {
    LinkKey key;
    key.type = link.at("type").as_string();
    key.target = refKey(link.at("target"));
    return key;
}

std::string canonicalJson(const Json& value) {
    return value.dump();
}

std::size_t byteLen(const Json& value) {
    return canonicalJson(value).size();
}

std::size_t byteLenString(const std::string& value) {
    return value.size();
}

bool hasControl(const std::string& value) {
    for (unsigned char c : value) {
        if (c < 32 || c == 127) return true;
    }
    return false;
}

static bool isSpace(unsigned char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' ||
           c == '\v' || c == '\f';
}

std::string pyStrip(const std::string& value) {
    std::size_t start = 0;
    std::size_t end = value.size();
    while (start < end && isSpace(static_cast<unsigned char>(value[start]))) ++start;
    while (end > start && isSpace(static_cast<unsigned char>(value[end - 1]))) --end;
    return value.substr(start, end - start);
}

bool isTrimmed(const std::string& value) {
    return pyStrip(value) == value;
}

bool isExactInt(const Json& value) {
    if (!value.is_number()) return false;
    double number = value.as_number();
    return std::isfinite(number) && std::floor(number) == number;
}

bool isNonNegativeInt(const Json& value) {
    return isExactInt(value) && value.as_number() >= 0;
}

bool pyTruthy(const Json& value) {
    if (value.is_null()) return false;
    if (value.is_bool()) return value.as_bool();
    if (value.is_number()) return value.as_number() != 0;
    if (value.is_string()) return !value.as_string().empty();
    if (value.is_array()) return !value.as_array().empty();
    return !value.as_object().empty();
}

static bool numberOrBoolEquals(const Json& a, const Json& b) {
    auto numeric = [](const Json& v, double& out) {
        if (v.is_number()) {
            out = v.as_number();
            return true;
        }
        if (v.is_bool()) {
            out = v.as_bool() ? 1.0 : 0.0;
            return true;
        }
        return false;
    };
    if (!(a.is_number() || a.is_bool()) || !(b.is_number() || b.is_bool())) {
        return false;
    }
    double x = 0;
    double y = 0;
    numeric(a, x);
    numeric(b, y);
    return x == y;
}

bool pyEquals(const Json& a, const Json& b) {
    if ((a.is_number() || a.is_bool()) && (b.is_number() || b.is_bool())) {
        return numberOrBoolEquals(a, b);
    }
    if (a.is_null() || b.is_null()) return a.is_null() && b.is_null();
    if (a.is_string() || b.is_string()) {
        return a.is_string() && b.is_string() && a.as_string() == b.as_string();
    }
    if (a.is_array() || b.is_array()) {
        if (!a.is_array() || !b.is_array()) return false;
        if (a.as_array().size() != b.as_array().size()) return false;
        for (std::size_t i = 0; i < a.as_array().size(); ++i) {
            if (!pyEquals(a.as_array()[i], b.as_array()[i])) return false;
        }
        return true;
    }
    if (a.is_object() || b.is_object()) {
        if (!a.is_object() || !b.is_object()) return false;
        if (a.as_object().size() != b.as_object().size()) return false;
        for (const auto& [key, value] : a.as_object()) {
            if (!b.contains(key) || !pyEquals(value, b.at(key))) return false;
        }
        return true;
    }
    return false;
}

bool isStringIn(const Json& value, std::initializer_list<const char*> values) {
    if (!value.is_string()) return false;
    const std::string& text = value.as_string();
    for (const char* candidate : values) {
        if (text == candidate) return true;
    }
    return false;
}

bool isStringIn(const Json& value, const std::vector<std::string>& values) {
    if (!value.is_string()) return false;
    const std::string& text = value.as_string();
    return std::find(values.begin(), values.end(), text) != values.end();
}

std::string sourceOf(const Json& ref) {
    return ref.at("source").as_string();
}

Json projectRef(const Json& ref) {
    Json result = Json::object();
    result["source"] = ref.at("source");
    result["type"] = ref.at("type");
    result["id"] = ref.at("id");
    if (ref.contains("version")) result["version"] = ref.at("version");
    return result;
}

std::string validateId(const Json& value) {
    if (!value.is_string()) failInvalid("id must be a non-empty trimmed string");
    const std::string& text = value.as_string();
    if (text.empty() || !isTrimmed(text)) {
        failInvalid("id must be a non-empty trimmed string");
    }
    if (utf8_length(text) > 128 || hasControl(text)) {
        failInvalid("id exceeds length or contains control characters");
    }
    static const std::regex idRe("^[A-Za-z0-9._:-]{1,128}$");
    if (!std::regex_match(text, idRe)) failInvalid("id format rejected");
    return text;
}

std::string validateTextField(const Json& record, const std::string& key,
                              const std::string& label) {
    if (!record.is_object()) failInvalid((label.empty() ? key : label) +
                                         " must be a non-empty trimmed string");
    const Json& value = record.at(key);
    const std::string& name = label.empty() ? key : label;
    if (!value.is_string()) {
        failInvalid(name + " must be a non-empty trimmed string");
    }
    const std::string& text = value.as_string();
    if (text.empty() || !isTrimmed(text) || hasControl(text)) {
        failInvalid(name + " must be a non-empty trimmed string");
    }
    return text;
}

std::string requireString(const Json& value, const std::string& detail) {
    if (!value.is_string()) failInvalid(detail);
    return value.as_string();
}

Json snakeCamel(const Json& record, const std::string& snake,
                const std::string& camel, std::string& keyOut) {
    bool hasSnake = record.contains(snake);
    bool hasCamel = record.contains(camel);
    if (hasSnake && hasCamel &&
        !pyEquals(record.at(snake), record.at(camel))) {
        failInvalid("conflicting " + snake + "/" + camel + " fields");
    }
    if (hasSnake) {
        keyOut = snake;
        return record.at(snake);
    }
    if (hasCamel) {
        keyOut = camel;
        return record.at(camel);
    }
    keyOut.clear();
    return Json(nullptr);
}

std::optional<std::vector<std::string>> expectedSingle(const char* type) {
    std::vector<std::string> out;
    out.push_back(type);
    return out;
}

const std::vector<std::string>& refTypes() {
    static const std::vector<std::string> types = {
        "scope", "correlation", "session", "process", "checkpoint",
        "run", "event", "namespace", "registryAgent", "principal",
        "instance", "policyEvaluation", "policyDecision", "approval",
        "grant", "humanDecision", "effect", "receipt", "operation",
        "twin", "assertion", "snapshot", "sandbox", "external"};
    return types;
}

const std::map<std::string, std::vector<std::string>>& causalEdges() {
    static const std::map<std::string, std::vector<std::string>> edges = {
        {"triggered-by", {"event", "operation", "process"}},
        {"retry-of", {"run", "operation"}},
        {"resume-of", {"run", "checkpoint"}},
        {"compensates", {"effect", "operation"}},
        {"authorized-by", {"policyDecision"}},
        {"approved-by", {"approval"}},
        {"human-decided-by", {"humanDecision"}},
        {"evaluated-by", {"policyEvaluation"}},
        {"observes", {"effect", "receipt", "assertion"}},
        {"links-run", {"run"}},
    };
    return edges;
}

}  // namespace praxo::correlation::detail
