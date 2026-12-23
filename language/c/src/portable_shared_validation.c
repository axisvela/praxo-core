#include "portable_shared_internal.h"

#include "json_strict.h"

static size_t nesting_depth(const char *text) {
    bool in_string = false;
    bool escaped = false;
    size_t depth = 0;
    size_t deepest = 0;
    for (size_t index = 0; text[index] != '\0'; index++) {
        char ch = text[index];
        if (in_string) {
            if (escaped) {
                escaped = false;
            } else if (ch == '\\') {
                escaped = true;
            } else if (ch == '"') {
                in_string = false;
            }
            continue;
        }
        if (ch == '"') {
            in_string = true;
        } else if (ch == '{' || ch == '[') {
            depth++;
            if (depth > deepest) {
                deepest = depth;
            }
        } else if ((ch == '}' || ch == ']') && depth > 0) {
            depth--;
        }
    }
    return deepest;
}

static bool parse_document(PxArena *arena, const char *text, PxValue **out,
        PxSharedDiagBuilder *diag) {
    if (text == NULL) {
        px_shared_diag_add(diag, "parse", "CONFIG_JSON_INVALID", "config");
        return false;
    }
    if (strlen(text) > PX_SHARED_CONFIG_MAX_INPUT_BYTES) {
        px_shared_diag_add(diag, "parse", "CONFIG_INPUT_TOO_LARGE", "config");
        return false;
    }
    if (!px_shared_utf8_valid(text)) {
        px_shared_diag_add(diag, "parse", "CONFIG_JSON_INVALID_UTF8", "config");
        return false;
    }
    if (nesting_depth(text) > PX_SHARED_CONFIG_MAX_DEPTH) {
        px_shared_diag_add(diag, "parse", "CONFIG_INPUT_TOO_DEEP", "config");
        return false;
    }
    PxValue *root = px_parse_strict(arena, text);
    if (root == NULL) {
        if (px_shared_has_trailing(text)) {
            px_shared_diag_add(diag, "parse", "CONFIG_JSON_TRAILING", "config");
        } else if (px_parse(arena, text) != NULL) {
            px_shared_diag_add(diag, "parse", "CONFIG_JSON_DUPLICATE_KEY",
                "config");
        } else {
            px_shared_diag_add(diag, "parse", "CONFIG_JSON_INVALID", "config");
        }
        return false;
    }
    if (px_shared_tree_depth(root) > PX_SHARED_CONFIG_MAX_DEPTH) {
        px_shared_diag_add(diag, "parse", "CONFIG_INPUT_TOO_DEEP", "config");
        return false;
    }
    if (px_shared_tree_nonfinite(root)) {
        px_shared_diag_add(diag, "parse", "CONFIG_JSON_INVALID", "config");
        return false;
    }
    if (!px_shared_is_obj(root)) {
        px_shared_diag_add(diag, "parse", "CONFIG_JSON_NOT_OBJECT", "config");
        return false;
    }
    *out = root;
    return true;
}

static void schema_invalid(PxSharedDiagBuilder *diag, const char *path) {
    px_shared_diag_add(diag, "schema", "CONFIG_SCHEMA_INVALID", path);
}

static void schema_model(PxSharedDiagBuilder *diag, const PxValue *model) {
    static const char *const keys[] = {
        "adapter", "model", "baseUrl", "credentials", "timeoutMs"
    };
    if (!px_shared_is_obj(model) || !px_shared_only_keys(model, keys, 5)) {
        schema_invalid(diag, "agent.model");
        return;
    }
    if (!px_shared_nonempty(px_shared_text_at(model, "adapter"))
            || !px_shared_nonempty(px_shared_text_at(model, "model"))) {
        schema_invalid(diag, "agent.model");
    }
    if (px_shared_has_key(model, "baseUrl")) {
        const char *base = px_shared_text_at(model, "baseUrl");
        if (base == NULL || (strncmp(base, "http://", 7) != 0
                && strncmp(base, "https://", 8) != 0)) {
            schema_invalid(diag, "agent.model.baseUrl");
        }
    }
    const PxValue *credentials = px_shared_obj_get(model, "credentials");
    if (credentials != NULL) {
        static const char *const credential_keys[] = {"apiKeyEnv"};
        if (!px_shared_is_obj(credentials)
                || !px_shared_only_keys(credentials, credential_keys, 1)
                || !px_shared_env_text(
                    px_shared_text_at(credentials, "apiKeyEnv"))) {
            schema_invalid(diag, "agent.model.credentials");
        }
    }
    long long timeout = 0;
    if (px_shared_has_key(model, "timeoutMs")
            && (!px_shared_int_at(model, "timeoutMs", &timeout)
                || timeout < 1)) {
        schema_invalid(diag, "agent.model.timeoutMs");
    }
}

