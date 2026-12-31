module praxo.otel_lifecycle;

public import praxo.otel_propagation;
public import praxo.otel_lifecycle_payload : LifecycleMetricPoint,
    validateLifecycleMetricLabels;

import std.conv : to;
import std.datetime : Clock, UTC;
import std.file : remove, write;
import std.json : JSONValue;
import std.process : Config, execute;
import std.string : lastIndexOf, strip;
import praxo.errors : PraxoError;
import praxo.lifecycle;
import praxo.models : Event;
import praxo.otel : OtelClock, OtelResponse, OtelTransport;
import praxo.otel_lifecycle_payload;
import praxo.provider : secureTempPath;
import praxo.runtime : EventSink;

struct OtelLifecycleOptions {
    string mode = LIFECYCLE_V1;
    string endpoint = "http://127.0.0.1:4318/v1/traces";
    string metricsEndpoint = "http://127.0.0.1:4318/v1/metrics";
    string serviceName = "praxo-core";
    OtelTransport transport;
    OtelClock clock;
    bool includeCorrelationIds = false;
    W3cSpanLink[] delegate(LifecycleEvent) links;
    W3cSpanLink[] linkArray;
    W3cSpanContext parent;
    string traceparent;
    string tracestate;
}

private long defaultClock() {
    return Clock.currTime(UTC()).stdTime * 100;
}

private string bounded(string body) {
    if (body is null) return "";
    return body.length > 512 ? body[0 .. 512] : body;
}

private OtelResponse defaultPost(string endpoint, string body,
    string[string] headers) {
    auto input = secureTempPath("praxo-otel-lifecycle");
    write(input, body);
    scope(exit) remove(input);
    string[] command = ["curl", "-q", "-sS", "-X", "POST"];
    foreach (key, value; headers) {
        command ~= ["-H", key ~ ": " ~ value];
    }
    command ~= ["--connect-timeout", "10", "--max-time", "30",
        "--max-filesize", (16 * 1024 * 1024).to!string,
        "--data-binary", "@" ~ input, "-w", "\n%{http_code}", endpoint];
    auto result = execute(command, null, Config.none, 16 * 1024 * 1024 + 64);
    auto text = result.output;
    auto index = text.lastIndexOf('\n');
    int status = 0;
    string responseBody = text;
    if (index >= 0) {
        responseBody = text[0 .. index];
        try {
            status = strip(text[index + 1 .. $]).to!int;
        } catch (Exception) {
            status = 0;
        }
    }
    if (responseBody.length > 16 * 1024 * 1024) {
        throw new PraxoError("OTEL_HTTP", "otel: response exceeds size limit");
    }
    return OtelResponse(status, responseBody);
}

private OtelTransport defaultTransport() {
    return delegate OtelResponse(string endpoint, string body,
        string[string] headers) {
        return defaultPost(endpoint, body, headers);
    };
}

private class ActiveSpan {
    string traceId;
    string spanId;
    string parentSpanId;
    string traceState;
    long startedNanos;
    JSONValue[] attributes;
    JSONValue[] links;
}

class OtelLifecycle : EventSink {
    private string endpoint;
    private string metricsEndpoint;
    private string serviceName;
    private OtelTransport transport;
    private OtelClock clock;
    private bool includeCorrelationIds;
    private W3cSpanLink[] delegate(LifecycleEvent) links;
    private W3cSpanLink[] linkArray;
    private W3cSpanContext parentContext;
    private ActiveSpan[string] active;
    public JSONValue[] spans;
    public LifecycleMetricPoint[] metrics;
    public string[] exportErrors;

    this() {
        this(OtelLifecycleOptions.init);
    }

    this(OtelLifecycleOptions options) {
        auto mode = options.mode is null || options.mode.length == 0
            ? LIFECYCLE_V1 : options.mode;
        if (mode != LIFECYCLE_V1) {
            throw new PraxoError("AGENT_INVALID_OPTIONS",
                "otel: lifecycle mode must be lifecycle-v1");
        }
        endpoint = options.endpoint is null || options.endpoint.length == 0
            ? "http://127.0.0.1:4318/v1/traces" : options.endpoint;
        metricsEndpoint = options.metricsEndpoint is null
            || options.metricsEndpoint.length == 0
            ? "http://127.0.0.1:4318/v1/metrics" : options.metricsEndpoint;
        serviceName = options.serviceName is null
            || options.serviceName.length == 0
            ? "praxo-core" : options.serviceName;
        transport = options.transport is null ? defaultTransport()
            : options.transport;
        clock = options.clock;
        includeCorrelationIds = options.includeCorrelationIds;
        links = options.links;
        linkArray = options.linkArray is null ? [] : options.linkArray.dup;
        if (options.traceparent !is null && options.traceparent.length > 0) {
            parentContext = parseTraceParent(options.traceparent);
            if (options.tracestate !is null && options.tracestate.length > 0) {
                parentContext.traceState = parseTraceState(options.tracestate);
            }
        } else if (options.parent.traceId !is null
                && options.parent.traceId.length > 0
                || options.parent.spanId !is null
                && options.parent.spanId.length > 0) {
            if (!validSpanContext(options.parent.traceId, options.parent.spanId)) {
                throw new InvalidTraceParentError();
            }
            parentContext = options.parent;
            if (parentContext.flags is null || parentContext.flags.length == 0) {
                parentContext.flags = "01";
            }
            formatTraceParent(parentContext.traceId, parentContext.spanId,
                parentContext.flags);
            if (parentContext.traceState !is null
                    && parentContext.traceState.length > 0) {
                parentContext.traceState = parseTraceState(parentContext.traceState);
            }
        }
    }

