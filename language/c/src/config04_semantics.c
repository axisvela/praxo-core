#include "config04_internal.h"

#include <stdlib.h>

static void sem_str_part(const char *key, PxConfig04PathPart *out) {
    out->is_index = false;
    out->index = 0;
    out->key = key;
}

static void sem_idx_part(size_t index, PxConfig04PathPart *out) {
    out->is_index = true;
    out->index = index;
    out->key = NULL;
}

static int cmp_cstr(const void *a, const void *b) {
    const char *const *left = a;
    const char *const *right = b;
    return strcmp(*left, *right);
}

void px_c4_semantics_check(PxArena *arena, const PxValue *root,
        bool host_allow_no_policy, PxConfig04DiagBuilder *b) {
    const PxValue *agent_obj = px_c4_obj_get(root, "agent");
    const PxValue *agent = px_c4_is_obj(agent_obj) ? agent_obj : NULL;
    const PxValue *gov_obj = agent == NULL ? NULL
        : px_c4_obj_get(agent, "governance");
    const PxValue *gov = px_c4_is_obj(gov_obj) ? gov_obj : NULL;
    const PxValue *policy = gov == NULL ? NULL : px_c4_obj_get(gov, "policy");
    PxConfig04PathPart parts[8];

    if (policy == NULL || policy->type == PX_NULL) {
        px_c4_diag_simple(b, "semantics", "CONFIG_POLICY_REQUIRED",
            "agent.governance.policy");
    }
    const PxValue *pobj = px_c4_is_obj(policy) ? policy : NULL;
    const char *mode = px_c4_str_at(pobj, "mode");
    if (mode != NULL && strcmp(mode, "none") == 0 && !host_allow_no_policy) {
        px_c4_diag_simple(b, "semantics", "CONFIG_POLICY_NOT_PERMITTED",
            "agent.governance.policy.mode");
    }
    const PxValue *pbinding = pobj == NULL ? NULL : px_c4_obj_get(pobj, "binding");
    if (pbinding != NULL && pbinding->type == PX_STR
            && !px_c4_binding_safe(pbinding->as.string)) {
        px_c4_diag_simple(b, "semantics", "CONFIG_BINDING_INVALID",
            "agent.governance.policy.binding");
    }

    const PxValue *tools_obj = agent == NULL ? NULL : px_c4_obj_get(agent, "tools");
    const PxValue *tools = px_c4_is_arr(tools_obj) ? tools_obj : NULL;
    const char **dup_names = NULL;
    size_t dup_len = 0;
    if (tools != NULL && tools->as.array.len > 0) {
        dup_names = px_arena_alloc(arena, tools->as.array.len * sizeof(*dup_names));
        for (size_t i = 0; i < tools->as.array.len; i++) {
            const PxValue *entry = tools->as.array.items[i];
            const char *name = px_c4_str_at(entry, "name");
            if (name != NULL) {
                bool earlier = false;
                for (size_t j = 0; j < i; j++) {
                    const char *other = px_c4_str_at(tools->as.array.items[j],
                        "name");
                    if (other != NULL && strcmp(other, name) == 0) {
                        earlier = true;
                        break;
                    }
                }
                bool already = false;
                for (size_t k = 0; k < dup_len; k++) {
                    if (strcmp(dup_names[k], name) == 0) {
                        already = true;
                        break;
                    }
                }
                if (earlier && !already && dup_names != NULL) {
                    dup_names[dup_len++] = name;
                }
            }
            const PxValue *binding = px_c4_obj_get(entry, "binding");
            if (binding != NULL && binding->type == PX_STR
                    && !px_c4_binding_safe(binding->as.string)) {
                sem_str_part("agent", &parts[0]);
                sem_str_part("tools", &parts[1]);
                sem_idx_part(i, &parts[2]);
                sem_str_part("binding", &parts[3]);
                px_c4_diag_push(b, "semantics", "CONFIG_BINDING_INVALID",
                    parts, 4);
            }
        }
    }
    if (dup_len > 1) {
        qsort(dup_names, dup_len, sizeof(*dup_names), cmp_cstr);
    }
    for (size_t k = 0; k < dup_len; k++) {
        sem_str_part("agent", &parts[0]);
        sem_str_part("tools", &parts[1]);
        px_c4_diag_push(b, "semantics", "CONFIG_DUPLICATE_TOOL", parts, 2);
    }

    const PxValue *scope_obj = gov == NULL ? NULL
        : px_c4_obj_get(gov, "toolScope");
    const char *scope_mode = px_c4_str_at(scope_obj, "mode");
    if (scope_mode != NULL && strcmp(scope_mode, "named") == 0
            && scope_obj != NULL) {
        const PxValue *names = px_c4_obj_get(scope_obj, "names");
        if (px_c4_is_arr(names)) {
            for (size_t i = 0; i < names->as.array.len; i++) {
                const PxValue *item = names->as.array.items[i];
                if (item != NULL && item->type == PX_STR) {
                    bool declared = false;
                    if (tools != NULL) {
                        for (size_t t = 0; t < tools->as.array.len; t++) {
                            const char *other = px_c4_str_at(
                                tools->as.array.items[t], "name");
                            if (other != NULL
                                    && strcmp(other, item->as.string) == 0) {
                                declared = true;
                                break;
                            }
                        }
                    }
                    if (!declared) {
                        sem_str_part("agent", &parts[0]);
                        sem_str_part("governance", &parts[1]);
                        sem_str_part("toolScope", &parts[2]);
                        sem_str_part("names", &parts[3]);
                        sem_idx_part(i, &parts[4]);
                        px_c4_diag_push(b, "semantics",
                            "CONFIG_SCOPE_UNKNOWN_TOOL", parts, 5);
                    }
                }
            }
        }
    }

    const PxValue *exts = px_c4_obj_get(root, "extensions");
    bool dup_ext = false;
    if (px_c4_is_arr(exts)) {
        for (size_t i = 0; i < exts->as.array.len; i++) {
            const char *id = px_c4_str_at(exts->as.array.items[i], "id");
            if (id == NULL) {
                continue;
            }
            for (size_t j = 0; j < i; j++) {
                const char *other = px_c4_str_at(exts->as.array.items[j], "id");
                if (other != NULL && strcmp(other, id) == 0) {
                    dup_ext = true;
                    break;
                }
            }
        }
    }
    if (dup_ext) {
        px_c4_diag_simple(b, "semantics", "CONFIG_DUPLICATE_EXTENSION",
            "extensions");
    }

    const PxValue *servers = px_c4_obj_get(root, "mcpServers");
    bool dup_srv = false;
    if (px_c4_is_arr(servers)) {
        for (size_t i = 0; i < servers->as.array.len; i++) {
            const PxValue *srv = servers->as.array.items[i];
            const char *id = px_c4_str_at(srv, "id");
            if (id != NULL) {
                for (size_t j = 0; j < i; j++) {
                    const char *other = px_c4_str_at(
                        servers->as.array.items[j], "id");
                    if (other != NULL && strcmp(other, id) == 0) {
                        dup_srv = true;
                        break;
                    }
                }
            }
            const PxValue *binding = px_c4_obj_get(srv, "binding");
            if (binding != NULL && binding->type == PX_STR
                    && binding->as.string[0] != '\0'
                    && !px_c4_binding_safe(binding->as.string)) {
                sem_str_part("mcpServers", &parts[0]);
                sem_idx_part(i, &parts[1]);
                sem_str_part("binding", &parts[2]);
                px_c4_diag_push(b, "semantics", "CONFIG_BINDING_INVALID",
                    parts, 3);
            }
        }
    }
    if (dup_srv) {
        px_c4_diag_simple(b, "semantics", "CONFIG_DUPLICATE_MCP_SERVER",
            "mcpServers");
    }
}
