module praxo.otel_lifecycle_payload;

import core.atomic : atomicOp;
import std.conv : to;
import std.datetime : Clock, UTC;
import std.format : format;
import praxo.errors : PraxoError;
import praxo.json : JSONType, JSONValue, stringify;
import praxo.lifecycle;

private shared ulong idSequence;

private ulong splitmix(ulong value) {
    value += 0x9e3779b97f4a7c15UL;
    value = (value ^ (value >> 30)) * 0xbf58476d1ce4e5b9UL;
    value = (value ^ (value >> 27)) * 0x94d049bb133111ebUL;
    return value ^ (value >> 31);
}

private ulong nextIdValue() {
    auto sequence = atomicOp!"+="(idSequence, 1);
    auto now = cast(ulong) Clock.currTime(UTC()).stdTime;
    return splitmix(now ^ (sequence * 0x9e3779b97f4a7c15UL));
}

string newTraceId() {
    for (;;) {
        auto high = nextIdValue();
        auto low = nextIdValue();
        auto value = format("%016x%016x", high, low);
        if (value != "00000000000000000000000000000000") return value;
    }
}

string newSpanId() {
    for (;;) {
        auto value = format("%016x", nextIdValue());
        if (value != "0000000000000000") return value;
    }
}

private bool isLowerHex(char ch) {
    return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f');
}

private bool validIdText(string value, size_t expectedLength) {
    if (value is null || value.length != expectedLength) return false;
    bool nonzero = false;
    foreach (char ch; value) {
        if (!isLowerHex(ch)) return false;
        if (ch != '0') nonzero = true;
    }
    return nonzero;
}

bool validSpanContext(string traceId, string spanId) {
    return validIdText(traceId, 32) && validIdText(spanId, 16);
}

JSONValue attribute(string key, string value) {
    JSONValue[string] wrapped;
    wrapped["stringValue"] = JSONValue(value is null ? "" : value);
    JSONValue[string] item;
    item["key"] = JSONValue(key);
    item["value"] = JSONValue(wrapped);
    return JSONValue(item);
}

JSONValue[] lifecycleAttributes(LifecycleEvent event, bool includeCorrelation) {
    JSONValue[] attributes;
    attributes ~= attribute("praxo.lifecycle.kind", event.kind);
    attributes ~= attribute("praxo.lifecycle.mode", LIFECYCLE_V1);
    if (includeCorrelation) {
        if (event.sessionId.length > 0) {
            attributes ~= attribute("praxo.session.id", event.sessionId);
        }
        if (event.runId.length > 0) {
            attributes ~= attribute("praxo.run.id", event.runId);
        }
        if (event.rootRunId.length > 0) {
            attributes ~= attribute("praxo.root_run.id", event.rootRunId);
        }
        if (event.parentRunId.length > 0) {
            attributes ~= attribute("praxo.parent_run.id", event.parentRunId);
        }
        if (event.actionId.length > 0) {
            attributes ~= attribute("praxo.action.id", event.actionId);
        }
        if (event.attemptId.length > 0) {
            attributes ~= attribute("praxo.attempt.id", event.attemptId);
        }
    }
    return attributes;
}

private string boundedErrorCode(LifecycleEvent event) {
    if (event.error !is null && event.error.code !is null
            && event.error.code.length > 0) {
        return event.error.code;
    }
    if (event.outcome == LIFECYCLE_OUTCOME_TIMEOUT) {
        return "AGENT_DEADLINE_EXCEEDED";
    }
    return "EXECUTION_FAILED";
}

JSONValue lifecycleStatus(LifecycleEvent event) {
    JSONValue[string] status;
    if (event.outcome == LIFECYCLE_OUTCOME_COMPLETED) {
        status["code"] = JSONValue(1);
    } else if (event.outcome == LIFECYCLE_OUTCOME_FAILED
            || event.outcome == LIFECYCLE_OUTCOME_TIMEOUT) {
        status["code"] = JSONValue(2);
        status["message"] = JSONValue(boundedErrorCode(event));
    } else if (event.outcome == LIFECYCLE_OUTCOME_CANCELLED) {
        status["code"] = JSONValue(2);
        status["message"] = JSONValue("AGENT_CANCELLED");
    } else {
        status["code"] = JSONValue(0);
    }
    return JSONValue(status);
}

JSONValue[] normalizedLinks(W3cSpanLink[] links) {
    JSONValue[] result;
    foreach (link; links) {
        if (!validSpanContext(link.traceId, link.spanId)) continue;
        JSONValue[string] item;
        item["traceId"] = JSONValue(link.traceId);
        item["spanId"] = JSONValue(link.spanId);
        if (link.traceState !is null && link.traceState.length > 0) {
            item["traceState"] = JSONValue(link.traceState);
        }
        result ~= JSONValue(item);
    }
    return result;
}

string[string] validateLifecycleMetricLabels(string[string] labels) {
    string[string] projected;
    foreach (key, value; labels) {
        if (key != "outcome" && key != "code" && key != "category"
                && key != "operation" && key != "kind") {
            throw new PraxoError("AGENT_INVALID_OPTIONS",
                "otel: unbounded lifecycle metric label: " ~ key);
        }
        if (value is null || value.length == 0) {
            throw new PraxoError("AGENT_INVALID_OPTIONS",
                "otel: invalid lifecycle metric label: " ~ key);
        }
        projected[key] = value;
    }
    return projected;
}

