#include "praxo_execution.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>
#if defined(_WIN32)
#include <windows.h>
#else
#include <pthread.h>
#include "portable_thread_barrier.h"
#include <time.h>
#endif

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

typedef struct {
    PxExecutionCorrelation seen[32];
    int count;
    int step;
    int capture_only;
    PxAgentOptions *child;
    PxAgentResult child_result;
    const char *child_error;
    int nested_calls;
    int saw_parent_after;
    PxExecutionCorrelation after[2];
    int after_count;
} CorrelationState;

static void capture_correlation(CorrelationState *state) {
    const PxExecutionCorrelation *current = px_execution_correlation();
    assert(current != NULL);
    assert(state->count < 32);
    state->seen[state->count++] = *current;
}

static PxValue *correlation_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    CorrelationState *state = ctx;
    capture_correlation(state);
    if (state->step++ == 0) {
        PxValue *response = px_obj(arena);
        px_obj_set(arena, response, "content", px_str(arena, ""));
        PxValue *calls = px_arr(arena);
        PxValue *call = px_obj(arena);
        px_obj_set(arena, call, "id", px_str(arena, "c1"));
        px_obj_set(arena, call, "name", px_str(arena, "echo"));
        PxValue *arguments = px_obj(arena);
        px_obj_set(arena, arguments, "text", px_str(arena, "hi"));
        px_obj_set(arena, call, "arguments", arguments);
        px_arr_push(arena, calls, call);
        px_obj_set(arena, response, "toolCalls", calls);
        return response;
    }
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static PxValue *correlation_tool(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)arena;
    (void)name;
    capture_correlation(ctx);
    return arguments;
}

static const char *correlation_policy(const char *kind,
        const char *session_id, const char *tool_name, PxValue *arguments,
        void *ctx) {
    (void)kind;
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    capture_correlation(ctx);
    return NULL;
}

static const char *correlation_deny_policy(const char *kind,
        const char *session_id, const char *tool_name, PxValue *arguments,
        void *ctx) {
    (void)kind;
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return "AGENT_POLICY_DENIED";
}

static const char *correlation_before_run(void *ctx) {
    capture_correlation(ctx);
    return NULL;
}

static const char *correlation_after_run(const char *error, void *ctx) {
    (void)error;
    capture_correlation(ctx);
    return NULL;
}

static PxValue *correlation_before_tool(PxArena *arena, const char **name,
        PxValue *arguments, void *ctx) {
    (void)arena;
    (void)name;
    capture_correlation(ctx);
    return arguments;
}

static PxValue *nested_parent_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    CorrelationState *state = ctx;
    capture_correlation(state);
    state->nested_calls++;
    const char *error = px_agent_run(arena, state->child, NULL, "child",
        &state->child_result);
    state->child_error = error;
    assert(px_execution_correlation() != NULL);
    state->after[state->after_count++] = *px_execution_correlation();
    state->saw_parent_after = 1;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static PxValue *nested_child_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    capture_correlation(ctx);
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "child"));
    return response;
}

#if !defined(_WIN32)
typedef struct {
    PxAgentOptions options;
    PxAgentResult result;
    PxArena arena;
    PxTestThreadBarrier *barrier;
    char run_id[128];
    char root_run_id[128];
    char parent_run_id[128];
    char session_id[128];
    const char *error;
    int captured;
} CorrelationThreadState;

static PxValue *correlation_thread_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    CorrelationThreadState *state = ctx;
    const PxExecutionCorrelation *current = px_execution_correlation();
    assert(current != NULL);
    snprintf(state->run_id, sizeof(state->run_id), "%s", current->run_id);
    snprintf(state->root_run_id, sizeof(state->root_run_id), "%s",
        current->root_run_id);
    snprintf(state->parent_run_id, sizeof(state->parent_run_id), "%s",
        current->parent_run_id);
    snprintf(state->session_id, sizeof(state->session_id), "%s",
        current->session_id);
    state->captured = 1;
    px_test_barrier_wait(state->barrier);
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static void *correlation_thread_run(void *raw) {
    CorrelationThreadState *state = raw;
    px_arena_init(&state->arena);
    state->error = px_agent_run(&state->arena, &state->options, NULL, "go",
        &state->result);
    return NULL;
}

