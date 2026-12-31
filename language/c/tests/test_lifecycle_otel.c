#include "praxo_otel_lifecycle.h"
#include "praxo_core.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CAPTURE_MAX 96
#define CAPTURE_BODY 32768

typedef struct {
    char url[256];
    char body[CAPTURE_BODY];
} CaptureEntry;

typedef struct {
    CaptureEntry entries[CAPTURE_MAX];
    size_t count;
    int status;
    int fail;
    const char *fail_error;
} Capture;

static Capture capture;

static void capture_reset(void) {
    capture.count = 0;
    capture.status = 200;
    capture.fail = 0;
    capture.fail_error = NULL;
}

static bool capture_transport(const char *method, const char *url,
        const char *content_type, const char *body, void *ctx,
        PxOtelResponse *response, const char **error) {
    (void)ctx;
    assert(strcmp(method, "POST") == 0);
    assert(strcmp(content_type, "application/json") == 0);
    if (response != NULL) {
        response->status = 0;
        response->body = "";
    }
    if (capture.fail) {
        if (response != NULL) {
            response->status = 0;
        }
        if (error != NULL) {
            *error = capture.fail_error;
        }
        return false;
    }
    if (capture.count < CAPTURE_MAX) {
        CaptureEntry *entry = &capture.entries[capture.count];
        snprintf(entry->url, sizeof(entry->url), "%s", url);
        snprintf(entry->body, sizeof(entry->body), "%s", body);
        capture.count++;
    }
    if (response != NULL) {
        response->status = capture.status;
        response->body = "";
    }
    if (error != NULL) {
        *error = NULL;
    }
    return true;
}

static size_t count_url(const char *needle) {
    size_t total = 0;
    for (size_t index = 0; index < capture.count; index++) {
        if (strstr(capture.entries[index].url, needle) != NULL) {
            total++;
        }
    }
    return total;
}

static PxValue *parse_entry(PxArena *arena, size_t index) {
    return px_parse(arena, capture.entries[index].body);
}

static PxValue *entry_span(PxArena *arena, size_t index) {
    PxValue *root = parse_entry(arena, index);
    if (root == NULL) {
        return NULL;
    }
    PxValue *resource_spans = px_obj_get(root, "resourceSpans");
    if (resource_spans == NULL || resource_spans->type != PX_ARR
            || resource_spans->as.array.len == 0) {
        return NULL;
    }
    PxValue *resource_span = resource_spans->as.array.items[0];
    PxValue *scope_spans = px_obj_get(resource_span, "scopeSpans");
    if (scope_spans == NULL || scope_spans->type != PX_ARR
            || scope_spans->as.array.len == 0) {
        return NULL;
    }
    PxValue *scope_span = scope_spans->as.array.items[0];
    PxValue *spans = px_obj_get(scope_span, "spans");
    if (spans == NULL || spans->type != PX_ARR || spans->as.array.len == 0) {
        return NULL;
    }
    return spans->as.array.items[0];
}

static PxValue *find_span(PxArena *arena, const char *name) {
    for (size_t index = 0; index < capture.count; index++) {
        if (strstr(capture.entries[index].url, "/traces") == NULL) {
            continue;
        }
        PxValue *span = entry_span(arena, index);
        if (span != NULL && strcmp(px_get_str(span, "name"), name) == 0) {
            return span;
        }
    }
    return NULL;
}

static const char *attr_value(const PxValue *object, const char *key) {
    PxValue *attributes = px_obj_get(object, "attributes");
    if (attributes == NULL || attributes->type != PX_ARR) {
        return NULL;
    }
    for (size_t index = 0; index < attributes->as.array.len; index++) {
        PxValue *item = attributes->as.array.items[index];
        if (strcmp(px_get_str(item, "key"), key) == 0) {
            return px_get_str(px_obj_get(item, "value"), "stringValue");
        }
    }
    return NULL;
}

static bool has_attr_prefix(const PxValue *span, const char *prefix) {
    PxValue *attributes = px_obj_get(span, "attributes");
    if (attributes == NULL || attributes->type != PX_ARR) {
        return false;
    }
    for (size_t index = 0; index < attributes->as.array.len; index++) {
        const char *key = px_get_str(attributes->as.array.items[index], "key");
        if (key != NULL && strncmp(key, prefix, strlen(prefix)) == 0) {
            return true;
        }
    }
    return false;
}

static bool body_contains(const char *body, const char *needle) {
    return strstr(body, needle) != NULL;
}

static bool valid_hex_id(const char *value, size_t expected) {
    if (value == NULL || strlen(value) != expected) {
        return false;
    }
    for (size_t index = 0; index < expected; index++) {
        char ch = value[index];
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))) {
            return false;
        }
    }
    return true;
}

static void reset_arena(PxArena *arena) {
    px_arena_free(arena);
    px_arena_init(arena);
}

static const char *allow_policy(const char *kind, const char *session_id,
    const char *tool_name, PxValue *arguments, void *ctx);

static PxLifecycleEvent make_event(const char *kind, const char *phase) {
    PxLifecycleEvent event;
    memset(&event, 0, sizeof(event));
    event.kind = kind;
    event.phase = phase;
    return event;
}

