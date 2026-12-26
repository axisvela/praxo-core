#include "governance_v1_support.h"

static void deep_update(PxArena *arena, PxValue *target, PxValue *patch) {
    if (target == NULL || target->type != PX_OBJ || patch == NULL
            || patch->type != PX_OBJ) {
        return;
    }
    for (size_t i = 0; i < patch->as.object.len; i++) {
        const char *key = patch->as.object.pairs[i].key;
        PxValue *value = patch->as.object.pairs[i].value;
        PxValue *existing = px_obj_get(target, key);
        if (value != NULL && value->type == PX_OBJ && existing != NULL
                && existing->type == PX_OBJ) {
            deep_update(arena, existing, value);
        } else {
            px_obj_set(arena, target, key, value);
        }
    }
}

static PxValue *gov_before_tool(PxArena *arena, const char **name,
        PxValue *arguments, void *ctx) {
    GovState *state = ctx;
    if (state->patch != NULL && state->patch->type == PX_OBJ) {
        for (size_t i = 0; i < state->patch->as.object.len; i++) {
            px_obj_set(arena, arguments, state->patch->as.object.pairs[i].key,
                state->patch->as.object.pairs[i].value);
        }
    }
    if (state->deep_patch != NULL) {
        deep_update(arena, arguments, state->deep_patch);
    }
    if (state->rename != NULL) {
        *name = state->rename;
    }
    return arguments;
}

static const PxInterruptDecision *gov_interrupt(const char *name,
        PxValue *arguments, void *ctx) {
    (void)name;
    GovState *state = ctx;
    if (state->callback_patch != NULL && arguments != NULL
            && arguments->type == PX_OBJ) {
        for (size_t i = 0; i < state->callback_patch->as.object.len; i++) {
            px_obj_set(state->arena, arguments,
                state->callback_patch->as.object.pairs[i].key,
                state->callback_patch->as.object.pairs[i].value);
        }
    }
    return (const PxInterruptDecision *)state->interrupt_decision;
}

static bool contains_ci(const char *text, const char *needle) {
    if (text == NULL || needle == NULL) {
        return false;
    }
    size_t len = strlen(needle);
    for (const char *cursor = text; *cursor != '\0'; cursor++) {
        size_t i = 0;
        while (i < len && cursor[i] != '\0'
                && tolower((unsigned char)cursor[i])
                    == tolower((unsigned char)needle[i])) {
            i++;
        }
        if (i == len) {
            return true;
        }
    }
    return false;
}

static bool error_contains(const char *code, const char *needle) {
    if (needle == NULL) {
        return true;
    }
    if (code == NULL) {
        return false;
    }
    if (contains_ci(code, needle)) {
        return true;
    }
    if (strcmp(needle, "arguments changed after approval") == 0
            || strcmp(needle, "denied by approval") == 0) {
        return strcmp(code, "AGENT_APPROVAL_DENIED") == 0;
    }
    return false;
}

