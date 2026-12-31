#ifndef PRAXO_CORE_H
#define PRAXO_CORE_H

#include <stdbool.h>
#include <stddef.h>

#include "praxo.h"
#include "praxo_lifecycle.h"

#define PRAXO_CORE_VERSION "0.31.0"

typedef struct {
    const char *session;
    const char *id;
    const char *frame;
    const char *content;
    const char *created_at;
} PxMemoryRecord;

typedef struct {
    PxMemoryRecord *records;
    size_t len;
    int sequence;
} PxMemoryStore;

void px_memory_init(PxMemoryStore *store);
bool px_memory_put(PxArena *arena, PxMemoryStore *store, const char *session,
    const char *id, const char *frame, const char *content,
    const char *created_at, PxMemoryRecord *out);
size_t px_memory_search(PxArena *arena, const PxMemoryStore *store,
    const char *session, const char *query, int limit, PxMemoryRecord **out);

typedef struct {
    const char *kind;
    const char *session_id;
    const char *run_id;
    PxValue *data;
} PxEvent;

typedef struct PxSink PxSink;

PxSink *px_sink_new(PxArena *arena);
PxSink *px_sink_multi(PxArena *arena, PxSink **sinks, size_t count);
PxSink *px_sink_filter(PxArena *arena, PxSink *target,
    const char **predicate, size_t count);
PxSink *px_sink_pii_redacted(PxArena *arena, PxSink *target);
void px_sink_emit(PxSink *sink, const PxEvent *event);
bool px_sink_emit_checked(PxSink *sink, const PxEvent *event,
    const char **error);
size_t px_sink_kinds(const PxSink *sink, const char ***out);
size_t px_sink_child_count(const PxSink *sink);
const PxSink *px_sink_child(const PxSink *sink, size_t index);

typedef struct {
    const char **kinds;
    size_t len;
} PxAllowlist;

void px_checkpoint_init(PxAllowlist *allow);
bool px_checkpoint_register(PxArena *arena, PxAllowlist *allow,
    const char *kind);
const char *px_checkpoint_marshal(PxArena *arena, const PxAllowlist *allow,
    const char *kind, PxValue *value, char **out);
const char *px_checkpoint_unmarshal(PxArena *arena, const PxAllowlist *allow,
    const char *data, PxValue **out);

typedef struct {
    const char *root;
    const char *access;
} PxPathGrant;

typedef struct {
    PxPathGrant *grants;
    size_t len;
} PxPathChecker;

typedef struct {
    bool allowed;
    const char *reason;
} PxDecision;

const char *px_normalize_path(PxArena *arena, const char *value, char **out);
bool px_path_checker(PxArena *arena, const PxPathGrant *grants, size_t count,
    PxPathChecker *checker, const char **code);
bool px_path_check(PxArena *arena, const PxPathChecker *checker,
    const char *target, const char *need, PxDecision *decision,
    const char **code);
bool px_path_allowed(PxArena *arena, const PxPathChecker *checker,
    const char *target, const char *need);

typedef struct {
    const char *role;
    const char *content;
} PxContextMessage;

typedef struct {
    int max_tokens;
    int keep_recent;
} PxContextBudget;

int px_estimate_tokens(const PxContextMessage *messages, size_t count);
bool px_compact_context(PxArena *arena, const PxContextBudget *budget,
    const PxContextMessage *messages, size_t count,
    PxContextMessage **out, size_t *out_count);
PxValue *px_message_wire(PxArena *arena, const PxContextMessage *message);

char *px_pii_redact(PxArena *arena, const char *text);
PxValue *px_redact_value(PxArena *arena, PxValue *value);
PxValue *px_redact_event_value(PxArena *arena, PxValue *value,
    const char **error);
PxValue *px_extract_json(PxArena *arena, const char *text);

typedef char *(*PxRepairer)(PxArena *arena, const char *text, void *ctx);

typedef struct {
    PxValue *schema;
    int max_repairs;
    PxRepairer repairer;
    void *ctx;
} PxStructuredOutput;

char *px_apply_structured(PxArena *arena, const PxStructuredOutput *config,
    const char *text);

typedef struct {
    int model_limit;
    int tool_limit;
    int models;
    int tools;
} PxCallLimit;

void px_call_limit_init(PxCallLimit *limit, int model_limit, int tool_limit);
const char *px_call_limit_model(PxCallLimit *limit);
const char *px_call_limit_tool(PxCallLimit *limit);

