#include "praxo_execution.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static bool same(const char *left, const char *right) {
    return left != NULL && right != NULL && strcmp(left, right) == 0;
}

typedef struct {
    int calls;
    PxValue *proposal;
    char history_name[32];
    char history_text[32];
    char history_id[32];
    int tool_result_matched;
    int tool_messages;
} Exec01State;

static PxValue *exec01_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)tools;
    Exec01State *state = ctx;
    if (state->calls++ == 0) {
        PxValue *response = px_obj(arena);
        px_obj_set(arena, response, "content", px_str(arena, ""));
        PxValue *calls = px_arr(arena);
        PxValue *call = px_obj(arena);
        px_obj_set(arena, call, "id", px_str(arena, "id-1"));
        px_obj_set(arena, call, "name", px_str(arena, "echo"));
        PxValue *arguments = px_obj(arena);
        px_obj_set(arena, arguments, "text", px_str(arena, "original"));
        px_obj_set(arena, call, "arguments", arguments);
        px_arr_push(arena, calls, call);
        px_obj_set(arena, response, "toolCalls", calls);
        state->proposal = response;
        return response;
    }
    for (size_t index = 0; index < messages->as.array.len; index++) {
        PxValue *message = messages->as.array.items[index];
        const char *role = px_get_str(message, "role");
        if (same(role, "assistant")) {
            PxValue *calls = px_obj_get(message, "toolCalls");
            if (calls != NULL && calls->type == PX_ARR
                    && calls->as.array.len == 1) {
                PxValue *call = calls->as.array.items[0];
                const char *name = px_get_str(call, "name");
                const char *id = px_get_str(call, "id");
                PxValue *arguments = px_obj_get(call, "arguments");
                const char *text = arguments == NULL ? NULL
                    : px_get_str(arguments, "text");
                if (name != NULL) {
                    snprintf(state->history_name, sizeof(state->history_name),
                        "%s", name);
                }
                if (id != NULL) {
                    snprintf(state->history_id, sizeof(state->history_id),
                        "%s", id);
                }
                if (text != NULL) {
                    snprintf(state->history_text, sizeof(state->history_text),
                        "%s", text);
                }
            }
        } else if (same(role, "tool")) {
            const char *tool_id = px_get_str(message, "toolId");
            const char *content = px_get_str(message, "content");
            state->tool_messages++;
            if (same(tool_id, "id-1") && same(content, "\"edited-result\"")) {
                state->tool_result_matched = 1;
            }
        }
    }
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "final"));
    return response;
}

static PxValue *exec01_before_tool(PxArena *arena, const char **name,
        PxValue *arguments, void *ctx) {
    (void)ctx;
    if (!same(*name, "echo")) {
        return arguments;
    }
    *name = "edited";
    PxValue *next = px_obj(arena);
    px_obj_set(arena, next, "text", px_str(arena, "edited"));
    return next;
}

static PxValue *exec01_invoke(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)name;
    (void)arguments;
    (void)ctx;
    return px_str(arena, "edited-result");
}

static void test_exec01(void) {
    PxArena arena;
    px_arena_init(&arena);
    Exec01State state;
    memset(&state, 0, sizeof(state));
    PxAgentMiddleware middleware = {.before_tool = exec01_before_tool};
    PxAgentOptions options = {
        .generate = exec01_model,
        .invoke = exec01_invoke,
        .ctx = &state,
        .middleware = &middleware,
        .middleware_count = 1,
        .max_steps = 3,
    };
    PxAgentResult result;
    assert(px_agent_run(&arena, &options, NULL, "go", &result) == NULL);
    assert(strcmp(result.output, "final") == 0);
    assert(strcmp(state.history_name, "edited") == 0);
    assert(strcmp(state.history_text, "edited") == 0);
    assert(strcmp(state.history_id, "id-1") == 0);
    assert(state.tool_result_matched == 1);
    assert(state.tool_messages == 1);

    PxValue *calls = px_obj_get(state.proposal, "toolCalls");
    assert(calls != NULL && calls->type == PX_ARR && calls->as.array.len == 1);
    PxValue *call = calls->as.array.items[0];
    assert(strcmp(px_get_str(call, "name"), "echo") == 0);
    PxValue *arguments = px_obj_get(call, "arguments");
    assert(strcmp(px_get_str(arguments, "text"), "original") == 0);
    px_arena_free(&arena);
}

