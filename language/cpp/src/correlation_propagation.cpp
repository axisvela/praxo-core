#include "correlation_internal.hpp"

#include <map>
#include <regex>
#include <set>
#include <string>

namespace praxo::correlation {
namespace {

using namespace detail;

bool absent(const std::optional<Json>& value) {
    return !value.has_value() || value->is_null();
}

bool allZero(const std::string& text) {
    for (char c : text) {
        if (c != '0') return false;
    }
    return true;
}

bool validTraceparent(const std::string& value, std::string& traceId,
                      std::string& spanId, std::string& flags) {
    static const std::regex re(
        "^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$");
    std::smatch match;
    if (!std::regex_match(value, match, re)) return false;
    traceId = match[1].str();
    spanId = match[2].str();
    flags = match[3].str();
    return true;
}

int flagsValue(const std::string& flags) {
    int value = 0;
    for (char c : flags) {
        value <<= 4;
        value += (c >= '0' && c <= '9') ? c - '0' : c - 'a' + 10;
    }
    return value;
}

std::string normalizeTracestate(const Json& parsed) {
    std::string out;
    bool first = true;
    for (const auto& item : parsed.as_array()) {
        if (!first) out += ",";
        first = false;
        out += item.at("key").as_string();
        out += "=";
        out += item.at("value").as_string();
    }
    return out;
}

std::string lowerAscii(const std::string& text) {
    std::string out = text;
    for (char& c : out) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return out;
}

std::string osLower(const std::string& text) {
    return lowerAscii(text);
}

Json encodeEnvelopeImpl(const Json& snapshot) {
    Json validated = Validate(snapshot);
    if (!validated.contains("runId") || !validated.contains("rootRunId")) {
        failInvalid("propagated snapshot requires runId and rootRunId");
    }
    Json envelope = Json::object();
    envelope["kind"] = "praxo/correlation";
    envelope["version"] = kSpecVersion;
    envelope["runId"] = validated.at("runId");
    envelope["rootRunId"] = validated.at("rootRunId");
    if (validated.contains("sessionId")) {
        envelope["sessionId"] = validated.at("sessionId");
    }
    for (const char* key : {"correlationRef", "sessionRef", "processRef",
                            "checkpointRef"}) {
        if (validated.contains(key)) {
            envelope[key] = projectRef(validated.at(key));
        }
    }
    if (validated.contains("domainRefs")) {
        const Json& refs = validated.at("domainRefs");
        if (refs.as_array().size() > 8) {
            failInvalid("domainRefs exceeds propagation limit");
        }
        Json out = Json::array();
        for (const auto& ref : refs.as_array()) out.push_back(projectRef(ref));
        envelope["domainRefs"] = out;
    }
    if (validated.contains("causalLinks")) {
        const Json& links = validated.at("causalLinks");
        if (links.as_array().size() > 8) {
            failInvalid("causalLinks exceeds propagation limit");
        }
        Json out = Json::array();
        for (const auto& link : links.as_array()) {
            Json item = Json::object();
            item["type"] = link.at("type");
            item["target"] = projectRef(link.at("target"));
            out.push_back(item);
        }
        envelope["causalLinks"] = out;
    }
    if (byteLen(envelope) > 4096) {
        failInvalid("envelope exceeds byte budget");
    }
    return envelope;
}

Json decodeEnvelopeImpl(const Json& value) {
    if (!value.is_object()) failInvalid("envelope must be an object");
    static const std::vector<std::string> allowed = {
        "kind", "version", "runId", "rootRunId", "sessionId",
        "correlationRef", "sessionRef", "processRef", "checkpointRef",
        "domainRefs", "causalLinks"};
    for (const auto& [key, item] : value.as_object()) {
        (void)item;
        if (!isStringIn(Json(key), allowed)) {
            failInvalid("envelope contains unknown fields");
        }
    }
    if (!value.contains("kind") || !value.at("kind").is_string() ||
        value.at("kind").as_string() != "praxo/correlation" ||
        !value.contains("version") || !value.at("version").is_string() ||
        value.at("version").as_string() != kSpecVersion) {
        failInvalid("envelope kind or version mismatch");
    }
    if (byteLen(value) > 4096) failInvalid("envelope exceeds byte budget");
    Json snapshot = Json::object();
    for (const char* key : {"runId", "rootRunId", "sessionId"}) {
        if (value.contains(key)) snapshot[key] = value.at(key);
    }
    if (!snapshot.contains("runId") || !snapshot.contains("rootRunId")) {
        failInvalid("envelope requires runId and rootRunId");
    }
    for (const char* key : {"correlationRef", "sessionRef", "processRef",
                            "checkpointRef"}) {
        if (value.contains(key)) snapshot[key] = value.at(key);
    }
    for (const char* key : {"domainRefs", "causalLinks"}) {
        if (!value.contains(key)) continue;
        const Json& item = value.at(key);
        if (!item.is_array() || item.as_array().size() > 8) {
            failInvalid(std::string("envelope ") + key +
                        " exceeds propagation limit");
        }
        snapshot[key] = item;
    }
    Json validated = Validate(snapshot, true);
    for (const char* key : {"correlationRef", "sessionRef", "processRef",
                            "checkpointRef"}) {
        if (validated.contains(key)) validated[key]["verified"] = false;
    }
    if (validated.contains("domainRefs")) {
        for (auto& ref : validated["domainRefs"].as_array()) {
            ref["verified"] = false;
        }
    }
    if (validated.contains("causalLinks")) {
        for (auto& link : validated["causalLinks"].as_array()) {
            link["target"]["verified"] = false;
        }
    }
    return validated;
}

}  // namespace

Json ValidateTraceparent(const Json& value) {
    using namespace detail;
    if (!value.is_string() || value.as_string().size() > 55) {
        failInvalid("traceparent must be a string of at most 55 characters");
    }
    std::string traceId;
    std::string spanId;
    std::string flags;
    if (!validTraceparent(value.as_string(), traceId, spanId, flags)) {
        failInvalid("traceparent must be strict lowercase version 00");
    }
    if (allZero(traceId)) {
        failInvalid("traceparent trace-id must not be all zero");
    }
    if (allZero(spanId)) {
        failInvalid("traceparent parent-id must not be all zero");
    }
    Json result = Json::object();
    result["version"] = "00";
    result["traceId"] = traceId;
    result["spanId"] = spanId;
    result["flags"] = flags;
    result["sampled"] = (flagsValue(flags) & 1) != 0;
    return result;
}

std::string FormatTraceparent(const Json& trace_id, const Json& span_id,
                              const std::optional<Json>& flags) {
    using namespace detail;
    static const std::regex traceRe("^[0-9a-f]{32}$");
    static const std::regex spanRe("^[0-9a-f]{16}$");
    static const std::regex flagsRe("^[0-9a-f]{2}$");
    if (!trace_id.is_string() ||
        !std::regex_match(trace_id.as_string(), traceRe)) {
        failInvalid("trace-id must be 32 lowercase hex characters");
    }
    if (allZero(trace_id.as_string())) {
        failInvalid("trace-id must not be all zero");
    }
    if (!span_id.is_string() ||
        !std::regex_match(span_id.as_string(), spanRe)) {
        failInvalid("span-id must be 16 lowercase hex characters");
    }
    if (allZero(span_id.as_string())) {
        failInvalid("span-id must not be all zero");
    }
    Json flagValue = flags.has_value() ? *flags : Json("01");
    if (!flagValue.is_string() ||
        !std::regex_match(flagValue.as_string(), flagsRe)) {
        failInvalid("trace flags must be 2 lowercase hex characters");
    }
    std::string value = "00-" + trace_id.as_string() + "-" +
                        span_id.as_string() + "-" + flagValue.as_string();
    ValidateTraceparent(Json(value));
    return value;
}

Json ValidateTracestate(const Json& value) {
    using namespace detail;
    if (value.is_null()) return Json::array();
    if (!value.is_string()) failInvalid("tracestate must be a string");
    const std::string& text = value.as_string();
    if (hasControl(text)) failInvalid("tracestate contains control characters");
    if (byteLenString(text) > 512) failInvalid("tracestate exceeds byte limit");
    if (pyStrip(text).empty()) {
        failInvalid("tracestate must not be empty when present");
    }
    std::vector<std::string> members;
    std::size_t start = 0;
    while (true) {
        std::size_t pos = text.find(',', start);
        if (pos == std::string::npos) {
            members.push_back(text.substr(start));
            break;
        }
        members.push_back(text.substr(start, pos - start));
        start = pos + 1;
    }
    if (members.size() > 32) failInvalid("tracestate exceeds member limit");
    static const std::regex keyRe(
        "^([a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$");
    std::set<std::string> seen;
    Json parsed = Json::array();
    for (const auto& member : members) {
        std::string item = pyStrip(member);
        std::size_t eq = item.find('=');
        if (eq == std::string::npos) {
            failInvalid("tracestate member missing '='");
        }
        std::string key = item.substr(0, eq);
        std::string val = item.substr(eq + 1);
        if (!std::regex_match(key, keyRe)) {
            failInvalid("tracestate key invalid");
        }
        if (seen.count(key)) failInvalid("duplicate tracestate key");
        bool valid = !val.empty() && val.front() != ' ' && val.back() != ' ';
        if (valid) {
            for (unsigned char c : val) {
                if (c < 0x20 || c > 0x7e || c == ',' || c == '=') {
                    valid = false;
                    break;
                }
            }
        }
        if (!valid) failInvalid("tracestate value invalid");
        seen.insert(key);
        Json entry = Json::object();
        entry["key"] = key;
        entry["value"] = val;
        parsed.push_back(entry);
    }
    return parsed;
}

Json EncodeObservation(const std::optional<Json>& trace_id,
                       const std::optional<Json>& span_id,
                       const std::optional<Json>& flags,
                       const std::optional<Json>& tracestate,
                       const std::optional<Json>& traceparent) {
    using namespace detail;
    bool hasTid = trace_id.has_value() && !trace_id->is_null();
    bool hasSid = span_id.has_value() && !span_id->is_null();
    Json tid = hasTid ? *trace_id : Json(nullptr);
    Json sid = hasSid ? *span_id : Json(nullptr);
    Json flagsValue = flags.has_value() ? *flags : Json("01");
    if (traceparent.has_value() && !traceparent->is_null()) {
        Json parsed = ValidateTraceparent(*traceparent);
        if (hasTid || hasSid) {
            failInvalid("provide traceparent or trace_id/span_id, not both");
        }
        tid = parsed.at("traceId");
        sid = parsed.at("spanId");
        flagsValue = parsed.at("flags");
    }
    std::string traceparentValue = FormatTraceparent(tid, sid, flagsValue);
    Json headers = Json::object();
    headers["traceparent"] = traceparentValue;
    if (tracestate.has_value() && !tracestate->is_null()) {
        Json parsedState = ValidateTracestate(*tracestate);
        if (!parsedState.as_array().empty()) {
            headers["tracestate"] = normalizeTracestate(parsedState);
        }
    }
    return headers;
}

Json DecodeObservation(const Json& headers) {
    using namespace detail;
    if (!headers.is_object()) failInvalid("headers must be an object");
    std::map<std::string, std::string> lowered;
    for (const auto& [key, value] : headers.as_object()) {
        if (!value.is_string()) {
            failInvalid("header names and values must be strings");
        }
        if (hasControl(value.as_string())) {
            failInvalid("header value contains control characters");
        }
        lowered[osLower(key)] = value.as_string();
    }
    auto tp = lowered.find("traceparent");
    if (tp == lowered.end()) failInvalid("traceparent header is required");
    Json parsed = ValidateTraceparent(Json(tp->second));
    std::optional<std::string> tracestate;
    auto ts = lowered.find("tracestate");
    if (ts != lowered.end()) {
        Json state = ValidateTracestate(Json(ts->second));
        std::string normalized = normalizeTracestate(state);
        if (!normalized.empty()) tracestate = normalized;
    }
    Json result = Json::object();
    result["traceId"] = parsed.at("traceId");
    result["spanId"] = parsed.at("spanId");
    result["flags"] = parsed.at("flags");
    result["sampled"] = parsed.at("sampled");
    result["tracestate"] = tracestate.has_value() ? Json(*tracestate)
                                                  : Json(nullptr);
    return result;
}

Json EncodeEnvelope(const Json& snapshot) {
    return encodeEnvelopeImpl(snapshot);
}

Json DecodeEnvelope(const Json& value) {
    return decodeEnvelopeImpl(value);
}

std::string EncodeWorker(const Json& snapshot) {
    Json envelope = encodeEnvelopeImpl(snapshot);
    std::string encoded = canonicalJson(envelope);
    if (byteLenString(encoded) > 4096) {
        failInvalid("worker envelope exceeds byte budget");
    }
    return encoded;
}

Json DecodeWorker(const Json& payload) {
    using namespace detail;
    if (!payload.is_string()) {
        failInvalid("worker payload must be a JSON string");
    }
    const std::string& text = payload.as_string();
    if (byteLenString(text) > 4096) {
        failInvalid("worker envelope exceeds byte budget");
    }
    Json data;
    try {
        data = Json::parse(text);
    } catch (const std::exception&) {
        failInvalid("worker payload is not valid JSON");
    }
    return decodeEnvelopeImpl(data);
}

Json EncodeMcpMeta(const Json& snapshot) {
    Json result = Json::object();
    result["praxo.correlation/0.5.0"] = encodeEnvelopeImpl(snapshot);
    return result;
}

Json DecodeMcpMeta(const Json& meta) {
    using namespace detail;
    if (!meta.is_object()) failInvalid("MCP _meta must be an object");
    const char* key = "praxo.correlation/0.5.0";
    if (!meta.contains(key)) failInvalid("MCP _meta missing correlation entry");
    return decodeEnvelopeImpl(meta.at(key));
}

Json AdoptContext(const Json& incoming, const Json& local_run_id,
                  const std::optional<Json>& session_id,
                  const std::optional<Json>& host_scope_ref) {
    using namespace detail;
    Json source = Validate(incoming, true);
    if (!source.contains("runId")) failInvalid("propagated context has no runId");
    std::string runId = validateId(local_run_id);
    if (runId == source.at("runId").as_string()) {
        failInvalid("adopted runId must differ from propagated runId");
    }
    Json result = Json::object();
    result["runId"] = runId;
    result["rootRunId"] = runId;
    if (!absent(session_id)) {
        result["sessionId"] = *session_id;
    } else if (source.contains("sessionId")) {
        result["sessionId"] = source.at("sessionId");
    }
    for (const char* key : {"correlationRef", "sessionRef", "processRef",
                            "checkpointRef"}) {
        if (!source.contains(key)) continue;
        Json ref = projectRef(source.at(key));
        ref["verified"] = false;
        result[key] = ref;
    }
    if (!absent(host_scope_ref)) {
        result["scopeRef"] = validateRefImpl(*host_scope_ref,
                                             expectedSingle("scope"), false);
    }
    if (source.contains("domainRefs")) {
        Json refs = Json::array();
        const auto& incomingRefs = source.at("domainRefs").as_array();
        std::size_t limit = incomingRefs.size() < 8 ? incomingRefs.size() : 8;
        for (std::size_t i = 0; i < limit; ++i) {
            Json ref = projectRef(incomingRefs[i]);
            ref["verified"] = false;
            refs.push_back(ref);
        }
        result["domainRefs"] = refs;
    }
    Json links = Json::array();
    if (source.contains("causalLinks")) {
        for (const auto& link : source.at("causalLinks").as_array()) {
            Json target = projectRef(link.at("target"));
            target["verified"] = false;
            Json item = Json::object();
            item["type"] = link.at("type");
            item["target"] = target;
            links.push_back(item);
        }
    }
    Json newLink = Json::object();
    newLink["type"] = "links-run";
    Json target = Json::object();
    target["source"] = "praxo-core";
    target["type"] = "run";
    target["id"] = source.at("runId");
    target["verified"] = false;
    newLink["target"] = target;
    bool found = false;
    LinkKey newKey = linkKey(newLink);
    for (const auto& item : links.as_array()) {
        if (linkKey(item) == newKey) {
            found = true;
            break;
        }
    }
    if (!found) links.push_back(newLink);
    if (!links.as_array().empty()) {
        if (links.as_array().size() > 16) {
            failInvalid("adopted causalLinks exceed snapshot limit");
        }
        result["causalLinks"] = links;
    }
    return Validate(result);
}

Json AdoptWorkerContext(const Json& payload, const Json& local_run_id,
                        const std::optional<Json>& session_id,
                        const std::optional<Json>& host_scope_ref) {
    return AdoptContext(DecodeWorker(payload), local_run_id, session_id,
                        host_scope_ref);
}

Json AdoptMcpContext(const Json& meta, const Json& local_run_id,
                     const std::optional<Json>& session_id,
                     const std::optional<Json>& host_scope_ref) {
    return AdoptContext(DecodeMcpMeta(meta), local_run_id, session_id,
                        host_scope_ref);
}

}  // namespace praxo::correlation