struct LifecycleMetricPoint {
    string name;
    string kind;
    string[string] labels;
    double value;
    string unit;
    long timeNanos;
}

private immutable string[] metricLabelOrder = [
    "category", "code", "kind", "operation", "outcome",
];

private JSONValue[] metricAttributes(string[string] labels) {
    auto validated = validateLifecycleMetricLabels(labels);
    JSONValue[] attributes;
    foreach (key; metricLabelOrder) {
        if (key in validated) {
            attributes ~= attribute(key, validated[key]);
        }
    }
    return attributes;
}

private string metricsPayload(string serviceName, LifecycleMetricPoint[] points) {
    string[] names;
    LifecycleMetricPoint[][string] grouped;
    foreach (point; points) {
        if (point.name !in grouped) names ~= point.name;
        grouped[point.name] ~= point;
    }
    JSONValue[] metrics;
    foreach (name; names) {
        auto items = grouped[name];
        if (items.length == 0) continue;
        auto first = items[0];
        JSONValue[] dataPoints;
        string description;
        if (first.kind == "histogram") {
            foreach (item; items) {
                JSONValue[string] point;
                point["attributes"] = JSONValue(metricAttributes(item.labels));
                auto stamp = item.timeNanos.to!string;
                point["startTimeUnixNano"] = JSONValue(stamp);
                point["timeUnixNano"] = JSONValue(stamp);
                point["count"] = JSONValue("1");
                point["sum"] = JSONValue(item.value);
                point["min"] = JSONValue(item.value);
                point["max"] = JSONValue(item.value);
                point["bucketCounts"] = JSONValue([JSONValue("1")]);
                JSONValue[] bounds;
                point["explicitBounds"] = JSONValue(bounds);
                dataPoints ~= JSONValue(point);
            }
            JSONValue[string] histogram;
            histogram["dataPoints"] = JSONValue(dataPoints);
            histogram["aggregationTemporality"] = JSONValue(2);
            description = "Lifecycle run duration";
            JSONValue[string] metric;
            metric["name"] = JSONValue(name);
            metric["description"] = JSONValue(description);
            metric["unit"] = JSONValue(first.unit);
            metric["histogram"] = JSONValue(histogram);
            metrics ~= JSONValue(metric);
        } else {
            foreach (item; items) {
                JSONValue[string] point;
                point["attributes"] = JSONValue(metricAttributes(item.labels));
                auto stamp = item.timeNanos.to!string;
                point["startTimeUnixNano"] = JSONValue(stamp);
                point["timeUnixNano"] = JSONValue(stamp);
                point["asInt"] = JSONValue("1");
                dataPoints ~= JSONValue(point);
            }
            JSONValue[string] sum;
            sum["dataPoints"] = JSONValue(dataPoints);
            sum["aggregationTemporality"] = JSONValue(2);
            sum["isMonotonic"] = JSONValue(true);
            description = "Lifecycle execution count";
            JSONValue[string] metric;
            metric["name"] = JSONValue(name);
            metric["description"] = JSONValue(description);
            metric["unit"] = JSONValue(first.unit);
            metric["sum"] = JSONValue(sum);
            metrics ~= JSONValue(metric);
        }
    }
    JSONValue[string] scopeValue;
    scopeValue["name"] = JSONValue("praxo-core");
    JSONValue[string] scopeMetric;
    scopeMetric["scope"] = JSONValue(scopeValue);
    scopeMetric["metrics"] = JSONValue(metrics);

    JSONValue[string] resource;
    resource["attributes"] = JSONValue([
        attribute("service.name", serviceName),
    ]);
    JSONValue[string] resourceMetric;
    resourceMetric["resource"] = JSONValue(resource);
    resourceMetric["scopeMetrics"] = JSONValue([JSONValue(scopeMetric)]);

    JSONValue[string] root;
    root["resourceMetrics"] = JSONValue([JSONValue(resourceMetric)]);
    return stringify(JSONValue(root));
}

string buildTracesPayload(string serviceName, JSONValue[] spans) {
    JSONValue[string] scopeValue;
    scopeValue["name"] = JSONValue("praxo-core");
    JSONValue[string] scopeSpan;
    scopeSpan["scope"] = JSONValue(scopeValue);
    scopeSpan["spans"] = JSONValue(spans);

    JSONValue[string] resource;
    resource["attributes"] = JSONValue([
        attribute("service.name", serviceName),
    ]);
    JSONValue[string] resourceSpan;
    resourceSpan["resource"] = JSONValue(resource);
    resourceSpan["scopeSpans"] = JSONValue([JSONValue(scopeSpan)]);

    JSONValue[string] root;
    root["resourceSpans"] = JSONValue([JSONValue(resourceSpan)]);
    return stringify(JSONValue(root));
}

string buildTracesPayload(string serviceName, JSONValue span) {
    return buildTracesPayload(serviceName, [span]);
}

string buildMetricsPayload(string serviceName, LifecycleMetricPoint[] points) {
    return metricsPayload(serviceName, points);
}