static void schema_policy(PxSharedDiagBuilder *diag, const PxValue *policy) {
    static const char *const keys[] = {"mode", "binding"};
    if (!px_shared_is_obj(policy)
            || !px_shared_only_keys(policy, keys, 2)) {
        schema_invalid(diag, "agent.governance.policy");
        return;
    }
    const char *mode = px_shared_text_at(policy, "mode");
    if (mode != NULL && strcmp(mode, "required") == 0) {
        if (!px_shared_nonempty(px_shared_text_at(policy, "binding"))) {
            schema_invalid(diag, "agent.governance.policy.binding");
        }
    } else if (mode != NULL && strcmp(mode, "none") == 0) {
        if (px_shared_has_key(policy, "binding")) {
            schema_invalid(diag, "agent.governance.policy.binding");
        }
    } else {
        schema_invalid(diag, "agent.governance.policy.mode");
    }
}

static void schema_scope(PxSharedDiagBuilder *diag, const PxValue *scope) {
    static const char *const keys[] = {"mode", "names"};
    if (!px_shared_is_obj(scope) || !px_shared_only_keys(scope, keys, 2)) {
        schema_invalid(diag, "agent.governance.toolScope");
        return;
    }
    const char *mode = px_shared_text_at(scope, "mode");
    if (mode != NULL && strcmp(mode, "named") == 0) {
        const PxValue *names = px_shared_obj_get(scope, "names");
        if (!px_shared_is_arr(names) || names->as.array.len == 0) {
            schema_invalid(diag, "agent.governance.toolScope.names");
            return;
        }
        for (size_t index = 0; index < names->as.array.len; index++) {
            const PxValue *name = names->as.array.items[index];
            if (name->type != PX_STR || name->as.string[0] == '\0') {
                schema_invalid(diag, "agent.governance.toolScope.names");
                return;
            }
            for (size_t prior = 0; prior < index; prior++) {
                const PxValue *other = names->as.array.items[prior];
                if (other->type == PX_STR
                        && strcmp(other->as.string, name->as.string) == 0) {
                    schema_invalid(diag,
                        "agent.governance.toolScope.names");
                    return;
                }
            }
        }
    } else if (mode != NULL && (strcmp(mode, "none") == 0
            || strcmp(mode, "all-registered") == 0)) {
        if (px_shared_has_key(scope, "names")) {
            schema_invalid(diag, "agent.governance.toolScope.names");
        }
    } else {
        schema_invalid(diag, "agent.governance.toolScope.mode");
    }
}

static void schema_tools(PxSharedDiagBuilder *diag, const PxValue *tools) {
    static const char *const keys[] = {"name", "binding"};
    if (!px_shared_is_arr(tools)) {
        schema_invalid(diag, "agent.tools");
        return;
    }
    for (size_t index = 0; index < tools->as.array.len; index++) {
        const PxValue *tool = tools->as.array.items[index];
        if (!px_shared_is_obj(tool) || !px_shared_only_keys(tool, keys, 2)
                || !px_shared_nonempty(px_shared_text_at(tool, "name"))
                || !px_shared_nonempty(px_shared_text_at(tool, "binding"))) {
            schema_invalid(diag, "agent.tools");
            return;
        }
    }
}

static void schema_limits(PxSharedDiagBuilder *diag, const PxValue *limits) {
    static const char *const keys[] = {"maxSteps"};
    if (!px_shared_is_obj(limits) || !px_shared_only_keys(limits, keys, 1)) {
        schema_invalid(diag, "agent.limits");
        return;
    }
    long long steps = 0;
    if (px_shared_has_key(limits, "maxSteps")
            && (!px_shared_int_at(limits, "maxSteps", &steps)
                || steps < 1)) {
        schema_invalid(diag, "agent.limits.maxSteps");
    }
}