static void test_execution_correlation_concurrent(void) {
    assert(px_execution_correlation() == NULL);
    PxTestThreadBarrier barrier;
    px_test_barrier_init(&barrier, 2);
    CorrelationThreadState first;
    CorrelationThreadState second;
    memset(&first, 0, sizeof(first));
    memset(&second, 0, sizeof(second));
    first.barrier = &barrier;
    second.barrier = &barrier;
    first.options.generate = correlation_thread_model;
    first.options.ctx = &first;
    first.options.session_id = "a";
    second.options.generate = correlation_thread_model;
    second.options.ctx = &second;
    second.options.session_id = "b";
    pthread_t thread_a;
    pthread_t thread_b;
    assert(pthread_create(&thread_a, NULL, correlation_thread_run,
        &first) == 0);
    assert(pthread_create(&thread_b, NULL, correlation_thread_run,
        &second) == 0);
    assert(pthread_join(thread_a, NULL) == 0);
    assert(pthread_join(thread_b, NULL) == 0);
    px_test_barrier_destroy(&barrier);
    assert(first.error == NULL && second.error == NULL);
    assert(first.captured && second.captured);
    assert(strcmp(first.result.run_id, second.result.run_id) != 0);
    assert(strcmp(first.run_id, first.result.run_id) == 0);
    assert(strcmp(first.root_run_id, first.result.run_id) == 0);
    assert(strcmp(first.parent_run_id, "") == 0);
    assert(strcmp(first.session_id, "a") == 0);
    assert(strcmp(second.run_id, second.result.run_id) == 0);
    assert(strcmp(second.root_run_id, second.result.run_id) == 0);
    assert(strcmp(second.parent_run_id, "") == 0);
    assert(strcmp(second.session_id, "b") == 0);
    assert(px_execution_correlation() == NULL);
    px_arena_free(&first.arena);
    px_arena_free(&second.arena);
}
#endif

