#include "otel_lifecycle_internal.h"

#include <inttypes.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "portable_clock.h"

static bool same_text(const char *left, const char *right) {
    return left != NULL && right != NULL && strcmp(left, right) == 0;
}

static char *copy_text(const char *text) {
    const char *value = text == NULL ? "" : text;
    size_t len = strlen(value);
    char *copy = malloc(len + 1);
    if (copy != NULL) {
        memcpy(copy, value, len + 1);
    }
    return copy;
}

static void set_last_error(PxOtelLifecycle *lifecycle, const char *code,
        int status) {
    if (lifecycle == NULL) {
        return;
    }
    lifecycle->last_status = status;
    const char *value = code == NULL ? "" : code;
    if (!px_otel_lc_bounded_value(value, 96)) {
        value = PRAXO_OTEL_LIFECYCLE_TRANSPORT_ERROR;
    }
    snprintf(lifecycle->last_error, sizeof(lifecycle->last_error), "%s",
        value);
}

static bool link_ids_valid(const char *trace_id, const char *span_id) {
    if (trace_id == NULL || strlen(trace_id) != 32 || span_id == NULL
            || strlen(span_id) != 16) {
        return false;
    }
    bool trace_nonzero = false;
    for (size_t index = 0; index < 32; index++) {
        char ch = trace_id[index];
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))) {
            return false;
        }
        if (ch != '0') {
            trace_nonzero = true;
        }
    }
    if (!trace_nonzero) {
        return false;
    }
    bool span_nonzero = false;
    for (size_t index = 0; index < 16; index++) {
        char ch = span_id[index];
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f'))) {
            return false;
        }
        if (ch != '0') {
            span_nonzero = true;
        }
    }
    return span_nonzero;
}

static void free_active_span(PxOtelActiveSpan *span) {
    if (span == NULL) {
        return;
    }
    free(span->kind);
    free(span->run_id);
    free(span->root_run_id);
    free(span->parent_run_id);
    free(span->action_id);
    free(span->attempt_id);
    free(span->session_id);
    free(span->links);
    memset(span, 0, sizeof(*span));
}

void px_otel_lifecycle_options_init(PxOtelLifecycleOptions *options) {
    if (options == NULL) {
        return;
    }
    memset(options, 0, sizeof(*options));
    options->mode = PRAXO_LIFECYCLE_V1;
    options->traces_endpoint = PRAXO_OTEL_DEFAULT_TRACES_ENDPOINT;
    options->metrics_endpoint = PRAXO_OTEL_DEFAULT_METRICS_ENDPOINT;
    options->service_name = "praxo-core";
}

void px_otel_lifecycle_free(PxOtelLifecycle *lifecycle) {
    if (lifecycle == NULL) {
        return;
    }
    for (size_t index = 0; index < lifecycle->active_count; index++) {
        free_active_span(&lifecycle->active[index]);
    }
    free(lifecycle->active);
    free(lifecycle->initial_links);
    free(lifecycle->mode);
    free(lifecycle->traces_endpoint);
    free(lifecycle->metrics_endpoint);
    free(lifecycle->service_name);
    free(lifecycle);
}

static bool copy_links(const PxOtelSpanLink *source, size_t count,
        PxOtelSpanLink **out, size_t *out_count) {
    PxOtelSpanLink *copy = calloc(count == 0 ? 1 : count, sizeof(*copy));
    if (copy == NULL) {
        return false;
    }
    size_t kept = 0;
    for (size_t index = 0; index < count; index++) {
        if (!link_ids_valid(source[index].trace_id, source[index].span_id)) {
            continue;
        }
        copy[kept] = source[index];
        copy[kept].trace_id[32] = '\0';
        copy[kept].span_id[16] = '\0';
        copy[kept].tracestate[512] = '\0';
        kept++;
    }
    *out = copy;
    *out_count = kept;
    return true;
}