static void schema_requirements(PxSharedDiagBuilder *diag,
        const PxValue *requirements) {
    if (!px_shared_is_arr(requirements)) {
        schema_invalid(diag, "agent.requirements");
        return;
    }
    for (size_t index = 0; index < requirements->as.array.len; index++) {
        const PxValue *entry = requirements->as.array.items[index];
        if (entry->type != PX_STR
                || !px_shared_requirement_text(entry->as.string)) {
            schema_invalid(diag, "agent.requirements");
            continue;
        }
        for (size_t prior = 0; prior < index; prior++) {
            const PxValue *other = requirements->as.array.items[prior];
            if (other->type == PX_STR
                    && strcmp(other->as.string, entry->as.string) == 0) {
                schema_invalid(diag, "agent.requirements");
            }
        }
    }
}

static void schema_extensions(PxSharedDiagBuilder *diag,
        const PxValue *extensions) {
    static const char *const keys[] = {"id", "required", "config"};
    if (!px_shared_is_arr(extensions)) {
        schema_invalid(diag, "extensions");
        return;
    }
    for (size_t index = 0; index < extensions->as.array.len; index++) {
        const PxValue *extension = extensions->as.array.items[index];
        if (!px_shared_is_obj(extension)
                || !px_shared_only_keys(extension, keys, 3)) {
            schema_invalid(diag, "extensions");
            return;
        }
        if (!px_shared_extension_text(
                px_shared_text_at(extension, "id"))) {
            schema_invalid(diag, "extensions[].id");
            return;
        }
        const PxValue *required = px_shared_obj_get(extension, "required");
        if (required != NULL && required->type != PX_BOOL) {
            schema_invalid(diag, "extensions[].required");
        }
        const PxValue *config = px_shared_obj_get(extension, "config");
        if (config != NULL && config->type != PX_OBJ) {
            schema_invalid(diag, "extensions[].config");
        }
    }
}

static void schema_mcp_servers(PxSharedDiagBuilder *diag,
        const PxValue *servers) {
    static const char *const keys[] = {
        "id", "transport", "required", "capabilities", "binding"
    };
    static const char *const allowed_caps[] = {
        "tools.list", "tools.call", "tools.read"
    };
    if (!px_shared_is_arr(servers)) {
        schema_invalid(diag, "mcpServers");
        return;
    }
    for (size_t index = 0; index < servers->as.array.len; index++) {
        const PxValue *server = servers->as.array.items[index];
        if (!px_shared_is_obj(server)
                || !px_shared_only_keys(server, keys, 5)) {
            schema_invalid(diag, "mcpServers");
            return;
        }
        if (!px_shared_extension_text(px_shared_text_at(server, "id"))) {
            schema_invalid(diag, "mcpServers[].id");
        }
        const char *transport = px_shared_text_at(server, "transport");
        if (transport == NULL || strcmp(transport, "host-bound") != 0) {
            schema_invalid(diag, "mcpServers[].transport");
        }
        if (px_shared_has_key(server, "required")
                && px_shared_obj_get(server, "required")->type != PX_BOOL) {
            schema_invalid(diag, "mcpServers[].required");
        }
        if (!px_shared_nonempty(px_shared_text_at(server, "binding"))) {
            schema_invalid(diag, "mcpServers[].binding");
        }
        const PxValue *caps = px_shared_obj_get(server, "capabilities");
        if (caps != NULL) {
            if (!px_shared_is_arr(caps)) {
                schema_invalid(diag, "mcpServers[].capabilities");
            } else {
                for (size_t cap = 0; cap < caps->as.array.len; cap++) {
                    const PxValue *value = caps->as.array.items[cap];
                    bool allowed = false;
                    if (value->type == PX_STR) {
                        for (size_t a = 0; a < 3; a++) {
                            if (strcmp(value->as.string, allowed_caps[a]) == 0) {
                                allowed = true;
                                break;
                            }
                        }
                    }
                    if (!allowed) {
                        schema_invalid(diag, "mcpServers[].capabilities");
                    }
                    for (size_t prior = 0; prior < cap; prior++) {
                        const PxValue *other = caps->as.array.items[prior];
                        if (value->type == PX_STR && other->type == PX_STR
                                && strcmp(value->as.string, other->as.string) == 0) {
                            schema_invalid(diag, "mcpServers[].capabilities");
                        }
                    }
                }
            }
        }
    }
}

