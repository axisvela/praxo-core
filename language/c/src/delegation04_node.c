#include "delegation04_internal.h"

#include <stdlib.h>

static const char **d4_copy_list(PxArena *arena, const char *const *items,
        size_t count) {
    if (count == 0) {
        return NULL;
    }
    const char **out = px_arena_alloc(arena, count * sizeof(*out));
    if (out == NULL) {
        return NULL;
    }
    for (size_t i = 0; i < count; i++) {
        out[i] = px_arena_strdup(arena, items[i]);
    }
    return out;
}

PxDeleg04Node *px_d4_node_create(PxDeleg04Manager *m, PxDeleg04Node *parent,
        const char *id, const PxDeleg04RootConfig *config,
        const char *const *tools, size_t tool_count,
        const char *const *delegable, size_t delegable_count,
        const char *const *ceiling, size_t ceiling_count,
        const char *const *denied, size_t denied_count,
        PxDeleg04PolicyFn additional_policy,
        void *additional_policy_ctx) {
    PxDeleg04Node *node = calloc(1, sizeof(*node));
    if (node == NULL) {
        return NULL;
    }
    px_arena_init(&node->arena);
    node->manager = m;
    node->parent = parent;
    node->depth = parent == NULL ? 0 : parent->depth + 1;
    atomic_init(&node->cancelled, parent != NULL && parent->policy_error);
    atomic_store(&node->cancelled, false);
    node->policy_error = parent != NULL ? parent->policy_error
        : (config != NULL && config->policy_error);
    node->max_steps = parent != NULL ? parent->max_steps
        : (config != NULL && config->max_steps > 0 ? config->max_steps : 8);
    node->node_id = px_arena_strdup(&node->arena, id == NULL ? "" : id);
    node->tools = d4_copy_list(&node->arena, tools, tool_count);
    node->tool_count = tool_count;
    node->delegable = d4_copy_list(&node->arena, delegable, delegable_count);
    node->delegable_count = delegable_count;
    node->ceiling = d4_copy_list(&node->arena, ceiling, ceiling_count);
    node->ceiling_count = ceiling_count;

    size_t inherited_denied = parent == NULL ? 0 : parent->denied_count;
    size_t total_denied = inherited_denied + denied_count;
    const char **denied_items = total_denied == 0 ? NULL
        : px_arena_alloc(&node->arena, total_denied * sizeof(*denied_items));
    if (total_denied > 0 && denied_items == NULL) {
        px_arena_free(&node->arena);
        free(node);
        return NULL;
    }
    for (size_t i = 0; i < inherited_denied; i++) {
        denied_items[i] = px_arena_strdup(&node->arena, parent->denied[i]);
    }
    for (size_t i = 0; i < denied_count; i++) {
        denied_items[inherited_denied + i] =
            px_arena_strdup(&node->arena, denied[i]);
    }
    node->denied = denied_items;
    node->denied_count = total_denied;

    size_t inherited_policies = parent == NULL ? 0 : parent->policy_count;
    bool has_extra = additional_policy != NULL;
    size_t total_policies = inherited_policies + (has_extra ? 1 : 0);
    if (total_policies > 0) {
        node->policies = px_arena_alloc(&node->arena,
            total_policies * sizeof(*node->policies));
        if (node->policies == NULL) {
            px_arena_free(&node->arena);
            free(node);
            return NULL;
        }
        for (size_t i = 0; i < inherited_policies; i++) {
            node->policies[i] = parent->policies[i];
        }
        if (has_extra) {
            node->policies[inherited_policies].fn = additional_policy;
            node->policies[inherited_policies].ctx = additional_policy_ctx;
        }
        node->policy_count = total_policies;
    }
    node->next = m->nodes;
    m->nodes = node;
    return node;
}

bool px_deleg04_node_is_cancelled(const PxDeleg04Node *node) {
    for (const PxDeleg04Node *current = node; current != NULL;
            current = current->parent) {
        if (atomic_load(&current->cancelled)) {
            return true;
        }
    }
    return false;
}

