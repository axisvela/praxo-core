module praxo.correlation_propagation;

import std.string : toLower;

import praxo.json : JSONType, JSONValue;

import praxo.correlation_json;
import praxo.correlation_types;

private enum size_t MAX_TRACESTATE_BYTES = 512;
private enum size_t MAX_TRACESTATE_MEMBERS = 32;

private bool isLowerHexChar(ubyte ch) {
    return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f');
}

private bool isLowerHexString(string text) {
    foreach (ubyte ch; cast(const(ubyte)[]) text) {
        if (!isLowerHexChar(ch)) return false;
    }
    return true;
}

private bool isZeroHexString(string text) {
    if (text.length == 0) return false;
    foreach (ubyte ch; cast(const(ubyte)[]) text) {
        if (ch != '0') return false;
    }
    return true;
}

private int lowerHexValue(char ch) {
    if (ch >= '0' && ch <= '9') return ch - '0';
    return ch - 'a' + 10;
}

package JSONValue validateTraceparentCore(JSONValue value) {
    if (!isJsonString(value) || utf8CodepointLength(value.str) > 55) {
        throw invalidError("traceparent must be a string of at most 55 characters");
    }
    const string text = value.str;
    if (text.length != 55 || text[2] != '-' || text[35] != '-' || text[52] != '-' ||
            text[0] != '0' || text[1] != '0') {
        throw invalidError("traceparent must be strict lowercase version 00");
    }
    const string traceId = text[3 .. 35];
    const string spanId = text[36 .. 52];
    const string flags = text[53 .. 55];
    if (!isLowerHexString(traceId) || !isLowerHexString(spanId) || !isLowerHexString(flags)) {
        throw invalidError("traceparent must be strict lowercase version 00");
    }
    if (isZeroHexString(traceId)) throw invalidError("traceparent trace-id must not be all zero");
    if (isZeroHexString(spanId)) throw invalidError("traceparent parent-id must not be all zero");
    JSONValue[string] result;
    result["version"] = JSONValue("00");
    result["traceId"] = JSONValue(traceId);
    result["spanId"] = JSONValue(spanId);
    result["flags"] = JSONValue(flags);
    result["sampled"] = JSONValue(
        (lowerHexValue(flags[0]) * 16 + lowerHexValue(flags[1])) % 2 == 1);
    return JSONValue(result);
}

JSONValue validateTraceparent(JSONValue value) {
    return validateTraceparentCore(value);
}

JSONValue validateTraceparent(string value) {
    return validateTraceparentCore(JSONValue(value));
}

private JSONValue validateTracestateCore(JSONValue value) {
    if (isJsonNull(value)) return jsonEmptyArray();
    if (!isJsonString(value)) throw invalidError("tracestate must be a string");
    const string text = value.str;
    if (hasControl(text)) throw invalidError("tracestate contains control characters");
    if (byteLenText(text) > MAX_TRACESTATE_BYTES) throw invalidError("tracestate exceeds byte limit");
    if (trimPy(text).length == 0) throw invalidError("tracestate must not be empty when present");
    string[] members;
    size_t start = 0;
    foreach (index, char ch; text) {
        if (ch == ',') {
            members ~= text[start .. index];
            start = index + 1;
        }
    }
    members ~= text[start .. $];
    if (members.length > MAX_TRACESTATE_MEMBERS) throw invalidError("tracestate exceeds member limit");
    string[] seen;
    JSONValue[] parsed;
    foreach (member; members) {
        const string item = trimPy(member);
        size_t eq = size_t.max;
        foreach (index, char ch; item) {
            if (ch == '=') {
                eq = index;
                break;
            }
        }
        if (eq == size_t.max) throw invalidError("tracestate member missing '='");
        const string key = item[0 .. eq];
        const string val = item[eq + 1 .. $];
        if (!isTracestateKeyValid(key)) throw invalidError("tracestate key invalid");
        foreach (existing; seen) {
            if (existing == key) throw invalidError("duplicate tracestate key");
        }
        if (val.length == 0) throw invalidError("tracestate value invalid");
        foreach (ubyte ch; cast(const(ubyte)[]) val) {
            if (!((ch >= 0x20 && ch <= 0x2B) || (ch >= 0x2D && ch <= 0x3C) ||
                    (ch >= 0x3E && ch <= 0x7E))) {
                throw invalidError("tracestate value invalid");
            }
        }
        if (val[0] == ' ' || val[$ - 1] == ' ') {
            throw invalidError("tracestate value invalid");
        }
        seen ~= key;
        JSONValue[string] entry;
        entry["key"] = JSONValue(key);
        entry["value"] = JSONValue(val);
        parsed ~= JSONValue(entry);
    }
    return JSONValue(parsed);
}

