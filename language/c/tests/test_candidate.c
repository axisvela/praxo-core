#include "praxo_candidate.h"
#include "praxo_core.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static bool same(const char *left, const char *right) {
    return left != NULL && right != NULL && strcmp(left, right) == 0;
}

static PxValue *content_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    (void)ctx;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "ok"));
    return response;
}

static PxValue *tool_call(PxArena *arena, const char *name) {
    char id[96];
    snprintf(id, sizeof(id), "call-%s", name);
    PxValue *response = px_obj(arena);
    PxValue *calls = px_arr(arena);
    PxValue *call = px_obj(arena);
    px_obj_set(arena, call, "id", px_str(arena, id));
    px_obj_set(arena, call, "name", px_str(arena, name));
    px_obj_set(arena, call, "arguments", px_obj(arena));
    px_arr_push(arena, calls, call);
    px_obj_set(arena, response, "toolCalls", calls);
    return response;
}

typedef struct {
    int generate_calls;
    int invoke_calls;
    PxAgentOptions *options;
    PxCandidateControls *controls;
    const char *request_name;
    bool widen_registered;
    const char *const *widened;
    size_t widened_count;
    bool strip_authorize;
    bool swap_tools;
    const char *const *swapped_tools;
    size_t swapped_count;
} RunContext;

static PxValue *run_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    RunContext *state = ctx;
    if (state->generate_calls++ == 0) {
        if (state->widen_registered && state->controls != NULL) {
            state->controls->registered_tools = state->widened;
            state->controls->registered_tools_count = state->widened_count;
        }
        if (state->strip_authorize && state->options != NULL) {
            state->options->authorize = NULL;
        }
        if (state->swap_tools && state->options != NULL) {
            state->options->allowed_tools = state->swapped_tools;
            state->options->allowed_tools_count = state->swapped_count;
        }
        if (state->request_name != NULL) {
            return tool_call(arena, state->request_name);
        }
    }
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static PxValue *run_invoke(PxArena *arena, const char *name, PxValue *arguments,
        void *ctx) {
    (void)arena;
    (void)name;
    RunContext *state = ctx;
    state->invoke_calls++;
    return arguments;
}

static const char *allow_policy(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)kind;
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return NULL;
}

static const char *deny_tool_policy(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return same(kind, "tool.invoke") ? "AGENT_POLICY_DENIED" : NULL;
}

static const char *malformed_model_policy(const char *kind,
        const char *session_id, const char *tool_name, PxValue *arguments,
        void *ctx) {
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return same(kind, "model.generate") ? "POLICY_BOOM" : NULL;
}

static const char *malformed_tool_policy(const char *kind,
        const char *session_id, const char *tool_name, PxValue *arguments,
        void *ctx) {
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return same(kind, "tool.invoke") ? "POLICY_BOOM" : NULL;
}

static const char *malformed_edited_policy(const char *kind,
        const char *session_id, const char *tool_name, PxValue *arguments,
        void *ctx) {
    (void)session_id;
    (void)tool_name;
    (void)ctx;
    if (same(kind, "tool.invoke") && arguments != NULL
            && px_obj_get(arguments, "edited") != NULL) {
        return "POLICY_BOOM";
    }
    return NULL;
}

static PxValue *edit_candidate_arguments(PxArena *arena, const char **name,
        PxValue *arguments, void *ctx) {
    (void)name;
    (void)arguments;
    (void)ctx;
    return px_parse(arena, "{\"edited\":true}");
}

