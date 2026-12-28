#ifndef PRAXO_EXECUTION_H
#define PRAXO_EXECUTION_H

#include <stdbool.h>
#include <stddef.h>

#include "praxo_core.h"

#define PRAXO_EXECUTION_SPEC_VERSION "0.3.0"

typedef struct {
    const char *code;
    const char *category;
    const char *operation;
    const char *cause;
} PxCandidateFailure;

typedef void (*PxCandidateFailureEmit)(const char *kind, PxValue *projection,
    void *ctx);

typedef struct {
    const char *const *tool_scope;
    size_t tool_scope_count;
    bool tool_scope_provided;
    bool allow_without_policy;
    bool allow_all_registered_tools;
    const char *const *registered_tools;
    size_t registered_tools_count;
    bool require_stream;
    PxCandidateFailureEmit on_run_failed;
    void *event_ctx;
    PxCandidateFailureEmit on_delivery_failure;
    void *delivery_ctx;
} PxCandidateControls;

typedef struct {
    const char *state;
    const char *reason;
    const char *effect_certainty;
    bool retry_authorized;
} PxExecutionOutcome;

typedef struct {
    const char *run_id;
    const char *root_run_id;
    const char *parent_run_id;
    const char *session_id;
} PxExecutionCorrelation;

const PxExecutionCorrelation *px_execution_correlation(void);

void px_candidate_controls_init(PxCandidateControls *controls);
void px_candidate_failure_init(PxCandidateFailure *failure);
bool px_candidate_boundary(const char *boundary, PxCandidateFailure *out);
bool px_candidate_classify(const char *code, const char *boundary,
    PxCandidateFailure *out);
PxValue *px_candidate_failure_project(PxArena *arena,
    const PxCandidateFailure *failure);
const char *px_candidate_agent_run(PxArena *arena,
    const PxAgentOptions *options, const PxCandidateControls *controls,
    PxValue *session_messages, const char *prompt, PxAgentResult *result,
    PxCandidateFailure *failure);

typedef struct {
    bool active;
    bool owned;
    long long deadline_ns;
} PxExecutionDeadlineScope;

typedef struct {
    PxOutcomeRecord *records;
    size_t count;
    size_t capacity;
    PxOutcomeLedger ledger;
} PxMemoryOutcomeLedger;

bool px_execution_deadline_enter(PxExecutionDeadlineScope *scope,
    long long timeout_ms);
void px_execution_deadline_leave(const PxExecutionDeadlineScope *scope);
bool px_execution_deadline_active(void);
bool px_execution_deadline_expired(void);
bool px_execution_deadline_owned(void);
bool px_execution_deadline_current_ms(long long *deadline_ms);
bool px_execution_deadline_remaining_ms(long long *remaining_ms);
const char *px_outcome_record_validate(const PxOutcomeRecord *record);
void px_execution_attach_secondary(PxArena *arena, PxAgentResult *result,
    const char *error);
void px_memory_outcome_ledger_init(PxMemoryOutcomeLedger *ledger);
void px_memory_outcome_ledger_free(PxMemoryOutcomeLedger *ledger);
const PxOutcomeLedger *px_memory_outcome_ledger_interface(
    PxMemoryOutcomeLedger *ledger);
bool px_memory_outcome_ledger_validate(const PxOutcomeRecord *record);
bool px_memory_outcome_ledger_record(void *ctx, const PxOutcomeRecord *record,
    const char **error);
bool px_memory_outcome_ledger_load(const PxMemoryOutcomeLedger *ledger,
    const char *run_id, PxOutcomeRecord *out);
size_t px_memory_outcome_ledger_count(const PxMemoryOutcomeLedger *ledger);
size_t px_memory_outcome_ledger_all(const PxMemoryOutcomeLedger *ledger,
    const PxOutcomeRecord **out);
bool px_memory_outcome_ledger_get(const PxMemoryOutcomeLedger *ledger,
    size_t index, PxOutcomeRecord *out);

void px_execution_outcome_init(PxExecutionOutcome *outcome);
bool px_execution_outcome(PxExecutionOutcome *outcome, const char *state,
    const char *reason, const char *effect_certainty, bool effect_verified,
    bool retry_safe);
bool px_metric_label_allowed(const char *label);
PxValue *px_metric_labels(PxArena *arena, const char *code,
    const char *category, const char *operation, const PxValue *extra,
    bool *ok);

#endif