static bool parse_incoming(const PxOtelLifecycleOptions *options,
        PxOtelTraceContext *incoming, bool *has_incoming,
        const char **error) {
    *has_incoming = false;
    memset(incoming, 0, sizeof(*incoming));
    if (options->traceparent != NULL) {
        if (!px_otel_traceparent_parse(options->traceparent, incoming,
                error)) {
            return false;
        }
        *has_incoming = true;
    } else if (options->incoming_parent != NULL) {
        const PxOtelTraceContext *source = options->incoming_parent;
        char traceparent[56];
        if (!px_otel_traceparent_format(source->trace_id, source->span_id,
                source->flags, traceparent, sizeof(traceparent), error)) {
            return false;
        }
        if (!px_otel_traceparent_parse(traceparent, incoming, error)) {
            return false;
        }
        if (source->tracestate[0] != '\0') {
            if (!px_otel_tracestate_parse(source->tracestate,
                    incoming->tracestate, sizeof(incoming->tracestate),
                    error)) {
                return false;
            }
        }
        *has_incoming = true;
    }
    if (options->tracestate != NULL) {
        char normalized[513];
        if (!px_otel_tracestate_parse(options->tracestate, normalized,
                sizeof(normalized), error)) {
            return false;
        }
        if (*has_incoming) {
            memcpy(incoming->tracestate, normalized, strlen(normalized) + 1);
        }
    }
    return true;
}

bool px_otel_lifecycle_new(const PxOtelLifecycleOptions *options,
        PxOtelLifecycle **out, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (out != NULL) {
        *out = NULL;
    }
    if (out == NULL) {
        if (error != NULL) {
            *error = PRAXO_OTEL_LIFECYCLE_INVALID_REQUEST;
        }
        return false;
    }
    PxOtelLifecycleOptions defaults;
    if (options == NULL) {
        px_otel_lifecycle_options_init(&defaults);
        options = &defaults;
    }
    const char *mode = options->mode == NULL || options->mode[0] == '\0'
        ? PRAXO_LIFECYCLE_V1 : options->mode;
    if (strcmp(mode, PRAXO_LIFECYCLE_V1) != 0) {
        if (error != NULL) {
            *error = PRAXO_OTEL_LIFECYCLE_MODE_ERROR;
        }
        return false;
    }
    if (options->transport == NULL) {
        if (error != NULL) {
            *error = PRAXO_OTEL_LIFECYCLE_TRANSPORT_ERROR;
        }
        return false;
    }
    PxOtelLifecycle *lifecycle = calloc(1, sizeof(*lifecycle));
    if (lifecycle == NULL) {
        if (error != NULL) {
            *error = PRAXO_OTEL_LIFECYCLE_JSON_ERROR;
        }
        return false;
    }
    lifecycle->mode = copy_text(mode);
    lifecycle->traces_endpoint = copy_text(
        options->traces_endpoint == NULL || options->traces_endpoint[0] == '\0'
        ? PRAXO_OTEL_DEFAULT_TRACES_ENDPOINT : options->traces_endpoint);
    lifecycle->metrics_endpoint = copy_text(
        options->metrics_endpoint == NULL
            || options->metrics_endpoint[0] == '\0'
        ? PRAXO_OTEL_DEFAULT_METRICS_ENDPOINT : options->metrics_endpoint);
    lifecycle->service_name = copy_text(
        options->service_name == NULL || options->service_name[0] == '\0'
        ? "praxo-core" : options->service_name);
    lifecycle->transport = options->transport;
    lifecycle->ctx = options->ctx;
    lifecycle->include_correlation_ids = options->include_correlation_ids;
    lifecycle->links_callback = options->links_callback;
    lifecycle->links_ctx = options->links_ctx;
    lifecycle->clock_ns = options->clock_ns;
    lifecycle->clock_ctx = options->clock_ctx;
    if (lifecycle->mode == NULL || lifecycle->traces_endpoint == NULL
            || lifecycle->metrics_endpoint == NULL
            || lifecycle->service_name == NULL) {
        px_otel_lifecycle_free(lifecycle);
        if (error != NULL) {
            *error = PRAXO_OTEL_LIFECYCLE_JSON_ERROR;
        }
        return false;
    }
    if (!parse_incoming(options, &lifecycle->incoming,
            &lifecycle->has_incoming, error)) {
        px_otel_lifecycle_free(lifecycle);
        return false;
    }
    if (options->links != NULL && options->link_count > 0) {
        if (!copy_links(options->links, options->link_count,
                &lifecycle->initial_links, &lifecycle->initial_link_count)) {
            px_otel_lifecycle_free(lifecycle);
            if (error != NULL) {
                *error = PRAXO_OTEL_LIFECYCLE_JSON_ERROR;
            }
            return false;
        }
    }
    *out = lifecycle;
    return true;
}