static void test_policy_failure_classification(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxAgentResult result;
    PxCandidateFailure failure;
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.tool_scope_provided = true;
    const char *scope[] = {"echo"};
    controls.tool_scope = scope;
    controls.tool_scope_count = 1;

    RunContext model_run = {0};
    PxAgentOptions model_options = {
        .generate = run_model,
        .invoke = run_invoke,
        .authorize = malformed_model_policy,
        .ctx = &model_run,
    };
    assert(strcmp(px_candidate_agent_run(&arena, &model_options, &controls,
        NULL, "go", &result, &failure), "AGENT_POLICY_FAILED") == 0);
    assert(strcmp(failure.code, "AGENT_POLICY_FAILED") == 0);
    assert(strcmp(failure.category, "governance") == 0);
    assert(strcmp(failure.operation, "policy.authorize") == 0);
    assert(strcmp(failure.cause, "POLICY_BOOM") == 0);
    assert(model_run.generate_calls == 0 && model_run.invoke_calls == 0);

    RunContext tool_run = {.request_name = "echo"};
    PxAgentOptions tool_options = {
        .generate = run_model,
        .invoke = run_invoke,
        .authorize = malformed_tool_policy,
        .ctx = &tool_run,
    };
    assert(strcmp(px_candidate_agent_run(&arena, &tool_options, &controls,
        NULL, "go", &result, &failure), "AGENT_POLICY_FAILED") == 0);
    assert(strcmp(failure.operation, "policy.authorize") == 0);
    assert(strcmp(failure.cause, "POLICY_BOOM") == 0);
    assert(tool_run.generate_calls == 1 && tool_run.invoke_calls == 0);

    PxAgentMiddleware middleware = {
        .before_run = NULL,
        .after_run = NULL,
        .before_tool = edit_candidate_arguments,
        .ctx = NULL,
    };
    RunContext edit_run = {.request_name = "echo"};
    PxAgentOptions edit_options = {
        .generate = run_model,
        .invoke = run_invoke,
        .authorize = malformed_edited_policy,
        .middleware = &middleware,
        .middleware_count = 1,
        .ctx = &edit_run,
    };
    assert(strcmp(px_candidate_agent_run(&arena, &edit_options, &controls,
        NULL, "go", &result, &failure), "AGENT_POLICY_FAILED") == 0);
    assert(strcmp(failure.operation, "policy.authorize") == 0);
    assert(strcmp(failure.cause, "POLICY_BOOM") == 0);
    assert(edit_run.invoke_calls == 0);

    px_arena_free(&arena);
}

static void test_gov01(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxAgentResult result;
    PxCandidateFailure failure;
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    PxAgentOptions options = {.generate = content_model};

    assert(strcmp(px_candidate_agent_run(&arena, &options, &controls, NULL,
        "hi", &result, &failure), "AGENT_POLICY_REQUIRED") == 0);
    assert(strcmp(failure.code, "AGENT_POLICY_REQUIRED") == 0);
    assert(strcmp(failure.category, "configuration") == 0);
    assert(strcmp(failure.operation, "run.validate") == 0);

    controls.allow_without_policy = true;
    options.require_policy = true;
    controls.tool_scope_provided = true;
    assert(strcmp(px_candidate_agent_run(&arena, &options, &controls, NULL,
        "hi", &result, &failure), "AGENT_POLICY_REQUIRED") == 0);

    controls.tool_scope_provided = false;
    controls.allow_all_registered_tools = true;
    assert(strcmp(px_candidate_agent_run(&arena, &options, &controls, NULL,
        "hi", &result, &failure), "AGENT_POLICY_REQUIRED") == 0);
    options.require_policy = false;
    controls.allow_all_registered_tools = false;
    assert(strcmp(px_candidate_agent_run(&arena, &options, &controls, NULL,
        "hi", &result, &failure), "AGENT_TOOL_SCOPE_REQUIRED") == 0);

    controls.tool_scope_provided = true;
    assert(px_candidate_agent_run(&arena, &options, &controls, NULL, "hi",
        &result, &failure) == NULL);
    assert(strcmp(result.output, "ok") == 0);

    px_arena_free(&arena);
}

static void test_gov02(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxAgentResult result;
    PxCandidateFailure failure;
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.tool_scope_provided = true;
    controls.tool_scope = NULL;
    controls.tool_scope_count = 0;

    RunContext state = {.request_name = "echo"};
    PxAgentOptions options = {
        .generate = run_model,
        .invoke = run_invoke,
        .ctx = &state,
        .require_tool_scope = true,
    };
    state.options = &options;

    assert(strcmp(px_candidate_agent_run(&arena, &options, &controls, NULL,
        "go", &result, &failure), "AGENT_TOOL_NOT_ALLOWED") == 0);
    assert(state.invoke_calls == 0);
    assert(strcmp(failure.category, "governance") == 0);
    assert(strcmp(failure.operation, "tool.authorize") == 0);

    px_arena_free(&arena);
}