typedef struct {
    char order[16];
    size_t length;
} Exec02State;

static void append_order(Exec02State *state, char value) {
    if (state->length + 1 < sizeof(state->order)) {
        state->order[state->length++] = value;
        state->order[state->length] = '\0';
    }
}

static PxValue *exec02_generate(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    append_order(ctx, 'G');
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "ok"));
    return response;
}

static const char *exec02_delta(const char *delta, void *ctx) {
    (void)delta;
    (void)ctx;
    return NULL;
}

static PxValue *exec02_stream(PxArena *arena, PxValue *messages,
        PxValue *tools, const char *(*on_delta)(const char *, void *),
        void *ctx, const char **error) {
    (void)messages;
    (void)tools;
    (void)error;
    append_order(ctx, 'S');
    (void)on_delta("chunk", ctx);
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "ok"));
    return response;
}

static PxValue *exec02_middleware_one(PxArena *arena, PxValue *messages,
        PxValue *tools, const char *(*on_delta)(const char *, void *),
        const char **error, PxModelNext next, void *next_ctx, void *ctx) {
    append_order(ctx, '1');
    return next(arena, messages, tools, on_delta, error, next_ctx);
}

static PxValue *exec02_middleware_two(PxArena *arena, PxValue *messages,
        PxValue *tools, const char *(*on_delta)(const char *, void *),
        const char **error, PxModelNext next, void *next_ctx, void *ctx) {
    append_order(ctx, '2');
    return next(arena, messages, tools, on_delta, error, next_ctx);
}

static void test_exec02(void) {
    PxArena arena;
    px_arena_init(&arena);
    Exec02State plain;
    memset(&plain, 0, sizeof(plain));
    PxModelMiddlewareEntry middleware[] = {
        {exec02_middleware_one, &plain},
        {exec02_middleware_two, &plain},
    };
    PxAgentOptions options = {
        .generate = exec02_generate,
        .ctx = &plain,
        .model_middleware = middleware,
        .model_middleware_count = 2,
    };
    PxAgentResult result;
    assert(px_agent_run(&arena, &options, NULL, "go", &result) == NULL);
    assert(strcmp(plain.order, "12G") == 0);

    Exec02State streamed;
    memset(&streamed, 0, sizeof(streamed));
    middleware[0].ctx = &streamed;
    middleware[1].ctx = &streamed;
    options.generate_stream = exec02_stream;
    options.on_delta = exec02_delta;
    options.ctx = &streamed;
    assert(px_agent_run(&arena, &options, NULL, "go", &result) == NULL);
    assert(strcmp(streamed.order, "12S") == 0);
    assert(strncmp(plain.order, streamed.order, 2) == 0);
    px_arena_free(&arena);
}

typedef struct {
    int model_calls;
    int invoke_calls;
    char observed[4][16];
    int observed_count;
} Exec03State;

static PxValue *exec03_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    Exec03State *state = ctx;
    if (state->model_calls++ == 0) {
        PxValue *response = px_obj(arena);
        px_obj_set(arena, response, "content", px_str(arena, ""));
        PxValue *calls = px_arr(arena);
        PxValue *fail = px_obj(arena);
        px_obj_set(arena, fail, "id", px_str(arena, "one"));
        px_obj_set(arena, fail, "name", px_str(arena, "fail"));
        px_obj_set(arena, fail, "arguments", px_obj(arena));
        PxValue *ok = px_obj(arena);
        px_obj_set(arena, ok, "id", px_str(arena, "two"));
        px_obj_set(arena, ok, "name", px_str(arena, "ok"));
        px_obj_set(arena, ok, "arguments", px_obj(arena));
        px_arr_push(arena, calls, fail);
        px_arr_push(arena, calls, ok);
        px_obj_set(arena, response, "toolCalls", calls);
        return response;
    }
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static const char *exec03_tool_error(const char *name, PxValue *arguments,
        void *ctx) {
    (void)arguments;
    (void)ctx;
    return same(name, "fail") ? "TOOL_INVOCATION_FAILED" : NULL;
}

static PxValue *exec03_invoke(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)name;
    (void)arguments;
    Exec03State *state = ctx;
    state->invoke_calls++;
    return px_str(arena, "ok-result");
}

static void exec03_observe(const char *id, const char *name, const char *result,
        const char *error, void *ctx) {
    (void)id;
    (void)result;
    (void)error;
    Exec03State *state = ctx;
    if (state->observed_count < 4) {
        snprintf(state->observed[state->observed_count],
            sizeof(state->observed[state->observed_count]), "%s", name);
        state->observed_count++;
    }
}