static void test_w3c_propagation(void) {
    PxOtelTraceContext context;
    const char *error = NULL;
    assert(px_otel_traceparent_parse(
        "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
        &context, &error));
    assert(context.valid && context.sampled);
    assert(strcmp(context.trace_id, "0123456789abcdef0123456789abcdef") == 0);
    assert(strcmp(context.span_id, "0123456789abcdef") == 0);
    assert(!px_otel_traceparent_parse(
        "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01",
        &context, &error));
    assert(strcmp(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR) == 0);
    assert(!px_otel_traceparent_parse(
        "00-00000000000000000000000000000000-0123456789abcdef-01",
        &context, &error));
    char traceparent[56];
    char tracestate[513];
    assert(px_otel_w3c_inject(&context, traceparent, sizeof(traceparent),
        tracestate, sizeof(tracestate), &error));
    assert(strcmp(traceparent,
        "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01") == 0);
    assert(tracestate[0] == '\0');
    PxOtelHeader headers[] = {
        {"traceparent", traceparent},
        {"tracestate", "vendor=value,other=ok"},
        {"baggage", "tenant=secret"},
    };
    PxOtelTraceContext extracted;
    assert(px_otel_w3c_extract(headers, 3, &extracted, &error));
    assert(extracted.valid);
    assert(strcmp(extracted.trace_id, context.trace_id) == 0);
    assert(strcmp(extracted.tracestate, "vendor=value,other=ok") == 0);
    assert(strstr(extracted.tracestate, "secret") == NULL);
    PxOtelHeader bad_headers[] = {
        {"traceparent",
         "00-0123456789ABCDEF0123456789abcdef-0123456789abcdef-01"},
    };
    assert(!px_otel_w3c_extract(bad_headers, 1, &extracted, &error));
    PxOtelHeader control_headers[] = {
        {"traceparent", traceparent},
        {"baggage", "tenant=bad\nvalue"},
    };
    assert(!px_otel_w3c_extract(control_headers, 2, &extracted, &error));
    char normalized[513];
    assert(px_otel_tracestate_parse("a=1, b=2", normalized,
        sizeof(normalized), &error));
    assert(strcmp(normalized, "a=1,b=2") == 0);
    assert(!px_otel_tracestate_parse("a=1,a=2", normalized,
        sizeof(normalized), &error));
    assert(!px_otel_tracestate_parse("A=1", normalized,
        sizeof(normalized), &error));
    assert(px_otel_w3c_extract(NULL, 0, &extracted, &error));
    assert(!extracted.valid);
}

static void test_constructor_validation(void) {
    PxOtelLifecycleOptions options;
    px_otel_lifecycle_options_init(&options);
    assert(strcmp(options.mode, PRAXO_LIFECYCLE_V1) == 0);
    assert(strcmp(options.traces_endpoint,
        PRAXO_OTEL_DEFAULT_TRACES_ENDPOINT) == 0);
    assert(strcmp(options.metrics_endpoint,
        PRAXO_OTEL_DEFAULT_METRICS_ENDPOINT) == 0);
    PxOtelLifecycle *lifecycle = NULL;
    const char *error = NULL;
    options.transport = capture_transport;
    options.mode = "legacy-event-projection";
    assert(!px_otel_lifecycle_new(&options, &lifecycle, &error));
    assert(lifecycle == NULL);
    assert(strcmp(error, PRAXO_OTEL_LIFECYCLE_MODE_ERROR) == 0);
    options.mode = "legacy";
    assert(!px_otel_lifecycle_new(&options, &lifecycle, &error));
    assert(strcmp(error, PRAXO_OTEL_LIFECYCLE_MODE_ERROR) == 0);
    options.mode = NULL;
    options.transport = NULL;
    assert(!px_otel_lifecycle_new(&options, &lifecycle, &error));
    assert(strcmp(error, PRAXO_OTEL_LIFECYCLE_TRANSPORT_ERROR) == 0);
    options.transport = capture_transport;
    options.traceparent =
        "00-0123456789ABCDEF0123456789abcdef-0123456789abcdef-01";
    assert(!px_otel_lifecycle_new(&options, &lifecycle, &error));
    assert(strcmp(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR) == 0);
    options.traceparent = NULL;
    assert(px_otel_lifecycle_new(&options, &lifecycle, &error));
    assert(error == NULL && lifecycle != NULL);
    px_otel_lifecycle_free(lifecycle);
}

