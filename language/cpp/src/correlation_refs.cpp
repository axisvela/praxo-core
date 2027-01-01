#include "correlation_internal.hpp"

#include <map>
#include <regex>

namespace praxo::correlation {
namespace detail {

Json validateRefImpl(const Json& value,
                     const std::optional<std::vector<std::string>>& expected_types,
                     bool untrusted) {
    if (!value.is_object()) failInvalid("ref must be an object");
    static const std::vector<std::string> allowed = {
        "source", "type", "id", "version", "verified"};
    for (const auto& [key, item] : value.as_object()) {
        (void)item;
        if (!isStringIn(Json(key), allowed)) {
            failInvalid("ref contains unknown fields");
        }
    }
    const Json& source = value.at("source");
    static const std::regex sourceRe("^[a-z0-9][a-z0-9._-]{0,63}$");
    if (!source.is_string() ||
        !std::regex_match(source.as_string(), sourceRe)) {
        failInvalid("ref source invalid");
    }
    const Json& type = value.at("type");
    static const std::regex refTypeRe("^[a-z][a-zA-Z0-9]{0,63}$");
    if (!type.is_string() || !isStringIn(type, refTypes()) ||
        !std::regex_match(type.as_string(), refTypeRe)) {
        failInvalid("ref type not in frozen enum");
    }
    if (expected_types.has_value() && !isStringIn(type, *expected_types)) {
        failInvalid("ref type not allowed for this field or edge");
    }
    const Json& id = value.at("id");
    if (!id.is_string()) failInvalid("ref id invalid");
    const std::string& idText = id.as_string();
    if (idText.empty() || !isTrimmed(idText) || utf8_length(idText) > 256 ||
        hasControl(idText)) {
        failInvalid("ref id invalid");
    }
    Json result = Json::object();
    result["source"] = source;
    result["type"] = type;
    result["id"] = id;
    if (value.contains("version")) {
        const Json& version = value.at("version");
        if (!version.is_string()) failInvalid("ref version invalid");
        const std::string& text = version.as_string();
        if (text.empty() || utf8_length(text) > 64 || hasControl(text)) {
            failInvalid("ref version invalid");
        }
        result["version"] = version;
    }
    Json verified = value.contains("verified") ? value.at("verified")
                                               : Json(false);
    if (!verified.is_bool()) failInvalid("ref verified must be a boolean");
    result["verified"] = untrusted ? false : verified.as_bool();
    return result;
}

Json validateLinkImpl(const Json& value, bool untrusted) {
    if (!value.is_object() || value.as_object().size() != 2 ||
        !value.contains("type") || !value.contains("target")) {
        failInvalid("causal link must have exactly type and target");
    }
    const Json& type = value.at("type");
    if (!type.is_string()) {
        failInvalid("causal edge type not in frozen enum");
    }
    const auto& edges = causalEdges();
    auto found = edges.find(type.as_string());
    if (found == edges.end()) {
        failInvalid("causal edge type not in frozen enum");
    }
    Json target = validateRefImpl(value.at("target"), found->second, untrusted);
    Json result = Json::object();
    result["type"] = type;
    result["target"] = target;
    return result;
}

}  // namespace detail

Json ValidateRef(const Json& value,
                 std::optional<std::vector<std::string>> expected_types,
                 bool untrusted) {
    return detail::validateRefImpl(value, expected_types, untrusted);
}

Json ValidateLink(const Json& value, bool untrusted) {
    return detail::validateLinkImpl(value, untrusted);
}

Json Validate(const Json& value, bool untrusted) {
    using namespace detail;
    if (!value.is_object()) failInvalid("snapshot must be an object");
    static const std::vector<std::string> fields = {
        "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
        "sessionId", "scopeRef", "correlationRef", "sessionRef",
        "processRef", "checkpointRef", "domainRefs", "causalLinks"};
    for (const auto& [key, item] : value.as_object()) {
        (void)item;
        if (!isStringIn(Json(key), fields)) {
            failInvalid("snapshot contains unknown fields");
        }
    }
    Json result = Json::object();
    static const std::vector<std::string> stringFields = {
        "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
        "sessionId"};
    for (const auto& key : stringFields) {
        if (!value.contains(key)) continue;
        if (key == "sessionId") {
            const Json& item = value.at(key);
            if (!item.is_string()) failInvalid("sessionId invalid");
            const std::string& text = item.as_string();
            if (text.empty() || utf8_length(text) > 128 || !isTrimmed(text) ||
                hasControl(text)) {
                failInvalid("sessionId invalid");
            }
            result[key] = item;
        } else {
            result[key] = validateId(value.at(key));
        }
    }
    if (result.contains("runId") && result.contains("parentRunId") &&
        result.at("runId").as_string() == result.at("parentRunId").as_string()) {
        failInvalid("run cannot be its own parent");
    }
    static const std::map<std::string, std::vector<std::string>> refFields = {
        {"scopeRef", {"scope"}},
        {"correlationRef", {"correlation"}},
        {"sessionRef", {"session"}},
        {"processRef", {"process"}},
        {"checkpointRef", {"checkpoint"}},
    };
    for (const auto& [key, allowed] : refFields) {
        if (!value.contains(key)) continue;
        if (value.at(key).is_null()) {
            failInvalid(key + " must be omitted when absent, not null");
        }
        result[key] = validateRefImpl(value.at(key), allowed, untrusted);
    }
    if (value.contains("domainRefs")) {
        const Json& raw = value.at("domainRefs");
        if (!raw.is_array() || raw.as_array().size() > 32) {
            failInvalid("domainRefs exceeds limit");
        }
        std::map<RefKey, Json> merged;
        std::vector<RefKey> order;
        for (const auto& item : raw.as_array()) {
            Json ref = validateRefImpl(item, std::nullopt, untrusted);
            RefKey key = refKey(ref);
            if (!merged.count(key)) {
                merged[key] = ref;
                order.push_back(key);
            }
        }
        if (!order.empty()) {
            Json out = Json::array();
            for (const auto& key : order) out.push_back(merged[key]);
            result["domainRefs"] = out;
        }
    }
    if (value.contains("causalLinks")) {
        const Json& raw = value.at("causalLinks");
        if (!raw.is_array() || raw.as_array().size() > 16) {
            failInvalid("causalLinks exceeds limit");
        }
        std::map<LinkKey, Json> merged;
        std::vector<LinkKey> order;
        for (const auto& item : raw.as_array()) {
            Json link = validateLinkImpl(item, untrusted);
            LinkKey key = linkKey(link);
            if (!merged.count(key)) {
                merged[key] = link;
                order.push_back(key);
            }
        }
        if (!order.empty()) {
            Json out = Json::array();
            for (const auto& key : order) out.push_back(merged[key]);
            result["causalLinks"] = out;
        }
    }
    if (byteLen(result) > 4096) {
        failInvalid("snapshot exceeds byte budget");
    }
    return result;
}

}  // namespace praxo::correlation