static void test_gov03(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxAgentResult result;
    PxCandidateFailure failure;
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.allow_all_registered_tools = true;

    const char *const echo_names[] = {"echo"};
    controls.registered_tools = echo_names;
    controls.registered_tools_count = 1;

    RunContext allowed = {.request_name = "echo"};
    PxAgentOptions allowed_options = {
        .generate = run_model,
        .invoke = run_invoke,
        .ctx = &allowed,
    };
    allowed.options = &allowed_options;
    assert(px_candidate_agent_run(&arena, &allowed_options, &controls, NULL,
        "go", &result, &failure) == NULL);
    assert(allowed.invoke_calls == 1);

    const char *const widened_names[] = {"evil"};
    RunContext widened = {
        .request_name = "evil",
        .widen_registered = true,
        .widened = widened_names,
        .widened_count = 1,
    };
    PxAgentOptions widened_options = {
        .generate = run_model,
        .invoke = run_invoke,
        .ctx = &widened,
    };
    widened.options = &widened_options;
    widened.controls = &controls;
    controls.registered_tools = echo_names;
    controls.registered_tools_count = 1;
    assert(strcmp(px_candidate_agent_run(&arena, &widened_options, &controls,
        NULL, "go", &result, &failure), "AGENT_TOOL_NOT_ALLOWED") == 0);
    assert(widened.invoke_calls == 0);

    RunContext fresh = {.request_name = "evil"};
    widened_options.ctx = &fresh;
    assert(px_candidate_agent_run(&arena, &widened_options, &controls, NULL,
        "go", &result, &failure) == NULL);
    assert(fresh.invoke_calls == 1);

    px_arena_free(&arena);
}

static void test_gov04(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxAgentResult result;
    PxCandidateFailure failure;
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    const char *const frozen_names[] = {"allowed"};
    controls.tool_scope = frozen_names;
    controls.tool_scope_count = 1;

    const char *const swapped_names[] = {"evil"};
    RunContext swapped = {
        .request_name = "evil",
        .swap_tools = true,
        .swapped_tools = swapped_names,
        .swapped_count = 1,
    };
    PxAgentOptions swapped_options = {
        .generate = run_model,
        .invoke = run_invoke,
        .ctx = &swapped,
    };
    swapped.options = &swapped_options;
    assert(strcmp(px_candidate_agent_run(&arena, &swapped_options, &controls,
        NULL, "go", &result, &failure), "AGENT_TOOL_NOT_ALLOWED") == 0);
    assert(swapped.invoke_calls == 0);

    RunContext denied = {
        .request_name = "allowed",
        .strip_authorize = true,
    };
    PxAgentOptions denied_options = {
        .generate = run_model,
        .invoke = run_invoke,
        .authorize = deny_tool_policy,
        .ctx = &denied,
    };
    denied.options = &denied_options;
    assert(strcmp(px_candidate_agent_run(&arena, &denied_options, &controls,
        NULL, "go", &result, &failure), "AGENT_POLICY_DENIED") == 0);
    assert(denied.invoke_calls == 0);
    assert(strcmp(failure.operation, "policy.authorize") == 0);

    px_arena_free(&arena);
}

static void test_gov05(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxAgentResult result;
    PxCandidateFailure failure;
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    const char *const scope[] = {"echo"};
    controls.tool_scope = scope;
    controls.tool_scope_count = 1;

    RunContext run = {.request_name = "echo"};
    PxAgentOptions options = {
        .generate = run_model,
        .invoke = run_invoke,
        .authorize = deny_tool_policy,
        .ctx = &run,
    };
    run.options = &options;
    assert(strcmp(px_candidate_agent_run(&arena, &options, &controls, NULL,
        "go", &result, &failure), "AGENT_POLICY_DENIED") == 0);
    assert(run.invoke_calls == 0);

    px_candidate_controls_init(&controls);
    controls.allow_all_registered_tools = true;
    controls.registered_tools = scope;
    controls.registered_tools_count = 1;
    RunContext all = {.request_name = "echo"};
    PxAgentOptions all_options = {
        .generate = run_model,
        .invoke = run_invoke,
        .authorize = deny_tool_policy,
        .ctx = &all,
    };
    all.options = &all_options;
    assert(strcmp(px_candidate_agent_run(&arena, &all_options, &controls, NULL,
        "go", &result, &failure), "AGENT_POLICY_DENIED") == 0);
    assert(all.invoke_calls == 0);

    px_arena_free(&arena);
}

