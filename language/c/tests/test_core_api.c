#include "praxo_core.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <stdatomic.h>

static PxValue *static_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    (void)ctx;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "ok"));
    return response;
}

static char *repair(PxArena *arena, const char *text, void *ctx) {
    (void)text;
    (void)ctx;
    return px_arena_strdup(arena, "{\"name\":\"fixed\"}");
}

static PxValue *history_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)tools;
    int *step = ctx;
    if ((*step)++ == 0) {
        assert(messages->as.array.len == 2);
        assert(strcmp(px_get_str(messages->as.array.items[0], "content"), "prior") == 0);
        return px_parse(arena, "{\"toolCalls\":[{\"id\":\"call-1\",\"name\":\"echo\",\"arguments\":{\"text\":\"hi\"}}]}");
    }
    PxValue *wire = px_parse(arena, px_stringify(arena, messages));
    assert(wire != NULL && wire->as.array.len == 4);
    PxValue *tool = wire->as.array.items[3];
    assert(strcmp(px_get_str(tool, "role"), "tool") == 0);
    const char *id = px_get_str(tool, "toolId");
    assert(id != NULL && strcmp(id, "call-1") == 0);
    assert(px_obj_get(tool, "toolCallId") == NULL);
    assert(px_equals(px_parse(arena, px_get_str(tool, "content")),
        px_parse(arena, "{\"text\":\"hi\"}")));
    return px_parse(arena, "{\"content\":\"done\"}");
}

static PxValue *history_tool(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)arena;
    (void)ctx;
    assert(strcmp(name, "echo") == 0);
    return arguments;
}

typedef struct {
    int generate_calls;
    int invoke_calls;
    int event_count;
    const char *events[32];
    double input_tokens;
    double output_tokens;
    bool tool_loop;
    bool request_cancel_on_start;
    bool cancel_requested;
    PxValue *seen_tools;
} AgentBoundary;

static PxValue *boundary_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    AgentBoundary *state = ctx;
    state->seen_tools = tools;
    state->generate_calls++;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "ok"));
    px_obj_set(arena, response, "inputTokens", px_num(arena, state->input_tokens));
    px_obj_set(arena, response, "outputTokens", px_num(arena, state->output_tokens));
    if (state->tool_loop) {
        PxValue *calls = px_arr(arena);
        PxValue *call = px_obj(arena);
        PxValue *arguments = px_obj(arena);
        px_obj_set(arena, arguments, "step", px_num(arena, state->generate_calls));
        px_obj_set(arena, call, "id", px_str(arena, "call-1"));
        px_obj_set(arena, call, "name", px_str(arena, "echo"));
        px_obj_set(arena, call, "arguments", arguments);
        px_arr_push(arena, calls, call);
        px_obj_set(arena, response, "toolCalls", calls);
    }
    return response;
}

static PxValue *boundary_invoke(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)arena;
    (void)name;
    AgentBoundary *state = ctx;
    state->invoke_calls++;
    return arguments;
}

static void boundary_emit(const char *kind, void *ctx) {
    AgentBoundary *state = ctx;
    if (state->event_count < 32) {
        state->events[state->event_count] = kind;
    }
    state->event_count++;
    if (state->request_cancel_on_start && strcmp(kind, "run.started") == 0) {
        state->cancel_requested = true;
    }
}


typedef struct {
    int model_step;
    int policy_calls;
    int policy_tool_calls;
    int deny_tool;
    int tool_calls;
    const char *last_tool_name;
    const char *last_tool_text;
    int before_run_calls;
    int after_run_calls;
    int before_tool_calls;
    int fail_before_run;
    int fail_after_run;
    int mutate_arguments;
    const char *rename_to;
    int event_count;
    const char *events[8];
    int cancelled;
    int cancel_on_model;
    int cancel_on_tool;
    const char *stream_error;
} AgentHookContext;

static const char *hook_before_run(void *ctx) {
    AgentHookContext *state = ctx;
    state->before_run_calls++;
    return state->fail_before_run ? "STARTUP_FAILED" : NULL;
}

static const char *hook_after_run(const char *error, void *ctx) {
    (void)error;
    AgentHookContext *state = ctx;
    state->after_run_calls++;
    return state->fail_after_run ? "CLEANUP_FAILED" : NULL;
}

static PxValue *hook_before_tool(PxArena *arena, const char **name,
        PxValue *arguments, void *ctx) {
    AgentHookContext *state = ctx;
    state->before_tool_calls++;
    if (state->rename_to != NULL) {
        *name = state->rename_to;
    }
    if (state->mutate_arguments) {
        return px_parse(arena, "{\"text\":\"mutated\"}");
    }
    return arguments;
}

static const char *hook_policy(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    AgentHookContext *state = ctx;
    state->policy_calls++;
    if (strcmp(kind, "tool.invoke") == 0) {
        state->policy_tool_calls++;
        if (state->deny_tool) {
            return "AGENT_POLICY_DENIED";
        }
    }
    return NULL;
}

static const char *deny_model_policy(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)session_id;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    if (strcmp(kind, "model.generate") == 0) {
        return "AGENT_POLICY_DENIED";
    }
    return NULL;
}

static void hook_emit(const char *kind, void *ctx) {
    AgentHookContext *state = ctx;
    if (state->event_count < 8) {
        state->events[state->event_count] = kind;
    }
    state->event_count++;
}

static const PxInterruptDecision *hitl_decision_value;
static int hitl_mutate;

static const PxInterruptDecision *hitl_decision(const char *name,
        PxValue *arguments, void *ctx) {
    (void)name;
    (void)ctx;
    if (hitl_mutate) {
        arguments->type = PX_STR;
        arguments->as.string = "mutated";
    }
    return hitl_decision_value;
}