static void test_execution_correlation(void) {
    assert(px_execution_correlation() == NULL);
    PxArena arena;
    px_arena_init(&arena);
    CorrelationState state;
    memset(&state, 0, sizeof(state));
    PxAgentMiddleware middleware = {
        correlation_before_run, correlation_after_run,
        correlation_before_tool, &state};
    PxAgentOptions options = {
        .generate = correlation_model,
        .invoke = correlation_tool,
        .ctx = &state,
        .authorize = correlation_policy,
        .middleware = &middleware,
        .middleware_count = 1,
        .session_id = "s1",
    };
    PxAgentResult result;
    assert(px_agent_run(&arena, &options, NULL, "go", &result) == NULL);
    assert(result.run_id != NULL && result.run_id[0] != '\0');
    assert(px_execution_correlation() == NULL);
    assert(state.count >= 5);
    for (int index = 0; index < state.count; index++) {
        assert(strcmp(state.seen[index].run_id, result.run_id) == 0);
        assert(strcmp(state.seen[index].root_run_id, result.run_id) == 0);
        assert(strcmp(state.seen[index].parent_run_id, "") == 0);
        assert(strcmp(state.seen[index].session_id, "s1") == 0);
    }

    PxAgentResult second_result;
    CorrelationState second_state;
    memset(&second_state, 0, sizeof(second_state));
    second_state.step = 1;
    PxAgentOptions second_options = {
        .generate = correlation_model,
        .ctx = &second_state,
        .session_id = "s2",
    };
    assert(px_agent_run(&arena, &second_options, NULL, "go",
        &second_result) == NULL);
    assert(strcmp(second_result.run_id, result.run_id) != 0);
    assert(state.seen[0].run_id != NULL);

    CorrelationState parent_state;
    memset(&parent_state, 0, sizeof(parent_state));
    CorrelationState child_state;
    memset(&child_state, 0, sizeof(child_state));
    PxAgentOptions child_options = {
        .generate = nested_child_model,
        .ctx = &child_state,
        .session_id = "child-session",
    };
    parent_state.child = &child_options;
    PxAgentOptions parent_options = {
        .generate = nested_parent_model,
        .ctx = &parent_state,
        .session_id = "parent-session",
    };
    PxAgentResult parent_result;
    assert(px_agent_run(&arena, &parent_options, NULL, "go",
        &parent_result) == NULL);
    assert(parent_state.nested_calls == 1);
    assert(parent_state.child_error == NULL);
    assert(parent_state.count >= 1);
    assert(strcmp(parent_state.seen[0].run_id, parent_result.run_id) == 0);
    assert(strcmp(parent_state.seen[0].root_run_id, parent_result.run_id) == 0);
    assert(strcmp(parent_state.seen[0].parent_run_id, "") == 0);
    assert(strcmp(parent_state.seen[0].session_id, "parent-session") == 0);
    assert(parent_state.saw_parent_after);
    assert(strcmp(parent_state.after[0].run_id, parent_result.run_id) == 0);
    assert(strcmp(parent_state.after[0].root_run_id,
        parent_result.run_id) == 0);
    assert(child_state.count == 1);
    assert(strcmp(child_state.seen[0].run_id, parent_result.run_id) != 0);
    assert(strcmp(child_state.seen[0].run_id,
        parent_state.child_result.run_id) == 0);
    assert(strcmp(child_state.seen[0].root_run_id,
        parent_result.run_id) == 0);
    assert(strcmp(child_state.seen[0].parent_run_id,
        parent_result.run_id) == 0);
    assert(strcmp(child_state.seen[0].session_id, "child-session") == 0);
    assert(px_execution_correlation() == NULL);

    CorrelationState failing_state;
    memset(&failing_state, 0, sizeof(failing_state));
    PxAgentOptions failing_options = {
        .generate = correlation_model,
        .ctx = &failing_state,
        .authorize = correlation_deny_policy,
        .session_id = "fail",
    };
    PxAgentResult failing_result;
    assert(strcmp(px_agent_run(&arena, &failing_options, NULL, "go",
        &failing_result), "AGENT_POLICY_DENIED") == 0);
    assert(px_execution_correlation() == NULL);

    CorrelationState nested_fail_parent;
    memset(&nested_fail_parent, 0, sizeof(nested_fail_parent));
    PxAgentOptions deny_child = {
        .generate = nested_child_model,
        .ctx = &child_state,
        .authorize = correlation_deny_policy,
        .session_id = "deny-child",
    };
    nested_fail_parent.child = &deny_child;
    PxAgentOptions nested_fail_options = {
        .generate = nested_parent_model,
        .ctx = &nested_fail_parent,
        .session_id = "parent-fail",
    };
    PxAgentResult nested_fail_result;
    assert(px_agent_run(&arena, &nested_fail_options, NULL, "go",
        &nested_fail_result) == NULL);
    assert(strcmp(nested_fail_parent.child_error, "AGENT_POLICY_DENIED") == 0);
    assert(nested_fail_parent.after_count == 1);
    assert(strcmp(nested_fail_parent.after[0].run_id,
        nested_fail_result.run_id) == 0);
    assert(nested_fail_parent.after[0].parent_run_id != NULL
        && strcmp(nested_fail_parent.after[0].parent_run_id, "") == 0);
    assert(px_execution_correlation() == NULL);
    px_arena_free(&arena);
}

static void runtime_sleep_ms(int milliseconds) {
#if defined(_WIN32)
    Sleep((DWORD)milliseconds);
#else
    struct timespec delay;
    delay.tv_sec = milliseconds / 1000;
    delay.tv_nsec = (long)(milliseconds % 1000) * 1000000L;
    nanosleep(&delay, NULL);
#endif
}

static bool ledger_failure(void *ctx, const PxOutcomeRecord *record,
        const char **error) {
    (void)ctx;
    (void)record;
    *error = "LEDGER_DOWN";
    return false;
}

typedef struct {
    int model_calls;
    bool saw_remaining;
    bool saw_owned;
    int sleep_ms;
} RuntimeState;