    void emit(Event event) {
    }

    void observeLifecycle(LifecycleEvent event) {
        try {
            if (event.phase == LIFECYCLE_START) {
                startSpan(event);
            } else if (event.phase == LIFECYCLE_END) {
                endSpan(event);
            }
        } catch (Throwable error) {
            recordError(error.msg);
        }
    }

    LifecycleObserver observer() {
        return &observeLifecycle;
    }

    size_t activeCount() {
        return active.length;
    }

    JSONValue[] completedSpans() {
        return spans.dup;
    }

    LifecycleMetricPoint[] metricPoints() {
        return metrics.dup;
    }

    private long currentNanos() {
        return clock is null ? defaultClock() : clock();
    }

    private void recordError(string message) {
        auto text = message is null ? "" : message;
        if (text.length > 512) text = text[0 .. 512];
        exportErrors ~= text;
    }

    private string spanKey(string kind, string runId, string actionId,
        string attemptId) {
        auto safeRun = runId is null ? "" : runId;
        auto safeAction = actionId is null ? "" : actionId;
        auto safeAttempt = attemptId is null ? "" : attemptId;
        if (kind == LIFECYCLE_RUN) {
            safeAction = "";
            safeAttempt = "";
        }
        if (kind == LIFECYCLE_MODEL_ACTION || kind == LIFECYCLE_TOOL_ACTION) {
            safeAttempt = "";
        }
        return (kind is null ? "" : kind) ~ "\x1f" ~ safeRun ~ "\x1f"
            ~ safeAction ~ "\x1f" ~ safeAttempt;
    }

    private string eventKey(LifecycleEvent event) {
        return spanKey(event.kind, event.runId, event.actionId,
            event.attemptId);
    }

    private ActiveSpan lookupSpan(string kind, string runId, string actionId) {
        auto key = spanKey(kind, runId, actionId, "");
        auto found = key in active;
        if (found is null || *found is null) return null;
        auto state = *found;
        if (!validSpanContext(state.traceId, state.spanId)) return null;
        return state;
    }

    private ActiveSpan parentFor(LifecycleEvent event) {
        auto runId = event.runId is null ? "" : event.runId;
        auto actionId = event.actionId is null ? "" : event.actionId;
        if (event.kind == LIFECYCLE_MODEL_ATTEMPT) {
            return lookupSpan(LIFECYCLE_MODEL_ACTION, runId, actionId);
        }
        if (event.kind == LIFECYCLE_TOOL_ATTEMPT) {
            return lookupSpan(LIFECYCLE_TOOL_ACTION, runId, actionId);
        }
        if (event.kind == LIFECYCLE_POLICY) {
            auto model = lookupSpan(LIFECYCLE_MODEL_ACTION, runId, actionId);
            if (model !is null) return model;
            auto tool = lookupSpan(LIFECYCLE_TOOL_ACTION, runId, actionId);
            if (tool !is null) return tool;
            return lookupSpan(LIFECYCLE_RUN, runId, "");
        }
        if (event.kind == LIFECYCLE_MODEL_ACTION
                || event.kind == LIFECYCLE_TOOL_ACTION) {
            return lookupSpan(LIFECYCLE_RUN, runId, "");
        }
        return null;
    }

    private W3cSpanLink[] collectLinks(LifecycleEvent event) {
        W3cSpanLink[] collected;
        if (links !is null) {
            try {
                auto generated = links(event);
                if (generated !is null) collected ~= generated;
            } catch (Exception error) {
                recordError(error.msg);
            }
        }
        if (linkArray.length > 0) collected ~= linkArray;
        return collected;
    }

    private void startSpan(LifecycleEvent event) {
        auto at = event.atNanos > 0 ? event.atNanos : currentNanos();
        auto key = eventKey(event);
        auto parent = parentFor(event);
        string traceId = "";
        string parentSpanId = "";
        string traceState = "";
        if (parent !is null) {
            traceId = parent.traceId;
            parentSpanId = parent.spanId;
            traceState = parent.traceState;
        } else if (event.kind == LIFECYCLE_RUN
                && validSpanContext(parentContext.traceId,
                    parentContext.spanId)) {
            traceId = parentContext.traceId;
            parentSpanId = parentContext.spanId;
            traceState = parentContext.traceState is null
                ? "" : parentContext.traceState;
        }
        if (traceId.length == 0) traceId = newTraceId();
        auto state = new ActiveSpan;
        state.traceId = traceId;
        state.spanId = newSpanId();
        state.parentSpanId = parentSpanId;
        state.traceState = traceState;
        state.startedNanos = at;
        state.attributes = lifecycleAttributes(event, includeCorrelationIds);
        state.links = normalizedLinks(collectLinks(event));
        active[key] = state;
    }