static void test_exec03(void) {
    PxArena arena;
    px_arena_init(&arena);
    Exec03State state;
    memset(&state, 0, sizeof(state));
    PxAgentOptions options = {
        .generate = exec03_model,
        .invoke = exec03_invoke,
        .ctx = &state,
        .tool_error = exec03_tool_error,
        .on_tool_result = exec03_observe,
        .tool_result_ctx = &state,
        .max_steps = 3,
    };
    PxAgentResult result;
    const char *error = px_agent_run(&arena, &options, NULL, "go", &result);
    assert(same(error, "TOOL_INVOCATION_FAILED"));
    assert(state.model_calls == 1);
    assert(state.invoke_calls == 1);
    assert(state.observed_count == 2);
    assert(same(state.observed[0], "fail"));
    assert(same(state.observed[1], "ok"));

    PxCandidateFailure failure;
    assert(px_candidate_classify(error, "tool.invoke", &failure));
    assert(same(failure.code, "TOOL_INVOCATION_FAILED"));
    assert(same(failure.operation, "tool.invoke"));
    px_arena_free(&arena);
}

typedef struct {
    int cancel;
    char events[8][16];
    int event_count;
    int terminal_count;
    int failed_events;
} Exec04State;

static void exec04_record(Exec04State *state, const char *kind) {
    if (state->event_count < 8) {
        snprintf(state->events[state->event_count],
            sizeof(state->events[state->event_count]), "%s", kind);
        state->event_count++;
    }
    if (same(kind, "run.completed") || same(kind, "run.failed")) {
        state->terminal_count++;
    }
    if (same(kind, "run.failed")) {
        state->failed_events++;
    }
    if (same(kind, "run.completed")) {
        state->cancel = 1;
    }
}

static PxValue *exec04_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    (void)ctx;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static const char *exec04_after_run(const char *error, void *ctx) {
    (void)error;
    Exec04State *state = ctx;
    state->cancel = 1;
    return NULL;
}

static int exec04_cancelled(void *ctx) {
    Exec04State *state = ctx;
    return state->cancel;
}

static void exec04_emit(const char *kind, void *ctx) {
    exec04_record(ctx, kind);
}

static void test_exec04_precommit(void) {
    PxArena arena;
    px_arena_init(&arena);
    Exec04State state;
    memset(&state, 0, sizeof(state));
    PxAgentMiddleware middleware = {.after_run = exec04_after_run, .ctx = &state};
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.tool_scope_provided = true;
    PxAgentOptions options = {
        .generate = exec04_model,
        .ctx = &state,
        .cancelled = exec04_cancelled,
        .emit = exec04_emit,
        .middleware = &middleware,
        .middleware_count = 1,
    };
    PxAgentResult result;
    PxCandidateFailure failure;
    const char *error = px_candidate_agent_run(&arena, &options, &controls,
        NULL, "go", &result, &failure);
    assert(same(error, "AGENT_CANCELLED"));
    assert(same(failure.code, "AGENT_CANCELLED"));
    assert(state.event_count == 2);
    assert(same(state.events[0], "run.started"));
    assert(same(state.events[1], "run.failed"));
    assert(state.terminal_count == 1);
    px_arena_free(&arena);
}

static void test_exec04_committed(void) {
    PxArena arena;
    px_arena_init(&arena);
    Exec04State state;
    memset(&state, 0, sizeof(state));
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.tool_scope_provided = true;
    PxAgentOptions options = {
        .generate = exec04_model,
        .ctx = &state,
        .cancelled = exec04_cancelled,
        .emit = exec04_emit,
    };
    PxAgentResult result;
    PxCandidateFailure failure;
    const char *error = px_candidate_agent_run(&arena, &options, &controls,
        NULL, "go", &result, &failure);
    assert(same(error, "AGENT_CANCELLED"));
    assert(state.event_count == 2);
    assert(same(state.events[0], "run.started"));
    assert(same(state.events[1], "run.completed"));
    assert(state.terminal_count == 1);
    assert(state.failed_events == 0);
    px_arena_free(&arena);
}

typedef struct {
    int cancel;
    int stream_fail;
    int saw_failed;
    int projections;
    int projection_valid;
    int projection_before_failed;
    char events[8][16];
    int event_count;
} Exec04ProjectionState;