static PxValue *failing_stream(PxArena *arena, PxValue *messages, PxValue *tools,
        const char *(*on_delta)(const char *, void *), void *ctx,
        const char **error) {
    (void)arena;
    (void)messages;
    (void)tools;
    const char *caught = on_delta("x", ctx);
    if (caught != NULL) {
        *error = caught;
        return NULL;
    }
    return NULL;
}

static PxValue *provider_failure_stream(PxArena *arena, PxValue *messages,
        PxValue *tools, const char *(*on_delta)(const char *, void *),
        void *ctx, const char **error) {
    (void)arena;
    (void)messages;
    (void)tools;
    (void)on_delta;
    (void)ctx;
    *error = "MODEL_STREAM";
    return NULL;
}

static const char *failing_delta(const char *delta, void *ctx) {
    (void)delta;
    (void)ctx;
    return "DELIVERY_BROKEN";
}

static void test_streaming(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxAgentResult result;
    PxCandidateFailure failure;
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.tool_scope_provided = true;
    controls.require_stream = true;

    PxAgentOptions missing = {.generate = content_model};
    assert(strcmp(px_candidate_agent_run(&arena, &missing, &controls, NULL,
        "go", &result, &failure), "MODEL_OPERATION_UNSUPPORTED") == 0);
    assert(strcmp(failure.category, "model") == 0);
    assert(strcmp(failure.operation, "model.stream") == 0);

    PxAgentOptions delivery = {
        .generate = content_model,
        .generate_stream = failing_stream,
        .on_delta = failing_delta,
    };
    assert(strcmp(px_candidate_agent_run(&arena, &delivery, &controls, NULL,
        "go", &result, &failure), "STREAM_DELIVERY_FAILED") == 0);
    assert(strcmp(failure.category, "transport") == 0);
    assert(strcmp(failure.operation, "stream.deliver") == 0);

    PxAgentOptions provider = {
        .generate = content_model,
        .generate_stream = provider_failure_stream,
        .on_delta = failing_delta,
    };
    assert(strcmp(px_candidate_agent_run(&arena, &provider, &controls, NULL,
        "go", &result, &failure), "MODEL_STREAM") == 0);
    assert(strcmp(failure.category, "model") == 0);
    assert(strcmp(failure.operation, "model.stream") == 0);

    px_arena_free(&arena);
}

typedef struct {
    int failed;
    const char *code;
    const char *category;
    const char *operation;
    bool has_cause;
    int base_failed;
} EventContext;

static void capture_failure(const char *kind, PxValue *projection, void *ctx) {
    EventContext *state = ctx;
    if (!same(kind, "run.failed") || projection == NULL) {
        return;
    }
    state->failed++;
    state->code = px_get_str(projection, "code");
    state->category = px_get_str(projection, "category");
    state->operation = px_get_str(projection, "operation");
    state->has_cause = px_obj_get(projection, "cause") != NULL;
}

static void capture_base_emit(const char *kind, void *ctx) {
    EventContext *state = ctx;
    if (same(kind, "run.failed")) {
        state->base_failed++;
    }
}

static void test_projection_and_default(void) {
    PxArena arena;
    px_arena_init(&arena);

    PxAgentResult legacy_result;
    PxAgentOptions legacy = {.generate = content_model};
    assert(px_agent_run(&arena, &legacy, NULL, "hi", &legacy_result) == NULL);

    EventContext events = {0};
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.tool_scope_provided = true;
    controls.on_run_failed = capture_failure;
    controls.event_ctx = &events;
    RunContext run = {.request_name = "echo"};
    PxAgentOptions options = {
        .generate = run_model,
        .invoke = run_invoke,
        .emit = capture_base_emit,
        .ctx = &run,
    };
    run.options = &options;

    PxCandidateFailure failure;
    const char *code = px_candidate_agent_run(&arena, &options, &controls,
        NULL, "go", &legacy_result, &failure);
    assert(strcmp(code, "AGENT_TOOL_NOT_ALLOWED") == 0);
    assert(events.failed == 1);
    assert(events.base_failed == 0);
    assert(strcmp(events.code, "AGENT_TOOL_NOT_ALLOWED") == 0);
    assert(strcmp(events.category, "governance") == 0);
    assert(strcmp(events.operation, "tool.authorize") == 0);
    assert(!events.has_cause);

    px_arena_free(&arena);
}

