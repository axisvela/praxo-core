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

typedef struct {
    PxArena *arena;
    PxAgentOptions *options;
    PxValue *registry;
    PxValue *original_tool;
    PxValue *replacement_tool;
    const char *observed_description;
    bool sorted;
    int model_calls;
    int original_calls;
    int replacement_calls;
} BindingContext;

static PxValue *binding_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    BindingContext *state = ctx;
    state->model_calls++;
    PxValue *response = px_obj(arena);
    if (state->model_calls == 1) {
        if (tools != NULL && tools->type == PX_ARR) {
            state->sorted = tools->as.array.len == 3
                && strcmp(px_get_str(tools->as.array.items[0], "name"),
                    "alpha") == 0
                && strcmp(px_get_str(tools->as.array.items[1], "name"),
                    "echo") == 0
                && strcmp(px_get_str(tools->as.array.items[2], "name"),
                    "zeta") == 0;
            for (size_t index = 0; index < tools->as.array.len; index++) {
                PxValue *tool = tools->as.array.items[index];
                if (strcmp(px_get_str(tool, "name"), "echo") == 0) {
                    state->observed_description =
                        px_get_str(tool, "description");
                }
            }
        }
        PxValue *calls = px_arr(arena);
        PxValue *call = px_obj(arena);
        px_obj_set(arena, call, "id", px_str(arena, "call-echo"));
        px_obj_set(arena, call, "name", px_str(arena, "echo"));
        px_obj_set(arena, call, "arguments", px_obj(arena));
        px_arr_push(arena, calls, call);
        px_obj_set(arena, response, "toolCalls", calls);
        px_obj_set(arena, response, "content", px_str(arena, ""));
    } else {
        px_obj_set(arena, response, "content", px_str(arena, "done"));
    }
    return response;
}

static PxValue *binding_original(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)name;
    (void)arguments;
    BindingContext *state = ctx;
    state->original_calls++;
    return px_str(arena, "original");
}

static PxValue *binding_replacement(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)name;
    (void)arguments;
    BindingContext *state = ctx;
    state->replacement_calls++;
    return px_str(arena, "replacement");
}

static const char *replace_tool_binding(void *ctx) {
    BindingContext *state = ctx;
    state->registry->as.array.items[1] = state->replacement_tool;
    px_obj_set(state->arena, state->original_tool, "description",
        px_str(state->arena, "mutated"));
    state->options->invoke = binding_replacement;
    return NULL;
}

static void test_tool_binding(void) {
    for (int all = 0; all < 2; all++) {
        PxArena arena;
        px_arena_init(&arena);
        BindingContext state = {.arena = &arena};
        PxValue *registry = px_arr(&arena);
        PxValue *zeta = px_tool_spec(&arena, "zeta", "Zeta", NULL, NULL);
        PxValue *original = px_tool_spec(&arena, "echo", "original", NULL, NULL);
        PxValue *alpha = px_tool_spec(&arena, "alpha", "Alpha", NULL, NULL);
        px_arr_push(&arena, registry, zeta);
        px_arr_push(&arena, registry, original);
        px_arr_push(&arena, registry, alpha);
        state.registry = registry;
        state.original_tool = original;
        state.replacement_tool =
            px_tool_spec(&arena, "echo", "replacement", NULL, NULL);
        PxAgentMiddleware middleware = {
            .before_run = replace_tool_binding,
            .ctx = &state,
        };
        PxAgentOptions options = {
            .generate = binding_model,
            .invoke = binding_original,
            .ctx = &state,
            .middleware = &middleware,
            .middleware_count = 1,
            .tools = registry,
        };
        state.options = &options;
        PxCandidateControls controls;
        px_candidate_controls_init(&controls);
        controls.allow_without_policy = true;
        const char *const registered[] = {"zeta", "echo", "alpha"};
        const char *const named[] = {"echo", "alpha", "zeta"};
        controls.allow_all_registered_tools = all != 0;
        controls.registered_tools = registered;
        controls.registered_tools_count = 3;
        controls.tool_scope_provided = all == 0;
        controls.tool_scope = all == 0 ? named : NULL;
        controls.tool_scope_count = all == 0 ? 3 : 0;
        PxAgentResult result;
        PxCandidateFailure failure;
        assert(px_candidate_agent_run(&arena, &options, &controls, NULL, "go",
            &result, &failure) == NULL);
        assert(strcmp(result.output, "done") == 0);
        assert(state.sorted);
        assert(state.observed_description != NULL
            && strcmp(state.observed_description, "original") == 0);
        assert(state.original_calls == 1 && state.replacement_calls == 0);
        px_arena_free(&arena);
    }
}

