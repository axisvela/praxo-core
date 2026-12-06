#ifndef PRAXO_CANDIDATE_H
#define PRAXO_CANDIDATE_H

#include <stdbool.h>
#include <stddef.h>

#include "praxo_core.h"

#define PRAXO_CANDIDATE_SPEC_VERSION "0.3.0"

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
} PxCandidateControls;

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

#endif
