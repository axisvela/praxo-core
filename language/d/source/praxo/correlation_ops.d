module praxo.correlation_ops;

import praxo.json : JSONType, JSONValue, equals;

import praxo.correlation_json;
import praxo.correlation_types;

package JSONValue startRunCore(JSONValue parent, JSONValue runId, JSONValue sessionId, JSONValue host) {
    const string newRunId = validId(runId);
    JSONValue[string] result;
    if (isJsonNull(parent)) {
        result["runId"] = JSONValue(newRunId);
        result["rootRunId"] = JSONValue(newRunId);
        if (!isJsonNull(sessionId)) result["sessionId"] = copyJson(sessionId);
    } else {
        auto p = copyValid(parent);
        if (!("runId" in p.object)) throw invalidError("parent run has no runId");
        if (p.object["runId"].str == newRunId) {
            throw invalidError("spawn runId must differ from parent runId");
        }
        result["runId"] = JSONValue(newRunId);
        const string root = "rootRunId" in p.object ? p.object["rootRunId"].str : p.object["runId"].str;
        result["rootRunId"] = JSONValue(root);
        result["parentRunId"] = JSONValue(p.object["runId"].str);
        foreach (key; ["scopeRef", "correlationRef", "processRef", "sessionRef"]) {
            if (key in p.object) result[key] = copyJson(p.object[key]);
        }
        if (isJsonNull(sessionId) && "sessionId" in p.object) {
            result["sessionId"] = copyJson(p.object["sessionId"]);
        }
        if (!isJsonNull(sessionId)) result["sessionId"] = copyJson(sessionId);
    }
    if (!isJsonNull(host) && pyTruthy(host)) {
        if (!isJsonObject(host)) throw invalidError("host context contains non-host keys");
        foreach (key; host.object.keys) {
            if (key != "scopeRef" && key != "correlationRef" &&
                    key != "sessionRef" && key != "processRef") {
                throw invalidError("host context contains non-host keys");
            }
        }
        foreach (key, item; host.object) {
            result[key] = validateRefCore(item, refFieldTypes(key), false, true);
        }
    }
    return validate(JSONValue(result), false);
}

JSONValue startRun(JSONValue parent, JSONValue runId, JSONValue sessionId = JSONValue(null), JSONValue host = JSONValue(null)) {
    return startRunCore(parent, runId, sessionId, host);
}

JSONValue startRun(JSONValue parent, string runId, JSONValue sessionId = JSONValue(null), JSONValue host = JSONValue(null)) {
    return startRunCore(parent, JSONValue(runId), sessionId, host);
}

JSONValue startAction(JSONValue snapshot, JSONValue actionId) {
    auto result = copyValid(snapshot);
    result.object["actionId"] = JSONValue(validId(actionId));
    if ("attemptId" in result.object) result.object.remove("attemptId");
    return validate(result, false);
}

JSONValue startAction(JSONValue snapshot, string actionId) {
    return startAction(snapshot, JSONValue(actionId));
}

JSONValue startAttempt(JSONValue snapshot, JSONValue attemptId) {
    auto result = copyValid(snapshot);
    if (!("actionId" in result.object)) throw invalidError("attempt requires actionId");
    const string newAttempt = validId(attemptId);
    if ("attemptId" in result.object && result.object["attemptId"].str == newAttempt) {
        throw invalidError("attemptId must be fresh per dispatch");
    }
    result.object["attemptId"] = JSONValue(newAttempt);
    return validate(result, false);
}

JSONValue startAttempt(JSONValue snapshot, string attemptId) {
    return startAttempt(snapshot, JSONValue(attemptId));
}

JSONValue authorizeRetry(JSONValue data) {
    if (!isJsonObject(data)) throw invalidError("retry input must be an object");
    auto certaintyValue = jsonGet(data, "effectCertainty");
    if (!isJsonString(certaintyValue)) throw invalidError("unknown effectCertainty");
    const string certainty = certaintyValue.str;
    if (certainty != "not-started" && certainty != "proven-no-effect" &&
            certainty != "committed" && certainty != "unknown") {
        throw invalidError("unknown effectCertainty");
    }
    foreach (key; ["idempotent", "hasIdempotencyKey", "reconciled", "effectConfirmedAbsent"]) {
        if (key in data.object && !isJsonBool(data.object[key])) {
            throw invalidError(key ~ " must be boolean");
        }
    }
    bool idempotent = jsonHasKey(data, "idempotent") && jsonBoolValue(data.object["idempotent"]);
    bool hasKey = jsonHasKey(data, "hasIdempotencyKey") && jsonBoolValue(data.object["hasIdempotencyKey"]);
    bool reconciled = jsonHasKey(data, "reconciled") && jsonBoolValue(data.object["reconciled"]);
    bool absent = jsonHasKey(data, "effectConfirmedAbsent") && jsonBoolValue(data.object["effectConfirmedAbsent"]);
    JSONValue[string] result;
    if (certainty == "committed") {
        result["allowRetry"] = JSONValue(false);
        result["reason"] = JSONValue("committed-effect");
    } else if (certainty == "not-started" || certainty == "proven-no-effect") {
        result["allowRetry"] = JSONValue(true);
        result["reason"] = JSONValue("no-effect-evidence");
    } else if (reconciled && absent) {
        result["allowRetry"] = JSONValue(true);
        result["reason"] = JSONValue("reconciled-absent");
    } else if (idempotent && hasKey) {
        result["allowRetry"] = JSONValue(true);
        result["reason"] = JSONValue("idempotency-key");
    } else {
        result["allowRetry"] = JSONValue(false);
        result["reason"] = JSONValue("unknown-effect-no-idempotency");
    }
    return JSONValue(result);
}