static void test_topology_status_metrics_privacy(void) {
    capture_reset();
    PxOtelLifecycleOptions options;
    px_otel_lifecycle_options_init(&options);
    options.transport = capture_transport;
    options.mode = PRAXO_LIFECYCLE_V1;
    options.traces_endpoint = "http://capture.test/v1/traces";
    options.metrics_endpoint = "http://capture.test/v1/metrics";
    options.service_name = "praxo-lifecycle-test";
    options.traceparent =
        "00-0102030405060708090a0b0c0d0e0f10-0102030405060708-01";
    options.tracestate = "vendor=alpha";
    PxOtelSpanLink link;
    memset(&link, 0, sizeof(link));
    snprintf(link.trace_id, sizeof(link.trace_id),
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
    snprintf(link.span_id, sizeof(link.span_id), "bbbbbbbbbbbbbbbb");
    options.links = &link;
    options.link_count = 1;
    PxOtelLifecycle *lifecycle = NULL;
    const char *error = NULL;
    assert(px_otel_lifecycle_new(&options, &lifecycle, &error));

    PxLifecycleEvent event = make_event(PRAXO_LIFECYCLE_RUN,
        PRAXO_LIFECYCLE_START);
    event.run_id = "run-1";
    event.root_run_id = "run-1";
    event.session_id = "session-secret";
    event.at_ns = 1000000000LL;
    px_otel_lifecycle_observe(lifecycle, &event);

    event = make_event(PRAXO_LIFECYCLE_MODEL_ACTION,
        PRAXO_LIFECYCLE_START);
    event.run_id = "run-1";
    event.root_run_id = "run-1";
    event.session_id = "session-secret";
    event.action_id = "run-1:model:1";
    event.at_ns = 1050000000LL;
    px_otel_lifecycle_observe(lifecycle, &event);

    event = make_event(PRAXO_LIFECYCLE_POLICY, PRAXO_LIFECYCLE_START);
    event.run_id = "run-1";
    event.root_run_id = "run-1";
    event.action_id = "run-1:model:1";
    event.attempt_id = "run-1:model:1:policy:1";
    event.at_ns = 1060000000LL;
    px_otel_lifecycle_observe(lifecycle, &event);
    event.phase = PRAXO_LIFECYCLE_END;
    event.at_ns = 1070000000LL;
    event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    px_otel_lifecycle_observe(lifecycle, &event);

    event = make_event(PRAXO_LIFECYCLE_MODEL_ATTEMPT,
        PRAXO_LIFECYCLE_START);
    event.run_id = "run-1";
    event.root_run_id = "run-1";
    event.action_id = "run-1:model:1";
    event.attempt_id = "run-1:model:1:model:2";
    event.at_ns = 1080000000LL;
    px_otel_lifecycle_observe(lifecycle, &event);
    event.phase = PRAXO_LIFECYCLE_END;
    event.at_ns = 1120000000LL;
    event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    px_otel_lifecycle_observe(lifecycle, &event);

    event = make_event(PRAXO_LIFECYCLE_MODEL_ACTION,
        PRAXO_LIFECYCLE_END);
    event.run_id = "run-1";
    event.root_run_id = "run-1";
    event.action_id = "run-1:model:1";
    event.at_ns = 1140000000LL;
    event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    px_otel_lifecycle_observe(lifecycle, &event);

    event = make_event(PRAXO_LIFECYCLE_TOOL_ACTION,
        PRAXO_LIFECYCLE_START);
    event.run_id = "run-1";
    event.root_run_id = "run-1";
    event.action_id = "run-1:tool:1:0";
    event.at_ns = 1200000000LL;
    px_otel_lifecycle_observe(lifecycle, &event);

    event = make_event(PRAXO_LIFECYCLE_POLICY, PRAXO_LIFECYCLE_START);
    event.run_id = "run-1";
    event.root_run_id = "run-1";
    event.action_id = "run-1:tool:1:0";
    event.attempt_id = "run-1:tool:1:0:policy:3";
    event.at_ns = 1210000000LL;
    px_otel_lifecycle_observe(lifecycle, &event);
    event.phase = PRAXO_LIFECYCLE_END;
    event.at_ns = 1220000000LL;
    event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    px_otel_lifecycle_observe(lifecycle, &event);

    event = make_event(PRAXO_LIFECYCLE_TOOL_ATTEMPT,
        PRAXO_LIFECYCLE_START);
    event.run_id = "run-1";
    event.root_run_id = "run-1";
    event.action_id = "run-1:tool:1:0";
    event.attempt_id = "run-1:tool:1:0:tool:4";
    event.at_ns = 1230000000LL;
    px_otel_lifecycle_observe(lifecycle, &event);
    event.phase = PRAXO_LIFECYCLE_END;
    event.at_ns = 1270000000LL;
    event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    px_otel_lifecycle_observe(lifecycle, &event);

    event = make_event(PRAXO_LIFECYCLE_TOOL_ACTION,
        PRAXO_LIFECYCLE_END);
    event.run_id = "run-1";
    event.root_run_id = "run-1";
    event.action_id = "run-1:tool:1:0";
    event.at_ns = 1290000000LL;
    event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    px_otel_lifecycle_observe(lifecycle, &event);

    event = make_event(PRAXO_LIFECYCLE_RUN, PRAXO_LIFECYCLE_END);
    event.run_id = "run-1";
    event.root_run_id = "run-1";
    event.session_id = "session-secret";
    event.at_ns = 1500000000LL;
    event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    px_otel_lifecycle_observe(lifecycle, &event);
    assert(px_otel_lifecycle_active_count(lifecycle) == 0);

    PxArena arena;
    px_arena_init(&arena);
    const char *names[] = {
        PRAXO_LIFECYCLE_SPAN_RUN,
        PRAXO_LIFECYCLE_SPAN_POLICY,
        PRAXO_LIFECYCLE_SPAN_MODEL_ACTION,
        PRAXO_LIFECYCLE_SPAN_MODEL_ATTEMPT,
        PRAXO_LIFECYCLE_SPAN_TOOL_ACTION,
        PRAXO_LIFECYCLE_SPAN_TOOL_ATTEMPT,
    };
    PxValue *spans[6];
    char span_ids[6][17];
    for (size_t index = 0; index < 6; index++) {
        spans[index] = find_span(&arena, names[index]);
        assert(spans[index] != NULL);
        const char *trace_id = px_get_str(spans[index], "traceId");
        const char *span_id = px_get_str(spans[index], "spanId");
        assert(valid_hex_id(trace_id, 32));
        assert(valid_hex_id(span_id, 16));
        assert(strcmp(trace_id, "0102030405060708090a0b0c0d0e0f10") == 0);
        snprintf(span_ids[index], sizeof(span_ids[index]), "%s", span_id);
        const char *start = px_get_str(spans[index], "startTimeUnixNano");
        const char *end = px_get_str(spans[index], "endTimeUnixNano");
        assert(start != NULL && end != NULL);
        assert(atoll(end) >= atoll(start));
        assert(has_attr_prefix(spans[index], "praxo.lifecycle.") == true);
        assert(strcmp(attr_value(spans[index], "praxo.lifecycle.mode"),
            PRAXO_LIFECYCLE_V1) == 0);
        assert(attr_value(spans[index], "praxo.run.id") == NULL);
        assert(attr_value(spans[index], "praxo.session.id") == NULL);
        assert(attr_value(spans[index], "praxo.action.id") == NULL);
        assert(attr_value(spans[index], "praxo.attempt.id") == NULL);
        for (size_t prior = 0; prior < index; prior++) {
            assert(strcmp(span_ids[prior], span_ids[index]) != 0);
        }
    }
    PxValue *run = spans[0];
    assert(strcmp(px_get_str(run, "parentSpanId"), "0102030405060708") == 0);
    assert(strcmp(px_get_str(run, "traceState"), "vendor=alpha") == 0);
    PxValue *links = px_obj_get(run, "links");
    assert(links != NULL && links->type == PX_ARR
        && links->as.array.len == 1);
    assert(strcmp(px_get_str(links->as.array.items[0], "traceId"),
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") == 0);
    assert(strcmp(px_get_str(links->as.array.items[0], "spanId"),
        "bbbbbbbbbbbbbbbb") == 0);
    PxValue *model_action = spans[2];
    PxValue *model_attempt = spans[3];
    PxValue *tool_action = spans[4];
    PxValue *tool_attempt = spans[5];
    PxValue *policy = spans[1];
    assert(strcmp(px_get_str(model_action, "parentSpanId"),
        px_get_str(run, "spanId")) == 0);
    assert(strcmp(px_get_str(model_attempt, "parentSpanId"),
        px_get_str(model_action, "spanId")) == 0);
    assert(strcmp(px_get_str(tool_action, "parentSpanId"),
        px_get_str(run, "spanId")) == 0);
    assert(strcmp(px_get_str(tool_attempt, "parentSpanId"),
        px_get_str(tool_action, "spanId")) == 0);
    const char *policy_parent = px_get_str(policy, "parentSpanId");
    bool policy_parent_ok = strcmp(policy_parent,
        px_get_str(model_action, "spanId")) == 0
        || strcmp(policy_parent, px_get_str(tool_action, "spanId")) == 0;
    assert(policy_parent_ok);

    PxValue *status = px_obj_get(run, "status");
    assert(px_get_num(status, "code", -1) == 1);
    assert(atoll(px_get_str(spans[3], "endTimeUnixNano"))
        - atoll(px_get_str(spans[3], "startTimeUnixNano")) == 40000000LL);

    size_t metrics_requests = count_url("/metrics");
    assert(metrics_requests >= 3);
    bool found_runs = false;
    bool found_duration = false;
    bool found_attempts = false;
    bool found_failures = false;
    for (size_t index = 0; index < capture.count; index++) {
        if (strstr(capture.entries[index].url, "/metrics") == NULL) {
            continue;
        }
        assert(!body_contains(capture.entries[index].body,
            "praxo.execution.failures"));
        PxValue *root = parse_entry(&arena, index);
        PxValue *resource_metrics = px_obj_get(root, "resourceMetrics");
        PxValue *resource_metric = resource_metrics->as.array.items[0];
        PxValue *scope_metrics = px_obj_get(resource_metric, "scopeMetrics");
        PxValue *scope_metric = scope_metrics->as.array.items[0];
        PxValue *metrics = px_obj_get(scope_metric, "metrics");
        for (size_t item = 0; item < metrics->as.array.len; item++) {
            PxValue *metric = metrics->as.array.items[item];
            const char *name = px_get_str(metric, "name");
            if (strcmp(name, "praxo.execution.runs") == 0) {
                found_runs = true;
                PxValue *sum = px_obj_get(metric, "sum");
                PxValue *point = px_obj_get(sum, "dataPoints")
                    ->as.array.items[0];
                assert(strcmp(attr_value(point, "outcome"),
                    "completed") == 0);
                assert(attr_value(point, "praxo.run.id") == NULL);
            } else if (strcmp(name, "praxo.execution.run.duration") == 0) {
                found_duration = true;
                assert(strcmp(px_get_str(metric, "unit"), "s") == 0);
                PxValue *hist = px_obj_get(metric, "histogram");
                PxValue *point = px_obj_get(hist, "dataPoints")
                    ->as.array.items[0];
                assert(px_get_num(point, "sum", -1) == 0.5);
                assert(strcmp(attr_value(point, "outcome"),
                    "completed") == 0);
            } else if (strcmp(name, "praxo.execution.attempts") == 0) {
                found_attempts = true;
                PxValue *sum = px_obj_get(metric, "sum");
                PxValue *point = px_obj_get(sum, "dataPoints")
                    ->as.array.items[0];
                const char *kind = attr_value(point, "kind");
                assert(strcmp(kind, PRAXO_LIFECYCLE_MODEL_ATTEMPT) == 0
                    || strcmp(kind, PRAXO_LIFECYCLE_TOOL_ATTEMPT) == 0);
                assert(strcmp(attr_value(point, "outcome"),
                    "completed") == 0);
            } else if (strcmp(name, "praxo.execution.failures") == 0) {
                found_failures = true;
            }
        }
    }
    assert(found_runs && found_duration && found_attempts);
    assert(!found_failures);

    for (size_t index = 0; index < capture.count; index++) {
        if (strstr(capture.entries[index].url, "/traces") == NULL) {
            continue;
        }
        PxValue *span = entry_span(&arena, index);
        assert(span != NULL);
        const char *name = px_get_str(span, "name");
        assert(strncmp(name, "praxo.", 6) != 0);
    }
    assert(px_otel_lifecycle_flush(lifecycle, &error));
    assert(px_otel_lifecycle_last_error(lifecycle) == NULL);

    options.include_correlation_ids = true;
    PxOtelLifecycle *opted = NULL;
    assert(px_otel_lifecycle_new(&options, &opted, &error));
    capture_reset();
    event = make_event(PRAXO_LIFECYCLE_RUN, PRAXO_LIFECYCLE_START);
    event.run_id = "run-opt";
    event.root_run_id = "run-opt";
    event.parent_run_id = "run-parent";
    event.session_id = "session-1";
    event.at_ns = 2000000000LL;
    px_otel_lifecycle_observe(opted, &event);
    event.phase = PRAXO_LIFECYCLE_END;
    event.at_ns = 2100000000LL;
    event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    px_otel_lifecycle_observe(opted, &event);
    reset_arena(&arena);
    PxValue *opted_run = find_span(&arena, PRAXO_LIFECYCLE_SPAN_RUN);
    assert(opted_run != NULL);
    assert(strcmp(attr_value(opted_run, "praxo.run.id"), "run-opt") == 0);
    assert(strcmp(attr_value(opted_run, "praxo.root_run.id"),
        "run-opt") == 0);
    assert(strcmp(attr_value(opted_run, "praxo.parent_run.id"),
        "run-parent") == 0);
    assert(strcmp(attr_value(opted_run, "praxo.session.id"),
        "session-1") == 0);
    for (size_t index = 0; index < capture.count; index++) {
        if (strstr(capture.entries[index].url, "/metrics") != NULL) {
            assert(!body_contains(capture.entries[index].body, "run-opt"));
            assert(!body_contains(capture.entries[index].body, "session-1"));
        }
    }
    px_otel_lifecycle_free(opted);
    px_arena_free(&arena);
    px_otel_lifecycle_free(lifecycle);
}

static void test_status_mapping_and_metrics_validation(void) {
    capture_reset();
    PxOtelLifecycleOptions options;
    px_otel_lifecycle_options_init(&options);
    options.transport = capture_transport;
    options.traces_endpoint = "http://capture.test/v1/traces";
    options.metrics_endpoint = "http://capture.test/v1/metrics";
    PxOtelLifecycle *lifecycle = NULL;
    const char *error = NULL;
    assert(px_otel_lifecycle_new(&options, &lifecycle, &error));
    PxArena arena;
    px_arena_init(&arena);

    PxLifecycleError failure = {"AGENT_MAX_STEPS", "resource", "run.execute"};
    PxLifecycleError timeout = {"AGENT_DEADLINE_EXCEEDED", "lifecycle",
        "run.execute"};
    PxLifecycleError cancellation = {"AGENT_CANCELLED", "lifecycle",
        "run.execute"};
    struct {
        const char *outcome;
        const PxLifecycleError *error;
        int status;
        const char *message;
    } cases[] = {
        {PRAXO_LIFECYCLE_OUTCOME_FAILED, &failure, 2, "AGENT_MAX_STEPS"},
        {PRAXO_LIFECYCLE_OUTCOME_TIMEOUT, &timeout, 2,
         "AGENT_DEADLINE_EXCEEDED"},
        {PRAXO_LIFECYCLE_OUTCOME_CANCELLED, &cancellation, 2,
         "AGENT_CANCELLED"},
        {PRAXO_LIFECYCLE_OUTCOME_POLICY_DENIED, &failure, 0, NULL},
        {PRAXO_LIFECYCLE_OUTCOME_UNKNOWN, NULL, 0, NULL},
    };
    for (size_t index = 0; index < sizeof(cases) / sizeof(cases[0]);
            index++) {
        capture_reset();
        PxLifecycleEvent event = make_event(PRAXO_LIFECYCLE_RUN,
            PRAXO_LIFECYCLE_START);
        char run_id[32];
        snprintf(run_id, sizeof(run_id), "run-status-%zu", index);
        event.run_id = run_id;
        event.at_ns = 3000000000LL;
        px_otel_lifecycle_observe(lifecycle, &event);
        event.phase = PRAXO_LIFECYCLE_END;
        event.at_ns = 3100000000LL;
        event.outcome = cases[index].outcome;
        event.error = cases[index].error;
        px_otel_lifecycle_observe(lifecycle, &event);
        reset_arena(&arena);
        PxValue *span = find_span(&arena, PRAXO_LIFECYCLE_SPAN_RUN);
        assert(span != NULL);
        PxValue *status = px_obj_get(span, "status");
        assert(px_get_num(status, "code", -1) == cases[index].status);
        if (cases[index].message != NULL) {
            assert(strcmp(px_get_str(status, "message"),
                cases[index].message) == 0);
        } else {
            assert(px_get_str(status, "message") == NULL);
        }
        assert(strcmp(attr_value(span, "praxo.outcome"),
            cases[index].outcome) == 0);
        if (index == 0) {
            bool checked = false;
            for (size_t entry = 0; entry < capture.count; entry++) {
                if (strstr(capture.entries[entry].url, "/metrics") == NULL) {
                    continue;
                }
                PxValue *root = parse_entry(&arena, entry);
                PxValue *resource_metrics = px_obj_get(root,
                    "resourceMetrics");
                PxValue *scope_metrics = px_obj_get(
                    resource_metrics->as.array.items[0], "scopeMetrics");
                PxValue *metrics = px_obj_get(
                    scope_metrics->as.array.items[0], "metrics");
                for (size_t item = 0; item < metrics->as.array.len; item++) {
                    PxValue *metric = metrics->as.array.items[item];
                    if (strcmp(px_get_str(metric, "name"),
                            "praxo.execution.runs") != 0) {
                        continue;
                    }
                    PxValue *point = px_obj_get(px_obj_get(metric, "sum"),
                        "dataPoints")->as.array.items[0];
                    assert(strcmp(attr_value(point, "outcome"),
                        "failed") == 0);
                    assert(strcmp(attr_value(point, "code"),
                        "AGENT_MAX_STEPS") == 0);
                    assert(strcmp(attr_value(point, "category"),
                        "resource") == 0);
                    assert(strcmp(attr_value(point, "operation"),
                        "run.execute") == 0);
                    assert(attr_value(point, "praxo.run.id") == NULL);
                    checked = true;
                }
            }
            assert(checked);
        }
    }

    capture_reset();
    PxLifecycleEvent bad = make_event(PRAXO_LIFECYCLE_RUN,
        PRAXO_LIFECYCLE_START);
    bad.run_id = "run-bad-labels";
    bad.at_ns = 4000000000LL;
    px_otel_lifecycle_observe(lifecycle, &bad);
    PxLifecycleError raw = {"secret value with spaces", "BadCategory!",
        "run.execute"};
    bad.phase = PRAXO_LIFECYCLE_END;
    bad.at_ns = 4100000000LL;
    bad.outcome = PRAXO_LIFECYCLE_OUTCOME_FAILED;
    bad.error = &raw;
    px_otel_lifecycle_observe(lifecycle, &bad);
    assert(count_url("/metrics") == 0);
    assert(count_url("/traces") == 0);
    assert(strcmp(px_otel_lifecycle_last_error(lifecycle),
        PRAXO_OTEL_LIFECYCLE_INVALID_REQUEST) == 0);
    for (size_t index = 0; index < capture.count; index++) {
        assert(!body_contains(capture.entries[index].body,
            "secret value with spaces"));
    }
    px_arena_free(&arena);
    px_otel_lifecycle_free(lifecycle);
}

static void test_transport_errors_are_non_blocking(void) {
    capture_reset();
    capture.status = 503;
    PxOtelLifecycleOptions options;
    px_otel_lifecycle_options_init(&options);
    options.transport = capture_transport;
    options.traces_endpoint = "http://capture.test/v1/traces";
    options.metrics_endpoint = "http://capture.test/v1/metrics";
    PxOtelLifecycle *lifecycle = NULL;
    const char *error = NULL;
    assert(px_otel_lifecycle_new(&options, &lifecycle, &error));
    PxLifecycleEvent event = make_event(PRAXO_LIFECYCLE_RUN,
        PRAXO_LIFECYCLE_START);
    event.run_id = "run-fail";
    event.at_ns = 1;
    px_otel_lifecycle_observe(lifecycle, &event);
    event.phase = PRAXO_LIFECYCLE_END;
    event.at_ns = 2;
    event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    px_otel_lifecycle_observe(lifecycle, &event);
    assert(strcmp(px_otel_lifecycle_last_error(lifecycle),
        PRAXO_OTEL_LIFECYCLE_HTTP_ERROR) == 0);
    assert(px_otel_lifecycle_last_status(lifecycle) == 503);
    capture.fail = 1;
    capture.fail_error = "transport down";
    event = make_event(PRAXO_LIFECYCLE_RUN, PRAXO_LIFECYCLE_START);
    event.run_id = "run-fail-2";
    event.at_ns = 3;
    px_otel_lifecycle_observe(lifecycle, &event);
    event.phase = PRAXO_LIFECYCLE_END;
    event.at_ns = 4;
    event.outcome = PRAXO_LIFECYCLE_OUTCOME_COMPLETED;
    px_otel_lifecycle_observe(lifecycle, &event);
    assert(strcmp(px_otel_lifecycle_last_error(lifecycle),
        "transport down") == 0);
    px_otel_lifecycle_free(lifecycle);
}

typedef struct {
    int model_calls;
    int tool_calls;
} AgentState;

static PxValue *agent_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    AgentState *state = ctx;
    state->model_calls++;
    PxValue *response = px_obj(arena);
    if (state->model_calls == 1) {
        px_obj_set(arena, response, "content", px_str(arena, ""));
        PxValue *calls = px_arr(arena);
        PxValue *call = px_obj(arena);
        px_obj_set(arena, call, "id", px_str(arena, "call-1"));
        px_obj_set(arena, call, "name", px_str(arena, "echo"));
        PxValue *arguments = px_obj(arena);
        px_obj_set(arena, arguments, "value", px_str(arena, "x"));
        px_obj_set(arena, call, "arguments", arguments);
        px_arr_push(arena, calls, call);
        px_obj_set(arena, response, "toolCalls", calls);
    } else {
        px_obj_set(arena, response, "content", px_str(arena, "done"));
    }
    return response;
}

static PxValue *agent_invoke(PxArena *arena, const char *name, PxValue *args,
        void *ctx) {
    (void)name;
    (void)args;
    AgentState *state = ctx;
    state->tool_calls++;
    return px_str(arena, "ok");
}

typedef struct {
    char kind[32];
    char phase[16];
    char outcome[32];
    char run_id[128];
    char root_run_id[128];
    char parent_run_id[128];
    char action_id[192];
    char attempt_id[192];
    char session_id[128];
    int has_error;
    char code[64];
    char category[64];
    char operation[64];
} RecordedEvent;

typedef struct {
    RecordedEvent events[128];
    size_t count;
} Recorder;

static void copy_text(char *dst, size_t size, const char *src) {
    snprintf(dst, size, "%s", src == NULL ? "" : src);
}

static void record_event(const PxLifecycleEvent *event, void *ctx) {
    Recorder *recorder = ctx;
    if (recorder->count >= 128) {
        return;
    }
    RecordedEvent *out = &recorder->events[recorder->count++];
    memset(out, 0, sizeof(*out));
    copy_text(out->kind, sizeof(out->kind), event->kind);
    copy_text(out->phase, sizeof(out->phase), event->phase);
    copy_text(out->outcome, sizeof(out->outcome), event->outcome);
    copy_text(out->run_id, sizeof(out->run_id), event->run_id);
    copy_text(out->root_run_id, sizeof(out->root_run_id), event->root_run_id);
    copy_text(out->parent_run_id, sizeof(out->parent_run_id),
        event->parent_run_id);
    copy_text(out->action_id, sizeof(out->action_id), event->action_id);
    copy_text(out->attempt_id, sizeof(out->attempt_id), event->attempt_id);
    copy_text(out->session_id, sizeof(out->session_id), event->session_id);
    if (event->error != NULL) {
        out->has_error = 1;
        copy_text(out->code, sizeof(out->code), event->error->code);
        copy_text(out->category, sizeof(out->category), event->error->category);
        copy_text(out->operation, sizeof(out->operation),
            event->error->operation);
    }
}

static size_t count_events(const Recorder *recorder, const char *kind,
        const char *phase, const char *outcome) {
    size_t total = 0;
    for (size_t index = 0; index < recorder->count; index++) {
        const RecordedEvent *event = &recorder->events[index];
        if (strcmp(event->kind, kind) == 0
                && strcmp(event->phase, phase) == 0
                && strcmp(event->outcome, outcome) == 0) {
            total++;
        }
    }
    return total;
}

static void test_core_lifecycle_hooks(void) {
    AgentState state = {0, 0};
    Recorder recorder;
    memset(&recorder, 0, sizeof(recorder));
    PxArena arena;
    px_arena_init(&arena);
    PxAgentOptions options;
    memset(&options, 0, sizeof(options));
    options.generate = agent_model;
    options.invoke = agent_invoke;
    options.ctx = &state;
    options.max_steps = 4;
    options.authorize = allow_policy;
    options.on_lifecycle = record_event;
    options.lifecycle_ctx = &recorder;
    options.session_id = "session-agent";
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    assert(px_agent_run(&arena, &options, NULL, "go", &result) == NULL);
    assert(strcmp(result.output, "done") == 0);
    assert(state.model_calls == 2 && state.tool_calls == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_RUN,
        PRAXO_LIFECYCLE_START, "") == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_RUN,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_COMPLETED) == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_MODEL_ACTION,
        PRAXO_LIFECYCLE_START, "") == 2);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_MODEL_ACTION,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_COMPLETED) == 2);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_MODEL_ATTEMPT,
        PRAXO_LIFECYCLE_START, "") == 2);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_MODEL_ATTEMPT,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_COMPLETED) == 2);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_TOOL_ACTION,
        PRAXO_LIFECYCLE_START, "") == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_TOOL_ACTION,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_COMPLETED) == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_TOOL_ATTEMPT,
        PRAXO_LIFECYCLE_START, "") == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_TOOL_ATTEMPT,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_COMPLETED) == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_POLICY,
        PRAXO_LIFECYCLE_START, "") == 3);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_POLICY,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_COMPLETED) == 3);
    char model_actions[2][192] = {{0}, {0}};
    int model_action_count = 0;
    char model_attempts[2][192] = {{0}, {0}};
    int model_attempt_count = 0;
    char tool_action[192] = "";
    char tool_attempt[192] = "";
    char policy_actions[3][192] = {{0}, {0}, {0}};
    int policy_action_count = 0;
    for (size_t index = 0; index < recorder.count; index++) {
        RecordedEvent *event = &recorder.events[index];
        assert(strcmp(event->run_id, "") != 0);
        assert(strcmp(event->root_run_id, "") != 0);
        assert(strcmp(event->session_id, "session-agent") == 0);
        if (strcmp(event->kind, PRAXO_LIFECYCLE_MODEL_ACTION) == 0
                && strcmp(event->phase, PRAXO_LIFECYCLE_START) == 0
                && model_action_count < 2) {
            copy_text(model_actions[model_action_count++],
                sizeof(model_actions[0]), event->action_id);
        }
        if (strcmp(event->kind, PRAXO_LIFECYCLE_MODEL_ATTEMPT) == 0
                && strcmp(event->phase, PRAXO_LIFECYCLE_START) == 0
                && model_attempt_count < 2) {
            copy_text(model_attempts[model_attempt_count++],
                sizeof(model_attempts[0]), event->attempt_id);
            assert(strstr(event->attempt_id, event->action_id) != NULL);
        }
        if (strcmp(event->kind, PRAXO_LIFECYCLE_TOOL_ACTION) == 0
                && strcmp(event->phase, PRAXO_LIFECYCLE_START) == 0) {
            copy_text(tool_action, sizeof(tool_action), event->action_id);
        }
        if (strcmp(event->kind, PRAXO_LIFECYCLE_TOOL_ATTEMPT) == 0
                && strcmp(event->phase, PRAXO_LIFECYCLE_START) == 0) {
            copy_text(tool_attempt, sizeof(tool_attempt), event->attempt_id);
            assert(strstr(event->attempt_id, event->action_id) != NULL);
        }
        if (strcmp(event->kind, PRAXO_LIFECYCLE_POLICY) == 0
                && strcmp(event->phase, PRAXO_LIFECYCLE_START) == 0
                && policy_action_count < 3) {
            copy_text(policy_actions[policy_action_count++],
                sizeof(policy_actions[0]), event->action_id);
        }
    }
    assert(model_action_count == 2);
    assert(tool_action[0] != '\0');
    assert(model_attempt_count == 2);
    assert(strcmp(model_attempts[0], model_attempts[1]) != 0);
    assert(tool_attempt[0] != '\0');
    assert(policy_action_count == 3);
    for (size_t index = 0; index < 3; index++) {
        assert(strcmp(policy_actions[index], model_actions[0]) == 0
            || strcmp(policy_actions[index], model_actions[1]) == 0
            || strcmp(policy_actions[index], tool_action) == 0);
    }
    px_arena_free(&arena);
}