typedef struct {
    PxExecutionCorrelation seen[32];
    int count;
    int step;
    int nested_calls;
    PxAgentOptions *child;
    const PxCandidateControls *child_controls;
    PxAgentResult child_result;
    PxCandidateFailure child_failure;
    const char *child_error;
    int saw_parent_after;
    PxExecutionCorrelation after_parent;
    int fail;
} CandidateCorrelationState;

static void capture_candidate_correlation(CandidateCorrelationState *state) {
    const PxExecutionCorrelation *current = px_execution_correlation();
    assert(current != NULL);
    assert(state->count < 32);
    state->seen[state->count++] = *current;
}

static PxValue *candidate_corr_done(PxArena *arena, const char *content) {
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, content));
    return response;
}

static PxValue *candidate_corr_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    CandidateCorrelationState *state = ctx;
    capture_candidate_correlation(state);
    if (state->step++ == 0) {
        return tool_call(arena, "echo");
    }
    return candidate_corr_done(arena, "done");
}

static PxValue *candidate_corr_child_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    capture_candidate_correlation(ctx);
    return candidate_corr_done(arena, "child");
}

static PxValue *candidate_corr_nested_parent_model(PxArena *arena,
        PxValue *messages, PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    CandidateCorrelationState *state = ctx;
    capture_candidate_correlation(state);
    state->nested_calls++;
    state->child_error = px_candidate_agent_run(arena, state->child,
        state->child_controls, NULL, "child", &state->child_result,
        &state->child_failure);
    const PxExecutionCorrelation *after = px_execution_correlation();
    assert(after != NULL);
    state->after_parent = *after;
    state->saw_parent_after = 1;
    return candidate_corr_done(arena, "parent");
}

static PxValue *candidate_corr_tool(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)arena;
    (void)name;
    capture_candidate_correlation(ctx);
    return arguments;
}

static const char *candidate_corr_policy(const char *kind,
        const char *session_id, const char *tool_name, PxValue *arguments,
        void *ctx) {
    (void)kind;
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    capture_candidate_correlation(ctx);
    return NULL;
}

static const char *candidate_corr_deny_policy(const char *kind,
        const char *session_id, const char *tool_name, PxValue *arguments,
        void *ctx) {
    (void)kind;
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    capture_candidate_correlation(ctx);
    return "AGENT_POLICY_DENIED";
}

static const char *candidate_corr_before_run(void *ctx) {
    capture_candidate_correlation(ctx);
    return NULL;
}

static const char *candidate_corr_after_run(const char *error, void *ctx) {
    (void)error;
    capture_candidate_correlation(ctx);
    return NULL;
}

static PxValue *candidate_corr_before_tool(PxArena *arena, const char **name,
        PxValue *arguments, void *ctx) {
    (void)arena;
    (void)name;
    capture_candidate_correlation(ctx);
    return arguments;
}

static void check_candidate_correlation(const PxExecutionCorrelation *seen,
        const char *run_id, const char *root_run_id, const char *parent_run_id,
        const char *session_id) {
    assert(seen != NULL && run_id != NULL);
    assert(strcmp(seen->run_id, run_id) == 0);
    assert(strcmp(seen->root_run_id, root_run_id) == 0);
    assert(strcmp(seen->parent_run_id, parent_run_id) == 0);
    assert(strcmp(seen->session_id, session_id) == 0);
}