private bool isTracestateKeyValid(string key) {
    if (key.length == 0) return false;
    size_t at = size_t.max;
    foreach (index, char ch; key) {
        if (ch == '@') {
            if (at != size_t.max) return false;
            at = index;
        }
    }
    if (at == size_t.max) {
        if (key.length > 256) return false;
        const ubyte first = cast(ubyte) key[0];
        if (!(first >= 'a' && first <= 'z')) return false;
        foreach (ubyte ch; cast(const(ubyte)[]) key[1 .. $]) {
            const bool ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
                ch == '_' || ch == '*' || ch == '/' || ch == ':' || ch == '-';
            if (!ok) return false;
        }
        return true;
    }
    const string left = key[0 .. at];
    const string right = key[at + 1 .. $];
    if (left.length == 0 || right.length == 0 || right.length > 256) return false;
    const ubyte leftFirst = cast(ubyte) left[0];
    if (!((leftFirst >= 'a' && leftFirst <= 'z') || (leftFirst >= '0' && leftFirst <= '9'))) {
        return false;
    }
    foreach (ubyte ch; cast(const(ubyte)[]) left) {
        const bool ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
            ch == '_' || ch == '-';
        if (!ok) return false;
    }
    const ubyte rightFirst = cast(ubyte) right[0];
    if (!(rightFirst >= 'a' && rightFirst <= 'z')) return false;
    foreach (ubyte ch; cast(const(ubyte)[]) right[1 .. $]) {
        const bool ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
            ch == '_' || ch == '*' || ch == '-';
        if (!ok) return false;
    }
    return true;
}

JSONValue validateTracestate(JSONValue value) {
    return validateTracestateCore(value);
}

JSONValue validateTracestate(string value) {
    return validateTracestateCore(JSONValue(value));
}

package string formatTraceparentCore(JSONValue traceId, JSONValue spanId, JSONValue flags) {
    if (!isJsonString(traceId) || traceId.str.length != 32 ||
            !isLowerHexString(traceId.str)) {
        throw invalidError("trace-id must be 32 lowercase hex characters");
    }
    if (isZeroHexString(traceId.str)) throw invalidError("trace-id must not be all zero");
    if (!isJsonString(spanId) || spanId.str.length != 16 || !isLowerHexString(spanId.str)) {
        throw invalidError("span-id must be 16 lowercase hex characters");
    }
    if (isZeroHexString(spanId.str)) throw invalidError("span-id must not be all zero");
    if (!isJsonString(flags) || flags.str.length != 2 || !isLowerHexString(flags.str)) {
        throw invalidError("trace flags must be 2 lowercase hex characters");
    }
    const string value = "00-" ~ traceId.str ~ "-" ~ spanId.str ~ "-" ~ flags.str;
    validateTraceparentCore(JSONValue(value));
    return value;
}

string formatTraceparent(JSONValue traceId, JSONValue spanId, JSONValue flags = JSONValue("01")) {
    return formatTraceparentCore(traceId, spanId, flags);
}

string formatTraceparent(string traceId, string spanId, string flags = "01") {
    return formatTraceparentCore(JSONValue(traceId), JSONValue(spanId), JSONValue(flags));
}

JSONValue encodeObservation(JSONValue traceId = JSONValue(null), JSONValue spanId = JSONValue(null), JSONValue flags = JSONValue("01"), JSONValue tracestate = JSONValue(null), JSONValue traceparent = JSONValue(null)) {
    JSONValue effectiveTraceId = traceId;
    JSONValue effectiveSpanId = spanId;
    JSONValue effectiveFlags = flags;
    if (!isJsonNull(traceparent)) {
        auto parsed = validateTraceparentCore(traceparent);
        if (!isJsonNull(traceId) || !isJsonNull(spanId)) {
            throw invalidError("provide traceparent or trace_id/span_id, not both");
        }
        effectiveTraceId = parsed.object["traceId"];
        effectiveSpanId = parsed.object["spanId"];
        effectiveFlags = parsed.object["flags"];
    }
    const string header = formatTraceparentCore(effectiveTraceId, effectiveSpanId, effectiveFlags);
    JSONValue[string] headers;
    headers["traceparent"] = JSONValue(header);
    if (!isJsonNull(tracestate)) {
        auto parsedState = validateTracestateCore(tracestate);
        if (parsedState.array.length > 0) {
            string normalized;
            foreach (index, entry; parsedState.array) {
                if (index > 0) normalized ~= ",";
                normalized ~= entry.object["key"].str ~ "=" ~ entry.object["value"].str;
            }
            headers["tracestate"] = JSONValue(normalized);
        }
    }
    return JSONValue(headers);
}

JSONValue decodeObservation(JSONValue headers) {
    if (!isJsonObject(headers)) throw invalidError("headers must be an object");
    JSONValue[string] lowered;
    foreach (key, value; headers.object) {
        if (!isJsonString(value)) throw invalidError("header names and values must be strings");
        if (hasControl(value.str)) throw invalidError("header value contains control characters");
        lowered[toLower(key)] = value;
    }
    if (!("traceparent" in lowered)) throw invalidError("traceparent header is required");
    auto parsed = validateTraceparentCore(lowered["traceparent"]);
    auto tracestateRaw = "tracestate" in lowered ? lowered["tracestate"] : JSONValue(null);
    auto parsedState = validateTracestateCore(tracestateRaw);
    string normalizedState;
    foreach (index, entry; parsedState.array) {
        if (index > 0) normalizedState ~= ",";
        normalizedState ~= entry.object["key"].str ~ "=" ~ entry.object["value"].str;
    }
    JSONValue[string] result;
    result["traceId"] = copyJson(parsed.object["traceId"]);
    result["spanId"] = copyJson(parsed.object["spanId"]);
    result["flags"] = copyJson(parsed.object["flags"]);
    result["sampled"] = copyJson(parsed.object["sampled"]);
    result["tracestate"] = normalizedState.length > 0
        ? JSONValue(normalizedState) : JSONValue(null);
    return JSONValue(result);
}
