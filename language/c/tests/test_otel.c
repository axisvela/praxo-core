#include "otel.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static char captured_body[16384];
static int captured_status = 200;

static bool fake_transport(const char *method, const char *url,
        const char *content_type, const char *body, void *ctx,
        PxOtelResponse *response, const char **error) {
    (void)ctx;
    assert(strcmp(method, "POST") == 0);
    assert(strcmp(url, "http://otel.test/v1/traces") == 0);
    assert(strcmp(content_type, "application/json") == 0);
    snprintf(captured_body, sizeof(captured_body), "%s", body);
    response->status = captured_status;
    response->body = "";
    if (error != NULL) {
        *error = NULL;
    }
    return true;
}

static char metrics_body[16384];
static char metrics_url[256];
static int metrics_status = 200;
static int metrics_calls = 0;
static const char *metrics_response_body = "";

static bool metrics_transport(const char *method, const char *url,
        const char *content_type, const char *body, void *ctx,
        PxOtelResponse *response, const char **error) {
    (void)ctx;
    assert(strcmp(method, "POST") == 0);
    assert(strcmp(content_type, "application/json") == 0);
    snprintf(metrics_url, sizeof(metrics_url), "%s", url);
    snprintf(metrics_body, sizeof(metrics_body), "%s", body);
    metrics_calls++;
    response->status = metrics_status;
    response->body = metrics_response_body;
    if (error != NULL) {
        *error = NULL;
    }
    return true;
}

static PxValue *find_span(PxArena *arena, PxValue *payload) {
    (void)arena;
    PxValue *resource_spans = px_obj_get(payload, "resourceSpans");
    assert(resource_spans != NULL && resource_spans->type == PX_ARR);
    PxValue *resource_span = resource_spans->as.array.items[0];
    PxValue *scope_spans = px_obj_get(resource_span, "scopeSpans");
    PxValue *scope_span = scope_spans->as.array.items[0];
    PxValue *spans = px_obj_get(scope_span, "spans");
    return spans->as.array.items[0];
}

static void check_span_correlation(PxValue *span, int expected) {
    PxValue *attributes = px_obj_get(span, "attributes");
    assert(attributes != NULL && attributes->type == PX_ARR);
    int found_session = 0;
    int found_run = 0;
    for (size_t index = 0; index < attributes->as.array.len; index++) {
        PxValue *item = attributes->as.array.items[index];
        const char *key = px_get_str(item, "key");
        if (strcmp(key, "praxo.session.id") == 0) {
            found_session = 1;
        }
        if (strcmp(key, "praxo.run.id") == 0) {
            found_run = 1;
        }
    }
    assert(found_session == expected);
    assert(found_run == expected);
}

static PxValue *make_labels(PxArena *arena, const char *code,
        const char *category, const char *operation) {
    PxValue *labels = px_obj(arena);
    px_obj_set(arena, labels, "code", px_str(arena, code));
    px_obj_set(arena, labels, "category", px_str(arena, category));
    px_obj_set(arena, labels, "operation", px_str(arena, operation));
    return labels;
}