static PxValue *runtime_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    RuntimeState *state = ctx;
    state->model_calls++;
    long long remaining = 0;
    state->saw_remaining = px_execution_deadline_remaining_ms(&remaining)
        && remaining > 0;
    state->saw_owned = px_execution_deadline_owned();
    if (state->sleep_ms > 0) {
        runtime_sleep_ms(state->sleep_ms);
    }
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static void test_runtime_deadline_success(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxMemoryOutcomeLedger ledger;
    px_memory_outcome_ledger_init(&ledger);
    RuntimeState state;
    memset(&state, 0, sizeof(state));
    PxAgentOptions options = {
        .generate = runtime_model,
        .ctx = &state,
        .deadline_provided = true,
        .deadline_ms = 1000,
        .outcome_ledger = px_memory_outcome_ledger_interface(&ledger),
    };
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    assert(px_agent_run(&arena, &options, NULL, "go", &result) == NULL);
    assert(strcmp(result.output, "done") == 0);
    assert(state.saw_remaining);
    assert(state.saw_owned);
    assert(!px_execution_deadline_active());
    assert(!px_execution_deadline_owned());
    const PxOutcomeRecord *records = NULL;
    assert(px_memory_outcome_ledger_all(&ledger, &records) == 1);
    assert(strcmp(records[0].state, "succeeded") == 0);
    assert(strcmp(records[0].reason, "OK") == 0);
    assert(strcmp(records[0].effect_certainty, "unknown") == 0);
    assert(!records[0].retry_authorized);
    PxOutcomeRecord loaded;
    assert(px_memory_outcome_ledger_load(&ledger, records[0].run_id,
        &loaded));
    assert(strcmp(loaded.reason, "OK") == 0);
    px_memory_outcome_ledger_free(&ledger);
    px_arena_free(&arena);
}

static void test_runtime_deadline_expiry(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxMemoryOutcomeLedger ledger;
    px_memory_outcome_ledger_init(&ledger);
    RuntimeState state;
    memset(&state, 0, sizeof(state));
    state.sleep_ms = 40;
    PxAgentOptions options = {
        .generate = runtime_model,
        .ctx = &state,
        .deadline_provided = true,
        .deadline_ms = 10,
        .outcome_ledger = px_memory_outcome_ledger_interface(&ledger),
    };
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    const char *code = px_agent_run(&arena, &options, NULL, "go", &result);
    assert(same(code, "AGENT_DEADLINE_EXCEEDED"));
    assert(state.model_calls == 1);
    assert(!px_execution_deadline_active());
    assert(!px_execution_deadline_expired());
    const PxOutcomeRecord *records = NULL;
    assert(px_memory_outcome_ledger_all(&ledger, &records) == 1);
    assert(strcmp(records[0].state, "failed") == 0);
    assert(strcmp(records[0].reason, "AGENT_DEADLINE_EXCEEDED") == 0);
    assert(strcmp(records[0].effect_certainty, "unknown") == 0);
    assert(!records[0].retry_authorized);

    PxMemoryOutcomeLedger rejected;
    px_memory_outcome_ledger_init(&rejected);
    RuntimeState untouched;
    memset(&untouched, 0, sizeof(untouched));
    PxAgentOptions invalid = {
        .generate = runtime_model,
        .ctx = &untouched,
        .deadline_provided = true,
        .deadline_ms = 0,
        .outcome_ledger = px_memory_outcome_ledger_interface(&rejected),
    };
    assert(same(px_agent_run(&arena, &invalid, NULL, "go", &result),
        "AGENT_DEADLINE_EXCEEDED"));
    assert(untouched.model_calls == 0);
    assert(px_memory_outcome_ledger_count(&rejected) == 1);
    assert(strcmp(rejected.records[0].state, "failed") == 0);
    assert(strcmp(rejected.records[0].reason, "AGENT_DEADLINE_EXCEEDED") == 0);
    px_memory_outcome_ledger_free(&rejected);
    px_memory_outcome_ledger_free(&ledger);
    px_arena_free(&arena);
}

typedef struct {
    int cancel;
} RuntimeCancelState;

static int runtime_cancelled(void *ctx) {
    RuntimeCancelState *state = ctx;
    return state->cancel;
}

static PxValue *runtime_plain_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    (void)ctx;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static const char *runtime_after_run(const char *error, void *ctx) {
    (void)error;
    RuntimeCancelState *state = ctx;
    state->cancel = 1;
    return NULL;
}