static const char *exec04_projection_stream(const PxStreamPart *part, void *ctx) {
    Exec04ProjectionState *state = ctx;
    if (part == NULL || part->kind == NULL
            || strcmp(part->kind, "values") != 0 || part->step != 0) {
        return NULL;
    }
    const char *status = px_get_str(part->data, "status");
    if (status == NULL || strcmp(status, "cancelled") != 0) {
        return NULL;
    }
    state->projections++;
    state->projection_valid =
        same(px_get_str(part->data, "reason"), "AGENT_CANCELLED");
    state->projection_before_failed = !state->saw_failed;
    return state->stream_fail ? "STREAM_DOWN" : NULL;
}

static void exec04_projection_emit(const char *kind, void *ctx) {
    Exec04ProjectionState *state = ctx;
    if (state->event_count < 8) {
        snprintf(state->events[state->event_count],
            sizeof(state->events[state->event_count]), "%s", kind);
        state->event_count++;
    }
    if (same(kind, "run.failed")) {
        state->saw_failed = 1;
    }
}

static const char *exec04_projection_after_run(const char *error, void *ctx) {
    (void)error;
    Exec04ProjectionState *state = ctx;
    state->cancel = 1;
    return NULL;
}

static int exec04_projection_cancelled(void *ctx) {
    Exec04ProjectionState *state = ctx;
    return state->cancel;
}

static void test_exec04_cancellation_projection(void) {
    for (int stream_fail = 0; stream_fail < 2; stream_fail++) {
        PxArena arena;
        px_arena_init(&arena);
        Exec04ProjectionState state = {.stream_fail = stream_fail};
        PxAgentMiddleware middleware = {
            .after_run = exec04_projection_after_run,
            .ctx = &state,
        };
        PxAgentOptions options = {
            .generate = exec04_model,
            .ctx = &state,
            .cancelled = exec04_projection_cancelled,
            .emit = exec04_projection_emit,
            .on_stream = exec04_projection_stream,
            .stream_ctx = &state,
            .middleware = &middleware,
            .middleware_count = 1,
        };
        PxAgentResult result;
        const char *error = px_agent_run(&arena, &options, NULL, "go", &result);
        assert(same(error, "AGENT_CANCELLED"));
        assert(state.projections == 1);
        assert(state.projection_valid);
        assert(state.projection_before_failed);
        assert(state.event_count == 2);
        assert(same(state.events[0], "run.started"));
        assert(same(state.events[1], "run.failed"));
        px_arena_free(&arena);

        px_arena_init(&arena);
        state = (Exec04ProjectionState){.stream_fail = stream_fail};
        middleware = (PxAgentMiddleware){
            .after_run = exec04_projection_after_run,
            .ctx = &state,
        };
        options = (PxAgentOptions){
            .generate = exec04_model,
            .ctx = &state,
            .cancelled = exec04_projection_cancelled,
            .emit = exec04_projection_emit,
            .on_stream = exec04_projection_stream,
            .stream_ctx = &state,
            .middleware = &middleware,
            .middleware_count = 1,
        };
        PxCandidateControls controls;
        px_candidate_controls_init(&controls);
        controls.allow_without_policy = true;
        controls.tool_scope_provided = true;
        PxCandidateFailure failure;
        error = px_candidate_agent_run(&arena, &options, &controls, NULL,
            "go", &result, &failure);
        assert(same(error, "AGENT_CANCELLED"));
        assert(same(failure.code, "AGENT_CANCELLED"));
        assert(same(failure.operation, "run.execute"));
        assert(state.projections == 1);
        assert(state.projection_valid);
        assert(state.projection_before_failed);
        assert(state.event_count == 2);
        assert(same(state.events[0], "run.started"));
        assert(same(state.events[1], "run.failed"));
        px_arena_free(&arena);
    }
}

typedef struct {
    int cleanup_calls;
    int failed;
    char code[48];
} Exec05State;

static PxValue *exec05_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    Exec05State *state = ctx;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, ""));
    PxValue *calls = px_arr(arena);
    PxValue *call = px_obj(arena);
    px_obj_set(arena, call, "id", px_str(arena, "call-1"));
    px_obj_set(arena, call, "name", px_str(arena, "fail"));
    px_obj_set(arena, call, "arguments", px_obj(arena));
    px_arr_push(arena, calls, call);
    px_obj_set(arena, response, "toolCalls", calls);
    (void)state;
    return response;
}