static PxValue *hitl_respond_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)tools;
    AgentHookContext *state = ctx;
    if (state->model_step++ == 0) {
        return px_parse(arena,
            "{\"toolCalls\":[{\"id\":\"c1\",\"name\":\"echo\","
            "\"arguments\":{\"text\":\"hi\"}}]}");
    }
    PxValue *last = messages->as.array.items[messages->as.array.len - 1];
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena,
        px_get_str(last, "content")));
    return response;
}

static PxValue *hook_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    AgentHookContext *state = ctx;
    if (state->cancel_on_model) {
        state->cancelled = 1;
    }
    if (state->model_step++ == 0) {
        return px_parse(arena,
            "{\"toolCalls\":[{\"id\":\"c1\",\"name\":\"echo\","
            "\"arguments\":{\"text\":\"hi\"}}]}");
    }
    return px_parse(arena, "{\"content\":\"done\"}");
}

static PxValue *hook_tool(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)arena;
    AgentHookContext *state = ctx;
    state->tool_calls++;
    if (state->cancel_on_tool) {
        state->cancelled = 1;
    }
    state->last_tool_name = name;
    state->last_tool_text = px_get_str(arguments, "text");
    return arguments;
}


static PxValue *two_tool_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    AgentHookContext *state = ctx;
    if (state->model_step++ == 0) {
        return px_parse(arena,
            "{\"toolCalls\":["
            "{\"id\":\"c1\",\"name\":\"cancel\",\"arguments\":{}},"
            "{\"id\":\"c2\",\"name\":\"effect\",\"arguments\":{}}]}");
    }
    return px_parse(arena, "{\"content\":\"done\"}");
}

static const char *hook_on_delta(const char *delta, void *ctx) {
    (void)delta;
    (void)ctx;
    return "CALLBACK";
}

static PxValue *hook_stream_model(PxArena *arena, PxValue *messages,
        PxValue *tools, const char *(*on_delta)(const char *, void *),
        void *ctx, const char **error) {
    (void)messages;
    (void)tools;
    const char *caught = on_delta("x", ctx);
    if (caught != NULL) {
        *error = caught;
        return NULL;
    }
    return px_parse(arena, "{\"content\":\"done\"}");
}

static int hook_cancelled(void *ctx) {
    return ((AgentHookContext *)ctx)->cancelled;
}


static atomic_int parallel_calls;
static atomic_int parallel_started;

static PxValue *parallel_model(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    (void)messages;
    (void)tools;
    int *step = ctx;
    if ((*step)++ == 0) {
        return px_parse(arena,
            "{\"toolCalls\":["
            "{\"id\":\"a1\",\"name\":\"a\",\"arguments\":{}},"
            "{\"id\":\"b1\",\"name\":\"b\",\"arguments\":{}}]}");
    }
    return px_parse(arena, "{\"content\":\"done\"}");
}

static PxValue *parallel_invoke(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)ctx;
    atomic_fetch_add(&parallel_calls, 1);
    atomic_fetch_add(&parallel_started, 1);
    while (atomic_load(&parallel_started) < 2) {
    }
    (void)name;
    return arguments;
}

static PxValue *parallel_invoke_ordered(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)arena;
    (void)ctx;
    atomic_fetch_add(&parallel_calls, 1);
    return px_str(arena, name);
}

static PxValue *fail_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)arena;
    (void)messages;
    (void)tools;
    (void)ctx;
    return NULL;
}