static void test_runtime_cancellation_ledger(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxMemoryOutcomeLedger ledger;
    px_memory_outcome_ledger_init(&ledger);
    RuntimeCancelState state;
    memset(&state, 0, sizeof(state));
    PxAgentMiddleware middleware = {
        .after_run = runtime_after_run,
        .ctx = &state,
    };
    PxAgentOptions options = {
        .generate = runtime_plain_model,
        .ctx = &state,
        .cancelled = runtime_cancelled,
        .middleware = &middleware,
        .middleware_count = 1,
        .outcome_ledger = px_memory_outcome_ledger_interface(&ledger),
    };
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    const char *code = px_agent_run(&arena, &options, NULL, "go", &result);
    assert(same(code, "AGENT_CANCELLED"));
    const PxOutcomeRecord *records = NULL;
    assert(px_memory_outcome_ledger_all(&ledger, &records) == 1);
    assert(strcmp(records[0].state, "cancelled") == 0);
    assert(strcmp(records[0].reason, "AGENT_CANCELLED") == 0);
    assert(!records[0].retry_authorized);
    px_memory_outcome_ledger_free(&ledger);
    px_arena_free(&arena);
}

static PxValue *runtime_failing_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)arena;
    (void)messages;
    (void)tools;
    (void)ctx;
    return NULL;
}

static const char *runtime_cleanup_failure(const char *error, void *ctx) {
    (void)error;
    (void)ctx;
    return "EXECUTION_CLEANUP_FAILED";
}

static const char *runtime_report_failure(const char *kind, void *ctx) {
    (void)ctx;
    return same(kind, "run.failed") ? "SINK_DELIVERY_FAILED" : NULL;
}

static void test_runtime_secondary_retention(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxAgentMiddleware middleware = {
        .after_run = runtime_cleanup_failure,
    };
    PxOutcomeLedger ledger = {
        .ctx = NULL,
        .record_outcome = ledger_failure,
    };
    PxAgentOptions options = {
        .generate = runtime_failing_model,
        .middleware = &middleware,
        .middleware_count = 1,
        .deliver_event = runtime_report_failure,
        .outcome_ledger = &ledger,
    };
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    const char *code = px_agent_run(&arena, &options, NULL, "go", &result);
    assert(same(code, "MODEL_ERROR"));
    assert(result.secondary_error_count == 3);
    assert(same(result.secondary_errors[0], "EXECUTION_CLEANUP_FAILED"));
    assert(same(result.secondary_errors[1], "SINK_DELIVERY_FAILED"));
    assert(same(result.secondary_errors[2], "LEDGER_DOWN"));
}

static void test_runtime_candidate_ledger(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxMemoryOutcomeLedger ledger;
    px_memory_outcome_ledger_init(&ledger);
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.allow_without_policy = true;
    controls.tool_scope_provided = true;
    RuntimeState state;
    memset(&state, 0, sizeof(state));
    PxAgentOptions options = {
        .generate = runtime_model,
        .ctx = &state,
        .deadline_provided = true,
        .deadline_ms = 1000,
        .outcome_ledger = px_memory_outcome_ledger_interface(&ledger),
    };
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    PxCandidateFailure failure;
    assert(px_candidate_agent_run(&arena, &options, &controls, NULL, "go",
        &result, &failure) == NULL);
    const PxOutcomeRecord *records = NULL;
    assert(px_memory_outcome_ledger_all(&ledger, &records) == 1);
    assert(strcmp(records[0].state, "succeeded") == 0);
    assert(strcmp(records[0].reason, "OK") == 0);
    px_memory_outcome_ledger_free(&ledger);

    px_memory_outcome_ledger_init(&ledger);
    RuntimeState slow;
    memset(&slow, 0, sizeof(slow));
    slow.sleep_ms = 40;
    options.ctx = &slow;
    options.deadline_ms = 10;
    options.outcome_ledger = px_memory_outcome_ledger_interface(&ledger);
    const char *code = px_candidate_agent_run(&arena, &options, &controls,
        NULL, "go", &result, &failure);
    assert(same(code, "AGENT_DEADLINE_EXCEEDED"));
    assert(same(failure.code, "AGENT_DEADLINE_EXCEEDED"));
    assert(same(failure.category, "lifecycle"));
    assert(px_memory_outcome_ledger_all(&ledger, &records) == 1);
    assert(strcmp(records[0].state, "failed") == 0);
    assert(strcmp(records[0].reason, "AGENT_DEADLINE_EXCEEDED") == 0);
    px_memory_outcome_ledger_free(&ledger);
    px_arena_free(&arena);
}