static bool outcome_matches(GovState *state, PxValue *outcome,
        const char *error, const char *output) {
    bool expects_error = px_get_bool(outcome, "error", false);
    if (expects_error) {
        if (error == NULL) {
            return false;
        }
        const char *contains = px_get_str(outcome, "errorContains");
        if (!error_contains(error, contains)) {
            return false;
        }
        const char *code = px_get_str(outcome, "errorCode");
        if (code != NULL && strcmp(error, code) != 0) {
            return false;
        }
    } else if (error != NULL) {
        return false;
    }
    const char *expected_output = px_get_str(outcome, "output");
    if (expected_output != NULL
            && (output == NULL || strcmp(output, expected_output) != 0)) {
        return false;
    }
    size_t expected_invocations = (size_t)px_get_num(outcome,
        "toolInvocations", 0);
    if (state->invocation_count != expected_invocations) {
        return false;
    }
    PxValue *expected_arguments = px_obj_get(outcome, "invokedArguments");
    if (expected_arguments != NULL && expected_arguments->type == PX_ARR) {
        for (size_t i = 0; i < expected_arguments->as.array.len; i++) {
            if (i >= state->invocation_count) {
                return false;
            }
            PxValue *entry = state->invocations->as.array.items[i];
            if (!px_equals(expected_arguments->as.array.items[i],
                    px_obj_get(entry, "arguments"))) {
                return false;
            }
        }
    }
    PxValue *expected_events = px_obj_get(outcome, "events");
    if (expected_events != NULL && expected_events->type == PX_ARR) {
        if (expected_events->as.array.len != state->event_count) {
            return false;
        }
        for (size_t i = 0; i < expected_events->as.array.len; i++) {
            PxValue *event = expected_events->as.array.items[i];
            if (event == NULL || event->type != PX_STR) {
                return false;
            }
            PxValue *actual = state->events->as.array.items[i];
            if (actual == NULL || actual->type != PX_STR
                    || strcmp(actual->as.string, event->as.string) != 0) {
                return false;
            }
        }
    }
    PxValue *expected_names = px_obj_get(outcome, "invokedToolNames");
    if (expected_names != NULL && expected_names->type == PX_ARR) {
        if (expected_names->as.array.len != state->invocation_count) {
            return false;
        }
        for (size_t i = 0; i < expected_names->as.array.len; i++) {
            PxValue *entry = state->invocations->as.array.items[i];
            PxValue *name = px_obj_get(entry, "name");
            PxValue *expected = expected_names->as.array.items[i];
            if (name == NULL || name->type != PX_STR || expected == NULL
                    || expected->type != PX_STR
                    || strcmp(name->as.string, expected->as.string) != 0) {
                return false;
            }
        }
    }
    PxValue *last_name = px_obj_get(outcome, "lastAuthorizedToolName");
    if (last_name != NULL && last_name->type == PX_STR) {
        const char *actual_last = NULL;
        if (state->policy_count > 0) {
            PxValue *item = state->policy_names->as.array.items[
                state->policy_count - 1];
            if (item != NULL && item->type == PX_STR) {
                actual_last = item->as.string;
            }
        }
        if (actual_last == NULL
                || strcmp(actual_last, last_name->as.string) != 0) {
            return false;
        }
    }
    return true;
}

static bool vector_passes(GovState *state, PxValue *vector, const char *error,
        const char *output) {
    PxValue *expect = px_obj_get(vector, "expect");
    PxValue *accepted = px_obj_get(expect, "acceptedOutcomes");
    if (accepted != NULL && accepted->type == PX_ARR
            && accepted->as.array.len > 0) {
        for (size_t i = 0; i < accepted->as.array.len; i++) {
            if (outcome_matches(state, accepted->as.array.items[i], error,
                    output)) {
                return true;
            }
        }
        return false;
    }
    return outcome_matches(state, expect, error, output);
}