static void schema_document(PxSharedDiagBuilder *diag, const PxValue *root) {
    static const char *const root_keys[] = {
        "apiVersion", "contractVersion", "agent", "extensions", "mcpServers"
    };
    static const char *const agent_keys[] = {
        "model", "governance", "tools", "limits", "requirements"
    };
    static const char *const governance_keys[] = {"policy", "toolScope"};
    if (!px_shared_is_obj(root) || !px_shared_only_keys(root, root_keys, 5)) {
        schema_invalid(diag, "config");
        return;
    }
    const char *api_version = px_shared_text_at(root, "apiVersion");
    if (api_version == NULL
            || strcmp(api_version, PX_SHARED_CONFIG_API_VERSION) != 0) {
        schema_invalid(diag, "apiVersion");
    }
    if (!px_shared_semver_text(
            px_shared_text_at(root, "contractVersion"))) {
        schema_invalid(diag, "contractVersion");
    }
    const PxValue *agent = px_shared_obj_get(root, "agent");
    if (!px_shared_is_obj(agent)
            || !px_shared_only_keys(agent, agent_keys, 5)) {
        schema_invalid(diag, "agent");
        return;
    }
    const PxValue *model = px_shared_obj_get(agent, "model");
    if (!px_shared_is_obj(model)) {
        schema_invalid(diag, "agent.model");
    } else {
        schema_model(diag, model);
    }
    const PxValue *governance = px_shared_obj_get(agent, "governance");
    if (!px_shared_is_obj(governance)
            || !px_shared_only_keys(governance, governance_keys, 2)) {
        schema_invalid(diag, "agent.governance");
    } else {
        const PxValue *policy = px_shared_obj_get(governance, "policy");
        if (policy != NULL) {
            schema_policy(diag, policy);
        }
        const PxValue *scope = px_shared_obj_get(governance, "toolScope");
        if (!px_shared_is_obj(scope)) {
            schema_invalid(diag, "agent.governance.toolScope");
        } else {
            schema_scope(diag, scope);
        }
    }
    const PxValue *tools = px_shared_obj_get(agent, "tools");
    if (tools != NULL) {
        schema_tools(diag, tools);
    }
    const PxValue *limits = px_shared_obj_get(agent, "limits");
    if (limits != NULL) {
        schema_limits(diag, limits);
    }
    const PxValue *requirements = px_shared_obj_get(agent, "requirements");
    if (requirements != NULL) {
        schema_requirements(diag, requirements);
    }
    const PxValue *extensions = px_shared_obj_get(root, "extensions");
    if (extensions != NULL) {
        schema_extensions(diag, extensions);
    }
    const PxValue *servers = px_shared_obj_get(root, "mcpServers");
    if (servers != NULL) {
        schema_mcp_servers(diag, servers);
    }
}

