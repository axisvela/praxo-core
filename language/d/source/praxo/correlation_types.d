module praxo.correlation_types;

import std.string : strip;

import praxo.json : JSONType, JSONValue, equals;

import praxo.correlation_json;

enum CORRELATION_SPEC_VERSION = "0.5.0";
enum CORRELATION_INVALID = "AGENT_CORRELATION_INVALID";
enum CORRELATION_CONFLICT = "AGENT_CORRELATION_CONFLICT";

package enum size_t MAX_SNAPSHOT_BYTES = 4096;
package enum size_t MAX_ID_LENGTH = 128;
package enum size_t MAX_DOMAIN_REFS = 32;
package enum size_t MAX_CAUSAL_LINKS = 16;
package enum size_t MAX_REF_ID_LENGTH = 256;
package enum size_t MAX_REF_VERSION_LENGTH = 64;

package immutable string[] SNAPSHOT_FIELDS = [
    "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId",
    "scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef",
    "domainRefs", "causalLinks",
];

package immutable string[] STRING_FIELDS = [
    "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId",
];

package immutable string[] REF_FIELDS = [
    "scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef",
];

package immutable string[] REF_TYPES = [
    "scope", "correlation", "session", "process", "checkpoint", "run", "event",
    "namespace", "registryAgent", "principal", "instance", "policyEvaluation",
    "policyDecision", "approval", "grant", "humanDecision", "effect", "receipt",
    "operation", "twin", "assertion", "snapshot", "sandbox", "external",
];

class CorrelationException : Exception {
    string code;

    this(string code, string message) {
        super(message.length > 0 ? message : code);
        this.code = code;
    }
}

package CorrelationException invalidError(string detail = "") {
    return new CorrelationException(CORRELATION_INVALID, detail);
}

package CorrelationException conflictError(string detail = "") {
    return new CorrelationException(CORRELATION_CONFLICT, detail);
}

private void require(bool condition, string detail) {
    if (!condition) throw invalidError(detail);
}

package string[] refFieldTypes(string field) {
    switch (field) {
        case "scopeRef": return ["scope"];
        case "correlationRef": return ["correlation"];
        case "sessionRef": return ["session"];
        case "processRef": return ["process"];
        case "checkpointRef": return ["checkpoint"];
        default: return [];
    }
}

private string[] causalEdgeTargets(string edgeType) {
    switch (edgeType) {
        case "triggered-by": return ["event", "operation", "process"];
        case "retry-of": return ["run", "operation"];
        case "resume-of": return ["run", "checkpoint"];
        case "compensates": return ["effect", "operation"];
        case "authorized-by": return ["policyDecision"];
        case "approved-by": return ["approval"];
        case "human-decided-by": return ["humanDecision"];
        case "evaluated-by": return ["policyEvaluation"];
        case "observes": return ["effect", "receipt", "assertion"];
        case "links-run": return ["run"];
        default: return [];
    }
}

private bool isLowerAlpha(ubyte ch) {
    return ch >= 'a' && ch <= 'z';
}

private bool isLowerAlnum(ubyte ch) {
    return isLowerAlpha(ch) || (ch >= '0' && ch <= '9');
}

private bool isSourceValid(string text) {
    if (text.length < 1 || text.length > 64) return false;
    const ubyte first = cast(ubyte) text[0];
    if (!isLowerAlnum(first)) return false;
    foreach (ubyte ch; cast(const(ubyte)[]) text[1 .. $]) {
        if (!(isLowerAlnum(ch) || ch == '.' || ch == '_' || ch == '-')) return false;
    }
    return true;
}

