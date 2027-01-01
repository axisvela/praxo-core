module praxo.correlation_envelope;

import praxo.json : JSONValue;

import praxo.correlation_json;
import praxo.correlation_types;

private enum string PROP_KIND = "praxo/correlation";
private enum string PROP_VERSION = "0.5.0";
private enum string MCP_META_KEY = "praxo.correlation/0.5.0";
private enum size_t MAX_ENVELOPE_BYTES = 4096;
private enum size_t MAX_PROPAGATION_CAUSAL_LINKS = 8;
private enum size_t MAX_WORKER_ENVELOPE_DOMAIN_REFS = 8;
private enum string OWN_RUN_SOURCE = "praxo-core";

package JSONValue encodeEnvelopeCore(JSONValue snapshot) {
    auto validated = validate(snapshot, false);
    if (!("runId" in validated.object) || !("rootRunId" in validated.object)) {
        throw invalidError("propagated snapshot requires runId and rootRunId");
    }
    JSONValue[string] envelope;
    envelope["kind"] = JSONValue(PROP_KIND);
    envelope["version"] = JSONValue(PROP_VERSION);
    envelope["runId"] = copyJson(validated.object["runId"]);
    envelope["rootRunId"] = copyJson(validated.object["rootRunId"]);
    if ("sessionId" in validated.object) {
        envelope["sessionId"] = copyJson(validated.object["sessionId"]);
    }
    foreach (key; ["correlationRef", "sessionRef", "processRef", "checkpointRef"]) {
        if (key in validated.object) {
            envelope[key] = projectRef(validated.object[key]);
        }
    }
    if ("domainRefs" in validated.object) {
        if (validated.object["domainRefs"].array.length > MAX_WORKER_ENVELOPE_DOMAIN_REFS) {
            throw invalidError("domainRefs exceeds propagation limit");
        }
        JSONValue[] refs;
        foreach (reference; validated.object["domainRefs"].array) refs ~= projectRef(reference);
        envelope["domainRefs"] = JSONValue(refs);
    }
    if ("causalLinks" in validated.object) {
        if (validated.object["causalLinks"].array.length > MAX_PROPAGATION_CAUSAL_LINKS) {
            throw invalidError("causalLinks exceeds propagation limit");
        }
        JSONValue[] links;
        foreach (link; validated.object["causalLinks"].array) {
            JSONValue[string] projected;
            projected["type"] = JSONValue(link.object["type"].str);
            projected["target"] = projectRef(link.object["target"]);
            links ~= JSONValue(projected);
        }
        envelope["causalLinks"] = JSONValue(links);
    }
    auto built = JSONValue(envelope);
    if (byteLenJson(built) > MAX_ENVELOPE_BYTES) {
        throw invalidError("envelope exceeds byte budget");
    }
    return built;
}

JSONValue encodeEnvelope(JSONValue snapshot) {
    return encodeEnvelopeCore(snapshot);
}