int px_deleg04_node_depth(const PxDeleg04Node *node) {
    return node == NULL ? -1 : node->depth;
}

void px_d4_cancel_subtree_locked(PxDeleg04Manager *m, PxDeleg04Node *node) {
    if (m == NULL || node == NULL) {
        return;
    }
    atomic_store(&node->cancelled, true);
    bool changed = true;
    while (changed) {
        changed = false;
        for (PxDeleg04Node *item = m->nodes; item != NULL; item = item->next) {
            if (!atomic_load(&item->cancelled) && item->parent != NULL
                    && atomic_load(&item->parent->cancelled)) {
                atomic_store(&item->cancelled, true);
                changed = true;
            }
        }
    }
}

const char *px_deleg04_node_cancel(PxDeleg04Node *node) {
    if (node == NULL || node->manager == NULL) {
        return "parent-denied";
    }
    PxDeleg04Manager *m = node->manager;
    px_sync04_lock(&m->mu);
    px_d4_cancel_subtree_locked(m, node);
    px_d4_release_canceled_locked(m);
    px_d4_sweep_cancelled_tasks_locked(m);
    px_sync04_unlock(&m->mu);
    return "cancelled";
}

static bool d4_tool_in_scope(const PxDeleg04Node *node, const char *tool_name) {
    return px_d4_str_in(node->tools, node->tool_count, tool_name);
}

static const char *d4_call_hooks(PxDeleg04Node *node, const char *kind,
        const char *tool_name, PxValue *arguments) {
    for (size_t i = 0; i < node->policy_count; i++) {
        if (node->policies[i].fn == NULL) {
            continue;
        }
        PxArena arena;
        px_arena_init(&arena);
        PxValue *owned = arguments == NULL ? px_obj(&arena)
            : px_d4_clone_value(&arena, arguments);
        const char *result = node->policies[i].fn(kind, tool_name, owned,
            node->policies[i].ctx);
        px_arena_free(&arena);
        if (result == NULL || result[0] == '\0') {
            continue;
        }
        if (strcmp(result, "policy-denied") == 0
                || strcmp(result, "AGENT_POLICY_DENIED") == 0) {
            return "policy-denied";
        }
        return "policy-error";
    }
    return NULL;
}

const char *px_deleg04_node_authorize(PxDeleg04Node *node, const char *unit,
        const char *tool_name, PxValue *arguments) {
    if (node == NULL) {
        return "parent-denied";
    }
    if (px_deleg04_node_is_cancelled(node)) {
        return "cancelled";
    }
    int idx = px_d4_unit_index(unit);
    bool is_tool = idx == 2 || (unit != NULL
        && strcmp(unit, "tool.invoke") == 0);
    if (idx < 0 && !is_tool) {
        return "unit-denied";
    }
    if (is_tool) {
        if (!d4_tool_in_scope(node, tool_name)) {
            return "scope-denied";
        }
        if (node->policy_error) {
            return "policy-error";
        }
        if (px_d4_str_in(node->denied, node->denied_count, tool_name)) {
            return "policy-denied";
        }
        return d4_call_hooks(node, "tool.invoke", tool_name, arguments);
    }
    if (node->policy_error) {
        return "policy-error";
    }
    return d4_call_hooks(node, "model.generate", NULL, arguments);
}

typedef struct {
    PxDeleg04Node *node;
    bool tool_failed;
} D4AgentCtx;

static PxValue *d4_agent_generate(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    D4AgentCtx *state = ctx;
    if (state == NULL || state->node == NULL
            || state->node->manager == NULL
            || state->node->manager->generate == NULL
            || state->tool_failed) {
        return NULL;
    }
    const char *error = px_d4_consume_model(state->node);
    if (error != NULL) {
        return NULL;
    }
    PxDeleg04Manager *m = state->node->manager;
    return m->generate(arena, messages, tools, m->model_ctx);
}

