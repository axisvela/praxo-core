#include "correlation_internal.hpp"

#include <map>
#include <vector>

namespace praxo::correlation {
namespace {

using namespace detail;

bool absent(const std::optional<Json>& value) {
    return !value.has_value() || value->is_null();
}

Json copyValid(const Json& snapshot) {
    return Validate(snapshot);
}

}  // namespace

Json StartRun(const std::optional<Json>& parent, const Json& run_id,
              const std::optional<Json>& session_id,
              const std::optional<Json>& host) {
    std::string runId = validateId(run_id);
    Json hostObject = Json::object();
    if (!absent(host) && pyTruthy(*host)) {
        if (!host->is_object()) failInvalid("host context must be an object");
        hostObject = *host;
    }
    static const std::vector<std::string> allowedHost = {
        "scopeRef", "correlationRef", "sessionRef", "processRef"};
    static const std::map<std::string, std::vector<std::string>> hostTypes = {
        {"scopeRef", {"scope"}},
        {"correlationRef", {"correlation"}},
        {"sessionRef", {"session"}},
        {"processRef", {"process"}},
    };
    for (const auto& [key, item] : hostObject.as_object()) {
        (void)item;
        if (!isStringIn(Json(key), allowedHost)) {
            failInvalid("host context contains non-host keys");
        }
    }
    Json hostRefs = Json::object();
    for (const auto& [key, item] : hostObject.as_object()) {
        hostRefs[key] = validateRefImpl(item, hostTypes.at(key), false);
    }
    Json result = Json::object();
    if (absent(parent)) {
        result["runId"] = runId;
        result["rootRunId"] = runId;
        if (!absent(session_id)) result["sessionId"] = *session_id;
    } else {
        Json p = copyValid(*parent);
        if (!p.contains("runId")) failInvalid("parent run has no runId");
        if (p.at("runId").as_string() == runId) {
            failInvalid("spawn runId must differ from parent runId");
        }
        result["runId"] = runId;
        result["rootRunId"] = p.contains("rootRunId") ? p.at("rootRunId")
                                                      : p.at("runId");
        result["parentRunId"] = p.at("runId");
        for (const char* key : {"scopeRef", "correlationRef", "processRef",
                                "sessionRef"}) {
            if (p.contains(key)) result[key] = p.at(key);
        }
        if (absent(session_id)) {
            if (p.contains("sessionId")) result["sessionId"] = p.at("sessionId");
        } else {
            result["sessionId"] = *session_id;
        }
    }
    for (const auto& [key, item] : hostRefs.as_object()) {
        result[key] = item;
    }
    return Validate(result);
}

Json StartAction(const Json& snapshot, const Json& action_id) {
    Json result = copyValid(snapshot);
    result["actionId"] = validateId(action_id);
    if (result.contains("attemptId")) result.as_object().erase("attemptId");
    return Validate(result);
}

Json StartAttempt(const Json& snapshot, const Json& attempt_id) {
    Json result = copyValid(snapshot);
    if (!result.contains("actionId") || !pyTruthy(result.at("actionId"))) {
        failInvalid("attempt requires actionId");
    }
    std::string attemptId = validateId(attempt_id);
    if (result.contains("attemptId") &&
        result.at("attemptId").as_string() == attemptId) {
        failInvalid("attemptId must be fresh per dispatch");
    }
    result["attemptId"] = attemptId;
    return Validate(result);
}

Json AuthorizeRetry(const Json& data) {
    if (!data.is_object()) failInvalid("retry input must be an object");
    const Json& certainty = data.at("effectCertainty");
    if (!isStringIn(certainty, {"not-started", "proven-no-effect",
                                "committed", "unknown"})) {
        failInvalid("unknown effectCertainty");
    }
    for (const char* key : {"idempotent", "hasIdempotencyKey", "reconciled",
                            "effectConfirmedAbsent"}) {
        if (data.contains(key) && !data.at(key).is_bool()) {
            failInvalid(std::string(key) + " must be boolean");
        }
    }
    auto flag = [&](const char* key) {
        return data.contains(key) && data.at(key).as_bool();
    };
    bool idempotent = flag("idempotent");
    bool hasKey = flag("hasIdempotencyKey");
    bool reconciled = flag("reconciled");
    bool absentFlag = flag("effectConfirmedAbsent");
    Json result = Json::object();
    const std::string& value = certainty.as_string();
    if (value == "committed") {
        result["allowRetry"] = false;
        result["reason"] = "committed-effect";
        return result;
    }
    if (value == "not-started" || value == "proven-no-effect") {
        result["allowRetry"] = true;
        result["reason"] = "no-effect-evidence";
        return result;
    }
    if (reconciled && absentFlag) {
        result["allowRetry"] = true;
        result["reason"] = "reconciled-absent";
        return result;
    }
    if (idempotent && hasKey) {
        result["allowRetry"] = true;
        result["reason"] = "idempotency-key";
        return result;
    }
    result["allowRetry"] = false;
    result["reason"] = "unknown-effect-no-idempotency";
    return result;
}

Json ResumeRun(const Json& previous, const Json& new_run_id,
               const std::optional<Json>& checkpoint_ref,
               const std::optional<Json>& relation,
               const std::optional<Json>& host_scope_ref) {
    Json p = copyValid(previous);
    if (!p.contains("runId") || !pyTruthy(p.at("runId"))) {
        failInvalid("previous run has no runId");
    }
    std::string newRunId = validateId(new_run_id);
    std::string priorRunId = p.at("runId").as_string();
    if (newRunId == priorRunId) failInvalid("resume must mint a new runId");
    std::string rel = "resume-of";
    if (relation.has_value()) {
        if (!isStringIn(*relation, {"resume-of", "retry-of"})) {
            failInvalid("resume relation must be resume-of or retry-of");
        }
        rel = relation->as_string();
    }
    Json result = Json::object();
    result["runId"] = newRunId;
    result["rootRunId"] = newRunId;
    Json links = Json::array();
    {
        Json link = Json::object();
        link["type"] = rel;
        Json target = Json::object();
        target["source"] = "praxo-core";
        target["type"] = "run";
        target["id"] = priorRunId;
        target["verified"] = true;
        link["target"] = target;
        links.push_back(link);
    }
    if (!absent(checkpoint_ref)) {
        Json cref = validateRefImpl(*checkpoint_ref, expectedSingle("checkpoint"),
                                    false);
        result["checkpointRef"] = cref;
        Json link = Json::object();
        link["type"] = rel;
        link["target"] = cref;
        links.push_back(link);
    }
    result["causalLinks"] = links;
    for (const char* key : {"sessionId", "correlationRef", "processRef"}) {
        if (p.contains(key)) result[key] = p.at(key);
    }
    if (!absent(host_scope_ref)) {
        result["scopeRef"] = validateRefImpl(*host_scope_ref,
                                             expectedSingle("scope"), false);
    }
    return Validate(result);
}

Json AddCausalLink(const Json& snapshot, const Json& link, bool untrusted) {
    Json result = copyValid(snapshot);
    Json item = validateLinkImpl(link, untrusted);
    Json links = result.contains("causalLinks") ? result.at("causalLinks")
                                                : Json::array();
    LinkKey key = linkKey(item);
    for (const auto& existing : links.as_array()) {
        if (linkKey(existing) == key) return Validate(result);
    }
    if (links.as_array().size() >= 16) {
        failInvalid("causalLinks limit reached");
    }
    links.push_back(item);
    result["causalLinks"] = links;
    return Validate(result);
}

Json AddDomainRef(const Json& snapshot, const Json& ref, bool untrusted) {
    Json result = copyValid(snapshot);
    Json item = validateRefImpl(ref, std::nullopt, untrusted);
    Json refs = result.contains("domainRefs") ? result.at("domainRefs")
                                              : Json::array();
    RefKey key = refKey(item);
    for (auto& existing : refs.as_array()) {
        if (refKey(existing) == key) {
            existing["verified"] = existing.at("verified").as_bool() &&
                                   item.at("verified").as_bool();
            result["domainRefs"] = refs;
            return Validate(result);
        }
    }
    if (refs.as_array().size() >= 32) {
        failInvalid("domainRefs limit reached");
    }
    refs.push_back(item);
    result["domainRefs"] = refs;
    return Validate(result);
}

Json ResolveContext(const std::optional<Json>& explicit_context,
                    const std::optional<Json>& ambient,
                    bool untrusted_explicit) {
    if (absent(explicit_context) && absent(ambient)) {
        failInvalid("no context provided");
    }
    std::optional<Json> a;
    std::optional<Json> e;
    if (!absent(ambient)) a = copyValid(*ambient);
    if (!absent(explicit_context)) e = Validate(*explicit_context, untrusted_explicit);
    if (!e.has_value()) return *a;
    if (!a.has_value()) return *e;
    for (const char* key : {"runId", "rootRunId", "sessionId", "parentRunId"}) {
        if (a->contains(key) && e->contains(key) &&
            pyTruthy(a->at(key)) && pyTruthy(e->at(key)) &&
            !pyEquals(a->at(key), e->at(key))) {
            failConflict(std::string("explicit and ambient disagree on ") + key);
        }
    }
    static const std::vector<std::string> refFields = {
        "scopeRef", "correlationRef", "sessionRef", "processRef",
        "checkpointRef"};
    for (const auto& key : refFields) {
        if (a->contains(key) && e->contains(key) &&
            !(refKey(a->at(key)) == refKey(e->at(key)))) {
            failConflict("explicit and ambient disagree on " + key);
        }
    }
    Json merged = *a;
    for (const char* key : {"runId", "rootRunId", "sessionId", "parentRunId"}) {
        if (!merged.contains(key) && e->contains(key)) {
            merged[key] = e->at(key);
        }
    }
    for (const char* key : {"actionId", "attemptId"}) {
        if (e->contains(key)) merged[key] = e->at(key);
        else if (a->contains(key)) merged[key] = a->at(key);
    }
    for (const auto& key : refFields) {
        if (a->contains(key) && e->contains(key)) {
            Json ref = e->at(key);
            ref["verified"] = a->at(key).at("verified").as_bool() &&
                              e->at(key).at("verified").as_bool();
            merged[key] = ref;
        } else if (e->contains(key)) {
            merged[key] = e->at(key);
        }
    }
    std::map<RefKey, Json> domainKeys;
    std::vector<RefKey> domainOrder;
    auto addDomain = [&](const Json& ref, bool mergeVerified) {
        RefKey key = refKey(ref);
        auto found = domainKeys.find(key);
        if (found != domainKeys.end()) {
            if (mergeVerified) {
                found->second["verified"] =
                    found->second.at("verified").as_bool() ||
                    ref.at("verified").as_bool();
            }
        } else {
            domainKeys[key] = ref;
            domainOrder.push_back(key);
        }
    };
    if (a->contains("domainRefs")) {
        for (const auto& ref : a->at("domainRefs").as_array()) {
            addDomain(ref, false);
        }
    }
    if (e->contains("domainRefs")) {
        for (const auto& ref : e->at("domainRefs").as_array()) {
            addDomain(ref, true);
        }
    }
    if (!domainOrder.empty()) {
        Json out = Json::array();
        for (const auto& key : domainOrder) out.push_back(domainKeys[key]);
        merged["domainRefs"] = out;
    }
    std::map<LinkKey, Json> links;
    std::vector<LinkKey> linkOrder;
    auto addLinks = [&](const Json& source) {
        if (!source.contains("causalLinks")) return;
        for (const auto& link : source.at("causalLinks").as_array()) {
            LinkKey key = linkKey(link);
            if (!links.count(key)) linkOrder.push_back(key);
            links[key] = link;
        }
    };
    addLinks(*a);
    addLinks(*e);
    if (!linkOrder.empty()) {
        Json out = Json::array();
        for (const auto& key : linkOrder) out.push_back(links[key]);
        merged["causalLinks"] = out;
    }
    return Validate(merged);
}

Json Project(const Json& snapshot, bool include_scope_ref,
             bool include_domain_refs) {
    Json snap = copyValid(snapshot);
    Json result = Json::object();
    result["specVersion"] = kSpecVersion;
    for (const char* key : {"runId", "rootRunId", "parentRunId", "actionId",
                            "attemptId", "sessionId"}) {
        if (snap.contains(key)) result[key] = snap.at(key);
    }
    for (const char* key : {"correlationRef", "sessionRef", "processRef",
                            "checkpointRef"}) {
        if (snap.contains(key)) result[key] = projectRef(snap.at(key));
    }
    if (include_scope_ref && snap.contains("scopeRef")) {
        result["scopeRef"] = projectRef(snap.at("scopeRef"));
    }
    if (include_domain_refs && snap.contains("domainRefs")) {
        Json refs = Json::array();
        for (const auto& ref : snap.at("domainRefs").as_array()) {
            refs.push_back(projectRef(ref));
        }
        result["domainRefs"] = refs;
    }
    if (snap.contains("causalLinks")) {
        Json links = Json::array();
        for (const auto& link : snap.at("causalLinks").as_array()) {
            Json item = Json::object();
            item["type"] = link.at("type");
            item["target"] = projectRef(link.at("target"));
            links.push_back(item);
        }
        result["causalLinks"] = links;
    }
    return result;
}

}  // namespace praxo::correlation