static const char *allow_policy(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx);

static void lifecycle_adapter_observer(const PxLifecycleEvent *event,
        void *ctx) {
    px_otel_lifecycle_observe(ctx, event);
}

static const char *deny_policy(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)kind;
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return "AGENT_POLICY_DENIED";
}

static const char *allow_policy(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)kind;
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return NULL;
}

static const char *tool_failure(const char *name, PxValue *arguments,
        void *ctx) {
    (void)name;
    (void)arguments;
    (void)ctx;
    return "TOOL_INVOCATION_FAILED";
}

static int cancel_always(void *ctx) {
    (void)ctx;
    return 1;
}

static void test_core_policy_and_failure_outcomes(void) {
    PxArena arena;
    px_arena_init(&arena);
    AgentState state = {0, 0};
    Recorder recorder;
    memset(&recorder, 0, sizeof(recorder));
    PxAgentOptions options;
    memset(&options, 0, sizeof(options));
    options.generate = agent_model;
    options.invoke = agent_invoke;
    options.ctx = &state;
    options.max_steps = 3;
    options.authorize = deny_policy;
    options.on_lifecycle = record_event;
    options.lifecycle_ctx = &recorder;
    options.session_id = "session-deny";
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    assert(strcmp(px_agent_run(&arena, &options, NULL, "go", &result),
        "AGENT_POLICY_DENIED") == 0);
    assert(state.model_calls == 0);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_RUN,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_POLICY_DENIED) == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_MODEL_ACTION,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_POLICY_DENIED) == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_POLICY,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_POLICY_DENIED) == 1);
    int policy_error = 0;
    for (size_t index = 0; index < recorder.count; index++) {
        RecordedEvent *event = &recorder.events[index];
        if (strcmp(event->phase, PRAXO_LIFECYCLE_END) == 0
                && strcmp(event->outcome,
                    PRAXO_LIFECYCLE_OUTCOME_POLICY_DENIED) == 0
                && event->has_error) {
            assert(strcmp(event->code, "AGENT_POLICY_DENIED") == 0);
            assert(strcmp(event->category, "governance") == 0);
            assert(strcmp(event->operation, "policy.authorize") == 0);
            policy_error++;
        }
    }
    assert(policy_error >= 1);

    memset(&recorder, 0, sizeof(recorder));
    state.model_calls = 0;
    state.tool_calls = 0;
    options.authorize = allow_policy;
    options.tool_error = tool_failure;
    memset(&result, 0, sizeof(result));
    assert(strcmp(px_agent_run(&arena, &options, NULL, "go", &result),
        "TOOL_INVOCATION_FAILED") == 0);
    assert(state.tool_calls == 0);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_TOOL_ATTEMPT,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_FAILED) == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_TOOL_ACTION,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_FAILED) == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_RUN,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_FAILED) == 1);

    memset(&recorder, 0, sizeof(recorder));
    state.model_calls = 0;
    state.tool_calls = 0;
    options.tool_error = NULL;
    options.cancelled = cancel_always;
    memset(&result, 0, sizeof(result));
    assert(strcmp(px_agent_run(&arena, &options, NULL, "go", &result),
        "AGENT_CANCELLED") == 0);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_RUN,
        PRAXO_LIFECYCLE_START, "") == 1);
    assert(count_events(&recorder, PRAXO_LIFECYCLE_RUN,
        PRAXO_LIFECYCLE_END, PRAXO_LIFECYCLE_OUTCOME_CANCELLED) == 1);
    px_arena_free(&arena);
}