static const char *exec05_tool_error(const char *name, PxValue *arguments,
        void *ctx) {
    (void)name;
    (void)arguments;
    (void)ctx;
    return "TOOL_INVOCATION_FAILED";
}

static const char *exec05_after_run(const char *error, void *ctx) {
    (void)error;
    Exec05State *state = ctx;
    state->cleanup_calls++;
    return "EXECUTION_CLEANUP_FAILED";
}

static void exec05_capture(const char *kind, PxValue *projection, void *ctx) {
    (void)kind;
    Exec05State *state = ctx;
    state->failed++;
    if (projection != NULL) {
        const char *code = px_get_str(projection, "code");
        if (code != NULL) {
            snprintf(state->code, sizeof(state->code), "%s", code);
        }
    }
}

static void test_exec05(void) {
    PxArena arena;
    px_arena_init(&arena);
    Exec05State state;
    memset(&state, 0, sizeof(state));
    const char *scope[] = {"fail"};
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.tool_scope = scope;
    controls.tool_scope_count = 1;
    controls.on_run_failed = exec05_capture;
    controls.event_ctx = &state;
    PxAgentMiddleware middleware = {.after_run = exec05_after_run, .ctx = &state};
    PxAgentOptions options = {
        .generate = exec05_model,
        .ctx = &state,
        .tool_error = exec05_tool_error,
        .middleware = &middleware,
        .middleware_count = 1,
    };
    PxAgentResult result;
    PxCandidateFailure failure;
    const char *error = px_candidate_agent_run(&arena, &options, &controls,
        NULL, "go", &result, &failure);
    assert(same(error, "TOOL_INVOCATION_FAILED"));
    assert(same(failure.code, "TOOL_INVOCATION_FAILED"));
    assert(same(failure.category, "tool"));
    assert(same(failure.operation, "tool.invoke"));
    assert(state.cleanup_calls == 1);
    assert(state.failed == 1);
    assert(same(state.code, "TOOL_INVOCATION_FAILED"));
    px_arena_free(&arena);
}

typedef struct {
    int run_failed;
    int deliveries;
    int delivery_failures;
    char delivery_code[48];
    char events[8][16];
    int event_count;
} Exec06State;

static const char *exec06_deliver(const char *kind, void *ctx) {
    Exec06State *state = ctx;
    if (state->event_count < 8) {
        snprintf(state->events[state->event_count],
            sizeof(state->events[state->event_count]), "%s", kind);
        state->event_count++;
    }
    if (same(kind, "run.completed")) {
        state->deliveries++;
        return "SINK_DELIVERY_FAILED";
    }
    return NULL;
}

static PxValue *exec06_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    (void)ctx;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "final"));
    return response;
}

static void exec06_run_failed(const char *kind, PxValue *projection, void *ctx) {
    (void)kind;
    (void)projection;
    Exec06State *state = ctx;
    state->run_failed++;
}

static void exec06_delivery_failed(const char *kind, PxValue *projection,
        void *ctx) {
    (void)kind;
    Exec06State *state = ctx;
    state->delivery_failures++;
    if (projection != NULL) {
        const char *code = px_get_str(projection, "code");
        if (code != NULL) {
            snprintf(state->delivery_code, sizeof(state->delivery_code), "%s",
                code);
        }
    }
}

static void test_exec06(void) {
    PxArena arena;
    px_arena_init(&arena);
    Exec06State state;
    memset(&state, 0, sizeof(state));
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.tool_scope_provided = true;
    controls.on_run_failed = exec06_run_failed;
    controls.event_ctx = &state;
    controls.on_delivery_failure = exec06_delivery_failed;
    controls.delivery_ctx = &state;
    PxAgentOptions options = {
        .generate = exec06_model,
        .ctx = &state,
        .deliver_event = exec06_deliver,
    };
    PxAgentResult result;
    PxCandidateFailure failure;
    const char *error = px_candidate_agent_run(&arena, &options, &controls,
        NULL, "go", &result, &failure);
    assert(same(error, "SINK_DELIVERY_FAILED"));
    assert(same(failure.code, "SINK_DELIVERY_FAILED"));
    assert(same(failure.category, "transport"));
    assert(same(failure.operation, "sink.emit"));
    assert(state.deliveries == 1);
    assert(state.delivery_failures == 1);
    assert(same(state.delivery_code, "SINK_DELIVERY_FAILED"));
    assert(state.run_failed == 0);
    assert(state.event_count == 2);
    assert(same(state.events[0], "run.started"));
    assert(same(state.events[1], "run.completed"));
    px_arena_free(&arena);
}

