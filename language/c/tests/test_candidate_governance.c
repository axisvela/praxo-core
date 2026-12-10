#include "praxo_candidate.h"

#include <assert.h>
#include <string.h>

typedef struct {
    PxCandidateControls *controls;
    int model_calls;
    int reports;
    int replacements;
    int legacy_reports;
    bool fail_model;
} GovernanceContext;

static void replacement_report(const char *kind, PxValue *failure, void *ctx) {
    (void)kind;
    (void)failure;
    GovernanceContext *state = ctx;
    state->replacements++;
}

static void original_report(const char *kind, PxValue *failure, void *ctx) {
    GovernanceContext *state = ctx;
    assert(strcmp(kind, state->fail_model ? "run.failed" : "delivery.failed") == 0);
    assert(strcmp(px_get_str(failure, "code"),
        state->fail_model ? "MODEL_RESPONSE" : "SINK_DELIVERY_FAILED") == 0);
    state->reports++;
}

static PxValue *governance_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    GovernanceContext *state = ctx;
    state->model_calls++;
    state->controls->on_run_failed = replacement_report;
    state->controls->event_ctx = state + 1;
    state->controls->on_delivery_failure = replacement_report;
    state->controls->delivery_ctx = state + 1;
    if (state->fail_model) {
        return NULL;
    }
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static const char *governance_deliver(const char *kind, void *ctx) {
    GovernanceContext *state = ctx;
    if (strcmp(kind, "run.failed") == 0) {
        state->legacy_reports++;
    }
    return strcmp(kind, "run.completed") == 0 ? "DELIVERY_BROKEN" : NULL;
}

void test_candidate_governance(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxAgentResult result;
    PxCandidateFailure failure;
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    const char *const registered[] = {"echo"};
    controls.registered_tools = registered;
    controls.registered_tools_count = 1;
    GovernanceContext states[2] = {{.controls = &controls}, {0}};
    PxAgentOptions options = {
        .generate = governance_model,
        .ctx = &states[0],
        .require_tool_scope = true,
    };

    for (int all = 0; all < 2; all++) {
        controls.allow_all_registered_tools = all != 0;
        assert(strcmp(px_candidate_agent_run(&arena, &options, &controls,
            NULL, "go", &result, &failure), "AGENT_TOOL_SCOPE_REQUIRED") == 0);
        assert(strcmp(failure.category, "configuration") == 0);
        assert(strcmp(failure.operation, "run.validate") == 0);
    }
    assert(states[0].model_calls == 0);

    controls.allow_all_registered_tools = false;
    controls.tool_scope_provided = true;
    assert(px_candidate_agent_run(&arena, &options, &controls, NULL, "go",
        &result, &failure) == NULL);
    assert(strcmp(result.output, "done") == 0);

    controls.tool_scope_count = 1;
    assert(strcmp(px_candidate_agent_run(&arena, &options, &controls, NULL,
        "go", &result, &failure), "AGENT_INVALID_OPTIONS") == 0);
    controls.tool_scope_provided = false;
    controls.tool_scope_count = 0;
    controls.allow_all_registered_tools = true;
    controls.registered_tools = NULL;
    options.require_tool_scope = false;
    assert(strcmp(px_candidate_agent_run(&arena, &options, &controls, NULL,
        "go", &result, &failure), "AGENT_INVALID_OPTIONS") == 0);
    assert(states[0].model_calls == 1);

    for (int fail_model = 0; fail_model < 2; fail_model++) {
        px_candidate_controls_init(&controls);
        controls.allow_without_policy = true;
        controls.tool_scope_provided = true;
        controls.on_run_failed = original_report;
        controls.event_ctx = &states[0];
        controls.on_delivery_failure = original_report;
        controls.delivery_ctx = &states[0];
        states[0].fail_model = fail_model != 0;
        states[0].reports = 0;
        options.deliver_event = governance_deliver;
        assert(strcmp(px_candidate_agent_run(&arena, &options, &controls,
            NULL, "go", &result, &failure),
            fail_model ? "MODEL_RESPONSE" : "SINK_DELIVERY_FAILED") == 0);
        assert(states[0].reports == 1);
        assert(states[0].replacements == 0 && states[1].replacements == 0);
        assert(states[0].legacy_reports == 0);
    }
    px_arena_free(&arena);
}