static long long event_time_ns(const PxOtelLifecycle *lifecycle,
        const PxLifecycleEvent *event) {
    if (event != NULL && event->at_ns > 0) {
        return event->at_ns;
    }
    if (lifecycle->clock_ns != NULL) {
        return lifecycle->clock_ns(lifecycle->clock_ctx);
    }
    return px_now_ns();
}

static uint64_t mix64(uint64_t value) {
    value ^= value >> 30;
    value *= 0xbf58476d1ce4e5b9ULL;
    value ^= value >> 27;
    value *= 0x94d049bb133111ebULL;
    value ^= value >> 31;
    return value;
}

static uint64_t next_sequence(void) {
    static atomic_uint_fast64_t sequence = 0;
    return atomic_fetch_add(&sequence, 1) + 1;
}

static void new_trace_id(const PxOtelLifecycle *lifecycle,
        long long now, char out[33]) {
    uint64_t seq = next_sequence();
    uint64_t high = mix64((uint64_t)now ^ seq
        ^ (uint64_t)(uintptr_t)lifecycle ^ 0x243f6a8885a308d3ULL);
    uint64_t low = mix64(high ^ seq ^ 0x13198a2e03707344ULL);
    if (high == 0 && low == 0) {
        low = 1;
    }
    snprintf(out, 33, "%016" PRIx64 "%016" PRIx64, high, low);
}

static void new_span_id(const PxOtelLifecycle *lifecycle,
        long long now, char out[17]) {
    uint64_t seq = next_sequence();
    uint64_t value = mix64((uint64_t)now ^ seq
        ^ (uint64_t)(uintptr_t)lifecycle ^ 0xa4093822299f31d0ULL);
    if (value == 0) {
        value = 1;
    }
    snprintf(out, 17, "%016" PRIx64, value);
}

static void normalized_key(const PxLifecycleEvent *event,
        const char **kind, const char **run_id, const char **action_id,
        const char **attempt_id) {
    *kind = event->kind == NULL ? "" : event->kind;
    *run_id = event->run_id == NULL ? "" : event->run_id;
    *action_id = event->action_id == NULL ? "" : event->action_id;
    *attempt_id = event->attempt_id == NULL ? "" : event->attempt_id;
    if (same_text(*kind, PRAXO_LIFECYCLE_RUN)) {
        *action_id = "";
        *attempt_id = "";
    } else if (same_text(*kind, PRAXO_LIFECYCLE_MODEL_ACTION)
            || same_text(*kind, PRAXO_LIFECYCLE_TOOL_ACTION)) {
        *attempt_id = "";
    }
}

static PxOtelActiveSpan *find_active(PxOtelLifecycle *lifecycle,
        const char *kind, const char *run_id, const char *action_id,
        const char *attempt_id) {
    for (size_t index = 0; index < lifecycle->active_count; index++) {
        PxOtelActiveSpan *span = &lifecycle->active[index];
        if (same_text(span->kind, kind)
                && same_text(span->run_id, run_id)
                && same_text(span->action_id, action_id)
                && same_text(span->attempt_id, attempt_id)) {
            return span;
        }
    }
    return NULL;
}

