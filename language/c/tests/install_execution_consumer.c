#include "praxo_execution.h"

#include <stdio.h>
#include <string.h>

typedef struct {
    const char *target;
    int effects;
} ConsumerState;

static PxValue *consumer_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)tools;
    ConsumerState *state = ctx;
    PxValue *last = NULL;
    if (messages != NULL && messages->type == PX_ARR
            && messages->as.array.len > 0) {
        last = messages->as.array.items[messages->as.array.len - 1];
    }
    const char *role = last == NULL ? NULL : px_get_str(last, "role");
    if (role != NULL && strcmp(role, "tool") == 0) {
        PxValue *response = px_obj(arena);
        px_obj_set(arena, response, "content", px_str(arena, "recorded"));
        return response;
    }
    PxValue *arguments = px_obj(arena);
    px_obj_set(arena, arguments, "target", px_str(arena, state->target));
    PxValue *call = px_obj(arena);
    px_obj_set(arena, call, "id", px_str(arena, "record-1"));
    px_obj_set(arena, call, "name", px_str(arena, "record"));
    px_obj_set(arena, call, "arguments", arguments);
    PxValue *calls = px_arr(arena);
    px_arr_push(arena, calls, call);
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, ""));
    px_obj_set(arena, response, "toolCalls", calls);
    return response;
}

static PxValue *consumer_tool(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)arguments;
    ConsumerState *state = ctx;
    if (name != NULL && strcmp(name, "record") == 0) {
        state->effects++;
        return px_str(arena, "recorded");
    }
    return NULL;
}

static const char *consumer_authorize(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)session_id;
    (void)ctx;
    if (strcmp(kind, "model.generate") == 0) {
        return NULL;
    }
    if (strcmp(kind, "tool.invoke") != 0) {
        return "AGENT_POLICY_DENIED";
    }
    const char *target = arguments == NULL ? NULL
        : px_get_str(arguments, "target");
    if (tool_name != NULL && strcmp(tool_name, "record") == 0
            && target != NULL && strcmp(target, "public") == 0) {
        return NULL;
    }
    return "AGENT_POLICY_DENIED";
}

static const char *const consumer_scope[] = {"record"};

static const char *run_case(PxArena *arena, const char *target,
        PxAgentResult *result, PxCandidateFailure *failure, int *effects) {
    ConsumerState state = {target, 0};
    PxCandidateControls controls;
    px_candidate_controls_init(&controls);
    controls.tool_scope = consumer_scope;
    controls.tool_scope_count = 1;
    PxAgentOptions options = {
        .generate = consumer_model,
        .invoke = consumer_tool,
        .ctx = &state,
        .authorize = consumer_authorize,
        .max_steps = 3,
    };
    const char *error = px_candidate_agent_run(arena, &options, &controls, NULL,
        "record", result, failure);
    *effects = state.effects;
    return error;
}

int main(void) {
    PxArena arena;
    px_arena_init(&arena);
    PxAgentResult result;
    PxCandidateFailure failure;
    int effects = 0;
    const char *error = run_case(&arena, "public", &result, &failure, &effects);
    if (error != NULL || strcmp(result.output, "recorded") != 0 || effects != 1) {
        fprintf(stderr, "installed allow failed: error=%s effects=%d\n",
            error == NULL ? "" : error, effects);
        px_arena_free(&arena);
        return 1;
    }
    error = run_case(&arena, "private", &result, &failure, &effects);
    if (error == NULL || strcmp(error, "AGENT_POLICY_DENIED") != 0
            || effects != 0 || strcmp(failure.operation, "policy.authorize") != 0) {
        fprintf(stderr, "installed deny failed: error=%s effects=%d\n",
            error == NULL ? "" : error, effects);
        px_arena_free(&arena);
        return 1;
    }
    px_arena_free(&arena);
    puts("installed governed consumer passed");
    return 0;
}