static void semantics_document(PxSharedDiagBuilder *diag, const PxValue *root,
        bool host_allow_no_policy) {
    const PxValue *agent = px_shared_obj_get(root, "agent");
    const PxValue *governance = px_shared_obj_get(agent, "governance");
    if (!px_shared_is_obj(agent) || !px_shared_is_obj(governance)) {
        return;
    }
    const PxValue *policy = px_shared_obj_get(governance, "policy");
    if (policy == NULL) {
        px_shared_diag_add(diag, "semantics", "CONFIG_POLICY_REQUIRED",
            "agent.governance.policy");
    } else {
        const char *mode = px_shared_text_at(policy, "mode");
        if (mode != NULL && strcmp(mode, "none") == 0
                && !host_allow_no_policy) {
            px_shared_diag_add(diag, "semantics",
                "CONFIG_POLICY_NOT_PERMITTED", "agent.governance.policy");
        }
        const char *binding = px_shared_text_at(policy, "binding");
        if (px_shared_nonempty(binding) && !px_shared_binding_text(binding)) {
            px_shared_diag_add(diag, "semantics", "CONFIG_BINDING_INVALID",
                "agent.governance.policy.binding");
        }
    }
    const PxValue *tools = px_shared_obj_get(agent, "tools");
    if (px_shared_is_arr(tools)) {
        for (size_t index = 0; index < tools->as.array.len; index++) {
            const char *name = px_shared_text_at(tools->as.array.items[index],
                "name");
            for (size_t prior = 0; prior < index; prior++) {
                const char *other = px_shared_text_at(
                    tools->as.array.items[prior], "name");
                if (name != NULL && other != NULL
                        && strcmp(name, other) == 0) {
                    px_shared_diag_add(diag, "semantics",
                        "CONFIG_DUPLICATE_TOOL", "agent.tools");
                }
            }
            const char *binding =
                px_shared_text_at(tools->as.array.items[index], "binding");
            if (px_shared_nonempty(binding)
                    && !px_shared_binding_text(binding)) {
                px_shared_diag_add(diag, "semantics",
                    "CONFIG_BINDING_INVALID", "agent.tools");
            }
        }
    }
    const PxValue *scope = px_shared_obj_get(governance, "toolScope");
    const char *scope_mode = px_shared_text_at(scope, "mode");
    if (scope_mode != NULL && strcmp(scope_mode, "named") == 0) {
        const PxValue *names = px_shared_obj_get(scope, "names");
        if (px_shared_is_arr(names)) {
            for (size_t index = 0; index < names->as.array.len; index++) {
                const char *name = names->as.array.items[index]->as.string;
                bool declared = false;
                if (px_shared_is_arr(tools)) {
                    for (size_t tool = 0; tool < tools->as.array.len; tool++) {
                        const char *other = px_shared_text_at(
                            tools->as.array.items[tool], "name");
                        if (other != NULL && strcmp(other, name) == 0) {
                            declared = true;
                            break;
                        }
                    }
                }
                if (!declared) {
                    px_shared_diag_add(diag, "semantics",
                        "CONFIG_SCOPE_UNKNOWN_TOOL",
                        "agent.governance.toolScope.names");
                }
            }
        }
    }
    const PxValue *extensions = px_shared_obj_get(root, "extensions");
    if (px_shared_is_arr(extensions)) {
        for (size_t index = 0; index < extensions->as.array.len; index++) {
            const char *id =
                px_shared_text_at(extensions->as.array.items[index], "id");
            for (size_t prior = 0; prior < index; prior++) {
                const char *other = px_shared_text_at(
                    extensions->as.array.items[prior], "id");
                if (id != NULL && other != NULL && strcmp(id, other) == 0) {
                    px_shared_diag_add(diag, "semantics",
                        "CONFIG_DUPLICATE_EXTENSION", "extensions");
                    break;
                }
            }
        }
    }
    const PxValue *servers = px_shared_obj_get(root, "mcpServers");
    if (px_shared_is_arr(servers)) {
        for (size_t index = 0; index < servers->as.array.len; index++) {
            const PxValue *server = servers->as.array.items[index];
            const char *id = px_shared_text_at(server, "id");
            for (size_t prior = 0; prior < index; prior++) {
                const char *other = px_shared_text_at(
                    servers->as.array.items[prior], "id");
                if (id != NULL && other != NULL && strcmp(id, other) == 0) {
                    px_shared_diag_add(diag, "semantics",
                        "CONFIG_DUPLICATE_MCP_SERVER", "mcpServers");
                }
            }
            const char *binding = px_shared_text_at(server, "binding");
            if (px_shared_nonempty(binding)
                    && !px_shared_binding_text(binding)) {
                px_shared_diag_add(diag, "semantics",
                    "CONFIG_BINDING_INVALID", "mcpServers[].binding");
            }
        }
    }
}

bool px_shared_validate_document(PxArena *arena, const char *text,
        bool host_allow_no_policy, PxValue **root,
        PxSharedDiagnosticList *diagnostics) {
    if (arena == NULL) {
        if (diagnostics != NULL) {
            diagnostics->items = NULL;
            diagnostics->len = 0;
        }
        return false;
    }
    PxSharedDiagBuilder diag;
    px_shared_diag_init(&diag, arena);
    PxValue *parsed = NULL;
    if (parse_document(arena, text, &parsed, &diag)) {
        schema_document(&diag, parsed);
        if (diag.len == 0) {
            semantics_document(&diag, parsed, host_allow_no_policy);
        }
    }
    px_shared_diag_publish(&diag, diagnostics);
    if (diag.len != 0) {
        return false;
    }
    if (root != NULL) {
        *root = parsed;
    }
    return true;
}

bool px_shared_config_validate(PxArena *arena, const char *text,
        bool host_allow_no_policy, PxSharedDiagnosticList *diagnostics) {
    PxValue *root = NULL;
    return px_shared_validate_document(arena, text, host_allow_no_policy, &root,
        diagnostics);
}