size_t px_stream_kinds(const char ***out);
const char *px_fallback(const char *primary, const char *fallback,
    bool primary_failed);

size_t px_select_tools(PxArena *arena, const char **selection,
    size_t selection_count, const char **tools, size_t tool_count,
    const char ***out);
const char *px_check_tool_selected(const char **selection,
    size_t selection_count, const char *name);
PxValue *px_tool_spec(PxArena *arena, const char *name, const char *description,
    PxValue *parameters, const char *risk);

typedef struct {
    const char *(*before_run)(void *ctx);
    const char *(*after_run)(const char *error, void *ctx);
    PxValue *(*before_tool)(PxArena *arena, const char **name,
        PxValue *arguments, void *ctx);
    void *ctx;
} PxAgentMiddleware;

typedef struct {
    const char *action;
    PxValue *arguments;
    const char *response;
    const char *reason;
} PxInterruptDecision;

typedef const PxInterruptDecision *(*PxInterruptHandler)(const char *name,
    PxValue *arguments, void *ctx);

typedef PxValue *(*PxModelNext)(PxArena *arena, PxValue *messages,
    PxValue *tools, const char *(*on_delta)(const char *, void *),
    const char **error, void *ctx);

typedef PxValue *(*PxModelMiddleware)(PxArena *arena, PxValue *messages,
    PxValue *tools, const char *(*on_delta)(const char *, void *),
    const char **error, PxModelNext next, void *next_ctx, void *ctx);

typedef struct {
    PxModelMiddleware fn;
    void *ctx;
} PxModelMiddlewareEntry;

typedef void (*PxToolObserver)(const char *id, const char *name,
    const char *result, const char *error, void *ctx);

typedef const char *(*PxToolError)(const char *name, PxValue *arguments,
    void *ctx);

typedef struct {
    const char *run_id;
    const char *session_id;
    const char *kind;
    int step;
    PxValue *data;
    const char *at;
} PxStreamPart;

typedef const char *(*PxStreamObserver)(const PxStreamPart *part, void *ctx);

typedef struct {
    const char *run_id;
    const char *session_id;
    const char *state;
    const char *reason;
    const char *effect_certainty;
    bool retry_authorized;
} PxOutcomeRecord;

typedef struct PxOutcomeLedger PxOutcomeLedger;

struct PxOutcomeLedger {
    void *ctx;
    bool (*record_outcome)(void *ctx, const PxOutcomeRecord *record,
        const char **error);
};

typedef struct {
    PxValue *(*generate)(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx);
    PxValue *(*invoke)(PxArena *arena, const char *name, PxValue *arguments,
        void *ctx);
    void (*emit)(const char *kind, void *ctx);
    void *ctx;
    int max_steps;
    long max_tokens;
    const char *(*authorize)(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx);
    const PxAgentMiddleware *middleware;
    size_t middleware_count;
    const char *const *allowed_tools;
    size_t allowed_tools_count;
    int (*cancelled)(void *ctx);
    PxValue *(*generate_stream)(PxArena *arena, PxValue *messages,
        PxValue *tools, const char *(*on_delta)(const char *delta, void *ctx),
        void *ctx, const char **error);
    const char *(*on_delta)(const char *delta, void *ctx);
    int max_parallel_tools;
    const char *const *interrupt_on;
    size_t interrupt_on_count;
    PxInterruptHandler on_interrupt;
    bool require_policy;
    bool require_tool_scope;
    const PxModelMiddlewareEntry *model_middleware;
    size_t model_middleware_count;
    PxToolObserver on_tool_result;
    void *tool_result_ctx;
    PxToolError tool_error;
    const char *(*deliver_event)(const char *kind, void *ctx);
    PxValue *tools;
    PxStreamObserver on_stream;
    void *stream_ctx;
    bool deadline_provided;
    long long deadline_ms;
    const PxOutcomeLedger *outcome_ledger;
    const char *session_id;
    PxLifecycleObserver on_lifecycle;
    void *lifecycle_ctx;
} PxAgentOptions;

const char *px_parse_sse_stream(PxArena *arena, const char *text,
    PxValue **response);

typedef struct {
    const char *output;
    int steps;
    long input_tokens;
    long output_tokens;
    const char **secondary_errors;
    size_t secondary_error_count;
    const char *run_id;
} PxAgentResult;

const char *px_agent_run(PxArena *arena, const PxAgentOptions *options,
    PxValue *session_messages, const char *prompt, PxAgentResult *result);

#endif
