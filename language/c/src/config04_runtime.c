#include "config04_assembly_internal.h"

static bool c4_name_in(const char *const *list, size_t count, const char *name) {
    if (name == NULL || list == NULL) {
        return false;
    }
    for (size_t i = 0; i < count; i++) {
        if (list[i] != NULL && strcmp(list[i], name) == 0) {
            return true;
        }
    }
    return false;
}

PxValue *px_c4_runtime_generate(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    PxConfig04RuntimeState *state = ctx;
    if (state == NULL || state->model.generate == NULL) {
        return NULL;
    }
    return state->model.generate(arena, messages, tools, state->model.ctx);
}

PxValue *px_c4_runtime_invoke(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    PxConfig04RuntimeState *state = ctx;
    if (state == NULL || name == NULL
            || !c4_name_in(state->allowed, state->allowed_count, name)) {
        return NULL;
    }
    for (size_t i = 0; i < state->tool_count; i++) {
        if (state->tools[i].name != NULL
                && strcmp(state->tools[i].name, name) == 0
                && state->tools[i].invoke != NULL) {
            return state->tools[i].invoke(arena, arguments,
                state->tools[i].ctx);
        }
    }
    return NULL;
}

const char *px_c4_runtime_authorize(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    PxConfig04RuntimeState *state = ctx;
    if (state == NULL) {
        return "AGENT_INVALID_OPTIONS";
    }
    if (kind != NULL && strcmp(kind, "tool.invoke") == 0
            && !c4_name_in(state->allowed, state->allowed_count, tool_name)) {
        return "AGENT_TOOL_NOT_ALLOWED";
    }
    if (!state->policy_enabled || state->policy.authorize == NULL) {
        return NULL;
    }
    return state->policy.authorize(kind, session_id, tool_name, arguments,
        state->policy.ctx);
}

void px_c4_assembly_bind_options(PxConfig04Assembly *assembly) {
    PxConfig04RuntimeState *state = px_arena_alloc(&assembly->arena,
        sizeof(*state));
    memset(state, 0, sizeof(*state));
    state->model = assembly->model;
    state->tools = assembly->tools;
    state->tool_count = assembly->tool_count;
    state->policy = assembly->policy;
    state->policy_enabled = assembly->policy_enabled;
    state->allowed = assembly->allowed;
    state->allowed_count = assembly->scope_count;

    PxValue *specs = px_arr(&assembly->arena);
    for (size_t i = 0; i < assembly->scope_count; i++) {
        px_arr_push(&assembly->arena, specs,
            px_tool_spec(&assembly->arena, assembly->allowed[i],
                assembly->allowed[i], NULL, NULL));
    }

    PxAgentOptions *opt = &assembly->options;
    memset(opt, 0, sizeof(*opt));
    opt->generate = px_c4_runtime_generate;
    opt->invoke = px_c4_runtime_invoke;
    opt->ctx = state;
    opt->max_steps = assembly->max_steps;
    opt->authorize = assembly->policy_enabled ? px_c4_runtime_authorize : NULL;
    opt->require_policy = assembly->policy_enabled;
    opt->allowed_tools = assembly->allowed;
    opt->allowed_tools_count = assembly->allowed_count;
    opt->require_tool_scope = true;
    opt->tools = specs;
}

const PxAgentOptions *px_config04_assembly_options(
        const PxConfig04Assembly *assembly) {
    return assembly == NULL ? NULL : &assembly->options;
}

void px_config04_assembly_report(const PxConfig04Assembly *assembly,
        PxConfig04Report *out) {
    if (out == NULL) {
        return;
    }
    memset(out, 0, sizeof(*out));
    if (assembly == NULL) {
        return;
    }
    out->revision = assembly->revision;
    out->mcp_servers = assembly->mcp_active;
    out->mcp_server_count = assembly->mcp_active_count;
    out->skipped_mcp_servers = assembly->mcp_skipped;
    out->skipped_mcp_server_count = assembly->mcp_skipped_count;
    out->extensions = assembly->ext_active;
    out->extension_count = assembly->ext_active_count;
    out->skipped_extensions = assembly->ext_skipped;
    out->skipped_extension_count = assembly->ext_skipped_count;
}

const char *px_config04_assembly_run(PxConfig04Assembly *assembly,
        PxArena *arena, const char *session_id, const char *prompt,
        PxAgentResult *result) {
    (void)session_id;
    if (assembly == NULL || arena == NULL) {
        return "AGENT_INVALID_OPTIONS";
    }
    return px_agent_run(arena, &assembly->options, NULL,
        prompt == NULL ? "" : prompt, result);
}
