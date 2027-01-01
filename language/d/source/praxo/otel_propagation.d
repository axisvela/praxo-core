module praxo.otel_propagation;

import std.string : strip, toLower;
import praxo.errors : PraxoError;
import praxo.lifecycle : W3cSpanContext;

private enum size_t MAX_TRACE_STATE_BYTES = 512;
private enum size_t MAX_TRACE_STATE_MEMBERS = 32;

class InvalidTraceParentError : PraxoError {
    this(string message = "otel: invalid traceparent") {
        super("AGENT_CORRELATION_INVALID", message);
    }
}

private void invalid() {
    throw new InvalidTraceParentError();
}

private bool isLowerHex(char ch) {
    return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f');
}

private bool isLowerHexString(string value, size_t expectedLength) {
    if (value.length != expectedLength) return false;
    foreach (char ch; value) {
        if (!isLowerHex(ch)) return false;
    }
    return true;
}

private bool isZeroHex(string value) {
    if (value.length == 0) return false;
    foreach (char ch; value) {
        if (ch != '0') return false;
    }
    return true;
}

private bool hasControl(string value) {
    foreach (ubyte ch; cast(const(ubyte)[]) value) {
        if (ch < 32 || ch == 127) return true;
    }
    return false;
}

W3cSpanContext parseTraceParent(string value) {
    if (value is null || value.length > 55 || value.length != 55) invalid();
    if (value[2] != '-' || value[35] != '-' || value[52] != '-') invalid();
    if (value[0] != '0' || value[1] != '0') invalid();
    const traceId = value[3 .. 35];
    const spanId = value[36 .. 52];
    const flags = value[53 .. 55];
    if (!isLowerHexString(traceId, 32)) invalid();
    if (!isLowerHexString(spanId, 16)) invalid();
    if (!isLowerHexString(flags, 2)) invalid();
    if (isZeroHex(traceId) || isZeroHex(spanId)) invalid();
    return W3cSpanContext(traceId, spanId, flags, "");
}

string formatTraceParent(string traceId, string spanId, string flags = "01") {
    if (!isLowerHexString(traceId, 32) || isZeroHex(traceId)) invalid();
    if (!isLowerHexString(spanId, 16) || isZeroHex(spanId)) invalid();
    if (flags is null || flags.length == 0) flags = "01";
    if (!isLowerHexString(flags, 2)) invalid();
    return "00-" ~ traceId ~ "-" ~ spanId ~ "-" ~ flags;
}

private bool validTraceStateKey(string key) {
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
        if (!(key[0] >= 'a' && key[0] <= 'z')) return false;
        foreach (char ch; key[1 .. $]) {
            const bool ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
                || ch == '_' || ch == '*' || ch == '/' || ch == ':' || ch == '-';
            if (!ok) return false;
        }
        return true;
    }
    const left = key[0 .. at];
    const right = key[at + 1 .. $];
    if (left.length == 0 || right.length == 0 || right.length > 256) return false;
    if (!((left[0] >= 'a' && left[0] <= 'z') || (left[0] >= '0' && left[0] <= '9'))) {
        return false;
    }
    foreach (char ch; left) {
        const bool ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
            || ch == '_' || ch == '-';
        if (!ok) return false;
    }
    if (!(right[0] >= 'a' && right[0] <= 'z')) return false;
    foreach (char ch; right[1 .. $]) {
        const bool ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
            || ch == '_' || ch == '*' || ch == '-';
        if (!ok) return false;
    }
    return true;
}

private bool validTraceStateValue(string value) {
    if (value.length == 0) return false;
    if (value[0] == ' ' || value[$ - 1] == ' ') return false;
    foreach (ubyte ch; cast(const(ubyte)[]) value) {
        const bool ok = (ch >= 0x20 && ch <= 0x2B) || (ch >= 0x2D && ch <= 0x3C)
            || (ch >= 0x3E && ch <= 0x7E);
        if (!ok) return false;
    }
    return true;
}

string parseTraceState(string value) {
    if (value is null || value.length == 0 || value.strip().length == 0) invalid();
    if (hasControl(value) || value.length > MAX_TRACE_STATE_BYTES) invalid();
    string[] parts;
    size_t start = 0;
    foreach (index, char ch; value) {
        if (ch == ',') {
            parts ~= value[start .. index];
            start = index + 1;
        }
    }
    parts ~= value[start .. $];
    if (parts.length > MAX_TRACE_STATE_MEMBERS) invalid();
    string[] seen;
    string[] normalized;
    foreach (part; parts) {
        const text = part.strip();
        size_t separator = size_t.max;
        foreach (index, char ch; text) {
            if (ch == '=') {
                separator = index;
                break;
            }
        }
        if (separator == size_t.max) invalid();
        const key = text[0 .. separator];
        const memberValue = text[separator + 1 .. $];
        if (!validTraceStateKey(key)) invalid();
        foreach (existing; seen) {
            if (existing == key) invalid();
        }
        if (!validTraceStateValue(memberValue)) invalid();
        seen ~= key;
        normalized ~= key ~ "=" ~ memberValue;
    }
    string result;
    foreach (index, item; normalized) {
        if (index > 0) result ~= ",";
        result ~= item;
    }
    return result;
}

private void extractInto(string[string] headers, out W3cSpanContext context) {
    string[string] lowered;
    foreach (key, value; headers) {
        if (value is null || hasControl(value)) invalid();
        if (key is null || key.length == 0 || hasControl(key)) invalid();
        lowered[toLower(key)] = value;
    }
    if (!("traceparent" in lowered)) return;
    auto parsed = parseTraceParent(lowered["traceparent"]);
    if ("tracestate" in lowered) {
        parsed.traceState = parseTraceState(lowered["tracestate"]);
    }
    context = parsed;
}

class W3CPropagator {
    string[string] inject(W3cSpanContext context) {
        string[string] headers;
        if (context.traceId is null || context.traceId.length == 0) {
            return headers;
        }
        headers["traceparent"] = formatTraceParent(context.traceId,
            context.spanId, context.flags);
        if (context.traceState !is null && context.traceState.length > 0) {
            headers["tracestate"] = parseTraceState(context.traceState);
        }
        return headers;
    }

    W3cSpanContext extract(string[string] headers) {
        W3cSpanContext context;
        extractInto(headers, context);
        return context;
    }
}

W3CPropagator newW3CPropagator() {
    return new W3CPropagator();
}
