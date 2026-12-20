#include "praxo_candidate.h"

#include <string.h>

typedef struct {
    const PxAgentOptions *base;
    void *base_ctx;
    const PxCandidateControls *controls;
    bool scope_empty;
    bool has_primary;
    PxCandidateFailure primary;
    const char *cleanup_code;
    bool terminal_committed;
    bool completion_delivery_failed;
} CandidateState;

typedef struct {
    const PxAgentMiddleware *base;
    CandidateState *state;
} MiddlewareWrap;

static bool same(const char *left, const char *right) {
    return left != NULL && right != NULL && strcmp(left, right) == 0;
}

static const char *boundary_for_code(const char *code) {
    if (code == NULL) {
        return "run.execute";
    }
    if (same(code, "AGENT_APPROVAL_DENIED")
            || same(code, "AGENT_INTERRUPT_UNHANDLED")
            || same(code, "AGENT_INTERRUPT_DECISION_INVALID")) {
        return "approval.decide";
    }
    if (same(code, "AGENT_TOOL_NOT_ALLOWED")) {
        return "tool.authorize";
    }
    if (same(code, "AGENT_POLICY_DENIED") || same(code, "AGENT_POLICY_FAILED")) {
        return "policy.authorize";
    }
    if (same(code, "MODEL_STREAM")) {
        return "model.stream";
    }
    if (same(code, "MODEL_ERROR")) {
        return "model.invalid-response";
    }
    if (same(code, "AGENT_INVALID_USAGE")) {
        return "model.invalid-response";
    }
    if (same(code, "MODEL_OPERATION_UNSUPPORTED")) {
        return "model.unsupported";
    }
    if (same(code, "TOOL_NOT_FOUND")) {
        return "tool.resolve";
    }
    if (same(code, "TOOL_RESULT")) {
        return "tool.result";
    }
    if (same(code, "AGENT_TOOL_CALL_LIMIT")) {
        return "tool.invoke";
    }
    if (same(code, "AGENT_MODEL_CALL_LIMIT")) {
        return "model.generate";
    }
    if (same(code, "AGENT_CONTEXT_BUDGET")) {
        return "context.prepare";
    }
    return "run.execute";
}

static void record_primary(CandidateState *state, const char *code,
        const char *boundary) {
    if (state->has_primary) {
        return;
    }
    px_candidate_classify(code, boundary, &state->primary);
    state->has_primary = state->primary.code != NULL;
}

static const char *candidate_noop_delta(const char *delta, void *ctx) {
    (void)delta;
    (void)ctx;
    return NULL;
}

static PxValue *candidate_generate(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    CandidateState *state = ctx;
    return state->base->generate(arena, messages, tools, state->base_ctx);
}

static PxValue *candidate_generate_stream(PxArena *arena, PxValue *messages,
        PxValue *tools, const char *(*on_delta)(const char *, void *),
        void *ctx, const char **error) {
    CandidateState *state = ctx;
    const char *stream_error = NULL;
    PxValue *response = state->base->generate_stream(arena, messages, tools,
        on_delta, state->base_ctx, &stream_error);
    if (error != NULL) {
        *error = stream_error;
    }
    if (stream_error != NULL) {
        if (same(stream_error, "MODEL_STREAM")) {
            record_primary(state, stream_error, "model.stream");
        } else {
            record_primary(state, stream_error, "stream.deliver");
        }
    }
    return response;
}

static PxValue *candidate_invoke(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    CandidateState *state = ctx;
    return state->base->invoke(arena, name, arguments, state->base_ctx);
}

static const char *candidate_deliver(const char *kind, void *ctx) {
    CandidateState *state = ctx;
    if (same(kind, "run.completed")) {
        state->terminal_committed = true;
        if (state->base->deliver_event != NULL) {
            const char *error = state->base->deliver_event(kind,
                state->base_ctx);
            if (error != NULL) {
                state->completion_delivery_failed = true;
            }
            return error;
        }
        if (state->base->emit != NULL) {
            state->base->emit(kind, state->base_ctx);
        }
        return NULL;
    }
    if (same(kind, "run.failed")) {
        if (state->terminal_committed) {
            return NULL;
        }
        if (state->controls != NULL
                && state->controls->on_run_failed != NULL) {
            return NULL;
        }
        if (state->base->deliver_event != NULL) {
            return state->base->deliver_event(kind, state->base_ctx);
        }
        if (state->base->emit != NULL) {
            state->base->emit(kind, state->base_ctx);
        }
        return NULL;
    }
    if (state->base->deliver_event != NULL) {
        return state->base->deliver_event(kind, state->base_ctx);
    }
    if (state->base->emit != NULL) {
        state->base->emit(kind, state->base_ctx);
    }
    return NULL;
}

