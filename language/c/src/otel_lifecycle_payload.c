#include "otel_lifecycle_internal.h"

#include <stdio.h>
#include <string.h>

static bool same_text(const char *left, const char *right) {
    return left != NULL && right != NULL && strcmp(left, right) == 0;
}

bool px_otel_lc_bounded_value(const char *value, size_t max_len) {
    if (value == NULL || value[0] == '\0') {
        return false;
    }
    size_t len = 0;
    for (const unsigned char *cursor = (const unsigned char *)value;
            *cursor != '\0'; cursor++) {
        if (*cursor < 32 || *cursor == 127) {
            return false;
        }
        len++;
        if (len > max_len) {
            return false;
        }
    }
    return len > 0;
}

static bool valid_token(const char *value, size_t max_len, int mode) {
    if (value == NULL || value[0] == '\0') {
        return false;
    }
    size_t len = 0;
    for (const char *cursor = value; *cursor != '\0'; cursor++) {
        char ch = *cursor;
        bool ok = false;
        if (mode == 0) {
            ok = (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9')
                || ch == '_';
        } else if (mode == 1) {
            ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
                || ch == '_' || ch == '-';
        } else {
            ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
                || ch == '.' || ch == '_' || ch == '-';
        }
        if (!ok) {
            return false;
        }
        len++;
        if (len > max_len) {
            return false;
        }
    }
    return len > 0;
}

const char *px_otel_lc_outcome(const char *outcome) {
    static const char *const outcomes[] = {
        PRAXO_LIFECYCLE_OUTCOME_COMPLETED,
        PRAXO_LIFECYCLE_OUTCOME_POLICY_DENIED,
        PRAXO_LIFECYCLE_OUTCOME_FAILED,
        PRAXO_LIFECYCLE_OUTCOME_CANCELLED,
        PRAXO_LIFECYCLE_OUTCOME_TIMEOUT,
        PRAXO_LIFECYCLE_OUTCOME_UNKNOWN,
    };
    for (size_t index = 0; index < sizeof(outcomes) / sizeof(outcomes[0]);
            index++) {
        if (same_text(outcome, outcomes[index])) {
            return outcomes[index];
        }
    }
    return PRAXO_LIFECYCLE_OUTCOME_UNKNOWN;
}

static const char *default_operation(const char *kind) {
    if (same_text(kind, PRAXO_LIFECYCLE_POLICY)) {
        return "policy.authorize";
    }
    if (same_text(kind, PRAXO_LIFECYCLE_MODEL_ACTION)
            || same_text(kind, PRAXO_LIFECYCLE_MODEL_ATTEMPT)) {
        return "model.generate";
    }
    if (same_text(kind, PRAXO_LIFECYCLE_TOOL_ACTION)
            || same_text(kind, PRAXO_LIFECYCLE_TOOL_ATTEMPT)) {
        return "tool.invoke";
    }
    return "run.execute";
}

const char *px_otel_lc_error_code(const PxLifecycleEvent *event) {
    if (event != NULL && event->error != NULL
            && valid_token(event->error->code, 64, 0)) {
        return event->error->code;
    }
    if (event != NULL) {
        const char *outcome = px_otel_lc_outcome(event->outcome);
        if (same_text(outcome, PRAXO_LIFECYCLE_OUTCOME_TIMEOUT)) {
            return "AGENT_DEADLINE_EXCEEDED";
        }
        if (same_text(outcome, PRAXO_LIFECYCLE_OUTCOME_CANCELLED)) {
            return "AGENT_CANCELLED";
        }
    }
    return "EXECUTION_FAILED";
}

const char *px_otel_lc_error_category(const PxLifecycleEvent *event) {
    if (event != NULL && event->error != NULL
            && valid_token(event->error->category, 32, 1)) {
        return event->error->category;
    }
    return "internal";
}

const char *px_otel_lc_error_operation(const PxLifecycleEvent *event) {
    if (event != NULL && event->error != NULL
            && valid_token(event->error->operation, 64, 2)) {
        return event->error->operation;
    }
    const char *kind = event == NULL ? NULL : event->kind;
    return default_operation(kind);
}

bool px_otel_lc_kind_has_metrics(const char *kind) {
    return same_text(kind, PRAXO_LIFECYCLE_RUN)
        || same_text(kind, PRAXO_LIFECYCLE_MODEL_ATTEMPT)
        || same_text(kind, PRAXO_LIFECYCLE_TOOL_ATTEMPT);
}

static PxValue *attribute(PxArena *arena, const char *key,
        const char *value) {
    PxValue *object = px_obj(arena);
    px_obj_set(arena, object, "key", px_str(arena, key));
    PxValue *wrapped = px_obj(arena);
    px_obj_set(arena, wrapped, "stringValue",
        px_str(arena, value == NULL ? "" : value));
    px_obj_set(arena, object, "value", wrapped);
    return object;
}

static void push_attribute(PxArena *arena, PxValue *attributes,
        const char *key, const char *value) {
    if (value == NULL || value[0] == '\0') {
        return;
    }
    px_arr_push(arena, attributes, attribute(arena, key, value));
}

static const char *span_name_for(const char *kind) {
    if (same_text(kind, PRAXO_LIFECYCLE_RUN)) {
        return PRAXO_LIFECYCLE_SPAN_RUN;
    }
    if (same_text(kind, PRAXO_LIFECYCLE_POLICY)) {
        return PRAXO_LIFECYCLE_SPAN_POLICY;
    }
    if (same_text(kind, PRAXO_LIFECYCLE_MODEL_ACTION)) {
        return PRAXO_LIFECYCLE_SPAN_MODEL_ACTION;
    }
    if (same_text(kind, PRAXO_LIFECYCLE_MODEL_ATTEMPT)) {
        return PRAXO_LIFECYCLE_SPAN_MODEL_ATTEMPT;
    }
    if (same_text(kind, PRAXO_LIFECYCLE_TOOL_ACTION)) {
        return PRAXO_LIFECYCLE_SPAN_TOOL_ACTION;
    }
    if (same_text(kind, PRAXO_LIFECYCLE_TOOL_ATTEMPT)) {
        return PRAXO_LIFECYCLE_SPAN_TOOL_ATTEMPT;
    }
    return "execution.unknown";
}

const char *px_otel_lifecycle_span_name(const char *kind) {
    return span_name_for(kind);
}

static bool link_id_valid(const char *value, size_t expected) {
    if (value == NULL || strlen(value) != expected) {
        return false;
    }
    bool nonzero = false;
    for (size_t index = 0; index < expected; index++) {
        char ch = value[index];
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))) {
            return false;
        }
        if (ch != '0') {
            nonzero = true;
        }
    }
    return nonzero;
}

