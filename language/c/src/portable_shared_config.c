#include "portable_shared_internal.h"

typedef struct {
    PxSharedModelBinding model;
    PxSharedToolBinding *tools;
    size_t tool_count;
    PxSharedPolicyBinding policy;
} SharedRuntime;

static const char EMPTY_SCOPE[] = "\x01praxo.portable.empty-scope";

static const char *declared_binding(const PxValue *tools, const char *name) {
    if (!px_shared_is_arr(tools)) {
        return NULL;
    }
    for (size_t index = 0; index < tools->as.array.len; index++) {
        const char *other =
            px_shared_text_at(tools->as.array.items[index], "name");
        if (other != NULL && strcmp(other, name) == 0) {
            return px_shared_text_at(tools->as.array.items[index], "binding");
        }
    }
    return NULL;
}

static PxValue *shared_generate(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx) {
    SharedRuntime *runtime = ctx;
    return runtime->model.generate(arena, messages, tools, runtime->model.ctx);
}

static PxValue *shared_invoke(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    SharedRuntime *runtime = ctx;
    for (size_t index = 0; index < runtime->tool_count; index++) {
        if (runtime->tools[index].name != NULL
                && strcmp(runtime->tools[index].name, name) == 0) {
            return runtime->tools[index].invoke(arena, name, arguments,
                runtime->tools[index].ctx);
        }
    }
    return NULL;
}

static const char *shared_authorize(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    SharedRuntime *runtime = ctx;
    if (runtime->policy.authorize == NULL) {
        return NULL;
    }
    return runtime->policy.authorize(kind, session_id, tool_name, arguments,
        runtime->policy.ctx);
}

static void cleanup_plans(const PxSharedBindings *bindings,
        PxSharedExtensionPlan *plans, size_t count) {
    if (bindings == NULL || bindings->extension_cleanup == NULL) {
        return;
    }
    for (size_t index = count; index > 0; index--) {
        (void)bindings->extension_cleanup(&plans[index - 1], bindings->ctx);
    }
}