static const char *candidate_tool_error(const char *name, PxValue *arguments,
        void *ctx) {
    CandidateState *state = ctx;
    if (state->base->tool_error == NULL) {
        return NULL;
    }
    const char *code = state->base->tool_error(name, arguments,
        state->base_ctx);
    if (code != NULL) {
        record_primary(state, code, "tool.invoke");
    }
    return code;
}

static bool is_cancel_projection(const PxStreamPart *part) {
    if (part == NULL || part->kind == NULL || part->step != 0
            || !same(part->kind, "values")) {
        return false;
    }
    return same(px_get_str(part->data, "status"), "cancelled")
        && same(px_get_str(part->data, "reason"), "AGENT_CANCELLED");
}

static const char *candidate_stream(const PxStreamPart *part, void *ctx) {
    CandidateState *state = ctx;
    if (state->base->on_stream == NULL) {
        return NULL;
    }
    const char *error = state->base->on_stream(part, state->base->stream_ctx);
    if (error != NULL) {
        if (!is_cancel_projection(part)) {
            record_primary(state, "STREAM_DELIVERY_FAILED", "stream.deliver");
        }
        return "STREAM_DELIVERY_FAILED";
    }
    return NULL;
}

static int candidate_cancelled(void *ctx) {
    CandidateState *state = ctx;
    return state->base->cancelled(state->base_ctx);
}

static const PxInterruptDecision *candidate_on_interrupt(const char *name,
        PxValue *arguments, void *ctx) {
    CandidateState *state = ctx;
    return state->base->on_interrupt(name, arguments, state->base_ctx);
}

static const char *candidate_authorize(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    CandidateState *state = ctx;
    if (state->scope_empty && same(kind, "tool.invoke")) {
        record_primary(state, "AGENT_TOOL_NOT_ALLOWED", "tool.authorize");
        return "AGENT_TOOL_NOT_ALLOWED";
    }
    if (state->base->authorize == NULL) {
        return NULL;
    }
    const char *code = state->base->authorize(kind, session_id, tool_name,
        arguments, state->base_ctx);
    if (code != NULL) {
        record_primary(state, code, "policy.authorize");
    }
    return code;
}

static const char *wrap_before_run(void *ctx) {
    MiddlewareWrap *wrap = ctx;
    if (wrap->base->before_run == NULL) {
        return NULL;
    }
    const char *code = wrap->base->before_run(wrap->base->ctx);
    if (code != NULL) {
        record_primary(wrap->state, code, "middleware.invoke");
    }
    return code;
}

static const char *wrap_after_run(const char *error, void *ctx) {
    MiddlewareWrap *wrap = ctx;
    if (wrap->base->after_run == NULL) {
        return NULL;
    }
    const char *code = wrap->base->after_run(error, wrap->base->ctx);
    if (code != NULL && wrap->state->cleanup_code == NULL) {
        wrap->state->cleanup_code = code;
    }
    return code;
}

static PxValue *wrap_before_tool(PxArena *arena, const char **name,
        PxValue *arguments, void *ctx) {
    MiddlewareWrap *wrap = ctx;
    if (wrap->base->before_tool == NULL) {
        return arguments;
    }
    return wrap->base->before_tool(arena, name, arguments, wrap->base->ctx);
}

static bool valid_scope(const char *const *names, size_t count) {
    if (count > 0 && names == NULL) {
        return false;
    }
    for (size_t index = 0; index < count; index++) {
        if (names[index] == NULL || names[index][0] == '\0') {
            return false;
        }
    }
    return true;
}

static bool legacy_allows(const PxAgentOptions *options, const char *name) {
    if (options->allowed_tools == NULL || options->allowed_tools_count == 0) {
        return true;
    }
    for (size_t index = 0; index < options->allowed_tools_count; index++) {
        if (same(options->allowed_tools[index], name)) {
            return true;
        }
    }
    return false;
}

static void record_candidate_outcome(PxArena *arena,
        const PxAgentOptions *options, PxAgentResult *result, const char *state,
        const char *reason) {
    if (options == NULL || options->outcome_ledger == NULL
            || options->outcome_ledger->record_outcome == NULL) {
        return;
    }
    PxOutcomeRecord record = {
        .run_id = "run-1",
        .session_id = "",
        .state = state,
        .reason = reason,
        .effect_certainty = "unknown",
        .retry_authorized = false,
    };
    const char *ledger_error = NULL;
    if (!options->outcome_ledger->record_outcome(
            options->outcome_ledger->ctx, &record, &ledger_error)) {
        if (ledger_error == NULL) {
            ledger_error = "OUTCOME_LEDGER_FAILED";
        }
        px_execution_attach_secondary(arena, result, ledger_error);
    }
}