JSONValue decodeEnvelope(JSONValue value) {
    if (!isJsonObject(value)) throw invalidError("envelope must be an object");
    string[] allowed = [
        "kind", "version", "runId", "rootRunId", "sessionId",
        "correlationRef", "sessionRef", "processRef", "checkpointRef",
        "domainRefs", "causalLinks",
    ];
    foreach (key; value.object.keys) {
        bool known = false;
        foreach (allowedKey; allowed) if (allowedKey == key) known = true;
        if (!known) throw invalidError("envelope contains unknown fields");
    }
    auto kind = jsonGet(value, "kind");
    auto versionNode = jsonGet(value, "version");
    if (!isJsonString(kind) || kind.str != PROP_KIND ||
            !isJsonString(versionNode) || versionNode.str != PROP_VERSION) {
        throw invalidError("envelope kind or version mismatch");
    }
    if (byteLenJson(value) > MAX_ENVELOPE_BYTES) {
        throw invalidError("envelope exceeds byte budget");
    }
    JSONValue[string] snapshot;
    foreach (key; ["runId", "rootRunId", "sessionId"]) {
        if (key in value.object) snapshot[key] = copyJson(value.object[key]);
    }
    if (!("runId" in snapshot) || !("rootRunId" in snapshot)) {
        throw invalidError("envelope requires runId and rootRunId");
    }
    foreach (key; ["correlationRef", "sessionRef", "processRef", "checkpointRef"]) {
        if (key in value.object) snapshot[key] = copyJson(value.object[key]);
    }
    if ("domainRefs" in value.object) {
        auto refs = value.object["domainRefs"];
        if (!isJsonArray(refs) || refs.array.length > MAX_WORKER_ENVELOPE_DOMAIN_REFS) {
            throw invalidError("envelope domainRefs exceeds propagation limit");
        }
        snapshot["domainRefs"] = copyJson(refs);
    }
    if ("causalLinks" in value.object) {
        auto links = value.object["causalLinks"];
        if (!isJsonArray(links) || links.array.length > MAX_PROPAGATION_CAUSAL_LINKS) {
            throw invalidError("envelope causalLinks exceeds propagation limit");
        }
        snapshot["causalLinks"] = copyJson(links);
    }
    auto validated = validate(JSONValue(snapshot), true);
    foreach (key; ["correlationRef", "sessionRef", "processRef", "checkpointRef"]) {
        if (key in validated.object) validated.object[key].object["verified"] = JSONValue(false);
    }
    if ("domainRefs" in validated.object) {
        foreach (reference; validated.object["domainRefs"].array) {
            reference.object["verified"] = JSONValue(false);
        }
    }
    if ("causalLinks" in validated.object) {
        foreach (link; validated.object["causalLinks"].array) {
            link.object["target"].object["verified"] = JSONValue(false);
        }
    }
    return validated;
}

string encodeWorker(JSONValue snapshot) {
    auto envelope = encodeEnvelopeCore(snapshot);
    const string encoded = canonicalJson(envelope);
    if (byteLenText(encoded) > MAX_ENVELOPE_BYTES) {
        throw invalidError("worker envelope exceeds byte budget");
    }
    return encoded;
}

package JSONValue decodeWorkerCore(JSONValue payload) {
    if (!isJsonString(payload)) throw invalidError("worker payload must be a JSON string");
    const string text = payload.str;
    if (byteLenText(text) > MAX_ENVELOPE_BYTES) {
        throw invalidError("worker envelope exceeds byte budget");
    }
    JSONValue data;
    try {
        import praxo.json : parse;
        data = parse(text);
    } catch (Exception error) {
        throw invalidError("worker payload is not valid JSON");
    }
    return decodeEnvelope(data);
}

JSONValue decodeWorker(JSONValue payload) {
    return decodeWorkerCore(payload);
}

JSONValue decodeWorker(string payload) {
    return decodeWorkerCore(JSONValue(payload));
}

JSONValue encodeMcpMeta(JSONValue snapshot) {
    JSONValue[string] meta;
    meta[MCP_META_KEY] = encodeEnvelopeCore(snapshot);
    return JSONValue(meta);
}

JSONValue decodeMcpMeta(JSONValue meta) {
    if (!isJsonObject(meta)) throw invalidError("MCP _meta must be an object");
    if (!(MCP_META_KEY in meta.object)) {
        throw invalidError("MCP _meta missing correlation entry");
    }
    return decodeEnvelope(meta.object[MCP_META_KEY]);
}

