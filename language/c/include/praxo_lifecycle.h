#ifndef PRAXO_LIFECYCLE_H
#define PRAXO_LIFECYCLE_H

#include <stdbool.h>
#include <stddef.h>

#include "praxo.h"

#define PRAXO_LIFECYCLE_V1 "lifecycle-v1"
#define PRAXO_LIFECYCLE_LEGACY_EVENT_PROJECTION "legacy-event-projection"

#define PRAXO_LIFECYCLE_RUN "run"
#define PRAXO_LIFECYCLE_POLICY "policy"
#define PRAXO_LIFECYCLE_MODEL_ACTION "modelAction"
#define PRAXO_LIFECYCLE_MODEL_ATTEMPT "modelAttempt"
#define PRAXO_LIFECYCLE_TOOL_ACTION "toolAction"
#define PRAXO_LIFECYCLE_TOOL_ATTEMPT "toolAttempt"

#define PRAXO_LIFECYCLE_START "start"
#define PRAXO_LIFECYCLE_END "end"

#define PRAXO_LIFECYCLE_OUTCOME_COMPLETED "completed"
#define PRAXO_LIFECYCLE_OUTCOME_POLICY_DENIED "policy-denied"
#define PRAXO_LIFECYCLE_OUTCOME_FAILED "failed"
#define PRAXO_LIFECYCLE_OUTCOME_CANCELLED "cancelled"
#define PRAXO_LIFECYCLE_OUTCOME_TIMEOUT "timeout"
#define PRAXO_LIFECYCLE_OUTCOME_UNKNOWN "unknown"

#define PRAXO_LIFECYCLE_SPAN_RUN "agent.run"
#define PRAXO_LIFECYCLE_SPAN_POLICY "policy.evaluate"
#define PRAXO_LIFECYCLE_SPAN_MODEL_ACTION "model.generate"
#define PRAXO_LIFECYCLE_SPAN_MODEL_ATTEMPT "model.attempt"
#define PRAXO_LIFECYCLE_SPAN_TOOL_ACTION "tool.invoke"
#define PRAXO_LIFECYCLE_SPAN_TOOL_ATTEMPT "tool.attempt"

#define PRAXO_OTEL_LIFECYCLE_MODE_ERROR "OTEL_LIFECYCLE_MODE"
#define PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR "OTEL_INVALID_TRACEPARENT"
#define PRAXO_OTEL_LIFECYCLE_TRANSPORT_ERROR "OTEL_TRANSPORT"
#define PRAXO_OTEL_LIFECYCLE_HTTP_ERROR "OTEL_HTTP"
#define PRAXO_OTEL_LIFECYCLE_JSON_ERROR "OTEL_JSON"
#define PRAXO_OTEL_LIFECYCLE_INVALID_REQUEST "INVALID_REQUEST"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    const char *code;
    const char *category;
    const char *operation;
} PxLifecycleError;

typedef struct {
    const char *kind;
    const char *phase;
    const char *run_id;
    const char *root_run_id;
    const char *parent_run_id;
    const char *action_id;
    const char *attempt_id;
    const char *session_id;
    long long at_ns;
    const char *outcome;
    const PxLifecycleError *error;
} PxLifecycleEvent;

typedef void (*PxLifecycleObserver)(const PxLifecycleEvent *event, void *ctx);

#ifdef __cplusplus
}
#endif

#endif