static PxValue *status_object(PxArena *arena, const PxLifecycleEvent *event) {
    const char *outcome = px_otel_lc_outcome(event->outcome);
    PxValue *status = px_obj(arena);
    if (same_text(outcome, PRAXO_LIFECYCLE_OUTCOME_COMPLETED)) {
        px_obj_set(arena, status, "code", px_num(arena, 1));
        return status;
    }
    if (same_text(outcome, PRAXO_LIFECYCLE_OUTCOME_FAILED)
            || same_text(outcome, PRAXO_LIFECYCLE_OUTCOME_TIMEOUT)) {
        px_obj_set(arena, status, "code", px_num(arena, 2));
        px_obj_set(arena, status, "message",
            px_str(arena, px_otel_lc_error_code(event)));
        return status;
    }
    if (same_text(outcome, PRAXO_LIFECYCLE_OUTCOME_CANCELLED)) {
        px_obj_set(arena, status, "code", px_num(arena, 2));
        px_obj_set(arena, status, "message", px_str(arena, "AGENT_CANCELLED"));
        return status;
    }
    px_obj_set(arena, status, "code", px_num(arena, 0));
    return status;
}

char *px_otel_lc_span_payload(PxArena *arena,
        const PxOtelLifecycle *lifecycle, const PxOtelActiveSpan *active,
        const PxLifecycleEvent *event, long long end_ns,
        const PxOtelSpanLink *links, size_t link_count) {
    if (arena == NULL || lifecycle == NULL || active == NULL
            || event == NULL) {
        return NULL;
    }
    PxValue *attributes = px_arr(arena);
    push_attribute(arena, attributes, "praxo.lifecycle.kind", active->kind);
    push_attribute(arena, attributes, "praxo.lifecycle.mode",
        PRAXO_LIFECYCLE_V1);
    if (lifecycle->include_correlation_ids) {
        push_attribute(arena, attributes, "praxo.session.id",
            active->session_id);
        push_attribute(arena, attributes, "praxo.run.id", active->run_id);
        push_attribute(arena, attributes, "praxo.root_run.id",
            active->root_run_id);
        push_attribute(arena, attributes, "praxo.parent_run.id",
            active->parent_run_id);
        push_attribute(arena, attributes, "praxo.action.id", active->action_id);
        push_attribute(arena, attributes, "praxo.attempt.id",
            active->attempt_id);
    }
    const char *outcome = px_otel_lc_outcome(event->outcome);
    push_attribute(arena, attributes, "praxo.outcome", outcome);
    if (event->error != NULL) {
        push_attribute(arena, attributes, "praxo.error.code",
            px_otel_lc_error_code(event));
        push_attribute(arena, attributes, "praxo.error.category",
            px_otel_lc_error_category(event));
        push_attribute(arena, attributes, "praxo.error.operation",
            px_otel_lc_error_operation(event));
    }

    PxValue *span = px_obj(arena);
    px_obj_set(arena, span, "traceId", px_str(arena, active->trace_id));
    px_obj_set(arena, span, "spanId", px_str(arena, active->span_id));
    if (active->parent_span_id[0] != '\0') {
        px_obj_set(arena, span, "parentSpanId",
            px_str(arena, active->parent_span_id));
    }
    if (active->tracestate[0] != '\0') {
        px_obj_set(arena, span, "traceState",
            px_str(arena, active->tracestate));
    }
    px_obj_set(arena, span, "name", px_str(arena, span_name_for(active->kind)));
    px_obj_set(arena, span, "kind", px_num(arena, 1));
    char start_text[32];
    char end_text[32];
    snprintf(start_text, sizeof(start_text), "%lld", active->start_ns);
    snprintf(end_text, sizeof(end_text), "%lld", end_ns);
    px_obj_set(arena, span, "startTimeUnixNano", px_str(arena, start_text));
    px_obj_set(arena, span, "endTimeUnixNano", px_str(arena, end_text));
    px_obj_set(arena, span, "attributes", attributes);
    px_obj_set(arena, span, "status", status_object(arena, event));
    if (links != NULL && link_count > 0) {
        PxValue *link_array = px_arr(arena);
        for (size_t index = 0; index < link_count; index++) {
            if (!link_id_valid(links[index].trace_id, 32)
                    || !link_id_valid(links[index].span_id, 16)) {
                continue;
            }
            PxValue *link = px_obj(arena);
            px_obj_set(arena, link, "traceId",
                px_str(arena, links[index].trace_id));
            px_obj_set(arena, link, "spanId",
                px_str(arena, links[index].span_id));
            if (links[index].tracestate[0] != '\0') {
                px_obj_set(arena, link, "traceState",
                    px_str(arena, links[index].tracestate));
            }
            px_arr_push(arena, link_array, link);
        }
        if (link_array->as.array.len > 0) {
            px_obj_set(arena, span, "links", link_array);
        }
    }

    PxValue *scope = px_obj(arena);
    px_obj_set(arena, scope, "name", px_str(arena, "praxo-core"));
    PxValue *spans = px_arr(arena);
    px_arr_push(arena, spans, span);
    PxValue *scope_span = px_obj(arena);
    px_obj_set(arena, scope_span, "scope", scope);
    px_obj_set(arena, scope_span, "spans", spans);
    PxValue *scope_spans = px_arr(arena);
    px_arr_push(arena, scope_spans, scope_span);

    PxValue *resource_attributes = px_arr(arena);
    push_attribute(arena, resource_attributes, "service.name",
        lifecycle->service_name);
    PxValue *resource = px_obj(arena);
    px_obj_set(arena, resource, "attributes", resource_attributes);
    PxValue *resource_span = px_obj(arena);
    px_obj_set(arena, resource_span, "resource", resource);
    px_obj_set(arena, resource_span, "scopeSpans", scope_spans);
    PxValue *resource_spans = px_arr(arena);
    px_arr_push(arena, resource_spans, resource_span);
    PxValue *root = px_obj(arena);
    px_obj_set(arena, root, "resourceSpans", resource_spans);
    return px_stringify(arena, root);
}