static const char *d4_agent_authorize(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)session_id;
    D4AgentCtx *state = ctx;
    if (state == NULL || state->node == NULL) {
        return "parent-denied";
    }
    return px_deleg04_node_authorize(state->node, kind, tool_name, arguments);
}

static const char *d4_agent_tool_error(const char *name, PxValue *arguments,
        void *ctx) {
    D4AgentCtx *state = ctx;
    if (state == NULL || state->node == NULL) {
        return "parent-denied";
    }
    const char *error = px_d4_consume_tool(state->node, name, arguments);
    if (error == NULL) {
        return NULL;
    }
    if (strcmp(error, "cancelled") == 0) {
        return "AGENT_CANCELLED";
    }
    return error;
}

static PxValue *d4_agent_invoke(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    D4AgentCtx *state = ctx;
    if (state == NULL || state->node == NULL
            || state->node->manager == NULL) {
        return NULL;
    }
    PxDeleg04Manager *m = state->node->manager;
    if (m->invoke == NULL) {
        return px_d4_clone_value(arena, arguments);
    }
    PxValue *result = m->invoke(arena, name, arguments, m->tool_ctx);
    if (result == NULL) {
        state->tool_failed = true;
        return px_null(arena);
    }
    return result;
}

static int d4_agent_cancelled(void *ctx) {
    D4AgentCtx *state = ctx;
    if (state == NULL || state->node == NULL) {
        return 0;
    }
    return px_deleg04_node_is_cancelled(state->node) ? 1 : 0;
}

const char *px_deleg04_node_run(PxDeleg04Node *node, PxArena *arena,
        const char *prompt, PxAgentResult *result) {
    if (node == NULL || arena == NULL) {
        return "AGENT_INVALID_OPTIONS";
    }
    if (px_deleg04_node_is_cancelled(node)) {
        return "AGENT_CANCELLED";
    }
    PxDeleg04Manager *m = node->manager;
    D4AgentCtx ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.node = node;
    PxAgentOptions options;
    memset(&options, 0, sizeof(options));
    options.generate = d4_agent_generate;
    options.invoke = d4_agent_invoke;
    options.tool_error = d4_agent_tool_error;
    options.authorize = d4_agent_authorize;
    options.cancelled = d4_agent_cancelled;
    options.ctx = &ctx;
    options.max_steps = node->max_steps > 0 ? node->max_steps : 8;
    options.require_policy = true;
    options.require_tool_scope = true;
    const char *empty_scope = "\x01praxo.deleg04.empty-scope";
    if (node->tool_count > 0) {
        options.allowed_tools = node->tools;
        options.allowed_tools_count = node->tool_count;
    } else {
        options.allowed_tools = &empty_scope;
        options.allowed_tools_count = 1;
    }
    PxValue *specs = px_arr(arena);
    for (size_t i = 0; i < node->tool_count; i++) {
        px_arr_push(arena, specs,
            px_tool_spec(arena, node->tools[i], node->tools[i], NULL, NULL));
    }
    options.tools = specs;
    const char *error = px_agent_run(arena, &options, NULL,
        prompt == NULL ? "" : prompt, result);
    if (error == NULL && ctx.tool_failed) {
        return "TOOL_INVOCATION_FAILED";
    }
    (void)m;
    return error;
}

bool px_deleg04_node_usage(const PxDeleg04Node *node, long long *child_runs,
        long long *model_calls, long long *tool_calls, long long *effects) {
    if (node == NULL || node->manager == NULL) {
        return false;
    }
    PxDeleg04Manager *m = node->manager;
    px_sync04_lock(&m->mu);
    if (child_runs != NULL) {
        *child_runs = m->used[0];
    }
    if (model_calls != NULL) {
        *model_calls = m->used[1];
    }
    if (tool_calls != NULL) {
        *tool_calls = m->used[2];
    }
    if (effects != NULL) {
        *effects = m->effects;
    }
    px_sync04_unlock(&m->mu);
    return true;
}