package JSONValue adoptContextCore(JSONValue incoming, JSONValue localRunId, JSONValue sessionId, JSONValue hostScopeRef) {
    auto validated = validate(incoming, true);
    if (!("runId" in validated.object)) throw invalidError("propagated context has no runId");
    const string runId = validId(localRunId);
    if (runId == validated.object["runId"].str) {
        throw invalidError("adopted runId must differ from propagated runId");
    }
    JSONValue[string] result;
    result["runId"] = JSONValue(runId);
    result["rootRunId"] = JSONValue(runId);
    if (!isJsonNull(sessionId)) {
        result["sessionId"] = copyJson(sessionId);
    } else if ("sessionId" in validated.object) {
        result["sessionId"] = copyJson(validated.object["sessionId"]);
    }
    foreach (key; ["correlationRef", "sessionRef", "processRef", "checkpointRef"]) {
        if (key in validated.object) {
            auto reference = projectRef(validated.object[key]);
            reference.object["verified"] = JSONValue(false);
            result[key] = reference;
        }
    }
    if (!isJsonNull(hostScopeRef)) {
        result["scopeRef"] = validateRefCore(hostScopeRef, ["scope"], false, true);
    }
    if ("domainRefs" in validated.object) {
        JSONValue[] refs;
        auto sourceRefs = validated.object["domainRefs"].array;
        const size_t limit = sourceRefs.length > MAX_WORKER_ENVELOPE_DOMAIN_REFS
            ? MAX_WORKER_ENVELOPE_DOMAIN_REFS : sourceRefs.length;
        foreach (index; 0 .. limit) {
            auto reference = projectRef(sourceRefs[index]);
            reference.object["verified"] = JSONValue(false);
            refs ~= reference;
        }
        result["domainRefs"] = JSONValue(refs);
    }
    JSONValue[] links;
    if ("causalLinks" in validated.object) {
        foreach (link; validated.object["causalLinks"].array) {
            auto target = projectRef(link.object["target"]);
            target.object["verified"] = JSONValue(false);
            JSONValue[string] projected;
            projected["type"] = JSONValue(link.object["type"].str);
            projected["target"] = target;
            links ~= JSONValue(projected);
        }
    }
    JSONValue[string] newTarget;
    newTarget["source"] = JSONValue(OWN_RUN_SOURCE);
    newTarget["type"] = JSONValue("run");
    newTarget["id"] = copyJson(validated.object["runId"]);
    newTarget["verified"] = JSONValue(false);
    JSONValue[string] newLink;
    newLink["type"] = JSONValue("links-run");
    newLink["target"] = JSONValue(newTarget);
    auto newLinkValue = JSONValue(newLink);
    const string newKey = canonicalJson(linkKeyJson(newLinkValue));
    bool duplicate = false;
    foreach (link; links) {
        if (canonicalJson(linkKeyJson(link)) == newKey) duplicate = true;
    }
    if (!duplicate) links ~= newLinkValue;
    if (links.length > 0) {
        if (links.length > MAX_CAUSAL_LINKS) {
            throw invalidError("adopted causalLinks exceed snapshot limit");
        }
        result["causalLinks"] = JSONValue(links);
    }
    return validate(JSONValue(result), false);
}

JSONValue adoptContext(JSONValue incoming, JSONValue localRunId, JSONValue sessionId = JSONValue(null), JSONValue hostScopeRef = JSONValue(null)) {
    return adoptContextCore(incoming, localRunId, sessionId, hostScopeRef);
}

JSONValue adoptContext(JSONValue incoming, string localRunId, JSONValue sessionId = JSONValue(null), JSONValue hostScopeRef = JSONValue(null)) {
    return adoptContextCore(incoming, JSONValue(localRunId), sessionId, hostScopeRef);
}

JSONValue adoptWorkerContext(JSONValue payload, JSONValue localRunId, JSONValue sessionId = JSONValue(null), JSONValue hostScopeRef = JSONValue(null)) {
    return adoptContextCore(decodeWorkerCore(payload), localRunId, sessionId, hostScopeRef);
}

JSONValue adoptWorkerContext(JSONValue payload, string localRunId, JSONValue sessionId = JSONValue(null), JSONValue hostScopeRef = JSONValue(null)) {
    return adoptContextCore(decodeWorkerCore(payload), JSONValue(localRunId), sessionId, hostScopeRef);
}

JSONValue adoptMcpContext(JSONValue meta, JSONValue localRunId, JSONValue sessionId = JSONValue(null), JSONValue hostScopeRef = JSONValue(null)) {
    return adoptContextCore(decodeMcpMeta(meta), localRunId, sessionId, hostScopeRef);
}

JSONValue adoptMcpContext(JSONValue meta, string localRunId, JSONValue sessionId = JSONValue(null), JSONValue hostScopeRef = JSONValue(null)) {
    return adoptContextCore(decodeMcpMeta(meta), JSONValue(localRunId), sessionId, hostScopeRef);
}