int main(void) {
    PxArena arena;
    px_arena_init(&arena);

    PxMemoryStore store;
    px_memory_init(&store);
    PxMemoryRecord record;
    assert(px_memory_put(&arena, &store, "s1", "m1", "event", "Alpha", "2026-01-01", &record));
    assert(px_memory_put(&arena, &store, "s1", "m2", "event", "beta", "2026-01-02", &record));
    PxMemoryRecord *matches = NULL;
    assert(px_memory_search(&arena, &store, "s1", "alpha", 10, &matches) == 1);
    assert(strcmp(matches[0].id, "m1") == 0);

    PxSink *sink = px_sink_new(&arena);
    PxEvent event = {"run.started", "s1", NULL, px_null(&arena)};
    px_sink_emit(sink, &event);
    const char **kinds = NULL;
    assert(px_sink_kinds(sink, &kinds) == 1 && strcmp(kinds[0], "run.started") == 0);

    const char *empty_predicate[] = {NULL};
    PxSink *empty_filter = px_sink_filter(&arena, px_sink_new(&arena), empty_predicate, 0);
    px_sink_emit(empty_filter, &event);
    assert(px_sink_kinds(empty_filter, &kinds) == 0);
    PxSink *nil_filter = px_sink_filter(&arena, px_sink_new(&arena), NULL, 0);
    px_sink_emit(nil_filter, &event);
    assert(px_sink_kinds(nil_filter, &kinds) == 1);
    PxSink *pii_target = px_sink_new(&arena);
    PxSink *pii_sink = px_sink_pii_redacted(&arena, pii_target);
    PxValue *pii_data = px_obj(&arena);
    px_obj_set(&arena, pii_data, "email", px_str(&arena, "a@b.com"));
    PxEvent pii_event = {"tool.call", "s1", "r1", pii_data};
    px_sink_emit(pii_sink, &pii_event);
    assert(px_sink_kinds(pii_sink, &kinds) == 1);
    assert(strcmp(kinds[0], "tool.call") == 0);
    assert(strcmp(px_get_str(pii_data, "email"), "a@b.com") == 0);
    px_sink_emit(px_sink_pii_redacted(&arena, NULL), &pii_event);

    PxValue *deep_data = px_obj(&arena);
    px_obj_set(&arena, deep_data, "email", px_str(&arena, "a@b.com"));
    for (int depth = 0; depth < 34; depth++) {
        PxValue *wrapper = px_obj(&arena);
        px_obj_set(&arena, wrapper, "nested", deep_data);
        deep_data = wrapper;
    }
    PxValue *many_items = px_arr(&arena);
    for (size_t index = 0; index < 4096; index++) {
        px_arr_push(&arena, many_items, px_str(&arena, "x"));
    }
    PxValue *many_data = px_obj(&arena);
    px_obj_set(&arena, many_data, "items", many_items);
    char *large_text = px_arena_alloc(&arena, (1u << 20) + 2);
    assert(large_text != NULL);
    memset(large_text, 'x', (1u << 20) + 1);
    large_text[(1u << 20) + 1] = '\0';
    PxValue *large_data = px_obj(&arena);
    px_obj_set(&arena, large_data, "value", px_str(&arena, large_text));
    PxValue *bounded_values[] = {deep_data, many_data, large_data};
    for (size_t index = 0; index < 3; index++) {
        PxSink *raw_target = px_sink_new(&arena);
        PxSink *wrapped = px_sink_pii_redacted(&arena, raw_target);
        PxEvent bounded_event = {"tool.call", "s1", "r1",
            bounded_values[index]};
        const char *bounded_error = NULL;
        assert(!px_sink_emit_checked(wrapped, &bounded_event,
            &bounded_error));
        assert(bounded_error != NULL
            && strcmp(bounded_error, "POLICY_ERROR") == 0);
        const char **raw_kinds = NULL;
        assert(px_sink_kinds(raw_target, &raw_kinds) == 0);
        px_sink_emit(wrapped, &bounded_event);
        assert(px_sink_kinds(raw_target, &raw_kinds) == 0);
        const char *helper_error = NULL;
        assert(px_redact_event_value(&arena, bounded_values[index],
            &helper_error) == NULL);
        assert(helper_error != NULL
            && strcmp(helper_error, "POLICY_ERROR") == 0);
    }

    PxAllowlist allow;
    px_checkpoint_init(&allow);
    assert(px_checkpoint_register(&arena, &allow, "spec.payload"));
    PxValue *value = px_parse(&arena, "{\"x\":1}");
    char *data = NULL;
    assert(px_checkpoint_marshal(&arena, &allow, "spec.payload", value, &data) == NULL);
    PxValue *decoded = NULL;
    assert(px_checkpoint_unmarshal(&arena, &allow, data, &decoded) == NULL);
    assert(px_equals(decoded, value));
    assert(strcmp(px_checkpoint_marshal(&arena, &allow, "missing", value, &data),
        "CHECKPOINT_TYPE_NOT_ALLOWED") == 0);
    assert(strcmp(px_checkpoint_unmarshal(&arena, &allow,
        "{\"type\":\"missing\",\"data\":{\"x\":1}}", &decoded),
        "CHECKPOINT_TYPE_NOT_ALLOWED") == 0);
    assert(strcmp(px_checkpoint_unmarshal(&arena, &allow, "not json", &decoded),
        "CHECKPOINT_ERROR") == 0);

    PxPathGrant grants[] = {{"allowed", "read"}};
    PxPathChecker checker;
    const char *code = "x";
    assert(px_path_checker(&arena, grants, 1, &checker, &code) && code == NULL);
    assert(px_path_allowed(&arena, &checker, "allowed/sub/file", "read"));
    assert(!px_path_allowed(&arena, &checker, "../allowed/file", "read"));
    PxPathGrant current[] = {{".", "read"}};
    assert(px_path_checker(&arena, current, 1, &checker, &code) && code == NULL);
    assert(px_path_allowed(&arena, &checker, "inside/file", "read"));
    assert(!px_path_allowed(&arena, &checker, "../outside", "read"));
    assert(!px_path_allowed(&arena, &checker, "/outside", "read"));
    PxPathGrant root_grant[] = {{"/", "read"}};
    assert(px_path_checker(&arena, root_grant, 1, &checker, &code) && code == NULL);
    assert(px_path_allowed(&arena, &checker, "/outside", "read"));
    PxPathGrant drive[] = {{"C:/safe", "read"}};
    assert(px_path_checker(&arena, drive, 1, &checker, &code) && code == NULL);
    assert(px_path_allowed(&arena, &checker, "C:/safe/file", "read"));
    assert(!px_path_allowed(&arena, &checker, "C:safe/file", "read"));
    PxPathGrant empty[] = {{"", "read"}};
    code = NULL;
    assert(!px_path_checker(&arena, empty, 1, &checker, &code));
    assert(code != NULL && strcmp(code, "POLICY_ERROR") == 0);
    char deep[2048] = "allowed";
    for (int depth = 0; depth < 129; depth++) {
        strcat(deep, "/a");
    }
    assert(px_path_checker(&arena, grants, 1, &checker, &code) && code == NULL);
    assert(!px_path_allowed(&arena, &checker, deep, "read"));

    PxContextMessage messages[] = {
        {"system", "sys"},
        {"user", "message 0"},
        {"user", "message 1"}
    };
    assert(px_estimate_tokens(messages, 3) == 16);
    PxContextBudget budget = {0, 0};
    PxContextMessage *compacted = NULL;
    size_t compacted_count = 0;
    assert(px_compact_context(&arena, &budget, messages, 3, &compacted, &compacted_count));
    assert(compacted_count == 3);
    PxContextBudget impossible = {2, 0};
    assert(!px_compact_context(&arena, &impossible, messages, 3, &compacted, &compacted_count));
    PxValue *wire = px_message_wire(&arena, &messages[1]);
    assert(strcmp(px_get_str(wire, "role"), "user") == 0);

    char *redacted = px_pii_redact(&arena, "email a@b.com");
    assert(strcmp(redacted, "email [REDACTED:email]") == 0);

    PxValue *pii_history = px_parse(&arena,
        "{\"messages\":[{\"toolCalls\":[{\"arguments\":"
        "{\"email\":\"a@b.com\",\"nested\":{\"email\":\"c@d.com\"}}}]}]}");
    PxValue *redacted_history = px_redact_value(&arena, pii_history);
    PxValue *history_messages = px_obj_get(redacted_history, "messages");
    PxValue *history_first = history_messages->as.array.items[0];
    PxValue *history_calls = px_obj_get(history_first, "toolCalls");
    PxValue *history_arguments = px_obj_get(history_calls->as.array.items[0], "arguments");
    assert(strcmp(px_get_str(history_arguments, "email"), "[REDACTED:email]") == 0);
    assert(strcmp(px_get_str(px_obj_get(history_arguments, "nested"), "email"),
        "[REDACTED:email]") == 0);

    PxValue *schema = px_parse(&arena, "{\"type\":\"object\",\"required\":[\"name\"]}");
    PxStructuredOutput structured = {schema, 1, repair, NULL};
    assert(strcmp(px_apply_structured(&arena, &structured, "bad"), "{\"name\":\"fixed\"}") == 0);
    structured.max_repairs = 0;
    assert(px_apply_structured(&arena, &structured, "bad") == NULL);

    PxCallLimit limit;
    px_call_limit_init(&limit, 1, 1);
    assert(px_call_limit_model(&limit) == NULL);
    assert(strcmp(px_call_limit_model(&limit), "AGENT_MODEL_CALL_LIMIT") == 0);
    assert(px_call_limit_tool(&limit) == NULL);
    assert(strcmp(px_call_limit_tool(&limit), "AGENT_TOOL_CALL_LIMIT") == 0);

    PxCallLimit first_run;
    PxCallLimit second_run;
    px_call_limit_init(&first_run, 1, 0);
    px_call_limit_init(&second_run, 1, 0);
    assert(px_call_limit_model(&first_run) == NULL);
    assert(px_call_limit_model(&second_run) == NULL);
    assert(strcmp(px_call_limit_model(&first_run), "AGENT_MODEL_CALL_LIMIT") == 0);

    const char *selection[] = {"echo"};
    const char *tools[] = {"echo", "other"};
    const char **advertised = NULL;
    assert(px_select_tools(&arena, selection, 1, tools, 2, &advertised) == 1);
    assert(strcmp(advertised[0], "echo") == 0);
    assert(strcmp(px_check_tool_selected(selection, 1, "other"), "AGENT_TOOL_NOT_SELECTED") == 0);

    const char **stream = NULL;
    assert(px_stream_kinds(&stream) == 6 && strcmp(stream[0], "values") == 0);
    assert(strcmp(px_fallback("primary", "fallback", true), "fallback") == 0);
    assert(strcmp(px_fallback("primary", "fallback", false), "primary") == 0);

    PxAgentOptions options = {static_model, NULL, NULL, NULL, 2, 0};
    PxAgentResult result;
    assert(px_agent_run(&arena, &options, NULL, "hello", &result) == NULL);
    assert(result.steps == 1 && strcmp(result.output, "ok") == 0);

    PxValue *spec_parameters = px_parse(&arena,
        "{\"type\":\"object\",\"required\":[\"value\"]}");
    PxValue *custom_spec = px_tool_spec(&arena, "custom", "Custom",
        spec_parameters, "read");
    assert(strcmp(px_get_str(custom_spec, "name"), "custom") == 0);
    assert(strcmp(px_get_str(custom_spec, "description"), "Custom") == 0);
    assert(strcmp(px_get_str(custom_spec, "risk"), "read") == 0);
    assert(px_equals(px_obj_get(custom_spec, "parameters"), spec_parameters));
    PxValue *plain_spec = px_tool_spec(&arena, "plain", "Plain", NULL, NULL);
    PxValue *plain_parameters = px_obj_get(plain_spec, "parameters");
    assert(plain_parameters != NULL && plain_parameters->type == PX_OBJ);
    assert(strcmp(px_get_str(plain_parameters, "type"), "object") == 0);
    assert(px_obj_get(plain_spec, "risk") == NULL);
    PxValue *tool_specs = px_arr(&arena);
    px_arr_push(&arena, tool_specs, custom_spec);
    px_arr_push(&arena, tool_specs, plain_spec);
    AgentBoundary tool_boundary = {0};
    const char *tool_names[] = {"custom"};
    PxAgentOptions tool_options = {
        boundary_model, boundary_invoke, boundary_emit, &tool_boundary, 2, 0
    };
    tool_options.allowed_tools = tool_names;
    tool_options.allowed_tools_count = 1;
    tool_options.tools = tool_specs;
    assert(px_agent_run(&arena, &tool_options, NULL, "hello", &result) == NULL);
    assert(result.steps == 1 && strcmp(result.output, "ok") == 0);
    assert(tool_boundary.seen_tools != NULL
        && tool_boundary.seen_tools->type == PX_ARR
        && tool_boundary.seen_tools->as.array.len == 1);
    PxValue *seen_spec = tool_boundary.seen_tools->as.array.items[0];
    assert(strcmp(px_get_str(seen_spec, "name"), "custom") == 0);
    assert(strcmp(px_get_str(seen_spec, "risk"), "read") == 0);
    assert(px_equals(px_obj_get(seen_spec, "parameters"), spec_parameters));

    int step = 0;
    PxAgentOptions history = {history_model, history_tool, NULL, &step, 2, 0};
    PxValue *session = px_parse(&arena, "[{\"role\":\"assistant\",\"content\":\"prior\"}]");
    assert(px_agent_run(&arena, &history, session, "hello", &result) == NULL);
    assert(step == 2 && result.steps == 2 && strcmp(result.output, "done") == 0);
    assert(session->as.array.len == 1);

    PxAgentResult boundary_result = {"x", 9, 9, 9};
    assert(strcmp(px_agent_run(&arena, NULL, NULL, "hello", &boundary_result),
        "AGENT_INVALID_OPTIONS") == 0);
    assert(boundary_result.steps == 0 && strcmp(boundary_result.output, "") == 0);
    assert(boundary_result.input_tokens == 0 && boundary_result.output_tokens == 0);

    AgentBoundary no_generate = {0};
    PxAgentOptions missing_generate = {NULL, NULL, boundary_emit, &no_generate, 2, 0};
    assert(strcmp(px_agent_run(&arena, &missing_generate, NULL, "hello",
        &boundary_result), "AGENT_INVALID_OPTIONS") == 0);
    assert(no_generate.event_count == 0);

    AgentBoundary uncancellable = {0};
    uncancellable.request_cancel_on_start = true;
    PxAgentOptions uncancellable_options = {boundary_model, boundary_invoke,
        boundary_emit, &uncancellable, 2, 0};
    assert(px_agent_run(&arena, &uncancellable_options, NULL, "hello",
        &boundary_result) == NULL);
    assert(uncancellable.cancel_requested);
    assert(uncancellable.generate_calls == 1 && uncancellable.invoke_calls == 0);
    assert(uncancellable.event_count == 2);
    assert(strcmp(uncancellable.events[0], "run.started") == 0);
    assert(strcmp(uncancellable.events[1], "run.completed") == 0);
    assert(boundary_result.steps == 1);

    AgentBoundary exact_step = {0};
    PxAgentOptions exact_step_options = {boundary_model, boundary_invoke,
        boundary_emit, &exact_step, 1, 0};
    assert(px_agent_run(&arena, &exact_step_options, NULL, "hello",
        &boundary_result) == NULL);
    assert(boundary_result.steps == 1 && exact_step.generate_calls == 1);
    assert(exact_step.event_count == 2);

    AgentBoundary one_step = {0};
    one_step.tool_loop = true;
    PxAgentOptions one_step_options = {boundary_model, boundary_invoke,
        boundary_emit, &one_step, 1, 0};
    assert(strcmp(px_agent_run(&arena, &one_step_options, NULL, "loop",
        &boundary_result), "AGENT_MAX_STEPS") == 0);
    assert(boundary_result.steps == 1);
    assert(one_step.generate_calls == 1 && one_step.invoke_calls == 1);
    assert(one_step.event_count == 3);
    assert(strcmp(one_step.events[0], "run.started") == 0);
    assert(strcmp(one_step.events[1], "tool.call") == 0);
    assert(strcmp(one_step.events[2], "run.failed") == 0);

    int step_defaults[] = {0, -1};
    for (size_t index = 0; index < 2; index++) {
        AgentBoundary loop = {0};
        loop.tool_loop = true;
        PxAgentOptions loop_options = {boundary_model, boundary_invoke,
            boundary_emit, &loop, step_defaults[index], 0};
        assert(strcmp(px_agent_run(&arena, &loop_options, NULL, "loop",
            &boundary_result), "AGENT_MAX_STEPS") == 0);
        assert(boundary_result.steps == 8);
        assert(loop.generate_calls == 8 && loop.invoke_calls == 8);
        assert(loop.event_count == 10);
        assert(strcmp(loop.events[0], "run.started") == 0);
        assert(strcmp(loop.events[9], "run.failed") == 0);
    }

    AgentBoundary unlimited_tokens = {0};
    unlimited_tokens.input_tokens = 1000000;
    unlimited_tokens.output_tokens = 1000000;
    PxAgentOptions unlimited_options = {boundary_model, boundary_invoke,
        boundary_emit, &unlimited_tokens, 2, 0};
    assert(px_agent_run(&arena, &unlimited_options, NULL, "hello",
        &boundary_result) == NULL);
    assert(boundary_result.input_tokens == 1000000);
    assert(boundary_result.output_tokens == 1000000);

    PxAgentOptions negative_token_options = {boundary_model, boundary_invoke,
        boundary_emit, &unlimited_tokens, 2, -1};
    assert(px_agent_run(&arena, &negative_token_options, NULL, "hello",
        &boundary_result) == NULL);
    assert(boundary_result.steps == 1);

    AgentBoundary equal_tokens = {0};
    equal_tokens.input_tokens = 4;
    equal_tokens.output_tokens = 6;
    PxAgentOptions equal_options = {boundary_model, boundary_invoke,
        boundary_emit, &equal_tokens, 2, 10};
    assert(px_agent_run(&arena, &equal_options, NULL, "hello",
        &boundary_result) == NULL);
    assert(boundary_result.input_tokens + boundary_result.output_tokens == 10);

    AgentBoundary over_tokens = {0};
    over_tokens.input_tokens = 4;
    over_tokens.output_tokens = 7;
    PxAgentOptions over_options = {boundary_model, boundary_invoke,
        boundary_emit, &over_tokens, 2, 10};
    assert(strcmp(px_agent_run(&arena, &over_options, NULL, "hello",
        &boundary_result), "AGENT_MAX_TOKENS") == 0);
    assert(boundary_result.steps == 0);
    assert(over_tokens.event_count == 2);
    assert(strcmp(over_tokens.events[0], "run.started") == 0);
    assert(strcmp(over_tokens.events[1], "run.failed") == 0);

    AgentBoundary invalid_usage = {0};
    invalid_usage.input_tokens = -1;
    PxAgentOptions invalid_usage_options = {boundary_model, boundary_invoke,
        boundary_emit, &invalid_usage, 2, 0};
    assert(strcmp(px_agent_run(&arena, &invalid_usage_options, NULL, "hello",
        &boundary_result), "AGENT_INVALID_USAGE") == 0);
    assert(boundary_result.steps == 0);
    assert(invalid_usage.event_count == 2);
    assert(strcmp(invalid_usage.events[1], "run.failed") == 0);

    AgentBoundary overflow_usage = {0};
    overflow_usage.input_tokens = 1e300;
    PxAgentOptions overflow_usage_options = {boundary_model, boundary_invoke,
        boundary_emit, &overflow_usage, 2, 0};
    assert(strcmp(px_agent_run(&arena, &overflow_usage_options, NULL, "hello",
        &boundary_result), "AGENT_INVALID_USAGE") == 0);
    assert(boundary_result.steps == 0);

    AgentBoundary infinite_usage = {0};
    infinite_usage.input_tokens = (double)INFINITY;
    PxAgentOptions infinite_usage_options = {boundary_model, boundary_invoke,
        boundary_emit, &infinite_usage, 2, 0};
    assert(strcmp(px_agent_run(&arena, &infinite_usage_options, NULL, "hello",
        &boundary_result), "AGENT_INVALID_USAGE") == 0);
    assert(boundary_result.steps == 0);

    PxCallLimit unlimited_calls;
    px_call_limit_init(&unlimited_calls, 0, -1);
    for (int index = 0; index < 3; index++) {
        assert(px_call_limit_model(&unlimited_calls) == NULL);
        assert(px_call_limit_tool(&unlimited_calls) == NULL);
    }

    PxCallLimit exact_calls;
    px_call_limit_init(&exact_calls, 2, 1);
    assert(px_call_limit_model(&exact_calls) == NULL);
    assert(px_call_limit_model(&exact_calls) == NULL);
    assert(strcmp(px_call_limit_model(&exact_calls), "AGENT_MODEL_CALL_LIMIT") == 0);
    assert(px_call_limit_tool(&exact_calls) == NULL);
    assert(strcmp(px_call_limit_tool(&exact_calls), "AGENT_TOOL_CALL_LIMIT") == 0);

    PxCallLimit other_calls;
    px_call_limit_init(&other_calls, 2, 1);
    assert(px_call_limit_model(&other_calls) == NULL);
    assert(px_call_limit_tool(&other_calls) == NULL);


    AgentHookContext hook = {0};
    hook.mutate_arguments = 1;
    PxAgentMiddleware middleware = {hook_before_run, hook_after_run,
        hook_before_tool, &hook};
    PxAgentOptions hook_options = {
        .generate = hook_model,
        .invoke = hook_tool,
        .emit = hook_emit,
        .ctx = &hook,
        .max_steps = 8,
        .authorize = hook_policy,
        .middleware = &middleware,
        .middleware_count = 1,
    };
    PxAgentResult hook_result;
    assert(px_agent_run(&arena, &hook_options, NULL, "go", &hook_result) == NULL);
    assert(hook.tool_calls == 1);
    assert(strcmp(hook.last_tool_text, "mutated") == 0);
    assert(hook.policy_tool_calls == 2);

    AgentHookContext rename = {0};
    rename.rename_to = "other";
    PxAgentMiddleware rename_middleware = {hook_before_run, hook_after_run,
        hook_before_tool, &rename};
    PxAgentOptions rename_options = {
        .generate = hook_model,
        .invoke = hook_tool,
        .ctx = &rename,
        .authorize = hook_policy,
        .middleware = &rename_middleware,
        .middleware_count = 1,
    };
    assert(px_agent_run(&arena, &rename_options, NULL, "go", &hook_result) == NULL);
    assert(strcmp(rename.last_tool_name, "other") == 0);
    assert(rename.policy_tool_calls == 2);

    AgentHookContext denied = {0};
    denied.rename_to = "other";
    const char *allowed_echo[] = {"echo"};
    PxAgentMiddleware denied_middleware = {hook_before_run, hook_after_run,
        hook_before_tool, &denied};
    PxAgentOptions denied_options = {
        .generate = hook_model,
        .invoke = hook_tool,
        .ctx = &denied,
        .authorize = hook_policy,
        .middleware = &denied_middleware,
        .middleware_count = 1,
        .allowed_tools = allowed_echo,
        .allowed_tools_count = 1,
    };
    assert(strcmp(px_agent_run(&arena, &denied_options, NULL, "go", &hook_result),
        "AGENT_TOOL_NOT_ALLOWED") == 0);
    assert(denied.tool_calls == 0);
    assert(denied.before_tool_calls == 1);

    AgentHookContext initial = {0};
    initial.deny_tool = 1;
    PxAgentMiddleware initial_middleware = {hook_before_run, hook_after_run,
        hook_before_tool, &initial};
    PxAgentOptions initial_options = {
        .generate = hook_model,
        .invoke = hook_tool,
        .ctx = &initial,
        .authorize = hook_policy,
        .middleware = &initial_middleware,
        .middleware_count = 1,
    };
    assert(strcmp(px_agent_run(&arena, &initial_options, NULL, "go", &hook_result),
        "AGENT_POLICY_DENIED") == 0);
    assert(initial.tool_calls == 0);
    assert(initial.before_tool_calls == 0);

    AgentHookContext startup = {0};
    startup.fail_before_run = 1;
    PxAgentMiddleware startup_middleware = {hook_before_run, hook_after_run,
        hook_before_tool, &startup};
    PxAgentOptions startup_options = {
        .generate = hook_model,
        .invoke = hook_tool,
        .emit = hook_emit,
        .ctx = &startup,
        .middleware = &startup_middleware,
        .middleware_count = 1,
    };
    assert(strcmp(px_agent_run(&arena, &startup_options, NULL, "go", &hook_result),
        "STARTUP_FAILED") == 0);
    assert(startup.after_run_calls == 1);
    assert(startup.event_count == 0);

    AgentHookContext continuing = {0};
    continuing.fail_after_run = 1;
    AgentHookContext later = {0};
    PxAgentMiddleware continuing_middleware[] = {
        {hook_before_run, hook_after_run, hook_before_tool, &continuing},
        {hook_before_run, hook_after_run, hook_before_tool, &later},
    };
    PxAgentOptions continuing_options = {
        .generate = fail_model,
        .invoke = hook_tool,
        .emit = hook_emit,
        .ctx = &continuing,
        .middleware = continuing_middleware,
        .middleware_count = 2,
    };
    assert(strcmp(px_agent_run(&arena, &continuing_options, NULL, "go", &hook_result),
        "MODEL_ERROR") == 0);
    assert(continuing.after_run_calls == 1);
    assert(later.after_run_calls == 1);

    AgentHookContext cleanup = {0};
    cleanup.fail_after_run = 1;
    AgentHookContext cleanup_later = {0};
    PxAgentMiddleware cleanup_middleware[] = {
        {hook_before_run, hook_after_run, hook_before_tool, &cleanup},
        {hook_before_run, hook_after_run, hook_before_tool, &cleanup_later},
    };
    PxAgentOptions cleanup_options = {
        .generate = static_model,
        .invoke = hook_tool,
        .emit = hook_emit,
        .ctx = &cleanup,
        .middleware = cleanup_middleware,
        .middleware_count = 2,
    };
    assert(strcmp(px_agent_run(&arena, &cleanup_options, NULL, "go", &hook_result),
        "CLEANUP_FAILED") == 0);
    assert(cleanup.after_run_calls == 1);
    assert(cleanup_later.after_run_calls == 1);
    assert(cleanup.event_count == 2);
    assert(strcmp(cleanup.events[0], "run.started") == 0);
    assert(strcmp(cleanup.events[1], "run.failed") == 0);


    AgentHookContext cancel_model = {0};
    cancel_model.cancel_on_model = 1;
    PxAgentMiddleware cancel_model_middleware = {hook_before_run, hook_after_run,
        hook_before_tool, &cancel_model};
    PxAgentOptions cancel_model_options = {
        .generate = hook_model,
        .invoke = hook_tool,
        .emit = hook_emit,
        .ctx = &cancel_model,
        .cancelled = hook_cancelled,
        .middleware = &cancel_model_middleware,
        .middleware_count = 1,
    };
    assert(strcmp(px_agent_run(&arena, &cancel_model_options, NULL, "go",
        &hook_result), "AGENT_CANCELLED") == 0);
    assert(cancel_model.after_run_calls == 1);

    AgentHookContext cancel_tool = {0};
    cancel_tool.cancel_on_tool = 1;
    PxAgentMiddleware cancel_tool_middleware = {hook_before_run, hook_after_run,
        hook_before_tool, &cancel_tool};
    PxAgentOptions cancel_tool_options = {
        .generate = two_tool_model,
        .invoke = hook_tool,
        .ctx = &cancel_tool,
        .cancelled = hook_cancelled,
        .middleware = &cancel_tool_middleware,
        .middleware_count = 1,
    };
    assert(strcmp(px_agent_run(&arena, &cancel_tool_options, NULL, "go",
        &hook_result), "AGENT_CANCELLED") == 0);
    assert(cancel_tool.tool_calls == 1);
    assert(cancel_tool.after_run_calls == 1);

    AgentHookContext stream_ctx = {0};
    PxAgentMiddleware stream_middleware = {hook_before_run, hook_after_run,
        hook_before_tool, &stream_ctx};
    PxAgentOptions stream_options = {
        .generate = static_model,
        .invoke = hook_tool,
        .emit = hook_emit,
        .ctx = &stream_ctx,
        .generate_stream = hook_stream_model,
        .on_delta = hook_on_delta,
        .middleware = &stream_middleware,
        .middleware_count = 1,
    };
    assert(strcmp(px_agent_run(&arena, &stream_options, NULL, "go",
        &hook_result), "CALLBACK") == 0);
    assert(stream_ctx.after_run_calls == 1);
    assert(stream_ctx.event_count == 2);
    assert(strcmp(stream_ctx.events[1], "run.failed") == 0);

    PxValue *sse = NULL;
    assert(strcmp(px_parse_sse_stream(&arena,
        "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n", &sse),
        "MODEL_STREAM") == 0);
    assert(strcmp(px_parse_sse_stream(&arena,
        "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n"
        "data: {\"choices\"", &sse), "MODEL_STREAM") == 0);
    assert(px_parse_sse_stream(&arena,
        "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}\n\n"
        "data: [DONE]\n\n", &sse) == NULL);
    assert(strcmp(px_get_str(sse, "content"), "hi") == 0);


    atomic_store(&parallel_calls, 0);
    atomic_store(&parallel_started, 0);
    int parallel_step = 0;
    PxAgentOptions parallel_options = {
        .generate = parallel_model,
        .invoke = parallel_invoke_ordered,
        .ctx = &parallel_step,
        .max_parallel_tools = 2,
    };
    assert(px_agent_run(&arena, &parallel_options, NULL, "go", &hook_result) == NULL);
    assert(atomic_load(&parallel_calls) == 2);
    assert(strcmp(hook_result.output, "done") == 0);

    AgentHookContext hitl = {0};
    const char *interrupt_tools[] = {"echo"};
    PxInterruptDecision approve_decision = {"approve", NULL, NULL, NULL};
    hitl_decision_value = &approve_decision;
    PxAgentOptions hitl_options = {
        .generate = hook_model,
        .invoke = hook_tool,
        .emit = hook_emit,
        .ctx = &hitl,
        .interrupt_on = interrupt_tools,
        .interrupt_on_count = 1,
        .on_interrupt = hitl_decision,
    };
    PxAgentResult hitl_result;
    assert(px_agent_run(&arena, &hitl_options, NULL, "go", &hitl_result) == NULL);
    assert(hitl.tool_calls == 1);
    assert(strcmp(hitl.events[1], "tool.interrupt") == 0);

    AgentHookContext mutated = {0};
    hitl_mutate = 1;
    PxAgentOptions mutated_options = hitl_options;
    mutated_options.ctx = &mutated;
    assert(strcmp(px_agent_run(&arena, &mutated_options, NULL, "go", &hitl_result),
        "AGENT_APPROVAL_DENIED") == 0);
    assert(mutated.tool_calls == 0);
    hitl_mutate = 0;

    AgentHookContext edit = {0};
    PxInterruptDecision edit_decision = {
        "edit", px_parse(&arena, "{\"text\":\"edited\"}"), NULL, NULL};
    hitl_decision_value = &edit_decision;
    PxAgentOptions edit_options = hitl_options;
    edit_options.ctx = &edit;
    edit_options.authorize = hook_policy;
    PxAgentResult edit_result;
    assert(px_agent_run(&arena, &edit_options, NULL, "go", &edit_result) == NULL);
    assert(edit.tool_calls == 1);
    assert(edit.policy_tool_calls == 2);
    assert(strcmp(edit.last_tool_text, "edited") == 0);

    AgentHookContext reject = {0};
    PxInterruptDecision reject_decision = {"reject", NULL, NULL, "no"};
    hitl_decision_value = &reject_decision;
    PxAgentOptions reject_options = hitl_options;
    reject_options.ctx = &reject;
    assert(strcmp(px_agent_run(&arena, &reject_options, NULL, "go", &hitl_result),
        "AGENT_APPROVAL_DENIED") == 0);
    assert(reject.tool_calls == 0);

    AgentHookContext unhandled = {0};
    PxAgentOptions unhandled_options = hitl_options;
    unhandled_options.ctx = &unhandled;
    unhandled_options.on_interrupt = NULL;
    assert(strcmp(px_agent_run(&arena, &unhandled_options, NULL, "go", &hitl_result),
        "AGENT_INTERRUPT_UNHANDLED") == 0);
    assert(unhandled.tool_calls == 0);

    AgentHookContext respond = {0};
    PxInterruptDecision respond_decision = {
        "respond", NULL, "human answer", NULL};
    hitl_decision_value = &respond_decision;
    PxAgentOptions respond_options = hitl_options;
    respond_options.generate = hitl_respond_model;
    respond_options.ctx = &respond;
    assert(px_agent_run(&arena, &respond_options, NULL, "go", &hitl_result) == NULL);
    assert(respond.tool_calls == 0);
    assert(strcmp(hitl_result.output, "\"human answer\"") == 0);

    PxAgentOptions open_options = {static_model, NULL, NULL, NULL, 2, 0};
    assert(px_agent_run(&arena, &open_options, NULL, "hello", &hook_result) == NULL);
    assert(!open_options.require_policy && !open_options.require_tool_scope);

    AgentHookContext required_policy = {0};
    PxAgentOptions required_policy_options = {
        .generate = static_model,
        .ctx = &required_policy,
        .require_policy = true,
    };
    assert(strcmp(px_agent_run(&arena, &required_policy_options, NULL, "hello",
        &hook_result), "AGENT_INVALID_OPTIONS") == 0);

    PxAgentOptions satisfied_policy_options = required_policy_options;
    satisfied_policy_options.authorize = hook_policy;
    assert(px_agent_run(&arena, &satisfied_policy_options, NULL, "hello",
        &hook_result) == NULL);

    AgentBoundary model_denied = {0};
    PxAgentOptions model_denied_options = {
        .generate = boundary_model,
        .ctx = &model_denied,
        .authorize = deny_model_policy,
        .require_policy = true,
    };
    assert(strcmp(px_agent_run(&arena, &model_denied_options, NULL, "hello",
        &hook_result), "AGENT_POLICY_DENIED") == 0);
    assert(model_denied.generate_calls == 0);

    PxAgentOptions required_scope_options = {
        .generate = static_model,
        .require_tool_scope = true,
    };
    assert(strcmp(px_agent_run(&arena, &required_scope_options, NULL, "hello",
        &hook_result), "AGENT_INVALID_OPTIONS") == 0);

    const char *scope_tools[] = {"echo"};
    PxAgentOptions satisfied_scope_options = required_scope_options;
    satisfied_scope_options.allowed_tools = scope_tools;
    satisfied_scope_options.allowed_tools_count = 1;
    assert(px_agent_run(&arena, &satisfied_scope_options, NULL, "hello",
        &hook_result) == NULL);

    px_arena_free(&arena);
    printf("C Core API tests passed\n");
    return 0;
}