JSONValue resumeRun(JSONValue previous, JSONValue newRunId, JSONValue checkpointRef = JSONValue(null), JSONValue relation = JSONValue("resume-of"), JSONValue hostScopeRef = JSONValue(null)) {
    auto p = copyValid(previous);
    if (!("runId" in p.object)) throw invalidError("previous run has no runId");
    const string newId = validId(newRunId);
    if (newId == p.object["runId"].str) throw invalidError("resume must mint a new runId");
    if (!isJsonString(relation) ||
            (relation.str != "resume-of" && relation.str != "retry-of")) {
        throw invalidError("resume relation must be resume-of or retry-of");
    }
    const string relationText = relation.str;
    JSONValue[string] result;
    result["runId"] = JSONValue(newId);
    result["rootRunId"] = JSONValue(newId);
    JSONValue[] links;
    JSONValue[string] runTarget;
    runTarget["source"] = JSONValue("praxo-core");
    runTarget["type"] = JSONValue("run");
    runTarget["id"] = JSONValue(p.object["runId"].str);
    runTarget["verified"] = JSONValue(true);
    JSONValue[string] runLink;
    runLink["type"] = JSONValue(relationText);
    runLink["target"] = JSONValue(runTarget);
    links ~= JSONValue(runLink);
    if (!isJsonNull(checkpointRef)) {
        auto cref = validateRefCore(checkpointRef, ["checkpoint"], false, true);
        result["checkpointRef"] = copyJson(cref);
        JSONValue[string] checkpointLink;
        checkpointLink["type"] = JSONValue(relationText);
        checkpointLink["target"] = copyJson(cref);
        links ~= JSONValue(checkpointLink);
    }
    result["causalLinks"] = JSONValue(links);
    foreach (key; ["sessionId", "correlationRef", "processRef"]) {
        if (key in p.object) result[key] = copyJson(p.object[key]);
    }
    if (!isJsonNull(hostScopeRef)) {
        result["scopeRef"] = validateRefCore(hostScopeRef, ["scope"], false, true);
    }
    return validate(JSONValue(result), false);
}

JSONValue resumeRun(JSONValue previous, string newRunId, JSONValue checkpointRef = JSONValue(null), string relation = "resume-of", JSONValue hostScopeRef = JSONValue(null)) {
    return resumeRun(previous, JSONValue(newRunId), checkpointRef, JSONValue(relation), hostScopeRef);
}

JSONValue addCausalLink(JSONValue snapshot, JSONValue link, bool untrusted = false) {
    auto result = copyValid(snapshot);
    auto item = validateLinkCore(link, untrusted);
    JSONValue[] links;
    if ("causalLinks" in result.object) links = result.object["causalLinks"].array.dup;
    auto keyText = canonicalJson(linkKeyJson(item));
    foreach (existing; links) {
        if (canonicalJson(linkKeyJson(existing)) == keyText) {
            return validate(result, false);
        }
    }
    if (links.length >= MAX_CAUSAL_LINKS) throw invalidError("causalLinks limit reached");
    links ~= item;
    result.object["causalLinks"] = JSONValue(links);
    return validate(result, false);
}

JSONValue addDomainRef(JSONValue snapshot, JSONValue reference, bool untrusted = false) {
    auto result = copyValid(snapshot);
    auto item = validateRefCore(reference, null, untrusted);
    JSONValue[] refs;
    if ("domainRefs" in result.object) refs = result.object["domainRefs"].array.dup;
    auto keyText = canonicalJson(refKeyJson(item));
    foreach (index, existing; refs) {
        if (canonicalJson(refKeyJson(existing)) == keyText) {
            JSONValue merged = copyJson(existing);
            merged.object["verified"] = JSONValue(
                jsonBoolValue(existing.object["verified"]) &&
                jsonBoolValue(item.object["verified"]));
            refs[index] = merged;
            result.object["domainRefs"] = JSONValue(refs);
            return validate(result, false);
        }
    }
    if (refs.length >= MAX_DOMAIN_REFS) throw invalidError("domainRefs limit reached");
    refs ~= item;
    result.object["domainRefs"] = JSONValue(refs);
    return validate(result, false);
}

private JSONValue mergeRefPair(JSONValue left, JSONValue right) {
    auto merged = copyJson(right);
    merged.object["verified"] = JSONValue(
        (("verified" in left.object) && jsonBoolValue(left.object["verified"])) &&
        (("verified" in right.object) && jsonBoolValue(right.object["verified"])));
    return merged;
}