static const char *finish(PxCandidateFailure *failure, const char *code,
        const char *boundary) {
    PxCandidateFailure classified;
    px_candidate_classify(code, boundary, &classified);
    if (failure != NULL) {
        *failure = classified;
    }
    return classified.code == NULL ? code : classified.code;
}

const char *px_candidate_agent_run(PxArena *arena, const PxAgentOptions *options,
        const PxCandidateControls *controls, PxValue *session_messages,
        const char *prompt, PxAgentResult *result,
        PxCandidateFailure *failure) {
    if (result != NULL) {
        result->output = "";
        result->steps = 0;
        result->input_tokens = 0;
        result->output_tokens = 0;
    }
    if (failure != NULL) {
        px_candidate_failure_init(failure);
    }

    PxCandidateControls frozen_controls;
    if (controls == NULL) {
        px_candidate_controls_init(&frozen_controls);
    } else {
        frozen_controls = *controls;
    }
    controls = &frozen_controls;

    if (options == NULL) {
        return finish(failure, "AGENT_INVALID_OPTIONS", "run.validate");
    }
    if (options->generate == NULL) {
        return finish(failure, "AGENT_MODEL_REQUIRED", "run.validate.model");
    }
    if ((options->middleware_count > 0 && options->middleware == NULL)
            || (options->interrupt_on_count > 0 && options->interrupt_on == NULL)) {
        return finish(failure, "AGENT_INVALID_OPTIONS", "run.validate");
    }
    if (options->authorize == NULL
            && (!controls->allow_without_policy || options->require_policy)) {
        return finish(failure, "AGENT_POLICY_REQUIRED", "run.validate.policy");
    }

    bool controls_scope = controls->tool_scope_provided
        || controls->tool_scope != NULL;
    if (!controls_scope && options->require_tool_scope) {
        return finish(failure, "AGENT_TOOL_SCOPE_REQUIRED",
            "run.validate.scope");
    }
    if (controls->allow_all_registered_tools && controls_scope) {
        return finish(failure, "AGENT_INVALID_OPTIONS", "run.validate");
    }
    const char *const *base_scope = NULL;
    size_t base_count = 0;
    if (controls->allow_all_registered_tools) {
        base_scope = controls->registered_tools;
        base_count = controls->registered_tools_count;
    } else if (controls_scope) {
        base_scope = controls->tool_scope;
        base_count = controls->tool_scope_count;
    } else {
        return finish(failure, "AGENT_TOOL_SCOPE_REQUIRED",
            "run.validate.scope");
    }
    if (base_count > 0 && !valid_scope(base_scope, base_count)) {
        return finish(failure, "AGENT_INVALID_OPTIONS", "run.validate");
    }
    if (controls->require_stream && options->generate_stream == NULL) {
        return finish(failure, "MODEL_OPERATION_UNSUPPORTED",
            "model.unsupported");
    }

    const char **scope_copy = px_arena_alloc(arena,
        sizeof(char *) * (base_count == 0 ? 1 : base_count));
    if (scope_copy == NULL) {
        return finish(failure, "EXECUTION_INTERNAL", "run.execute");
    }
    size_t scope_count = 0;
    for (size_t index = 0; index < base_count; index++) {
        if (!legacy_allows(options, base_scope[index])) {
            continue;
        }
        scope_copy[scope_count++] = px_arena_strdup(arena, base_scope[index]);
    }

    PxAgentOptions frozen = *options;
    PxAgentOptions effective = frozen;
    PxValue *snapshot_tools = NULL;
    if (!px_candidate_snapshot_tools(arena, frozen.tools, &snapshot_tools)) {
        return finish(failure, "EXECUTION_INTERNAL", "run.execute");
    }
    effective.tools = snapshot_tools;
    CandidateState state;
    memset(&state, 0, sizeof(state));
    state.base = &frozen;
    state.base_ctx = options->ctx;
    state.controls = controls;
    state.scope_empty = scope_count == 0;

    effective.allowed_tools = scope_copy;
    effective.allowed_tools_count = scope_count;
    effective.require_tool_scope = false;

    if (frozen.interrupt_on != NULL && frozen.interrupt_on_count > 0) {
        const char **interrupts = px_arena_alloc(arena,
            sizeof(char *) * frozen.interrupt_on_count);
        if (interrupts == NULL) {
            return finish(failure, "EXECUTION_INTERNAL", "run.execute");
        }
        for (size_t index = 0; index < frozen.interrupt_on_count; index++) {
            interrupts[index] = frozen.interrupt_on[index] == NULL ? NULL
                : px_arena_strdup(arena, frozen.interrupt_on[index]);
        }
        effective.interrupt_on = interrupts;
    }

    if (frozen.middleware_count > 0 && frozen.middleware != NULL) {
        PxAgentMiddleware *base_middleware = px_arena_alloc(arena,
            sizeof(PxAgentMiddleware) * frozen.middleware_count);
        PxAgentMiddleware *effective_middleware = px_arena_alloc(arena,
            sizeof(PxAgentMiddleware) * frozen.middleware_count);
        MiddlewareWrap *wraps = px_arena_alloc(arena,
            sizeof(MiddlewareWrap) * frozen.middleware_count);
        if (base_middleware == NULL || effective_middleware == NULL
                || wraps == NULL) {
            return finish(failure, "EXECUTION_INTERNAL", "run.execute");
        }
        memcpy(base_middleware, frozen.middleware,
            sizeof(PxAgentMiddleware) * frozen.middleware_count);
        for (size_t index = 0; index < frozen.middleware_count; index++) {
            wraps[index].base = &base_middleware[index];
            wraps[index].state = &state;
            effective_middleware[index] = base_middleware[index];
            effective_middleware[index].before_run = wrap_before_run;
            effective_middleware[index].after_run = wrap_after_run;
            effective_middleware[index].before_tool = wrap_before_tool;
            effective_middleware[index].ctx = &wraps[index];
        }
        effective.middleware = effective_middleware;
    }

    effective.ctx = &state;
    effective.outcome_ledger = NULL;
    effective.generate = candidate_generate;
    effective.invoke = frozen.invoke == NULL ? NULL : candidate_invoke;
    effective.emit = NULL;
    effective.deliver_event = candidate_deliver;
    effective.tool_error = frozen.tool_error == NULL ? NULL : candidate_tool_error;
    effective.on_stream = frozen.on_stream == NULL ? NULL : candidate_stream;
    effective.stream_ctx = &state;
    effective.authorize = candidate_authorize;
    effective.cancelled = frozen.cancelled == NULL ? NULL : candidate_cancelled;
    effective.on_interrupt = frozen.on_interrupt == NULL
        ? NULL : candidate_on_interrupt;
    if (frozen.generate_stream == NULL) {
        effective.generate_stream = NULL;
        effective.on_delta = NULL;
    } else {
        effective.generate_stream = candidate_generate_stream;
        if (frozen.on_delta != NULL) {
            effective.on_delta = frozen.on_delta;
        } else {
            effective.on_delta = controls->require_stream
                ? candidate_noop_delta : NULL;
        }
    }

    const char *raw = px_agent_run(arena, &effective, session_messages, prompt,
        result);
    if (raw == NULL) {
        record_candidate_outcome(arena, &frozen, result, "succeeded", "OK");
        return NULL;
    }

    PxCandidateFailure classified;
    px_candidate_failure_init(&classified);
    if (state.has_primary) {
        classified = state.primary;
    } else if (state.completion_delivery_failed) {
        px_candidate_classify(raw, "sink.emit", &classified);
    } else if (state.cleanup_code != NULL
            && same(state.cleanup_code, raw)) {
        px_candidate_classify(raw, "middleware.invoke", &classified);
    } else {
        px_candidate_classify(raw, boundary_for_code(raw), &classified);
    }
    if (failure != NULL) {
        *failure = classified;
    }
    if (same(raw, "AGENT_CANCELLED")) {
        record_candidate_outcome(arena, &frozen, result, "cancelled",
            "AGENT_CANCELLED");
    } else if (same(raw, "AGENT_DEADLINE_EXCEEDED")) {
        record_candidate_outcome(arena, &frozen, result, "failed",
            "AGENT_DEADLINE_EXCEEDED");
    } else {
        record_candidate_outcome(arena, &frozen, result, "failed",
            classified.code != NULL ? classified.code : raw);
    }
    if (state.completion_delivery_failed) {
        if (controls->on_delivery_failure != NULL) {
            PxValue *projection = px_candidate_failure_project(arena,
                &classified);
            controls->on_delivery_failure("delivery.failed", projection,
                controls->delivery_ctx);
        }
    } else if (!state.terminal_committed && controls->on_run_failed != NULL) {
        PxValue *projection = px_candidate_failure_project(arena, &classified);
        controls->on_run_failed("run.failed", projection, controls->event_ctx);
    }
    return classified.code == NULL ? raw : classified.code;
}
