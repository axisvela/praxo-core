#ifndef PRAXO_OTEL_LIFECYCLE_H
#define PRAXO_OTEL_LIFECYCLE_H

#include <stdbool.h>
#include <stddef.h>

#include "praxo.h"
#include "praxo_lifecycle.h"

#define PRAXO_OTEL_DEFAULT_TRACES_ENDPOINT "http://127.0.0.1:4318/v1/traces"
#define PRAXO_OTEL_DEFAULT_METRICS_ENDPOINT "http://127.0.0.1:4318/v1/metrics"

#ifndef PRAXO_OTEL_TRANSPORT_TYPES
#define PRAXO_OTEL_TRANSPORT_TYPES

typedef struct {
    int status;
    const char *body;
} PxOtelResponse;

typedef bool (*PxOtelTransport)(const char *method, const char *url,
    const char *content_type, const char *body, void *ctx,
    PxOtelResponse *response, const char **error);

#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    char trace_id[33];
    char span_id[17];
    char flags[3];
    char tracestate[513];
    bool sampled;
    bool valid;
} PxOtelTraceContext;

typedef struct {
    const char *name;
    const char *value;
} PxOtelHeader;

typedef struct {
    char trace_id[33];
    char span_id[17];
    char tracestate[513];
} PxOtelSpanLink;

typedef struct PxOtelLifecycle PxOtelLifecycle;

typedef const PxOtelSpanLink *(*PxOtelLifecycleLinks)(
    const PxLifecycleEvent *event, size_t *count, void *ctx);

typedef struct {
    const char *mode;
    const char *traces_endpoint;
    const char *metrics_endpoint;
    const char *service_name;
    PxOtelTransport transport;
    void *ctx;
    bool include_correlation_ids;
    const PxOtelTraceContext *incoming_parent;
    const char *traceparent;
    const char *tracestate;
    const PxOtelSpanLink *links;
    size_t link_count;
    PxOtelLifecycleLinks links_callback;
    void *links_ctx;
    long long (*clock_ns)(void *ctx);
    void *clock_ctx;
} PxOtelLifecycleOptions;

void px_otel_lifecycle_options_init(PxOtelLifecycleOptions *options);
bool px_otel_lifecycle_new(const PxOtelLifecycleOptions *options,
    PxOtelLifecycle **out, const char **error);
void px_otel_lifecycle_free(PxOtelLifecycle *lifecycle);
void px_otel_lifecycle_observe(PxOtelLifecycle *lifecycle,
    const PxLifecycleEvent *event);
bool px_otel_lifecycle_flush(PxOtelLifecycle *lifecycle, const char **error);
const char *px_otel_lifecycle_span_name(const char *kind);
const char *px_otel_lifecycle_last_error(const PxOtelLifecycle *lifecycle);
int px_otel_lifecycle_last_status(const PxOtelLifecycle *lifecycle);
size_t px_otel_lifecycle_active_count(const PxOtelLifecycle *lifecycle);

bool px_otel_traceparent_parse(const char *value, PxOtelTraceContext *out,
    const char **error);
bool px_otel_traceparent_format(const char *trace_id, const char *span_id,
    const char *flags, char *out, size_t out_size, const char **error);
bool px_otel_tracestate_parse(const char *value, char *out, size_t out_size,
    const char **error);
bool px_otel_w3c_inject(const PxOtelTraceContext *context,
    char *traceparent, size_t traceparent_size,
    char *tracestate, size_t tracestate_size, const char **error);
bool px_otel_w3c_extract(const PxOtelHeader *headers, size_t count,
    PxOtelTraceContext *out, const char **error);

#ifdef __cplusplus
}
#endif

#endif
