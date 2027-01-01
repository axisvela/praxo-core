module lifecycle_test_support;

import std.algorithm : endsWith;
import std.string : indexOf;
import praxo.agent : Model, Tool;
import praxo.errors : PraxoError;
import praxo.json : JSONValue, equals, get, getArray, getInt, getString, parse;
import praxo.lifecycle : LifecycleEvent;
import praxo.models : Action, Decision, Message, Request, Response;
import praxo.otel : OtelResponse;

void lifecycleCheck(bool condition, string message) {
    if (!condition) throw new Error(message);
}

class LifecycleRecordingObserver {
    LifecycleEvent[] events;

    void observe(LifecycleEvent event) {
        events ~= event;
    }
}

class LifecycleScriptModel : Model {
    Message[] responses;
    size_t next;
    Exception ordinaryFailure;
    PraxoError praxoFailure;
    int calls;

    this(Message[] responses) {
        this.responses = responses;
    }

    Response generate(Request request) {
        calls++;
        if (praxoFailure !is null) throw praxoFailure;
        if (ordinaryFailure !is null) throw ordinaryFailure;
        auto index = next < responses.length ? next : responses.length - 1;
        if (next < responses.length) next++;
        return Response(responses[index]);
    }
}

class LifecycleEchoTool : Tool {
    string getName() { return "echo"; }
    string getDescription() { return "echo"; }
    JSONValue invoke(JSONValue arguments) {
        return JSONValue("ok");
    }
}

class LifecycleFailingTool : Tool {
    string getName() { return "fail"; }
    string getDescription() { return "fail"; }
    JSONValue invoke(JSONValue arguments) {
        throw new Exception("secret-tool-failure");
    }
}

Decision delegate(Action) lifecycleAllowPolicy() {
    return delegate Decision(Action action) {
        return Decision(true, "ok");
    };
}

Decision delegate(Action) lifecycleDenyPolicy() {
    return delegate Decision(Action action) {
        return Decision(false, "blocked");
    };
}

class LifecycleCapture {
    string[] endpoints;
    string[] bodies;
    string[string][] headers;
    int status = 200;
    string responseBody = "";
    bool shouldThrow;

    OtelResponse call(string endpoint, string body, string[string] requestHeaders) {
        endpoints ~= endpoint;
        bodies ~= body;
        headers ~= requestHeaders;
        if (shouldThrow) throw new Exception("transport down");
        return OtelResponse(status, responseBody);
    }
}

struct LifecycleMetricRecord {
    string name;
    string unit;
    JSONValue metric;
}

JSONValue[] lifecycleTraceSpans(string[] endpoints, string[] bodies) {
    JSONValue[] spans;
    foreach (index, endpoint; endpoints) {
        if (!endsWith(endpoint, "/traces")) continue;
        auto root = parse(bodies[index]);
        foreach (resourceSpan; getArray(root, "resourceSpans")) {
            foreach (scopeSpan; getArray(resourceSpan, "scopeSpans")) {
                spans ~= getArray(scopeSpan, "spans");
            }
        }
    }
    return spans;
}

LifecycleMetricRecord[] lifecycleMetrics(string[] endpoints, string[] bodies) {
    LifecycleMetricRecord[] result;
    foreach (index, endpoint; endpoints) {
        if (!endsWith(endpoint, "/metrics")) continue;
        auto root = parse(bodies[index]);
        foreach (resourceMetric; getArray(root, "resourceMetrics")) {
            foreach (scopeMetric; getArray(resourceMetric, "scopeMetrics")) {
                foreach (metric; getArray(scopeMetric, "metrics")) {
                    result ~= LifecycleMetricRecord(getString(metric, "name"),
                        getString(metric, "unit"), metric);
                }
            }
        }
    }
    return result;
}

JSONValue[] lifecycleSpansNamed(JSONValue[] spans, string name) {
    JSONValue[] result;
    foreach (span; spans) {
        if (getString(span, "name") == name) result ~= span;
    }
    return result;
}

bool lifecycleHasSpan(JSONValue[] spans, string name) {
    return lifecycleSpansNamed(spans, name).length > 0;
}

string[string] lifecycleAttributesOf(JSONValue node) {
    string[string] result;
    foreach (item; getArray(node, "attributes")) {
        auto value = get(item, "value");
        result[getString(item, "key")] = getString(value, "stringValue");
    }
    return result;
}

string lifecycleAttribute(string[string] attributes, string key) {
    auto found = key in attributes;
    return found is null ? "" : *found;
}

string lifecycleString(JSONValue node, string key) {
    auto value = getString(node, key);
    return value is null ? "" : value;
}

int lifecycleStatusCode(JSONValue span) {
    return cast(int) getInt(get(span, "status"), "code");
}

string lifecycleStatusMessage(JSONValue span) {
    auto message = getString(get(span, "status"), "message");
    return message is null ? "" : message;
}

bool lifecycleValidHexId(string value, size_t expectedLength) {
    if (value is null || value.length != expectedLength) return false;
    bool nonzero = false;
    foreach (char ch; value) {
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))) {
            return false;
        }
        if (ch != '0') nonzero = true;
    }
    return nonzero;
}

bool lifecycleContainsSecret(string text, string secret) {
    if (text is null) return false;
    return text.indexOf(secret) >= 0;
}
