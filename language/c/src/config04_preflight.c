#include "config04_assembly_internal.h"

#include <stdio.h>

#define C4_EMPTY_SCOPE "\x01praxo.config04.empty-scope"

static char *arena_text(PxArena *arena, const char *text) {
    return text == NULL ? NULL : px_arena_strdup(arena, text);
}

static char *mcp_path(PxArena *arena, size_t index) {
    char *buf = px_arena_alloc(arena, 48);
    if (buf != NULL) {
        snprintf(buf, 48, "mcpServers.%zu", index);
    }
    return buf;
}

static bool str_in_caps(const char *value, const char *const *caps,
        size_t cap_count) {
    if (value == NULL) {
        return false;
    }
    for (size_t i = 0; i < cap_count; i++) {
        if (caps != NULL && caps[i] != NULL && strcmp(caps[i], value) == 0) {
            return true;
        }
    }
    return false;
}

static bool mcp_caps_subset(const PxValue *requested,
        const PxConfig04MCPBinding *inst) {
    if (!px_c4_is_arr(requested)) {
        return true;
    }
    for (size_t i = 0; i < requested->as.array.len; i++) {
        const PxValue *item = requested->as.array.items[i];
        const char *cap = item != NULL && item->type == PX_STR
            ? item->as.string : NULL;
        if (!str_in_caps(cap, inst->capabilities, inst->capability_count)) {
            return false;
        }
    }
    return true;
}

static bool preflight_mcp(PxConfig04Assembly *assembly, const PxValue *root,
        PxConfig04Plans *plans, PxConfig04DiagBuilder *diag) {
    PxArena *arena = &assembly->arena;
    const PxConfig04Host *host = &assembly->host;
    const PxValue *servers = px_c4_obj_get(root, "mcpServers");
    size_t count = px_c4_is_arr(servers) ? servers->as.array.len : 0;
    plans->mcp_count = 0;
    assembly->mcp_active_count = 0;
    assembly->mcp_skipped_count = 0;
    assembly->mcp_active = px_arena_alloc(arena,
        (count == 0 ? 1 : count) * sizeof(*assembly->mcp_active));
    assembly->mcp_skipped = px_arena_alloc(arena,
        (count == 0 ? 1 : count) * sizeof(*assembly->mcp_skipped));
    plans->mcp = px_arena_alloc(arena,
        (count == 0 ? 1 : count) * sizeof(*plans->mcp));
    if (assembly->mcp_active == NULL || assembly->mcp_skipped == NULL
            || plans->mcp == NULL) {
        return false;
    }
    for (size_t i = 0; i < count; i++) {
        const PxValue *srv = servers->as.array.items[i];
        const char *id = px_c4_str_at(srv, "id");
        const char *binding = px_c4_str_at(srv, "binding");
        const PxValue *reqv = px_c4_obj_get(srv, "required");
        bool required = reqv == NULL || reqv->as.boolean;
        char *path = mcp_path(arena, i);
        PxConfig04MCPBinding inst;
        memset(&inst, 0, sizeof(inst));
        PxConfig04McpLookup status = PX_CONFIG04_MCP_ABSENT;
        if (host->mcp_server != NULL) {
            status = host->mcp_server(id, binding, &inst, host->ctx);
        }
        PxConfig04PathPart parts[3] = {
            {false, 0, "mcpServers"}, {true, i, NULL}, {false, 0, "capabilities"}
        };
        if (status == PX_CONFIG04_MCP_ABSENT) {
            if (required) {
                px_c4_diag_push(diag, "binding", "CONFIG_BINDING_UNRESOLVED",
                    parts, 2);
                return false;
            }
            assembly->mcp_skipped[assembly->mcp_skipped_count++] =
                arena_text(arena, id);
            continue;
        }
        bool matched = status == PX_CONFIG04_MCP_FOUND
            && inst.id != NULL && inst.binding != NULL
            && strcmp(inst.id, id) == 0 && strcmp(inst.binding, binding) == 0
            && mcp_caps_subset(px_c4_obj_get(srv, "capabilities"), &inst);
        if (!matched) {
            px_c4_diag_push(diag, "binding", "CONFIG_BINDING_UNRESOLVED",
                parts, 2);
            return false;
        }
        bool needs_open = inst.owned && host->open_transport != NULL;
        if (needs_open && host->close_transport == NULL) {
            px_c4_diag_push(diag, "binding", "CONFIG_BINDING_UNRESOLVED",
                parts, 2);
            return false;
        }
        PxConfig04McpPlan *plan = &plans->mcp[plans->mcp_count++];
        plan->id = arena_text(arena, id);
        plan->binding = arena_text(arena, binding);
        plan->path = path;
        plan->path_index = i;
        plan->owned = inst.owned;
        assembly->mcp_active[assembly->mcp_active_count++] =
            arena_text(arena, id);
    }
    return true;
}