typedef struct {
    const char *key;
    const char *value;
} MetricLabel;

static bool validate_labels(const MetricLabel *labels, size_t count) {
    for (size_t index = 0; index < count; index++) {
        const char *key = labels[index].key;
        const char *value = labels[index].value;
        if (same_text(key, "outcome")) {
            if (!same_text(value, PRAXO_LIFECYCLE_OUTCOME_COMPLETED)
                    && !same_text(value, PRAXO_LIFECYCLE_OUTCOME_POLICY_DENIED)
                    && !same_text(value, PRAXO_LIFECYCLE_OUTCOME_FAILED)
                    && !same_text(value, PRAXO_LIFECYCLE_OUTCOME_CANCELLED)
                    && !same_text(value, PRAXO_LIFECYCLE_OUTCOME_TIMEOUT)
                    && !same_text(value, PRAXO_LIFECYCLE_OUTCOME_UNKNOWN)) {
                return false;
            }
        } else if (same_text(key, "kind")) {
            if (!same_text(value, PRAXO_LIFECYCLE_MODEL_ATTEMPT)
                    && !same_text(value, PRAXO_LIFECYCLE_TOOL_ATTEMPT)) {
                return false;
            }
        } else if (same_text(key, "code")) {
            if (!valid_token(value, 64, 0)) {
                return false;
            }
        } else if (same_text(key, "category")) {
            if (!valid_token(value, 32, 1)) {
                return false;
            }
        } else if (same_text(key, "operation")) {
            if (!valid_token(value, 64, 2)) {
                return false;
            }
        } else {
            return false;
        }
    }
    return true;
}