private bool isRefTypePatternValid(string text) {
    if (text.length < 1 || text.length > 64) return false;
    const ubyte first = cast(ubyte) text[0];
    if (!isLowerAlpha(first)) return false;
    foreach (ubyte ch; cast(const(ubyte)[]) text[1 .. $]) {
        if (!((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9'))) {
            return false;
        }
    }
    return true;
}

private bool isIdPatternValid(string text) {
    if (text.length < 1 || text.length > MAX_ID_LENGTH) return false;
    foreach (ubyte ch; cast(const(ubyte)[]) text) {
        if (!((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
            (ch >= '0' && ch <= '9') || ch == '.' || ch == '_' || ch == ':' || ch == '-')) {
            return false;
        }
    }
    return true;
}

private bool containsString(const string[] values, string needle) {
    foreach (value; values) if (value == needle) return true;
    return false;
}

package string validId(JSONValue value) {
    require(isJsonString(value), "id must be a non-empty trimmed string");
    const string text = value.str;
    require(text.length > 0 && isTrimmed(text), "id must be a non-empty trimmed string");
    require(utf8CodepointLength(text) <= MAX_ID_LENGTH && !hasControl(text),
        "id exceeds length or contains control characters");
    require(isIdPatternValid(text), "id format rejected");
    return text;
}

package JSONValue projectRef(JSONValue reference) {
    JSONValue[string] result;
    result["source"] = JSONValue(reference.object["source"].str);
    result["type"] = JSONValue(reference.object["type"].str);
    result["id"] = JSONValue(reference.object["id"].str);
    if ("version" in reference.object) {
        result["version"] = copyJson(reference.object["version"]);
    }
    return JSONValue(result);
}

package JSONValue refKeyJson(JSONValue reference) {
    JSONValue versionValue = "version" in reference.object ? copyJson(reference.object["version"]) : JSONValue(null);
    JSONValue[] values = [
        JSONValue(reference.object["source"].str),
        JSONValue(reference.object["type"].str),
        JSONValue(reference.object["id"].str),
        versionValue,
    ];
    return JSONValue(values);
}

package JSONValue linkKeyJson(JSONValue link) {
    JSONValue[] values = [
        JSONValue(link.object["type"].str),
        refKeyJson(link.object["target"]),
    ];
    return JSONValue(values);
}

package JSONValue validateRefCore(JSONValue value, const string[] expectedTypes, bool untrusted, bool restrictTypes = false) {
    if (!isJsonObject(value)) throw invalidError("ref must be an object");
    foreach (key; value.object.keys) {
        if (key != "source" && key != "type" && key != "id" &&
                key != "version" && key != "verified") {
            throw invalidError("ref contains unknown fields");
        }
    }
    auto source = jsonGet(value, "source");
    auto rtype = jsonGet(value, "type");
    auto rid = jsonGet(value, "id");
    if (!isJsonString(source) || !isSourceValid(source.str)) {
        throw invalidError("ref source invalid");
    }
    if (!isJsonString(rtype) || !containsString(REF_TYPES, rtype.str) ||
            !isRefTypePatternValid(rtype.str)) {
        throw invalidError("ref type not in frozen enum");
    }
    if (restrictTypes && !containsString(expectedTypes, rtype.str)) {
        throw invalidError("ref type not allowed for this field or edge");
    }
    if (!isJsonString(rid) || rid.str.length == 0 || !isTrimmed(rid.str) ||
            utf8CodepointLength(rid.str) > MAX_REF_ID_LENGTH || hasControl(rid.str)) {
        throw invalidError("ref id invalid");
    }
    JSONValue[string] result;
    result["source"] = JSONValue(source.str);
    result["type"] = JSONValue(rtype.str);
    result["id"] = JSONValue(rid.str);
    if ("version" in value.object) {
        auto versionNode = value.object["version"];
        if (!isJsonString(versionNode) || versionNode.str.length == 0 ||
                utf8CodepointLength(versionNode.str) > MAX_REF_VERSION_LENGTH ||
                hasControl(versionNode.str)) {
            throw invalidError("ref version invalid");
        }
        result["version"] = JSONValue(versionNode.str);
    }
    auto verified = jsonGetOr(value, "verified", JSONValue(false));
    if (!isJsonBool(verified)) throw invalidError("ref verified must be a boolean");
    result["verified"] = JSONValue(untrusted ? false : jsonBoolValue(verified));
    return JSONValue(result);
}

JSONValue validateRef(JSONValue value) {
    return validateRefCore(value, null, false);
}

JSONValue validateRef(JSONValue value, bool untrusted) {
    return validateRefCore(value, null, untrusted);
}

JSONValue validateRef(JSONValue value, JSONValue expectedTypes, bool untrusted = false) {
    string[] types;
    bool restrictTypes = isJsonArray(expectedTypes);
    if (restrictTypes) {
        foreach (item; expectedTypes.array) {
            if (isJsonString(item)) types ~= item.str;
        }
    }
    return validateRefCore(value, types, untrusted, restrictTypes);
}

JSONValue validateRef(JSONValue value, const string[] expectedTypes, bool untrusted = false) {
    return validateRefCore(value, expectedTypes, untrusted, true);
}

package JSONValue validateLinkCore(JSONValue value, bool untrusted) {
    if (!isJsonObject(value) || value.object.length != 2 ||
            !("type" in value.object) || !("target" in value.object)) {
        throw invalidError("causal link must have exactly type and target");
    }
    auto ltype = jsonGet(value, "type");
    if (!isJsonString(ltype)) throw invalidError("causal edge type not in frozen enum");
    auto targets = causalEdgeTargets(ltype.str);
    if (targets.length == 0) throw invalidError("causal edge type not in frozen enum");
    auto target = validateRefCore(jsonGet(value, "target"), targets, untrusted, true);
    JSONValue[string] result;
    result["type"] = JSONValue(ltype.str);
    result["target"] = target;
    return JSONValue(result);
}

JSONValue validateLink(JSONValue value, bool untrusted = false) {
    return validateLinkCore(value, untrusted);
}

JSONValue validate(JSONValue value, bool untrusted = false) {
    if (!isJsonObject(value)) throw invalidError("snapshot must be an object");
    foreach (key; value.object.keys) {
        if (!containsString(SNAPSHOT_FIELDS, key)) {
            throw invalidError("snapshot contains unknown fields");
        }
    }
    JSONValue[string] result;
    foreach (key; STRING_FIELDS) {
        if (!(key in value.object)) continue;
        auto item = value.object[key];
        if (key == "sessionId") {
            if (!isJsonString(item) || item.str.length == 0 ||
                    utf8CodepointLength(item.str) > 128 ||
                    !isTrimmed(item.str) || hasControl(item.str)) {
                throw invalidError("sessionId invalid");
            }
            result[key] = JSONValue(item.str);
        } else {
            result[key] = JSONValue(validId(item));
        }
    }
    if ("runId" in result && "parentRunId" in result &&
            result["runId"].str == result["parentRunId"].str) {
        throw invalidError("run cannot be its own parent");
    }
    foreach (key; REF_FIELDS) {
        if (!(key in value.object)) continue;
        auto item = value.object[key];
        if (isJsonNull(item)) {
            throw invalidError(key ~ " must be omitted when absent, not null");
        }
        result[key] = validateRefCore(item, refFieldTypes(key), untrusted, true);
    }
    if ("domainRefs" in value.object) {
        auto raw = value.object["domainRefs"];
        if (!isJsonArray(raw) || raw.array.length > MAX_DOMAIN_REFS) {
            throw invalidError("domainRefs exceeds limit");
        }
        JSONValue[] merged;
        string[] keys;
        foreach (item; raw.array) {
            auto reference = validateRefCore(item, null, untrusted, false);
            auto keyText = canonicalJson(refKeyJson(reference));
            bool seen = false;
            foreach (existing; keys) if (existing == keyText) seen = true;
            if (!seen) {
                keys ~= keyText;
                merged ~= reference;
            }
        }
        if (merged.length > 0) result["domainRefs"] = JSONValue(merged);
    }
    if ("causalLinks" in value.object) {
        auto raw = value.object["causalLinks"];
        if (!isJsonArray(raw) || raw.array.length > MAX_CAUSAL_LINKS) {
            throw invalidError("causalLinks exceeds limit");
        }
        JSONValue[] merged;
        string[] keys;
        foreach (item; raw.array) {
            auto link = validateLinkCore(item, untrusted);
            auto keyText = canonicalJson(linkKeyJson(link));
            bool seen = false;
            foreach (existing; keys) if (existing == keyText) seen = true;
            if (!seen) {
                keys ~= keyText;
                merged ~= link;
            }
        }
        if (merged.length > 0) result["causalLinks"] = JSONValue(merged);
    }
    auto built = JSONValue(result);
    if (byteLenJson(built) > MAX_SNAPSHOT_BYTES) {
        throw invalidError("snapshot exceeds byte budget");
    }
    return copyJson(built);
}

package JSONValue copyValid(JSONValue snapshot) {
    return copyJson(validate(snapshot, false));
}