static bool preflight_extensions(PxConfig04Assembly *assembly,
        const PxValue *root, PxConfig04Plans *plans, PxConfig04DiagBuilder *diag) {
    PxArena *arena = &assembly->arena;
    const PxConfig04Host *host = &assembly->host;
    const PxValue *exts = px_c4_obj_get(root, "extensions");
    size_t count = px_c4_is_arr(exts) ? exts->as.array.len : 0;
    plans->ext_count = 0;
    assembly->ext_active_count = 0;
    assembly->ext_skipped_count = 0;
    assembly->ext_active = px_arena_alloc(arena,
        (count == 0 ? 1 : count) * sizeof(*assembly->ext_active));
    assembly->ext_skipped = px_arena_alloc(arena,
        (count == 0 ? 1 : count) * sizeof(*assembly->ext_skipped));
    plans->ext = px_arena_alloc(arena,
        (count == 0 ? 1 : count) * sizeof(*plans->ext));
    if (assembly->ext_active == NULL || assembly->ext_skipped == NULL
            || plans->ext == NULL) {
        return false;
    }
    PxConfig04PathPart eparts[1] = {{false, 0, "extensions"}};
    bool use_installer = host->extension_plan != NULL;
    if (use_installer && host->extension_verify == NULL
            && host->extension_install == NULL) {
        px_c4_diag_push(diag, "binding", "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED",
            eparts, 1);
        return false;
    }
    for (size_t i = 0; i < count; i++) {
        const PxValue *ext = exts->as.array.items[i];
        const char *id = px_c4_str_at(ext, "id");
        const PxValue *reqv = px_c4_obj_get(ext, "required");
        bool required = reqv == NULL || reqv->as.boolean;
        const PxValue *cfg = px_c4_obj_get(ext, "config");
        if (!use_installer) {
            bool supported = host->extension_supported != NULL
                && host->extension_supported(id, host->ctx);
            if (!supported) {
                if (required) {
                    px_c4_diag_push(diag, "semantics",
                        "CONFIG_EXTENSION_UNSUPPORTED", eparts, 1);
                    return false;
                }
                assembly->ext_skipped[assembly->ext_skipped_count++] =
                    arena_text(arena, id);
                continue;
            }
            px_c4_diag_push(diag, "binding",
                "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", eparts, 1);
            return false;
        }
        PxConfig04ExtensionPlan raw;
        memset(&raw, 0, sizeof(raw));
        if (!host->extension_plan(id, cfg, &raw, host->ctx)) {
            if (required) {
                px_c4_diag_push(diag, "semantics",
                    "CONFIG_EXTENSION_UNSUPPORTED", eparts, 1);
                return false;
            }
            assembly->ext_skipped[assembly->ext_skipped_count++] =
                arena_text(arena, id);
            continue;
        }
        if (raw.id == NULL || strcmp(raw.id, id) != 0
                || host->extension_verify == NULL
                || host->extension_install == NULL
                || host->extension_activate == NULL
                || host->extension_cleanup == NULL) {
            px_c4_diag_push(diag, "binding",
                raw.id == NULL || strcmp(raw.id, id) != 0
                    ? "CONFIG_EXTENSION_UNRESOLVED"
                    : "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED",
                eparts, 1);
            return false;
        }
        PxConfig04ExtensionPlan plan;
        plan.id = arena_text(arena, raw.id);
        plan.version = arena_text(arena, raw.version);
        plan.digest = arena_text(arena, raw.digest);
        if (!host->extension_verify(&plan, host->ctx)) {
            px_c4_diag_push(diag, "binding", "CONFIG_EXTENSION_UNRESOLVED",
                eparts, 1);
            return false;
        }
        PxConfig04ExtPlan *dst = &plans->ext[plans->ext_count++];
        dst->id = plan.id;
        dst->plan = plan;
    }
    return true;
}