static bool find_parent(PxOtelLifecycle *lifecycle, const char *kind,
        const char *run_id, const char *action_id,
        char trace_id[33], char parent_span_id[17], char tracestate[513]) {
    PxOtelActiveSpan *candidates[3];
    size_t count = 0;
    if (same_text(kind, PRAXO_LIFECYCLE_MODEL_ATTEMPT)) {
        candidates[count++] = find_active(lifecycle,
            PRAXO_LIFECYCLE_MODEL_ACTION, run_id, action_id, "");
    } else if (same_text(kind, PRAXO_LIFECYCLE_TOOL_ATTEMPT)) {
        candidates[count++] = find_active(lifecycle,
            PRAXO_LIFECYCLE_TOOL_ACTION, run_id, action_id, "");
    } else if (same_text(kind, PRAXO_LIFECYCLE_POLICY)) {
        candidates[count++] = find_active(lifecycle,
            PRAXO_LIFECYCLE_MODEL_ACTION, run_id, action_id, "");
        candidates[count++] = find_active(lifecycle,
            PRAXO_LIFECYCLE_TOOL_ACTION, run_id, action_id, "");
        candidates[count++] = find_active(lifecycle,
            PRAXO_LIFECYCLE_RUN, run_id, "", "");
    } else if (same_text(kind, PRAXO_LIFECYCLE_MODEL_ACTION)
            || same_text(kind, PRAXO_LIFECYCLE_TOOL_ACTION)) {
        candidates[count++] = find_active(lifecycle,
            PRAXO_LIFECYCLE_RUN, run_id, "", "");
    }
    for (size_t index = 0; index < count; index++) {
        PxOtelActiveSpan *parent = candidates[index];
        if (parent != NULL && parent->trace_id[0] != '\0'
                && parent->span_id[0] != '\0') {
            memcpy(trace_id, parent->trace_id, 33);
            memcpy(parent_span_id, parent->span_id, 17);
            memcpy(tracestate, parent->tracestate, 513);
            return true;
        }
    }
    trace_id[0] = '\0';
    parent_span_id[0] = '\0';
    tracestate[0] = '\0';
    return false;
}

static bool collect_links(PxOtelLifecycle *lifecycle,
        const PxLifecycleEvent *event, const char *kind,
        PxOtelSpanLink **out, size_t *out_count) {
    PxOtelSpanLink *combined = NULL;
    size_t count = 0;
    if (lifecycle->links_callback != NULL) {
        size_t callback_count = 0;
        const PxOtelSpanLink *callback_links = lifecycle->links_callback(
            event, &callback_count, lifecycle->links_ctx);
        if (callback_links != NULL && callback_count > 0) {
            combined = calloc(callback_count, sizeof(*combined));
            if (combined == NULL) {
                return false;
            }
            for (size_t index = 0; index < callback_count; index++) {
                if (!link_ids_valid(callback_links[index].trace_id,
                        callback_links[index].span_id)) {
                    continue;
                }
                combined[count++] = callback_links[index];
            }
        }
    }
    if (same_text(kind, PRAXO_LIFECYCLE_RUN)
            && lifecycle->initial_link_count > 0) {
        PxOtelSpanLink *grown = realloc(combined, sizeof(*grown)
            * (count + lifecycle->initial_link_count));
        if (grown == NULL) {
            free(combined);
            return false;
        }
        combined = grown;
        for (size_t index = 0; index < lifecycle->initial_link_count;
                index++) {
            combined[count++] = lifecycle->initial_links[index];
        }
    }
    *out = combined;
    *out_count = count;
    return true;
}