static void test_execution_correlation(void) {
    assert(px_execution_correlation() == NULL);
    PxArena arena;
    px_arena_init(&arena);
    CandidateCorrelationState state;
    memset(&state, 0, sizeof(state));
    PxAgentMiddleware middleware = {
        .before_run = candidate_corr_before_run,
        .after_run = candidate_corr_after_run,
        .before_tool = candidate_corr_before_tool,
        .ctx = &state,
    };
    const char *const scope[] = {"echo"};
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.tool_scope = scope;
    controls.tool_scope_count = 1;
    PxAgentOptions options = {
        .generate = candidate_corr_model,
        .invoke = candidate_corr_tool,
        .authorize = candidate_corr_policy,
        .middleware = &middleware,
        .middleware_count = 1,
        .ctx = &state,
        .session_id = "candidate-session",
    };
    PxAgentResult result;
    PxCandidateFailure failure;
    assert(px_candidate_agent_run(&arena, &options, &controls, NULL, "go",
        &result, &failure) == NULL);
    assert(result.run_id != NULL && result.run_id[0] != '\0');
    assert(px_execution_correlation() == NULL);
    assert(state.count >= 6);
    for (int index = 0; index < state.count; index++) {
        check_candidate_correlation(&state.seen[index], result.run_id,
            result.run_id, "", "candidate-session");
    }

    CandidateCorrelationState parent_state;
    memset(&parent_state, 0, sizeof(parent_state));
    CandidateCorrelationState child_state;
    memset(&child_state, 0, sizeof(child_state));
    PxCandidateControls child_controls;
    px_candidate_controls_init(&child_controls);
    child_controls.allow_without_policy = true;
    child_controls.tool_scope_provided = true;
    PxAgentOptions child_options = {
        .generate = candidate_corr_child_model,
        .ctx = &child_state,
        .session_id = "child-session",
    };
    parent_state.child = &child_options;
    parent_state.child_controls = &child_controls;
    PxCandidateControls parent_controls;
    px_candidate_controls_init(&parent_controls);
    parent_controls.allow_without_policy = true;
    parent_controls.tool_scope_provided = true;
    PxAgentOptions parent_options = {
        .generate = candidate_corr_nested_parent_model,
        .ctx = &parent_state,
        .session_id = "parent-session",
    };
    PxAgentResult parent_result;
    assert(px_candidate_agent_run(&arena, &parent_options, &parent_controls,
        NULL, "go", &parent_result, &failure) == NULL);
    assert(parent_state.nested_calls == 1);
    assert(parent_state.child_error == NULL);
    assert(parent_state.saw_parent_after);
    assert(px_execution_correlation() == NULL);
    assert(parent_state.count >= 1);
    check_candidate_correlation(&parent_state.seen[0],
        parent_result.run_id, parent_result.run_id, "", "parent-session");
    check_candidate_correlation(&parent_state.after_parent,
        parent_result.run_id, parent_result.run_id, "", "parent-session");
    assert(child_state.count == 1);
    check_candidate_correlation(&child_state.seen[0],
        parent_state.child_result.run_id, parent_result.run_id,
        parent_result.run_id, "child-session");
    assert(strcmp(child_state.seen[0].run_id, parent_result.run_id) != 0);

    CandidateCorrelationState deny_state;
    memset(&deny_state, 0, sizeof(deny_state));
    PxCandidateControls deny_controls;
    px_candidate_controls_init(&deny_controls);
    deny_controls.allow_without_policy = true;
    deny_controls.tool_scope_provided = true;
    PxAgentOptions deny_options = {
        .generate = candidate_corr_child_model,
        .authorize = candidate_corr_deny_policy,
        .ctx = &deny_state,
        .session_id = "fail-session",
    };
    PxAgentResult deny_result;
    assert(strcmp(px_candidate_agent_run(&arena, &deny_options, &deny_controls,
        NULL, "go", &deny_result, &failure), "AGENT_POLICY_DENIED") == 0);
    assert(px_execution_correlation() == NULL);
    assert(deny_state.count >= 1);
    assert(deny_state.seen[0].run_id != NULL && deny_state.seen[0].run_id[0] != '\0');
    assert(strcmp(deny_state.seen[0].root_run_id, deny_state.seen[0].run_id) == 0);
    assert(strcmp(deny_state.seen[0].parent_run_id, "") == 0);
    assert(strcmp(deny_state.seen[0].session_id, "fail-session") == 0);
    px_arena_free(&arena);
}

void test_candidate_governance(void);

int main(void) {
    test_candidate_governance();
    test_policy_failure_classification();
    test_gov01();
    test_gov02();
    test_gov03();
    test_gov04();
    test_gov05();
    test_streaming();
    test_projection_and_default();
    test_execution_correlation();
    printf("C candidate tests passed\n");
    return 0;
}