static void test_err03(void) {
    PxExecutionOutcome outcome;
    px_execution_outcome_init(&outcome);
    assert(same(outcome.state, "failed"));
    assert(same(outcome.effect_certainty, "unknown"));
    assert(!outcome.retry_authorized);
    assert(px_execution_outcome(&outcome, "failed", "AGENT_CANCELLED",
        "unknown", false, false));
    assert(!outcome.retry_authorized);
    assert(px_execution_outcome(&outcome, "failed", "AGENT_DEADLINE_EXCEEDED",
        "unknown", true, true));
    assert(!outcome.retry_authorized);
    assert(px_execution_outcome(&outcome, "failed", "TOOL_INVOCATION_FAILED",
        "no-effect", true, true));
    assert(outcome.retry_authorized);
    assert(px_execution_outcome(&outcome, "succeeded", NULL, "committed",
        false, false));
    assert(!outcome.retry_authorized);
    assert(px_execution_outcome(&outcome, "failed", "X", "no-effect", true,
        false));
    assert(!outcome.retry_authorized);
    assert(!px_execution_outcome(&outcome, "bogus", NULL, "unknown", false,
        false));
    assert(!px_execution_outcome(&outcome, "failed", NULL, "bogus", false,
        false));
}

static void test_obs01(void) {
    assert(px_metric_label_allowed("code"));
    assert(px_metric_label_allowed("category"));
    assert(px_metric_label_allowed("operation"));
    const char *rejected[] = {"run_id", "session_id", "message", "tool_name",
        "url", "arguments", "cause"};
    for (size_t index = 0; index < sizeof(rejected) / sizeof(rejected[0]);
            index++) {
        assert(!px_metric_label_allowed(rejected[index]));
    }
    PxArena arena;
    px_arena_init(&arena);
    PxValue *bad = px_obj(&arena);
    px_obj_set(&arena, bad, "run_id", px_str(&arena, "run-1"));
    bool ok = true;
    assert(px_metric_labels(&arena, "C", "tool", "tool.invoke", bad, &ok)
        == NULL);
    assert(!ok);
    PxValue *extra = px_obj(&arena);
    px_obj_set(&arena, extra, "code", px_str(&arena, "TOOL_INVOCATION_FAILED"));
    ok = false;
    PxValue *labels = px_metric_labels(&arena, "C", "tool", "tool.invoke", extra,
        &ok);
    assert(labels != NULL && ok);
    assert(strcmp(px_get_str(labels, "code"), "TOOL_INVOCATION_FAILED") == 0);
    assert(strcmp(px_get_str(labels, "category"), "tool") == 0);
    assert(strcmp(px_get_str(labels, "operation"), "tool.invoke") == 0);
    assert(px_obj_get(labels, "run_id") == NULL);
    assert(px_obj_get(labels, "message") == NULL);
    assert(px_obj_get(labels, "tool_name") == NULL);
    assert(px_obj_get(labels, "url") == NULL);
    assert(px_obj_get(labels, "arguments") == NULL);
    assert(px_obj_get(labels, "cause") == NULL);
    px_arena_free(&arena);
}

int main(int argc, char **argv) {
    const char *name = argc > 1 ? argv[1] : NULL;
    if (name == NULL || strcmp(name, "exec-01") == 0) {
        test_exec01();
    }
    if (name == NULL || strcmp(name, "exec-02") == 0) {
        test_exec02();
    }
    if (name == NULL || strcmp(name, "exec-03") == 0) {
        test_exec03();
    }
    if (name == NULL || strcmp(name, "exec-04") == 0) {
        test_exec04_precommit();
        test_exec04_committed();
        test_exec04_cancellation_projection();
    }
    if (name == NULL || strcmp(name, "exec-05") == 0) {
        test_exec05();
    }
    if (name == NULL || strcmp(name, "exec-06") == 0) {
        test_exec06();
    }
    if (name == NULL || strcmp(name, "err-03") == 0) {
        test_err03();
    }
    if (name == NULL || strcmp(name, "obs-01") == 0) {
        test_obs01();
    }
    printf("C execution contract tests passed: %s\n",
        name == NULL ? "all" : name);
    return 0;
}