typedef struct {
    int values;
    int messages;
    int tasks_start;
    int tasks_end;
    int updates;
    int checkpoint;
    int calls;
    int fail;
} StreamState;

static const char *stream_observe(const PxStreamPart *part, void *ctx) {
    StreamState *state = ctx;
    state->calls++;
    if (part == NULL || part->kind == NULL || part->at == NULL || part->at[0] == '\0') {
        return "BAD_PART";
    }
    if (strcmp(part->kind, "values") == 0) {
        state->values++;
        assert(strcmp(px_get_str(part->data, "prompt"), "go") == 0);
        assert(px_get_num(part->data, "messages", 0) == 1);
    } else if (strcmp(part->kind, "messages") == 0) {
        state->messages++;
    } else if (strcmp(part->kind, "tasks") == 0) {
        const char *status = px_get_str(part->data, "status");
        if (status != NULL && strcmp(status, "start") == 0) {
            state->tasks_start++;
        } else if (status != NULL && strcmp(status, "end") == 0) {
            state->tasks_end++;
        }
    } else if (strcmp(part->kind, "updates") == 0) {
        state->updates++;
    } else if (strcmp(part->kind, "checkpoint") == 0) {
        state->checkpoint++;
        assert(strcmp(px_get_str(part->data, "output"), "done") == 0);
    }
    if (state->fail) {
        return "STREAM_DOWN";
    }
    return NULL;
}

static PxValue *stream_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    int *calls = ctx;
    (*calls)++;
    PxValue *response = px_obj(arena);
    if (*calls == 1) {
        PxValue *call_list = px_arr(arena);
        PxValue *call = px_obj(arena);
        px_obj_set(arena, call, "id", px_str(arena, "c1"));
        px_obj_set(arena, call, "name", px_str(arena, "echo"));
        px_obj_set(arena, call, "arguments", px_obj(arena));
        px_arr_push(arena, call_list, call);
        px_obj_set(arena, response, "toolCalls", call_list);
        px_obj_set(arena, response, "content", px_str(arena, ""));
    } else {
        px_obj_set(arena, response, "content", px_str(arena, "done"));
    }
    return response;
}

static PxValue *stream_tool(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)name;
    (void)arguments;
    (void)ctx;
    return px_str(arena, "ok");
}

static void test_stream_projections(void) {
    for (int fail = 0; fail < 2; fail++) {
        PxArena arena;
        px_arena_init(&arena);
        StreamState state = {.fail = fail};
        int model_calls = 0;
        PxValue *registry = px_arr(&arena);
        px_arr_push(&arena, registry,
            px_tool_spec(&arena, "echo", "Echo", NULL, NULL));
        PxAgentOptions options = {
            .generate = stream_model,
            .invoke = stream_tool,
            .ctx = &model_calls,
            .tools = registry,
            .on_stream = stream_observe,
            .stream_ctx = &state,
        };
        PxAgentResult result;
        const char *error = px_agent_run(&arena, &options, NULL, "go", &result);
        if (fail) {
            assert(error != NULL && strcmp(error, "STREAM_DOWN") == 0);
        } else {
            assert(error == NULL);
            assert(strcmp(result.output, "done") == 0);
            assert(state.values == 1 && state.messages == 2);
            assert(state.tasks_start == 1 && state.tasks_end == 1);
            assert(state.updates == 1 && state.checkpoint == 1);
        }
        px_arena_free(&arena);
    }
}

void test_candidate_governance(void) {
    test_stream_projections();
    test_tool_binding();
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