    private void endSpan(LifecycleEvent event) {
        auto at = event.atNanos > 0 ? event.atNanos : currentNanos();
        auto key = eventKey(event);
        auto found = key in active;
        if (found is null || *found is null) return;
        auto state = *found;
        active.remove(key);
        auto endNanos = at < state.startedNanos ? state.startedNanos : at;
        JSONValue[] attributes = state.attributes.dup;
        attributes ~= attribute("praxo.outcome",
            event.outcome is null ? "" : event.outcome);
        if (event.error !is null) {
            attributes ~= attribute("praxo.error.code",
                event.error.code is null ? "" : event.error.code);
            attributes ~= attribute("praxo.error.category",
                event.error.category is null ? "" : event.error.category);
            attributes ~= attribute("praxo.error.operation",
                event.error.operation is null ? "" : event.error.operation);
        }
        JSONValue[string] span;
        span["traceId"] = JSONValue(state.traceId);
        span["spanId"] = JSONValue(state.spanId);
        if (state.parentSpanId.length > 0) {
            span["parentSpanId"] = JSONValue(state.parentSpanId);
        }
        if (state.traceState.length > 0) {
            span["traceState"] = JSONValue(state.traceState);
        }
        span["name"] = JSONValue(lifecycleSpanName(event.kind));
        span["kind"] = JSONValue(1);
        span["startTimeUnixNano"] = JSONValue(state.startedNanos.to!string);
        span["endTimeUnixNano"] = JSONValue(endNanos.to!string);
        span["attributes"] = JSONValue(attributes);
        span["status"] = lifecycleStatus(event);
        if (state.links.length > 0) {
            span["links"] = JSONValue(state.links);
        }
        auto spanValue = JSONValue(span);
        spans ~= spanValue;
        send(endpoint, buildTracesPayload(serviceName, spanValue));

        LifecycleMetricPoint[] points;
        if (event.kind == LIFECYCLE_RUN) {
            string[string] labels;
            labels["outcome"] = event.outcome is null ? "" : event.outcome;
            if (event.error !is null) {
                labels["code"] = event.error.code is null ? "" : event.error.code;
                labels["category"] = event.error.category is null
                    ? "" : event.error.category;
                labels["operation"] = event.error.operation is null
                    ? "" : event.error.operation;
            }
            auto validated = validateLifecycleMetricLabels(labels);
            auto elapsed = cast(double) (endNanos - state.startedNanos)
                / 1_000_000_000.0;
            if (elapsed < 0) elapsed = 0;
            LifecycleMetricPoint runs;
            runs.name = "praxo.execution.runs";
            runs.kind = "sum";
            runs.labels = validated;
            runs.value = 1;
            runs.unit = "{run}";
            runs.timeNanos = endNanos;
            points ~= runs;
            LifecycleMetricPoint duration;
            duration.name = "praxo.execution.run.duration";
            duration.kind = "histogram";
            duration.labels = validated;
            duration.value = elapsed;
            duration.unit = "s";
            duration.timeNanos = endNanos;
            points ~= duration;
        } else if (event.kind == LIFECYCLE_MODEL_ATTEMPT
                || event.kind == LIFECYCLE_TOOL_ATTEMPT) {
            string[string] labels;
            labels["kind"] = event.kind;
            labels["outcome"] = event.outcome is null ? "" : event.outcome;
            auto validated = validateLifecycleMetricLabels(labels);
            LifecycleMetricPoint attempts;
            attempts.name = "praxo.execution.attempts";
            attempts.kind = "sum";
            attempts.labels = validated;
            attempts.value = 1;
            attempts.unit = "{attempt}";
            attempts.timeNanos = endNanos;
            points ~= attempts;
        }
        if (points.length > 0) {
            foreach (point; points) {
                metrics ~= point;
            }
            send(metricsEndpoint, buildMetricsPayload(serviceName, points));
        }
    }

    private void send(string target, string body) {
        auto destination = target is null ? "" : target.strip();
        if (destination.length == 0) {
            recordError("otel: endpoint is required");
            return;
        }
        string[string] headers;
        headers["content-type"] = "application/json";
        try {
            auto response = transport(destination, body, headers);
            if (response.status >= 200 && response.status < 300) return;
            recordError("otel: HTTP " ~ response.status.to!string ~ ": "
                ~ bounded(response.body).strip());
        } catch (Throwable error) {
            recordError("otel: transport: " ~ bounded(error.msg).strip());
        }
    }
}