static bool store_active(PxOtelLifecycle *lifecycle,
        const PxLifecycleEvent *event, const char *kind, const char *run_id,
        const char *action_id, const char *attempt_id,
        const char *trace_id, const char *span_id,
        const char *parent_span_id, const char *tracestate,
        long long start_ns, PxOtelSpanLink *links, size_t link_count) {
    if (lifecycle->active_count == lifecycle->active_capacity) {
        size_t capacity = lifecycle->active_capacity == 0
            ? 8 : lifecycle->active_capacity * 2;
        PxOtelActiveSpan *grown = realloc(lifecycle->active,
            capacity * sizeof(*grown));
        if (grown == NULL) {
            return false;
        }
        lifecycle->active = grown;
        lifecycle->active_capacity = capacity;
    }
    PxOtelActiveSpan span;
    memset(&span, 0, sizeof(span));
    span.kind = copy_text(kind);
    span.run_id = copy_text(run_id);
    span.root_run_id = copy_text(event->root_run_id == NULL
        ? "" : event->root_run_id);
    span.parent_run_id = copy_text(event->parent_run_id == NULL
        ? "" : event->parent_run_id);
    span.action_id = copy_text(action_id);
    span.attempt_id = copy_text(attempt_id);
    span.session_id = copy_text(event->session_id == NULL
        ? "" : event->session_id);
    if (span.kind == NULL || span.run_id == NULL || span.root_run_id == NULL
            || span.parent_run_id == NULL || span.action_id == NULL
            || span.attempt_id == NULL || span.session_id == NULL) {
        free_active_span(&span);
        return false;
    }
    snprintf(span.trace_id, sizeof(span.trace_id), "%s", trace_id);
    snprintf(span.span_id, sizeof(span.span_id), "%s", span_id);
    snprintf(span.parent_span_id, sizeof(span.parent_span_id), "%s",
        parent_span_id == NULL ? "" : parent_span_id);
    snprintf(span.tracestate, sizeof(span.tracestate), "%s", tracestate);
    span.start_ns = start_ns;
    span.links = links;
    span.link_count = link_count;
    lifecycle->active[lifecycle->active_count++] = span;
    return true;
}

static void start_event(PxOtelLifecycle *lifecycle,
        const PxLifecycleEvent *event) {
    const char *kind = NULL;
    const char *run_id = NULL;
    const char *action_id = NULL;
    const char *attempt_id = NULL;
    normalized_key(event, &kind, &run_id, &action_id, &attempt_id);
    char trace_id[33] = "";
    char parent_span_id[17] = "";
    char tracestate[513] = "";
    bool has_parent = find_parent(lifecycle, kind, run_id, action_id,
        trace_id, parent_span_id, tracestate);
    long long now = event_time_ns(lifecycle, event);
    if (!has_parent) {
        if (same_text(kind, PRAXO_LIFECYCLE_RUN)
                && lifecycle->has_incoming) {
            snprintf(trace_id, sizeof(trace_id), "%s",
                lifecycle->incoming.trace_id);
            snprintf(parent_span_id, sizeof(parent_span_id), "%s",
                lifecycle->incoming.span_id);
            snprintf(tracestate, sizeof(tracestate), "%s",
                lifecycle->incoming.tracestate);
        } else {
            new_trace_id(lifecycle, now, trace_id);
        }
    }
    char span_id[17];
    new_span_id(lifecycle, now, span_id);
    PxOtelSpanLink *links = NULL;
    size_t link_count = 0;
    if (!collect_links(lifecycle, event, kind, &links, &link_count)) {
        set_last_error(lifecycle, PRAXO_OTEL_LIFECYCLE_JSON_ERROR, 0);
        return;
    }
    if (!store_active(lifecycle, event, kind, run_id, action_id, attempt_id,
            trace_id, span_id, parent_span_id, tracestate, now,
            links, link_count)) {
        free(links);
        set_last_error(lifecycle, PRAXO_OTEL_LIFECYCLE_JSON_ERROR, 0);
    }
}

static bool post_body(PxOtelLifecycle *lifecycle, const char *endpoint,
        const char *body) {
    if (lifecycle->transport == NULL || endpoint == NULL) {
        set_last_error(lifecycle, PRAXO_OTEL_LIFECYCLE_TRANSPORT_ERROR, 0);
        return false;
    }
    PxOtelResponse response;
    response.status = 0;
    response.body = NULL;
    const char *transport_error = NULL;
    if (!lifecycle->transport("POST", endpoint, "application/json", body,
            lifecycle->ctx, &response, &transport_error)) {
        const char *code = transport_error == NULL
            ? PRAXO_OTEL_LIFECYCLE_TRANSPORT_ERROR : transport_error;
        set_last_error(lifecycle, code, response.status);
        return false;
    }
    if (response.status < 200 || response.status >= 300) {
        set_last_error(lifecycle, PRAXO_OTEL_LIFECYCLE_HTTP_ERROR,
            response.status);
        return false;
    }
    lifecycle->last_status = response.status;
    return true;
}