static void test_real_agent_lifecycle_adapter(void) {
    capture_reset();
    PxOtelLifecycleOptions options;
    px_otel_lifecycle_options_init(&options);
    options.transport = capture_transport;
    options.traces_endpoint = "http://capture.test/v1/traces";
    options.metrics_endpoint = "http://capture.test/v1/metrics";
    PxOtelLifecycle *lifecycle = NULL;
    const char *error = NULL;
    assert(px_otel_lifecycle_new(&options, &lifecycle, &error));
    AgentState state = {0, 0};
    PxAgentOptions agent;
    memset(&agent, 0, sizeof(agent));
    agent.generate = agent_model;
    agent.invoke = agent_invoke;
    agent.ctx = &state;
    agent.max_steps = 4;
    agent.authorize = allow_policy;
    agent.on_lifecycle = lifecycle_adapter_observer;
    agent.lifecycle_ctx = lifecycle;
    agent.session_id = "session-otel";
    PxArena arena;
    px_arena_init(&arena);
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    assert(px_agent_run(&arena, &agent, NULL, "go", &result) == NULL);
    assert(strcmp(result.output, "done") == 0);
    const char *span_names[] = {
        PRAXO_LIFECYCLE_SPAN_RUN,
        PRAXO_LIFECYCLE_SPAN_POLICY,
        PRAXO_LIFECYCLE_SPAN_MODEL_ACTION,
        PRAXO_LIFECYCLE_SPAN_MODEL_ATTEMPT,
        PRAXO_LIFECYCLE_SPAN_TOOL_ACTION,
        PRAXO_LIFECYCLE_SPAN_TOOL_ATTEMPT,
    };
    for (size_t index = 0; index < 6; index++) {
        assert(find_span(&arena, span_names[index]) != NULL);
    }
    for (size_t index = 0; index < capture.count; index++) {
        assert(!body_contains(capture.entries[index].body,
            "praxo.execution.failures"));
        if (strstr(capture.entries[index].url, "/traces") != NULL) {
            PxValue *span = entry_span(&arena, index);
            assert(span != NULL);
            assert(strncmp(px_get_str(span, "name"), "praxo.", 6) != 0);
            assert(attr_value(span, "praxo.run.id") == NULL);
            assert(attr_value(span, "praxo.session.id") == NULL);
        }
    }
    px_arena_free(&arena);

    capture_reset();
    capture.status = 503;
    memset(&state, 0, sizeof(state));
    memset(&result, 0, sizeof(result));
    px_arena_init(&arena);
    assert(px_agent_run(&arena, &agent, NULL, "go", &result) == NULL);
    assert(strcmp(result.output, "done") == 0);
    assert(strcmp(px_otel_lifecycle_last_error(lifecycle),
        PRAXO_OTEL_LIFECYCLE_HTTP_ERROR) == 0);
    assert(px_otel_lifecycle_last_status(lifecycle) == 503);
    px_arena_free(&arena);
    px_otel_lifecycle_free(lifecycle);
}

int main(void) {
    capture_reset();
    test_w3c_propagation();
    test_constructor_validation();
    test_topology_status_metrics_privacy();
    test_status_mapping_and_metrics_validation();
    test_transport_errors_are_non_blocking();
    test_core_lifecycle_hooks();
    test_core_policy_and_failure_outcomes();
    test_real_agent_lifecycle_adapter();
    printf("lifecycle otel tests passed\n");
    return 0;
}