static PxValue *label_attributes(PxArena *arena, const MetricLabel *labels,
        size_t count) {
    PxValue *attributes = px_arr(arena);
    static const char *const order[] = {
        "category", "code", "kind", "operation", "outcome",
    };
    for (size_t slot = 0; slot < sizeof(order) / sizeof(order[0]); slot++) {
        for (size_t index = 0; index < count; index++) {
            if (same_text(labels[index].key, order[slot])) {
                px_arr_push(arena, attributes,
                    attribute(arena, labels[index].key, labels[index].value));
            }
        }
    }
    return attributes;
}

static void metric_labels_for_end(const PxLifecycleEvent *event,
        const char *kind, MetricLabel *labels, size_t *count,
        const char **error) {
    *count = 0;
    const char *outcome = px_otel_lc_outcome(event->outcome);
    if (same_text(kind, PRAXO_LIFECYCLE_RUN)) {
        labels[(*count)++] = (MetricLabel){"outcome", outcome};
        if (event->error != NULL) {
            if (!valid_token(event->error->code, 64, 0)
                    || !valid_token(event->error->category, 32, 1)
                    || !valid_token(event->error->operation, 64, 2)) {
                if (error != NULL) {
                    *error = PRAXO_OTEL_LIFECYCLE_INVALID_REQUEST;
                }
                return;
            }
            labels[(*count)++] = (MetricLabel){"code",
                event->error->code};
            labels[(*count)++] = (MetricLabel){"category",
                event->error->category};
            labels[(*count)++] = (MetricLabel){"operation",
                event->error->operation};
        }
    } else {
        labels[(*count)++] = (MetricLabel){"kind", kind};
        labels[(*count)++] = (MetricLabel){"outcome", outcome};
    }
    if (!validate_labels(labels, *count)) {
        if (error != NULL) {
            *error = PRAXO_OTEL_LIFECYCLE_INVALID_REQUEST;
        }
    }
}

