#ifndef PRAXO_OTEL_LIFECYCLE_INTERNAL_H
#define PRAXO_OTEL_LIFECYCLE_INTERNAL_H

#include "praxo_otel_lifecycle.h"

#include <stdbool.h>
#include <stddef.h>

typedef struct {
    char *kind;
    char *run_id;
    char *root_run_id;
    char *parent_run_id;
    char *action_id;
    char *attempt_id;
    char *session_id;
    char trace_id[33];
    char span_id[17];
    char parent_span_id[17];
    char tracestate[513];
    long long start_ns;
    PxOtelSpanLink *links;
    size_t link_count;
} PxOtelActiveSpan;

struct PxOtelLifecycle {
    char *mode;
    char *traces_endpoint;
    char *metrics_endpoint;
    char *service_name;
    PxOtelTransport transport;
    void *ctx;
    bool include_correlation_ids;
    PxOtelTraceContext incoming;
    bool has_incoming;
    PxOtelSpanLink *initial_links;
    size_t initial_link_count;
    PxOtelLifecycleLinks links_callback;
    void *links_ctx;
    long long (*clock_ns)(void *ctx);
    void *clock_ctx;
    PxOtelActiveSpan *active;
    size_t active_count;
    size_t active_capacity;
    char last_error[128];
    int last_status;
};

bool px_otel_lc_bounded_value(const char *value, size_t max_len);
const char *px_otel_lc_outcome(const char *outcome);
const char *px_otel_lc_error_code(const PxLifecycleEvent *event);
const char *px_otel_lc_error_category(const PxLifecycleEvent *event);
const char *px_otel_lc_error_operation(const PxLifecycleEvent *event);
bool px_otel_lc_kind_has_metrics(const char *kind);
char *px_otel_lc_span_payload(PxArena *arena,
    const PxOtelLifecycle *lifecycle, const PxOtelActiveSpan *active,
    const PxLifecycleEvent *event, long long end_ns,
    const PxOtelSpanLink *links, size_t link_count);
char *px_otel_lc_metrics_payload(PxArena *arena,
    const PxOtelLifecycle *lifecycle, const PxOtelActiveSpan *active,
    const PxLifecycleEvent *event, long long end_ns, const char **error);

#endif