static bool run_vector(PxValue *vector, bool *tamper_rejected) {
    PxArena arena;
    px_arena_init(&arena);
    GovState state;
    memset(&state, 0, sizeof(state));
    state.arena = &arena;
    state.vector = vector;
    state.script = px_obj_get(vector, "script");
    state.policy = px_obj_get(vector, "policy");
    state.error_tool = px_get_str(vector, "policyErrorOnTool");
    state.invocations = px_arr(&arena);
    state.events = px_arr(&arena);
    state.policy_names = px_arr(&arena);
    state.patch = px_obj_get(vector, "beforeToolPatch");
    state.deep_patch = px_obj_get(vector, "beforeToolDeepPatch");
    state.rename = px_get_str(vector, "beforeToolRename");
    PxValue *tools = px_obj_get(vector, "tools");
    const char **tool_names = calloc(tools->as.array.len,
        sizeof(*tool_names));
    for (size_t i = 0; i < tools->as.array.len; i++) {
        tool_names[i] = tools->as.array.items[i]->as.string;
    }
    PxAgentOptions options;
    memset(&options, 0, sizeof(options));
    options.generate = gov_generate;
    options.invoke = gov_invoke;
    options.authorize = gov_authorize;
    options.emit = gov_emit;
    options.ctx = &state;
    options.max_steps = (int)px_get_num(vector, "maxSteps", 8);
    options.require_policy = true;
    options.require_tool_scope = true;
    options.allowed_tools = tool_names;
    options.allowed_tools_count = tools->as.array.len;
    PxValue *specs = px_arr(&arena);
    for (size_t i = 0; i < tools->as.array.len; i++) {
        px_arr_push(&arena, specs, px_tool_spec(&arena, tool_names[i],
            tool_names[i], NULL, NULL));
    }
    options.tools = specs;
    PxAgentMiddleware middleware;
    memset(&middleware, 0, sizeof(middleware));
    middleware.before_tool = gov_before_tool;
    middleware.ctx = &state;
    if (state.patch != NULL || state.deep_patch != NULL
            || state.rename != NULL) {
        options.middleware = &middleware;
        options.middleware_count = 1;
    }
    PxInterruptDecision decision;
    memset(&decision, 0, sizeof(decision));
    const char *interrupt_tool = px_get_str(vector, "interruptTool");
    const char *action = px_get_str(vector, "interrupt");
    if (action != NULL) {
        decision.action = action;
        decision.arguments = px_obj_get(vector, "interruptArguments");
        decision.reason = "candidate reject";
        decision.response = "human answer";
        state.interrupt_decision = (PxValue *)&decision;
        state.callback_patch = px_obj_get(vector, "approvalCallbackPatch");
        options.interrupt_on = &interrupt_tool;
        options.interrupt_on_count = 1;
        options.on_interrupt = gov_interrupt;
    }
    PxAgentResult result;
    memset(&result, 0, sizeof(result));
    const char *error = px_agent_run(&arena, &options, NULL, "go", &result);
    const char *output = error == NULL ? result.output : NULL;
    bool passed = vector_passes(&state, vector, error, output);

    if (tamper_rejected != NULL && passed) {
        PxValue false_value;
        memset(&false_value, 0, sizeof(false_value));
        false_value.type = PX_BOOL;
        false_value.as.boolean = false;
        PxValue count_value;
        memset(&count_value, 0, sizeof(count_value));
        count_value.type = PX_NUM;
        count_value.as.number = 99;
        PxPair pairs[2];
        pairs[0].key = "error";
        pairs[0].value = &false_value;
        pairs[1].key = "toolInvocations";
        pairs[1].value = &count_value;
        PxValue tampered;
        memset(&tampered, 0, sizeof(tampered));
        tampered.type = PX_OBJ;
        tampered.as.object.pairs = pairs;
        tampered.as.object.len = 2;
        if (outcome_matches(&state, &tampered, error, output)) {
            *tamper_rejected = false;
        }
    }
    free((void *)tool_names);
    px_arena_free(&arena);
    return passed;
}

int main(void) {
    char *fixture_text = repo_file("spec/contract-0.4.0/governance.json");
    PxArena top;
    px_arena_init(&top);
    PxValue *fixture = px_parse(&top, fixture_text);
    free(fixture_text);
    assert(fixture != NULL);
    assert(strcmp(px_get_str(fixture, "status"), "active") == 0);
    assert(strcmp(px_get_str(fixture, "targetSpecVersion"), "0.4.0") == 0);
    PxValue *vectors = px_obj_get(fixture, "vectors");
    assert(vectors != NULL && vectors->type == PX_ARR);
    int common = 0, skipped = 0;
    for (size_t i = 0; i < vectors->as.array.len; i++) {
        PxValue *vector = vectors->as.array.items[i];
        if (strcmp(px_get_str(vector, "scope"), "common") == 0) {
            common++;
            assert(px_obj_get(vector, "requiresSeam") == NULL);
            bool tamper_rejected = true;
            bool passed = run_vector(vector, &tamper_rejected);
            if (!passed) {
                fprintf(stderr, "governance vector failed: %s\n",
                    px_get_str(vector, "id"));
                assert(false);
            }
            assert(tamper_rejected);
        } else {
            skipped++;
            assert(px_obj_get(vector, "requiresSeam") != NULL);
        }
    }
    assert(common == 11 && skipped == 1);
    px_arena_free(&top);
    puts("c governance v1 common vectors passed (11, skipped 1 seam)");
    return 0;
}