static bool preflight_agent(PxConfig04Assembly *assembly, const PxValue *root,
        PxConfig04DiagBuilder *diag) {
    PxArena *arena = &assembly->arena;
    const PxConfig04Host *host = &assembly->host;
    const PxValue *agent = px_c4_obj_get(root, "agent");
    const PxValue *model_node = px_c4_obj_get(agent, "model");
    PxConfig04ModelHints hints;
    memset(&hints, 0, sizeof(hints));
    hints.base_url = px_c4_str_at(model_node, "baseUrl");
    hints.credential_env = px_c4_str_at(
        px_c4_obj_get(model_node, "credentials"), "apiKeyEnv");
    long long timeout_ms = 0;
    if (px_c4_int_range(px_c4_obj_get(model_node, "timeoutMs"), 1,
            2147483647LL, &timeout_ms)) {
        hints.timeout_ms = (int)timeout_ms;
    }
    PxConfig04Model model;
    memset(&model, 0, sizeof(model));
    bool mok = host->model != NULL
        && host->model(px_c4_str_at(model_node, "adapter"),
            px_c4_str_at(model_node, "model"), &hints, &model, host->ctx);
    PxConfig04PathPart mparts[2] = {{false, 0, "agent"}, {false, 0, "model"}};
    if (!mok || model.generate == NULL) {
        px_c4_diag_push(diag, "binding", "CONFIG_BINDING_UNRESOLVED",
            mparts, 2);
        return false;
    }
    assembly->model = model;

    const PxValue *tools = px_c4_obj_get(agent, "tools");
    size_t tcount = px_c4_is_arr(tools) ? tools->as.array.len : 0;
    assembly->tools = px_arena_alloc(arena,
        (tcount == 0 ? 1 : tcount) * sizeof(*assembly->tools));
    if (assembly->tools == NULL) {
        return false;
    }
    assembly->tool_count = tcount;
    for (size_t i = 0; i < tcount; i++) {
        const PxValue *t = tools->as.array.items[i];
        const char *name = px_c4_str_at(t, "name");
        const char *binding = px_c4_str_at(t, "binding");
        PxConfig04Tool tb;
        memset(&tb, 0, sizeof(tb));
        bool tok = host->tool != NULL
            && host->tool(name, binding, &tb, host->ctx);
        if (!tok || tb.invoke == NULL
                || (tb.name != NULL && strcmp(tb.name, name) != 0)) {
            PxConfig04PathPart tparts[2] = {
                {false, 0, "agent"}, {false, 0, "tools"}
            };
            px_c4_diag_push(diag, "binding", "CONFIG_BINDING_UNRESOLVED",
                tparts, 2);
            return false;
        }
        assembly->tools[i].name = arena_text(arena, name);
        assembly->tools[i].invoke = tb.invoke;
        assembly->tools[i].ctx = tb.ctx;
    }

    const PxValue *gov = px_c4_obj_get(agent, "governance");
    const PxValue *policy_node = px_c4_obj_get(gov, "policy");
    const char *mode = px_c4_str_at(policy_node, "mode");
    assembly->policy_enabled = mode != NULL && strcmp(mode, "required") == 0;
    if (assembly->policy_enabled) {
        PxConfig04Policy pol;
        memset(&pol, 0, sizeof(pol));
        bool pok = host->policy != NULL
            && host->policy(px_c4_str_at(policy_node, "binding"), &pol,
                host->ctx);
        if (!pok || pol.authorize == NULL) {
            PxConfig04PathPart pparts[3] = {
                {false, 0, "agent"}, {false, 0, "governance"},
                {false, 0, "policy"}
            };
            px_c4_diag_push(diag, "binding", "CONFIG_BINDING_UNRESOLVED",
                pparts, 3);
            return false;
        }
        assembly->policy = pol;
    }

    const PxValue *scope = px_c4_obj_get(gov, "toolScope");
    const char *smode = px_c4_str_at(scope, "mode");
    size_t scope_count = 0;
    const char **allowed = px_arena_alloc(arena,
        ((tcount == 0 ? 1 : tcount) > 1 ? tcount : 1) * sizeof(*allowed));
    if (allowed == NULL) {
        return false;
    }
    if (smode != NULL && strcmp(smode, "named") == 0) {
        const PxValue *names = px_c4_obj_get(scope, "names");
        scope_count = px_c4_is_arr(names) ? names->as.array.len : 0;
        allowed = px_arena_alloc(arena,
            (scope_count == 0 ? 1 : scope_count) * sizeof(*allowed));
        if (allowed == NULL) {
            return false;
        }
        for (size_t i = 0; i < scope_count; i++) {
            allowed[i] = arena_text(arena,
                names->as.array.items[i]->as.string);
        }
    } else if (smode != NULL && strcmp(smode, "all-registered") == 0) {
        scope_count = tcount;
        for (size_t i = 0; i < scope_count; i++) {
            allowed[i] = assembly->tools[i].name;
        }
    }
    assembly->scope_count = scope_count;
    assembly->allowed = allowed;
    assembly->allowed_count = scope_count == 0 ? 1 : scope_count;
    if (scope_count == 0) {
        allowed[0] = C4_EMPTY_SCOPE;
    }
    return true;
}