bool px_shared_config_load(PxArena *arena, const char *text,
        const PxSharedBindings *bindings, const PxSharedLoadOptions *options,
        PxAgentOptions *out_options, PxSharedAssemblyReport *out_report,
        PxSharedDiagnosticList *diagnostics) {
    if (out_options != NULL) {
        memset(out_options, 0, sizeof(*out_options));
    }
    if (out_report != NULL) {
        memset(out_report, 0, sizeof(*out_report));
    }
    PxValue *root = NULL;
    bool allow = options != NULL && options->host_allow_no_policy;
    if (!px_shared_validate_document(arena, text, allow, &root, diagnostics)) {
        return false;
    }
    if (out_options == NULL) {
        if (diagnostics != NULL) {
            diagnostics->items = NULL;
            diagnostics->len = 0;
        }
        return false;
    }
    PxSharedDiagBuilder diag;
    px_shared_diag_init(&diag, arena);
    bool ok = false;
    const PxValue *agent = px_shared_obj_get(root, "agent");
    const char *contract = px_shared_text_at(root, "contractVersion");
    if (contract == NULL
            || strcmp(contract, PX_SHARED_CONFIG_CONTRACT_VERSION) != 0) {
        px_shared_diag_add(&diag, "assembly", "CONFIG_CONTRACT_UNSUPPORTED",
            "contractVersion");
        goto done;
    }
    long long steps = PX_SHARED_CONFIG_DEFAULT_MAX_STEPS;
    const PxValue *limits = px_shared_obj_get(agent, "limits");
    if (limits != NULL) {
        long long value = 0;
        if (px_shared_int_at(limits, "maxSteps", &value)) {
            steps = value;
        }
    }
    int ceiling = options == NULL ? 0 : options->max_steps_ceiling;
    if (ceiling > 0 && steps > ceiling) {
        px_shared_diag_add(&diag, "assembly", "CONFIG_MAX_STEPS_CEILING",
            "agent.limits.maxSteps");
        goto done;
    }
    const PxValue *mcp_servers = px_shared_obj_get(root, "mcpServers");
    size_t mcp_count = px_shared_is_arr(mcp_servers) ? mcp_servers->as.array.len : 0;
    const char **mcp_active = mcp_count > 0
        ? px_arena_alloc(arena, mcp_count * sizeof(*mcp_active)) : NULL;
    const char **mcp_skipped = mcp_count > 0
        ? px_arena_alloc(arena, mcp_count * sizeof(*mcp_skipped)) : NULL;
    size_t mcp_active_count = 0;
    size_t mcp_skipped_count = 0;
    if (mcp_count > 0 && (mcp_active == NULL || mcp_skipped == NULL)) {
        px_shared_diag_add(&diag, "binding", "CONFIG_BINDING_UNRESOLVED", "mcpServers");
        goto done;
    }
    for (size_t index = 0; index < mcp_count; index++) {
        const PxValue *server = mcp_servers->as.array.items[index];
        const char *id = px_shared_text_at(server, "id");
        const char *binding = px_shared_text_at(server, "binding");
        const PxValue *required_value = px_shared_obj_get(server, "required");
        bool required = required_value == NULL || required_value->as.boolean;
        PxSharedMCPServerBinding instance;
        memset(&instance, 0, sizeof(instance));
        bool matched = bindings != NULL && bindings->mcp_server != NULL
            && bindings->mcp_server(id, binding, &instance, bindings->ctx)
            && instance.id != NULL && instance.binding != NULL
            && strcmp(instance.id, id) == 0 && strcmp(instance.binding, binding) == 0;
        if (!matched) {
            if (required) {
                px_shared_diag_add(&diag, "binding", "CONFIG_BINDING_UNRESOLVED", "mcpServers");
                goto done;
            }
            mcp_skipped[mcp_skipped_count++] = id;
            continue;
        }
        const PxValue *requested_caps = px_shared_obj_get(server, "capabilities");
        bool missing = false;
        if (px_shared_is_arr(requested_caps)) {
            for (size_t cap = 0; cap < requested_caps->as.array.len; cap++) {
                const char *wanted = requested_caps->as.array.items[cap]->as.string;
                bool found = false;
                for (size_t have = 0; have < instance.capability_count; have++) {
                    if (strcmp(instance.capabilities[have], wanted) == 0) {
                        found = true;
                        break;
                    }
                }
                if (!found) { missing = true; break; }
            }
        }
        if (missing) {
            if (required) {
                px_shared_diag_add(&diag, "binding", "CONFIG_BINDING_UNRESOLVED", "mcpServers.capabilities");
                goto done;
            }
            mcp_skipped[mcp_skipped_count++] = id;
            continue;
        }
        mcp_active[mcp_active_count++] = id;
    }
    const PxValue *requirements = px_shared_obj_get(agent, "requirements");
    if (px_shared_is_arr(requirements)) {
        for (size_t index = 0; index < requirements->as.array.len; index++) {
            const char *id = requirements->as.array.items[index]->as.string;
            if (bindings == NULL || bindings->capability == NULL
                    || !bindings->capability(id, bindings->ctx)) {
                px_shared_diag_add(&diag, "assembly",
                    "CONFIG_CAPABILITY_UNSUPPORTED", "agent.requirements");
                goto done;
            }
        }
    }
    const PxValue *extensions = px_shared_obj_get(root, "extensions");
    size_t extension_count =
        px_shared_is_arr(extensions) ? extensions->as.array.len : 0;
    const char **active = NULL;
    const char **skipped = NULL;
    const char **resolved_ids = NULL;
    const PxValue **resolved_configs = NULL;
    PxSharedExtensionPlan *plans = NULL;
    size_t active_count = 0;
    size_t skipped_count = 0;
    size_t resolved_count = 0;
    bool use_installer = bindings != NULL && bindings->extension_plan != NULL;
    if (extension_count > 0) {
        active = px_arena_alloc(arena, extension_count * sizeof(*active));
        skipped = px_arena_alloc(arena, extension_count * sizeof(*skipped));
        resolved_ids = px_arena_alloc(arena, extension_count * sizeof(*resolved_ids));
        resolved_configs = px_arena_alloc(arena,
            extension_count * sizeof(*resolved_configs));
        plans = use_installer
            ? px_arena_alloc(arena, extension_count * sizeof(*plans)) : NULL;
        if (active == NULL || skipped == NULL || resolved_ids == NULL
                || resolved_configs == NULL
                || (use_installer && plans == NULL)) {
            px_shared_diag_add(&diag, "assembly", "CONFIG_BINDING_UNRESOLVED",
                "extensions");
            goto done;
        }
        for (size_t index = 0; index < extension_count; index++) {
            const PxValue *extension = extensions->as.array.items[index];
            const char *id = px_shared_text_at(extension, "id");
            const PxValue *required_value =
                px_shared_obj_get(extension, "required");
            bool required =
                required_value == NULL || required_value->as.boolean;
            const PxValue *extension_config =
                px_shared_obj_get(extension, "config");
            if (use_installer) {
                PxSharedExtensionPlan *plan = &plans[resolved_count];
                memset(plan, 0, sizeof(*plan));
                if (!bindings->extension_plan(id, extension_config, plan,
                        bindings->ctx)) {
                    if (required) {
                        px_shared_diag_add(&diag, "semantics",
                            "CONFIG_EXTENSION_UNSUPPORTED", "extensions");
                        goto done;
                    }
                    skipped[skipped_count++] = id;
                    continue;
                }
                if (plan->id == NULL || strcmp(plan->id, id) != 0) {
                    px_shared_diag_add(&diag, "assembly",
                        "CONFIG_EXTENSION_UNRESOLVED", "extensions");
                    goto done;
                }
                resolved_ids[resolved_count] = id;
                resolved_configs[resolved_count] = extension_config;
                resolved_count++;
                continue;
            }
            bool supported = bindings != NULL
                && bindings->extension_supported != NULL
                && bindings->extension_supported(id, bindings->ctx);
            if (!supported) {
                if (required) {
                    px_shared_diag_add(&diag, "semantics",
                        "CONFIG_EXTENSION_UNSUPPORTED", "extensions");
                    goto done;
                }
                skipped[skipped_count++] = id;
                continue;
            }
            resolved_ids[resolved_count] = id;
            resolved_configs[resolved_count] = extension_config;
            resolved_count++;
        }
    }
    PxSharedModelBinding model;
    memset(&model, 0, sizeof(model));
    const PxValue *model_node = px_shared_obj_get(agent, "model");
    PxSharedModelHints hints;
    memset(&hints, 0, sizeof(hints));
    hints.base_url = px_shared_text_at(model_node, "baseUrl");
    hints.credential_env = px_shared_text_at(
        px_shared_obj_get(model_node, "credentials"), "apiKeyEnv");
    long long timeout_ms = 0;
    if (px_shared_int_at(model_node, "timeoutMs", &timeout_ms)) {
        hints.timeout_ms = (int)timeout_ms;
    }
    bool model_bound = false;
    if (bindings != NULL && bindings->model_with_hints != NULL) {
        model_bound = bindings->model_with_hints(
            px_shared_text_at(model_node, "adapter"),
            px_shared_text_at(model_node, "model"), &hints, &model,
            bindings->ctx);
    } else if (bindings != NULL && bindings->model != NULL) {
        model_bound = bindings->model(
            px_shared_text_at(model_node, "adapter"),
            px_shared_text_at(model_node, "model"), &model, bindings->ctx);
    }
    if (!model_bound || model.generate == NULL) {
        px_shared_diag_add(&diag, "assembly", "CONFIG_BINDING_UNRESOLVED",
            "agent.model");
        goto done;
    }
    const PxValue *governance = px_shared_obj_get(agent, "governance");
    const PxValue *policy = px_shared_obj_get(governance, "policy");
    const char *policy_mode = px_shared_text_at(policy, "mode");
    bool policy_required =
        policy_mode != NULL && strcmp(policy_mode, "required") == 0;
    PxSharedPolicyBinding policy_binding;
    memset(&policy_binding, 0, sizeof(policy_binding));
    if (policy_required) {
        if (bindings->policy == NULL
                || !bindings->policy(px_shared_text_at(policy, "binding"),
                    &policy_binding, bindings->ctx)
                || policy_binding.authorize == NULL) {
            px_shared_diag_add(&diag, "assembly", "CONFIG_BINDING_UNRESOLVED",
                "agent.governance.policy");
            goto done;
        }
    }
    const PxValue *tools = px_shared_obj_get(agent, "tools");
    const PxValue *scope = px_shared_obj_get(governance, "toolScope");
    const char *scope_mode = px_shared_text_at(scope, "mode");
    size_t allowed_count = 0;
    if (scope_mode != NULL && strcmp(scope_mode, "named") == 0) {
        allowed_count = px_shared_obj_get(scope, "names")->as.array.len;
    } else if (scope_mode != NULL
            && strcmp(scope_mode, "all-registered") == 0) {
        allowed_count =
            px_shared_is_arr(tools) ? tools->as.array.len : 0;
    } else if (scope_mode == NULL || strcmp(scope_mode, "none") != 0) {
        px_shared_diag_add(&diag, "assembly", "CONFIG_SCHEMA_INVALID",
            "agent.governance.toolScope");
        goto done;
    }
    size_t capacity = allowed_count == 0 ? 1 : allowed_count;
    const char **allowed =
        px_arena_alloc(arena, capacity * sizeof(*allowed));
    PxSharedToolBinding *bound = allowed_count == 0 ? NULL
        : px_arena_alloc(arena, allowed_count * sizeof(*bound));
    if (allowed == NULL || (allowed_count > 0 && bound == NULL)) {
        px_shared_diag_add(&diag, "assembly", "CONFIG_BINDING_UNRESOLVED",
            "agent.tools");
        goto done;
    }
    if (scope_mode != NULL && strcmp(scope_mode, "named") == 0) {
        const PxValue *names = px_shared_obj_get(scope, "names");
        for (size_t index = 0; index < allowed_count; index++) {
            allowed[index] = names->as.array.items[index]->as.string;
        }
    } else if (scope_mode != NULL
            && strcmp(scope_mode, "all-registered") == 0) {
        for (size_t index = 0; index < allowed_count; index++) {
            allowed[index] =
                px_shared_text_at(tools->as.array.items[index], "name");
        }
    }
    for (size_t index = 0; index < allowed_count; index++) {
        const char *name = allowed[index];
        PxSharedToolBinding entry;
        memset(&entry, 0, sizeof(entry));
        if (bindings->tool == NULL
                || !bindings->tool(name, declared_binding(tools, name),
                    &entry, bindings->ctx)
                || entry.invoke == NULL
                || (entry.name != NULL && strcmp(entry.name, name) != 0)) {
            px_shared_diag_add(&diag, "assembly", "CONFIG_BINDING_UNRESOLVED",
                "agent.tools");
            goto done;
        }
        entry.name = name;
        bound[index] = entry;
    }
    size_t scope_count = allowed_count;
    if (scope_count == 0) {
        allowed[0] = EMPTY_SCOPE;
        scope_count = 1;
    }
    SharedRuntime *runtime = px_arena_alloc(arena, sizeof(*runtime));
    if (runtime == NULL) {
        px_shared_diag_add(&diag, "assembly", "CONFIG_BINDING_UNRESOLVED",
            "agent");
        goto done;
    }
    size_t applied_count = 0;
    for (size_t index = 0; index < resolved_count; index++) {
        if (use_installer) {
            if (bindings->extension_install == NULL
                    || !bindings->extension_install(&plans[index],
                        bindings->ctx)) {
                cleanup_plans(bindings, plans, applied_count);
                px_shared_diag_add(&diag, "assembly",
                    "CONFIG_EXTENSION_UNRESOLVED", "extensions");
                goto done;
            }
            if (bindings->extension_activate == NULL
                    || !bindings->extension_activate(&plans[index],
                        bindings->ctx)) {
                applied_count++;
                cleanup_plans(bindings, plans, applied_count);
                px_shared_diag_add(&diag, "assembly",
                    "CONFIG_EXTENSION_UNRESOLVED", "extensions");
                goto done;
            }
            applied_count++;
        } else if (bindings->extension_resolve != NULL
                && !bindings->extension_resolve(resolved_ids[index],
                    resolved_configs[index], bindings->ctx)) {
            px_shared_diag_add(&diag, "assembly",
                "CONFIG_EXTENSION_UNRESOLVED", "extensions");
            goto done;
        }
        active[active_count++] = resolved_ids[index];
    }
    runtime->model = model;
    runtime->tools = bound;
    runtime->tool_count = allowed_count;
    runtime->policy = policy_binding;
    out_options->generate = shared_generate;
    out_options->invoke = shared_invoke;
    out_options->ctx = runtime;
    out_options->max_steps = (int)steps;
    out_options->authorize = policy_required ? shared_authorize : NULL;
    out_options->require_policy = policy_required;
    out_options->allowed_tools = (const char *const *)allowed;
    out_options->allowed_tools_count = scope_count;
    out_options->require_tool_scope = true;
    if (out_report != NULL) {
        out_report->extensions = (const char *const *)active;
        out_report->extension_count = active_count;
        out_report->skipped_extensions = (const char *const *)skipped;
        out_report->skipped_extension_count = skipped_count;
        out_report->mcp_servers = (const char *const *)mcp_active;
        out_report->mcp_server_count = mcp_active_count;
        out_report->skipped_mcp_servers = (const char *const *)mcp_skipped;
        out_report->skipped_mcp_server_count = mcp_skipped_count;
    }
    ok = true;
done:
    px_shared_diag_publish(&diag, diagnostics);
    return ok && diag.len == 0;
}