static void end_event(PxOtelLifecycle *lifecycle,
        const PxLifecycleEvent *event) {
    const char *kind = NULL;
    const char *run_id = NULL;
    const char *action_id = NULL;
    const char *attempt_id = NULL;
    normalized_key(event, &kind, &run_id, &action_id, &attempt_id);
    size_t index = lifecycle->active_count;
    for (size_t pos = 0; pos < lifecycle->active_count; pos++) {
        PxOtelActiveSpan *span = &lifecycle->active[pos];
        if (same_text(span->kind, kind) && same_text(span->run_id, run_id)
                && same_text(span->action_id, action_id)
                && same_text(span->attempt_id, attempt_id)) {
            index = pos;
            break;
        }
    }
    if (index == lifecycle->active_count) {
        return;
    }
    PxOtelActiveSpan active = lifecycle->active[index];
    lifecycle->active_count--;
    if (index != lifecycle->active_count) {
        lifecycle->active[index] = lifecycle->active[lifecycle->active_count];
    }
    long long end_ns = event_time_ns(lifecycle, event);
    if (end_ns < active.start_ns) {
        end_ns = active.start_ns;
    }
    PxArena arena;
    px_arena_init(&arena);
    char *payload = px_otel_lc_span_payload(&arena, lifecycle, &active,
        event, end_ns, active.links, active.link_count);
    bool has_metrics = px_otel_lc_kind_has_metrics(active.kind);
    const char *metrics_error = NULL;
    char *metrics = NULL;
    if (has_metrics) {
        metrics = px_otel_lc_metrics_payload(&arena, lifecycle, &active,
            event, end_ns, &metrics_error);
    }
    if (metrics_error != NULL) {
        set_last_error(lifecycle, metrics_error, 0);
    } else if (payload == NULL || (has_metrics && metrics == NULL)) {
        set_last_error(lifecycle, PRAXO_OTEL_LIFECYCLE_JSON_ERROR, 0);
    } else {
        post_body(lifecycle, lifecycle->traces_endpoint, payload);
        if (has_metrics) {
            post_body(lifecycle, lifecycle->metrics_endpoint, metrics);
        }
    }
    px_arena_free(&arena);
    free_active_span(&active);
}

void px_otel_lifecycle_observe(PxOtelLifecycle *lifecycle,
        const PxLifecycleEvent *event) {
    if (lifecycle == NULL || event == NULL || event->phase == NULL) {
        return;
    }
    if (strcmp(event->phase, PRAXO_LIFECYCLE_START) == 0) {
        start_event(lifecycle, event);
    } else if (strcmp(event->phase, PRAXO_LIFECYCLE_END) == 0) {
        end_event(lifecycle, event);
    }
}

bool px_otel_lifecycle_flush(PxOtelLifecycle *lifecycle, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (lifecycle == NULL) {
        if (error != NULL) {
            *error = PRAXO_OTEL_LIFECYCLE_INVALID_REQUEST;
        }
        return false;
    }
    return true;
}

const char *px_otel_lifecycle_last_error(const PxOtelLifecycle *lifecycle) {
    if (lifecycle == NULL || lifecycle->last_error[0] == '\0') {
        return NULL;
    }
    return lifecycle->last_error;
}

int px_otel_lifecycle_last_status(const PxOtelLifecycle *lifecycle) {
    return lifecycle == NULL ? 0 : lifecycle->last_status;
}

size_t px_otel_lifecycle_active_count(const PxOtelLifecycle *lifecycle) {
    return lifecycle == NULL ? 0 : lifecycle->active_count;
}