static void test_runtime_outcome_validation(void) {
    PxOutcomeRecord record = {
        .run_id = "run-1",
        .session_id = "s1",
        .state = "succeeded",
        .reason = "OK",
        .effect_certainty = "unknown",
        .retry_authorized = false,
    };
    assert(px_outcome_record_validate(&record) == NULL);
    assert(px_memory_outcome_ledger_validate(&record));
    PxOutcomeRecord invalid = record;
    invalid.run_id = "";
    assert(px_outcome_record_validate(&invalid) != NULL);
    assert(!px_memory_outcome_ledger_validate(&invalid));
    invalid = record;
    invalid.state = "completed";
    assert(!px_memory_outcome_ledger_validate(&invalid));
    invalid = record;
    invalid.reason = "";
    assert(!px_memory_outcome_ledger_validate(&invalid));
    invalid = record;
    invalid.effect_certainty = "bogus";
    assert(!px_memory_outcome_ledger_validate(&invalid));
    invalid = record;
    invalid.retry_authorized = true;
    assert(!px_memory_outcome_ledger_validate(&invalid));
    invalid = record;
    invalid.effect_certainty = "committed";
    invalid.retry_authorized = true;
    assert(px_memory_outcome_ledger_validate(&invalid));

    PxMemoryOutcomeLedger ledger;
    px_memory_outcome_ledger_init(&ledger);
    const char *error = NULL;
    assert(px_memory_outcome_ledger_record(&ledger, &invalid, &error));
    assert(px_memory_outcome_ledger_count(&ledger) == 1);
    error = NULL;
    PxOutcomeRecord rejected = record;
    rejected.reason = "";
    assert(!px_memory_outcome_ledger_record(&ledger, &rejected, &error));
    assert(same(error, "AGENT_INVALID_OPTIONS"));
    PxOutcomeRecord second = record;
    second.run_id = "run-2";
    assert(px_memory_outcome_ledger_record(&ledger, &second, &error));
    assert(px_memory_outcome_ledger_count(&ledger) == 2);
    PxOutcomeRecord replacement = record;
    replacement.reason = "AGENT_DEADLINE_EXCEEDED";
    replacement.state = "failed";
    assert(px_memory_outcome_ledger_record(&ledger, &replacement, &error));
    assert(px_memory_outcome_ledger_count(&ledger) == 2);
    PxOutcomeRecord loaded;
    assert(px_memory_outcome_ledger_load(&ledger, "run-1", &loaded));
    assert(strcmp(loaded.reason, "AGENT_DEADLINE_EXCEEDED") == 0);
    assert(!px_memory_outcome_ledger_load(&ledger, "missing", &loaded));
    px_memory_outcome_ledger_free(&ledger);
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
    if (name == NULL || strcmp(name, "runtime-deadline-success") == 0) {
        test_runtime_deadline_success();
    }
    if (name == NULL || strcmp(name, "runtime-deadline-expiry") == 0) {
        test_runtime_deadline_expiry();
    }
    if (name == NULL || strcmp(name, "runtime-cancellation") == 0) {
        test_runtime_cancellation_ledger();
    }
    if (name == NULL || strcmp(name, "runtime-secondary") == 0) {
        test_runtime_secondary_retention();
    }
    if (name == NULL || strcmp(name, "runtime-outcome") == 0) {
        test_runtime_outcome_validation();
    }
    if (name == NULL || strcmp(name, "runtime-candidate") == 0) {
        test_runtime_candidate_ledger();
    }
    if (name == NULL || strcmp(name, "execution-correlation") == 0) {
        test_execution_correlation();
#if !defined(_WIN32)
        test_execution_correlation_concurrent();
#endif
    }
    printf("C execution contract tests passed: %s\n",
        name == NULL ? "all" : name);
    return 0;
}