char *px_otel_lc_metrics_payload(PxArena *arena,
        const PxOtelLifecycle *lifecycle, const PxOtelActiveSpan *active,
        const PxLifecycleEvent *event, long long end_ns, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (arena == NULL || lifecycle == NULL || active == NULL
            || event == NULL) {
        if (error != NULL) {
            *error = PRAXO_OTEL_LIFECYCLE_INVALID_REQUEST;
        }
        return NULL;
    }
    MetricLabel labels[4];
    size_t label_count = 0;
    metric_labels_for_end(event, active->kind, labels, &label_count, error);
    if (error != NULL && *error != NULL) {
        return NULL;
    }
    char start_text[32];
    char end_text[32];
    snprintf(start_text, sizeof(start_text), "%lld", active->start_ns);
    snprintf(end_text, sizeof(end_text), "%lld", end_ns);
    PxValue *metrics = px_arr(arena);
    if (same_text(active->kind, PRAXO_LIFECYCLE_RUN)) {
        PxValue *point = px_obj(arena);
        px_obj_set(arena, point, "attributes",
            label_attributes(arena, labels, label_count));
        px_obj_set(arena, point, "startTimeUnixNano", px_str(arena, end_text));
        px_obj_set(arena, point, "timeUnixNano", px_str(arena, end_text));
        px_obj_set(arena, point, "asInt", px_str(arena, "1"));
        PxValue *points = px_arr(arena);
        px_arr_push(arena, points, point);
        PxValue *sum = px_obj(arena);
        px_obj_set(arena, sum, "dataPoints", points);
        px_obj_set(arena, sum, "aggregationTemporality", px_num(arena, 2));
        px_obj_set(arena, sum, "isMonotonic", px_bool(arena, true));
        PxValue *runs = px_obj(arena);
        px_obj_set(arena, runs, "name",
            px_str(arena, "praxo.execution.runs"));
        px_obj_set(arena, runs, "description",
            px_str(arena, "Lifecycle execution count"));
        px_obj_set(arena, runs, "unit", px_str(arena, "{run}"));
        px_obj_set(arena, runs, "sum", sum);
        px_arr_push(arena, metrics, runs);

        double seconds = (double)(end_ns - active->start_ns) / 1000000000.0;
        if (seconds < 0) {
            seconds = 0;
        }
        PxValue *hist_point = px_obj(arena);
        px_obj_set(arena, hist_point, "attributes",
            label_attributes(arena, labels, label_count));
        px_obj_set(arena, hist_point, "startTimeUnixNano",
            px_str(arena, start_text));
        px_obj_set(arena, hist_point, "timeUnixNano", px_str(arena, end_text));
        px_obj_set(arena, hist_point, "count", px_str(arena, "1"));
        px_obj_set(arena, hist_point, "sum", px_num(arena, seconds));
        px_obj_set(arena, hist_point, "min", px_num(arena, seconds));
        px_obj_set(arena, hist_point, "max", px_num(arena, seconds));
        PxValue *bucket_counts = px_arr(arena);
        px_arr_push(arena, bucket_counts, px_str(arena, "1"));
        px_obj_set(arena, hist_point, "bucketCounts", bucket_counts);
        px_obj_set(arena, hist_point, "explicitBounds", px_arr(arena));
        PxValue *hist_points = px_arr(arena);
        px_arr_push(arena, hist_points, hist_point);
        PxValue *histogram = px_obj(arena);
        px_obj_set(arena, histogram, "dataPoints", hist_points);
        px_obj_set(arena, histogram, "aggregationTemporality",
            px_num(arena, 2));
        PxValue *duration = px_obj(arena);
        px_obj_set(arena, duration, "name",
            px_str(arena, "praxo.execution.run.duration"));
        px_obj_set(arena, duration, "description",
            px_str(arena, "Lifecycle run duration"));
        px_obj_set(arena, duration, "unit", px_str(arena, "s"));
        px_obj_set(arena, duration, "histogram", histogram);
        px_arr_push(arena, metrics, duration);
    } else {
        PxValue *point = px_obj(arena);
        px_obj_set(arena, point, "attributes",
            label_attributes(arena, labels, label_count));
        px_obj_set(arena, point, "startTimeUnixNano", px_str(arena, end_text));
        px_obj_set(arena, point, "timeUnixNano", px_str(arena, end_text));
        px_obj_set(arena, point, "asInt", px_str(arena, "1"));
        PxValue *points = px_arr(arena);
        px_arr_push(arena, points, point);
        PxValue *sum = px_obj(arena);
        px_obj_set(arena, sum, "dataPoints", points);
        px_obj_set(arena, sum, "aggregationTemporality", px_num(arena, 2));
        px_obj_set(arena, sum, "isMonotonic", px_bool(arena, true));
        PxValue *attempts = px_obj(arena);
        px_obj_set(arena, attempts, "name",
            px_str(arena, "praxo.execution.attempts"));
        px_obj_set(arena, attempts, "description",
            px_str(arena, "Lifecycle attempt count"));
        px_obj_set(arena, attempts, "unit", px_str(arena, "{attempt}"));
        px_obj_set(arena, attempts, "sum", sum);
        px_arr_push(arena, metrics, attempts);
    }

    PxValue *scope = px_obj(arena);
    px_obj_set(arena, scope, "name", px_str(arena, "praxo-core"));
    PxValue *scope_metric = px_obj(arena);
    px_obj_set(arena, scope_metric, "scope", scope);
    px_obj_set(arena, scope_metric, "metrics", metrics);
    PxValue *scope_metrics = px_arr(arena);
    px_arr_push(arena, scope_metrics, scope_metric);
    PxValue *resource_attributes = px_arr(arena);
    push_attribute(arena, resource_attributes, "service.name",
        lifecycle->service_name);
    PxValue *resource = px_obj(arena);
    px_obj_set(arena, resource, "attributes", resource_attributes);
    PxValue *resource_metric = px_obj(arena);
    px_obj_set(arena, resource_metric, "resource", resource);
    px_obj_set(arena, resource_metric, "scopeMetrics", scope_metrics);
    PxValue *resource_metrics = px_arr(arena);
    px_arr_push(arena, resource_metrics, resource_metric);
    PxValue *root = px_obj(arena);
    px_obj_set(arena, root, "resourceMetrics", resource_metrics);
    return px_stringify(arena, root);
}