JSONValue resolveContext(JSONValue explicit, JSONValue ambient, bool untrustedExplicit = false) {
    if (isJsonNull(explicit) && isJsonNull(ambient)) {
        throw invalidError("no context provided");
    }
    JSONValue a = isJsonNull(ambient) ? JSONValue(null) : copyValid(ambient);
    JSONValue e = isJsonNull(explicit) ? JSONValue(null) : validate(explicit, untrustedExplicit);
    if (isJsonNull(e)) return copyJson(a);
    if (isJsonNull(a)) return copyJson(e);
    foreach (key; ["runId", "rootRunId", "sessionId", "parentRunId"]) {
        if ((key in a.object) && (key in e.object) &&
                a.object[key].str != e.object[key].str) {
            throw conflictError("explicit and ambient disagree on " ~ key);
        }
    }
    foreach (key; REF_FIELDS) {
        if ((key in a.object) && (key in e.object)) {
            if (!equals(refKeyJson(a.object[key]), refKeyJson(e.object[key]))) {
                throw conflictError("explicit and ambient disagree on " ~ key);
            }
        }
    }
    auto merged = copyJson(a);
    foreach (key; ["runId", "rootRunId", "sessionId", "parentRunId"]) {
        if (!(key in merged.object) && (key in e.object)) {
            merged.object[key] = copyJson(e.object[key]);
        }
    }
    foreach (key; ["actionId", "attemptId"]) {
        if (key in e.object) merged.object[key] = copyJson(e.object[key]);
        else if (key in a.object) merged.object[key] = copyJson(a.object[key]);
    }
    foreach (key; REF_FIELDS) {
        if ((key in a.object) && (key in e.object)) {
            merged.object[key] = mergeRefPair(a.object[key], e.object[key]);
        } else if (key in e.object) {
            merged.object[key] = copyJson(e.object[key]);
        }
    }
    JSONValue[] domainRefs;
    string[] domainKeys;
    if ("domainRefs" in a.object) {
        foreach (reference; a.object["domainRefs"].array) {
            auto keyText = canonicalJson(refKeyJson(reference));
            bool seen = false;
            foreach (existing; domainKeys) if (existing == keyText) seen = true;
            if (!seen) {
                domainKeys ~= keyText;
                domainRefs ~= copyJson(reference);
            }
        }
    }
    if ("domainRefs" in e.object) {
        foreach (reference; e.object["domainRefs"].array) {
            auto keyText = canonicalJson(refKeyJson(reference));
            bool found = false;
            foreach (index, existing; domainKeys) {
                if (existing == keyText) {
                    domainRefs[index].object["verified"] = JSONValue(
                        jsonBoolValue(domainRefs[index].object["verified"]) ||
                        jsonBoolValue(reference.object["verified"]));
                    found = true;
                    break;
                }
            }
            if (!found) {
                domainKeys ~= keyText;
                domainRefs ~= copyJson(reference);
            }
        }
    }
    if (domainRefs.length > 0) merged.object["domainRefs"] = JSONValue(domainRefs);
    JSONValue[] links;
    string[] linkKeys;
    foreach (source; [a, e]) {
        if (!("causalLinks" in source.object)) continue;
        foreach (link; source.object["causalLinks"].array) {
            auto keyText = canonicalJson(linkKeyJson(link));
            bool found = false;
            foreach (index, existing; linkKeys) {
                if (existing == keyText) {
                    links[index] = copyJson(link);
                    found = true;
                    break;
                }
            }
            if (!found) {
                linkKeys ~= keyText;
                links ~= copyJson(link);
            }
        }
    }
    if (links.length > 0) merged.object["causalLinks"] = JSONValue(links);
    return validate(merged, false);
}

JSONValue project(JSONValue snapshot, bool includeScopeRef = false, bool includeDomainRefs = false) {
    auto snap = copyValid(snapshot);
    JSONValue[string] result;
    result["specVersion"] = JSONValue(CORRELATION_SPEC_VERSION);
    foreach (key; STRING_FIELDS) {
        if (key in snap.object) result[key] = copyJson(snap.object[key]);
    }
    foreach (key; ["correlationRef", "sessionRef", "processRef", "checkpointRef"]) {
        if (key in snap.object) result[key] = projectRef(snap.object[key]);
    }
    if (includeScopeRef && ("scopeRef" in snap.object)) {
        result["scopeRef"] = projectRef(snap.object["scopeRef"]);
    }
    if (includeDomainRefs && ("domainRefs" in snap.object)) {
        JSONValue[] refs;
        foreach (reference; snap.object["domainRefs"].array) refs ~= projectRef(reference);
        result["domainRefs"] = JSONValue(refs);
    }
    if ("causalLinks" in snap.object) {
        JSONValue[] links;
        foreach (link; snap.object["causalLinks"].array) {
            JSONValue[string] projected;
            projected["type"] = JSONValue(link.object["type"].str);
            projected["target"] = projectRef(link.object["target"]);
            links ~= JSONValue(projected);
        }
        result["causalLinks"] = JSONValue(links);
    }
    return JSONValue(result);
}