int main(void) {
    PxArena arena;
    px_arena_init(&arena);
    const char *keys[] = {"name"};
    PxOtelSink sink = px_otel_sink("http://otel.test/v1/traces",
        "praxo-test", fake_transport, NULL);
    sink.allowed_data_keys = keys;
    sink.allowed_data_key_count = 1;
    PxEvent event;
    event.kind = "tool.call";
    event.session_id = "s1";
    event.run_id = "run-123";
    event.data = px_parse(&arena,
        "{\"name\":\"echo\",\"secret\":\"hidden\"}");
    const char *error = NULL;
    assert(px_otel_emit(&arena, &sink, &event, &error));
    assert(error == NULL);

    PxValue *payload = px_parse(&arena, captured_body);
    assert(payload != NULL);
    PxValue *span = find_span(&arena, payload);
    assert(strcmp(px_get_str(span, "name"), "praxo.tool.call") == 0);
    assert(strlen(px_get_str(span, "traceId")) == 32);
    assert(strlen(px_get_str(span, "spanId")) == 16);
    check_span_correlation(span, 0);
    PxValue *attributes = px_obj_get(span, "attributes");
    assert(attributes != NULL && attributes->type == PX_ARR);
    int found_name = 0;
    int found_secret = 0;
    for (size_t index = 0; index < attributes->as.array.len; index++) {
        PxValue *item = attributes->as.array.items[index];
        const char *key = px_get_str(item, "key");
        PxValue *value = px_obj_get(item, "value");
        const char *text = px_get_str(value, "stringValue");
        if (strcmp(key, "praxo.event.data.name") == 0 &&
                strcmp(text, "echo") == 0) {
            found_name = 1;
        }
        if (strcmp(key, "praxo.event.data.secret") == 0) {
            found_secret = 1;
        }
    }
    assert(found_name == 1);
    assert(found_secret == 0);

    sink.include_correlation_ids = true;
    assert(px_otel_emit(&arena, &sink, &event, &error));
    PxValue *correlated = px_parse(&arena, captured_body);
    check_span_correlation(find_span(&arena, correlated), 1);

    captured_status = 503;
    assert(!px_otel_emit(&arena, &sink, &event, &error));
    assert(strcmp(error, "OTEL_HTTP") == 0);

    metrics_calls = 0;
    metrics_status = 200;
    metrics_response_body = "";
    PxOtelMetrics metrics = px_otel_metrics(NULL, "praxo-test",
        metrics_transport, NULL);
    assert(strcmp(metrics.endpoint,
        "http://127.0.0.1:4318/v1/metrics") == 0);
    PxValue *labels = make_labels(&arena, "AGENT_MAX_STEPS", "resource",
        "run.execute");
    assert(px_otel_metrics_record_failure(&arena, &metrics, labels, &error));
    assert(error == NULL);
    assert(metrics_calls == 1);
    assert(strcmp(metrics_url, "http://127.0.0.1:4318/v1/metrics") == 0);
    PxValue *metric_payload = px_parse(&arena, metrics_body);
    assert(metric_payload != NULL);
    PxValue *resource_metrics = px_obj_get(metric_payload, "resourceMetrics");
    assert(resource_metrics != NULL && resource_metrics->type == PX_ARR);
    PxValue *resource_metric = resource_metrics->as.array.items[0];
    PxValue *resource = px_obj_get(resource_metric, "resource");
    PxValue *resource_attrs = px_obj_get(resource, "attributes");
    PxValue *service_attr = resource_attrs->as.array.items[0];
    assert(strcmp(px_get_str(service_attr, "key"), "service.name") == 0);
    assert(strcmp(px_get_str(px_obj_get(service_attr, "value"),
        "stringValue"), "praxo-test") == 0);
    PxValue *scope_metrics = px_obj_get(resource_metric, "scopeMetrics");
    PxValue *scope_metric = scope_metrics->as.array.items[0];
    PxValue *metrics_array = px_obj_get(scope_metric, "metrics");
    PxValue *metric = metrics_array->as.array.items[0];
    assert(strcmp(px_get_str(metric, "name"),
        "praxo.execution.failures") == 0);
    assert(strcmp(px_get_str(metric, "unit"), "{failure}") == 0);
    PxValue *sum = px_obj_get(metric, "sum");
    assert(px_get_num(sum, "aggregationTemporality", 0) == 2);
    assert(px_get_bool(sum, "isMonotonic", false));
    PxValue *points = px_obj_get(sum, "dataPoints");
    assert(points != NULL && points->type == PX_ARR
        && points->as.array.len == 1);
    PxValue *point = points->as.array.items[0];
    assert(strcmp(px_get_str(point, "asInt"), "1") == 0);
    const char *start = px_get_str(point, "startTimeUnixNano");
    const char *time = px_get_str(point, "timeUnixNano");
    assert(start != NULL && start[0] != '\0');
    assert(time != NULL && strcmp(start, time) == 0);
    PxValue *point_attrs = px_obj_get(point, "attributes");
    assert(point_attrs != NULL && point_attrs->type == PX_ARR
        && point_attrs->as.array.len == 3);
    const char *expected_keys[] = {"code", "category", "operation"};
    const char *expected_values[] = {
        "AGENT_MAX_STEPS", "resource", "run.execute"};
    for (size_t index = 0; index < 3; index++) {
        PxValue *attr = point_attrs->as.array.items[index];
        assert(strcmp(px_get_str(attr, "key"), expected_keys[index]) == 0);
        assert(strcmp(px_get_str(px_obj_get(attr, "value"),
            "stringValue"), expected_values[index]) == 0);
    }

    PxValue *extra = px_obj(&arena);
    px_obj_set(&arena, extra, "code", px_str(&arena, "AGENT_MAX_STEPS"));
    px_obj_set(&arena, extra, "category", px_str(&arena, "resource"));
    px_obj_set(&arena, extra, "operation", px_str(&arena, "run.execute"));
    px_obj_set(&arena, extra, "run_id", px_str(&arena, "run-123"));
    error = NULL;
    assert(!px_otel_metrics_record_failure(&arena, &metrics, extra, &error));
    assert(strcmp(error, "INVALID_REQUEST") == 0);
    assert(metrics_calls == 1);
    assert(strcmp(metrics.last_error, "INVALID_REQUEST") == 0);

    PxValue *missing = px_obj(&arena);
    px_obj_set(&arena, missing, "code", px_str(&arena, "AGENT_MAX_STEPS"));
    px_obj_set(&arena, missing, "category", px_str(&arena, "resource"));
    error = NULL;
    assert(!px_otel_metrics_record_failure(&arena, &metrics, missing, &error));
    assert(strcmp(error, "INVALID_REQUEST") == 0);
    assert(metrics_calls == 1);

    PxValue *empty = make_labels(&arena, "", "resource", "run.execute");
    error = NULL;
    assert(!px_otel_metrics_record_failure(&arena, &metrics, empty, &error));
    assert(strcmp(error, "INVALID_REQUEST") == 0);
    assert(metrics_calls == 1);

    char repeated[800];
    repeated[0] = '\0';
    for (int index = 0; index < 150; index++) {
        strcat(repeated, "down ");
    }
    metrics_status = 503;
    metrics_response_body = repeated;
    error = NULL;
    assert(!px_otel_metrics_record_failure(&arena, &metrics, labels, &error));
    assert(strcmp(error, "OTEL_HTTP") == 0);
    assert(strcmp(metrics.last_error, "OTEL_HTTP") == 0);
    assert(metrics.last_body != NULL);
    assert(strstr(metrics.last_body, "down") != NULL);
    assert(strlen(metrics.last_body) <= 512);
    assert(metrics_calls == 2);

    px_arena_free(&arena);
    return 0;
}