bool px_c4_preflight(PxConfig04Assembly *assembly, const PxValue *root,
        const PxConfig04LoadOptions *options, PxConfig04Plans *plans,
        PxConfig04DiagBuilder *diag) {
    memset(plans, 0, sizeof(*plans));
    const char *contract = px_c4_str_at(root, "contractVersion");
    if (contract == NULL || strcmp(contract, PRAXO_CONFIG04_CONTRACT_VERSION) != 0) {
        px_c4_diag_simple(diag, "semantics", "CONFIG_CONTRACT_UNSUPPORTED",
            "contractVersion");
        return false;
    }
    long long limit = 8;
    const PxValue *limits = px_c4_obj_get(px_c4_obj_get(root, "agent"), "limits");
    if (limits != NULL) {
        px_c4_int_range(px_c4_obj_get(limits, "maxSteps"), 1, 2147483647LL,
            &limit);
    }
    int ceiling = options->max_steps_ceiling;
    if (ceiling < 0) {
        px_c4_diag_simple(diag, "semantics", "CONFIG_HOST_LIMIT_INVALID",
            "agent.limits.maxSteps");
        return false;
    }
    if (ceiling > 0 && limit > ceiling) {
        px_c4_diag_simple(diag, "semantics", "CONFIG_LIMIT_EXCEEDS_CEILING",
            "agent.limits.maxSteps");
        return false;
    }
    assembly->max_steps = (int)limit;

    const PxValue *reqs = px_c4_obj_get(px_c4_obj_get(root, "agent"),
        "requirements");
    if (px_c4_is_arr(reqs)) {
        for (size_t i = 0; i < reqs->as.array.len; i++) {
            const char *r = reqs->as.array.items[i]->as.string;
            if (!px_c4_host_supports(&assembly->host, r)) {
                px_c4_diag_simple(diag, "semantics",
                    "CONFIG_CAPABILITY_UNSUPPORTED", "agent.requirements");
                return false;
            }
        }
    }
    if (!preflight_mcp(assembly, root, plans, diag)) {
        return false;
    }
    if (!preflight_extensions(assembly, root, plans, diag)) {
        return false;
    }
    return preflight_agent(assembly, root, diag);
}
