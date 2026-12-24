#include "config04_internal.h"

#include <math.h>

static bool c4_nonempty(const char *s) {
    return s != NULL && s[0] != '\0';
}

static bool c4_str_eq(const char *a, const char *b) {
    return a != NULL && b != NULL && strcmp(a, b) == 0;
}

static bool c4_only(const PxValue *obj, const char *const *keys, size_t count) {
    return px_c4_only_keys(obj, keys, count);
}

static bool c4_has_all(const PxValue *obj, const char *const *keys,
        size_t count) {
    for (size_t i = 0; i < count; i++) {
        if (!px_c4_has_key(obj, keys[i])) {
            return false;
        }
    }
    return true;
}

static void c4_invalid(PxConfig04DiagBuilder *b, const char *path) {
    px_c4_diag_simple(b, "schema", "CONFIG_SCHEMA_INVALID", path);
}

static bool c4_semver(const char *s) {
    if (s == NULL) {
        return false;
    }
    int parts = 0;
    const char *cur = s;
    for (;;) {
        int digits = 0;
        while (*cur >= '0' && *cur <= '9') {
            cur++;
            digits++;
        }
        if (digits == 0) {
            return false;
        }
        parts++;
        if (*cur == '\0') {
            return parts == 3;
        }
        if (*cur != '.') {
            return false;
        }
        cur++;
    }
}

static bool c4_id_pattern(const char *s, bool extension) {
    if (s == NULL || s[0] == '\0') {
        return false;
    }
    size_t len = strlen(s);
    size_t i = len;
    while (i > 0 && s[i - 1] >= '0' && s[i - 1] <= '9') {
        i--;
    }
    if (i == len || i < 2 || s[i - 1] != 'v' || s[i - 2] != '.') {
        return false;
    }
    size_t prefix_len = i - 2;
    if (prefix_len == 0) {
        return false;
    }
    size_t pos = 0;
    int segments = 0;
    while (pos < prefix_len) {
        size_t end = pos;
        while (end < prefix_len && s[end] != '.') {
            end++;
        }
        if (end == pos) {
            return false;
        }
        unsigned char first = (unsigned char)s[pos];
        if (segments == 0) {
            if (first < 'a' || first > 'z') {
                return false;
            }
        } else if (!((first >= 'a' && first <= 'z')
                || (first >= '0' && first <= '9'))) {
            return false;
        }
        for (size_t k = pos; k < end; k++) {
            unsigned char ch = (unsigned char)s[k];
            if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
                    || ch == '-')) {
                return false;
            }
        }
        segments++;
        pos = end + 1;
    }
    return extension ? segments >= 2 : segments >= 1;
}

static bool c4_env_pattern(const char *s) {
    if (!c4_nonempty(s)) {
        return false;
    }
    unsigned char first = (unsigned char)s[0];
    if (!((first >= 'A' && first <= 'Z') || (first >= 'a' && first <= 'z')
            || first == '_')) {
        return false;
    }
    for (size_t i = 1; s[i] != '\0'; i++) {
        unsigned char ch = (unsigned char)s[i];
        if (!((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z')
                || (ch >= '0' && ch <= '9') || ch == '_')) {
            return false;
        }
    }
    return true;
}

static bool c4_req_pattern(const char *s) {
    if (!c4_nonempty(s)) {
        return false;
    }
    for (size_t i = 0; s[i] != '\0'; i++) {
        unsigned char ch = (unsigned char)s[i];
        bool head = ch >= 'a' && ch <= 'z';
        bool digit = ch >= '0' && ch <= '9';
        if (!head && !digit) {
            if (i == 0 || (ch != '.' && ch != '-')) {
                return false;
            }
        }
    }
    return true;
}

static bool c4_uri_ok(const char *s) {
    if (s == NULL) {
        return false;
    }
    const char *authority = NULL;
    if (strncmp(s, "https://", 8) == 0) {
        authority = s + 8;
    } else if (strncmp(s, "http://", 7) == 0) {
        authority = s + 7;
    } else {
        return false;
    }
    size_t host_len = 0;
    for (const char *cur = s; *cur != '\0'; cur++) {
        unsigned char ch = (unsigned char)*cur;
        if (ch <= 0x20 || ch == '<' || ch == '>' || ch == '"' || ch == '{'
                || ch == '}' || ch == '|' || ch == '\\' || ch == '^'
                || ch == '`') {
            return false;
        }
    }
    for (const char *cur = authority; *cur != '\0' && *cur != '/'
            && *cur != '?' && *cur != '#'; cur++) {
        host_len++;
    }
    return host_len > 0;
}

static bool c4_unique_str_array(const PxValue *arr) {
    for (size_t i = 0; i < arr->as.array.len; i++) {
        for (size_t j = i + 1; j < arr->as.array.len; j++) {
            if (px_equals(arr->as.array.items[i], arr->as.array.items[j])) {
                return false;
            }
        }
    }
    return true;
}

static void schema_model(PxConfig04DiagBuilder *b, const PxValue *model) {
    static const char *const keys[] = {
        "adapter", "model", "baseUrl", "credentials", "timeoutMs"
    };
    static const char *const req[] = {"adapter", "model"};
    if (!px_c4_is_obj(model) || !c4_only(model, keys, 5)
            || !c4_has_all(model, req, 2)) {
        c4_invalid(b, "agent.model");
        return;
    }
    if (!c4_nonempty(px_c4_str_at(model, "adapter"))
            || !c4_nonempty(px_c4_str_at(model, "model"))) {
        c4_invalid(b, "agent.model");
    }
    if (px_c4_has_key(model, "baseUrl")) {
        const char *base = px_c4_str_at(model, "baseUrl");
        if (!c4_uri_ok(base)) {
            c4_invalid(b, "agent.model.baseUrl");
        }
    }
    const PxValue *cred = px_c4_obj_get(model, "credentials");
    if (px_c4_has_key(model, "credentials")) {
        static const char *const ckeys[] = {"apiKeyEnv"};
        if (!px_c4_is_obj(cred) || !c4_only(cred, ckeys, 1)
                || !px_c4_has_key(cred, "apiKeyEnv")
                || !c4_env_pattern(px_c4_str_at(cred, "apiKeyEnv"))) {
            c4_invalid(b, "agent.model.credentials");
        }
    }
    if (px_c4_has_key(model, "timeoutMs")) {
        long long t = 0;
        if (!px_c4_int_range(px_c4_obj_get(model, "timeoutMs"), 1,
                2147483647LL, &t)) {
            c4_invalid(b, "agent.model.timeoutMs");
        }
    }
}

static void schema_policy(PxConfig04DiagBuilder *b, const PxValue *policy) {
    static const char *const keys[] = {"mode", "binding"};
    if (!px_c4_is_obj(policy) || !c4_only(policy, keys, 2)) {
        c4_invalid(b, "agent.governance.policy");
        return;
    }
    const char *mode = px_c4_str_at(policy, "mode");
    bool mode_ok = px_c4_has_key(policy, "mode") && mode != NULL
        && (c4_str_eq(mode, "required") || c4_str_eq(mode, "none"));
    if (!mode_ok) {
        c4_invalid(b, "agent.governance.policy.mode");
    }
    bool binding_present = px_c4_has_key(policy, "binding");
    if (binding_present
            && !c4_nonempty(px_c4_str_at(policy, "binding"))) {
        c4_invalid(b, "agent.governance.policy.binding");
    }
    if (c4_str_eq(mode, "required")) {
        if (!binding_present) {
            c4_invalid(b, "agent.governance.policy.binding");
        }
    } else if (binding_present) {
        c4_invalid(b, "agent.governance.policy.binding");
    }
}

static void schema_scope(PxConfig04DiagBuilder *b, const PxValue *scope) {
    static const char *const keys[] = {"mode", "names"};
    if (!px_c4_is_obj(scope) || !c4_only(scope, keys, 2)) {
        c4_invalid(b, "agent.governance.toolScope");
        return;
    }
    const char *mode = px_c4_str_at(scope, "mode");
    bool mode_ok = mode != NULL && (c4_str_eq(mode, "none")
        || c4_str_eq(mode, "named") || c4_str_eq(mode, "all-registered"));
    if (!px_c4_has_key(scope, "mode") || !mode_ok) {
        c4_invalid(b, "agent.governance.toolScope.mode");
    }
    bool names_present = px_c4_has_key(scope, "names");
    if (names_present) {
        const PxValue *names = px_c4_obj_get(scope, "names");
        bool ok = px_c4_is_arr(names) && names->as.array.len >= 1;
        if (ok) {
            for (size_t i = 0; i < names->as.array.len; i++) {
                const PxValue *item = names->as.array.items[i];
                if (item == NULL || item->type != PX_STR
                        || item->as.string[0] == '\0') {
                    ok = false;
                    break;
                }
            }
            if (!c4_unique_str_array(names)) {
                ok = false;
            }
        }
        if (!ok) {
            c4_invalid(b, "agent.governance.toolScope.names");
        }
    }
    if (c4_str_eq(mode, "named")) {
        if (!names_present) {
            c4_invalid(b, "agent.governance.toolScope.names");
        }
    } else if (names_present) {
        c4_invalid(b, "agent.governance.toolScope.names");
    }
}

static void schema_tools(PxConfig04DiagBuilder *b, const PxValue *tools) {
    static const char *const keys[] = {"name", "binding"};
    if (!px_c4_is_arr(tools)) {
        c4_invalid(b, "agent.tools");
        return;
    }
    for (size_t i = 0; i < tools->as.array.len; i++) {
        const PxValue *tool = tools->as.array.items[i];
        if (!px_c4_is_obj(tool) || !c4_only(tool, keys, 2)
                || !px_c4_has_key(tool, "name")
                || !px_c4_has_key(tool, "binding")
                || !c4_nonempty(px_c4_str_at(tool, "name"))
                || !c4_nonempty(px_c4_str_at(tool, "binding"))) {
            c4_invalid(b, "agent.tools");
        }
    }
}

static void schema_extensions(PxConfig04DiagBuilder *b,
        const PxValue *extensions) {
    static const char *const keys[] = {"id", "required", "config"};
    if (!px_c4_is_arr(extensions)) {
        c4_invalid(b, "extensions");
        return;
    }
    for (size_t i = 0; i < extensions->as.array.len; i++) {
        const PxValue *ext = extensions->as.array.items[i];
        if (!px_c4_is_obj(ext) || !c4_only(ext, keys, 3)
                || !px_c4_has_key(ext, "id")
                || !c4_id_pattern(px_c4_str_at(ext, "id"), true)) {
            c4_invalid(b, "extensions.id");
        }
        if (px_c4_has_key(ext, "required")) {
            const PxValue *r = px_c4_obj_get(ext, "required");
            if (r == NULL || r->type != PX_BOOL) {
                c4_invalid(b, "extensions.required");
            }
        }
        if (px_c4_has_key(ext, "config")) {
            const PxValue *c = px_c4_obj_get(ext, "config");
            if (!px_c4_is_obj(c)) {
                c4_invalid(b, "extensions.config");
            }
        }
    }
}

static void schema_servers(PxConfig04DiagBuilder *b, const PxValue *servers) {
    static const char *const keys[] = {
        "id", "transport", "required", "capabilities", "binding"
    };
    static const char *const req[] = {"id", "transport", "binding"};
    static const char *const caps[] = {"tools.list", "tools.call", "tools.read"};
    if (!px_c4_is_arr(servers)) {
        c4_invalid(b, "mcpServers");
        return;
    }
    for (size_t i = 0; i < servers->as.array.len; i++) {
        const PxValue *srv = servers->as.array.items[i];
        if (!px_c4_is_obj(srv) || !c4_only(srv, keys, 5)
                || !c4_has_all(srv, req, 3)) {
            c4_invalid(b, "mcpServers");
            continue;
        }
        if (!c4_id_pattern(px_c4_str_at(srv, "id"), false)) {
            c4_invalid(b, "mcpServers.id");
        }
        if (!c4_str_eq(px_c4_str_at(srv, "transport"), "host-bound")) {
            c4_invalid(b, "mcpServers.transport");
        }
        if (px_c4_has_key(srv, "required")) {
            const PxValue *r = px_c4_obj_get(srv, "required");
            if (r == NULL || r->type != PX_BOOL) {
                c4_invalid(b, "mcpServers.required");
            }
        }
        if (!c4_nonempty(px_c4_str_at(srv, "binding"))) {
            c4_invalid(b, "mcpServers.binding");
        }
        if (px_c4_has_key(srv, "capabilities")) {
            const PxValue *arr = px_c4_obj_get(srv, "capabilities");
            bool ok = px_c4_is_arr(arr);
            if (ok) {
                for (size_t k = 0; k < arr->as.array.len; k++) {
                    const PxValue *item = arr->as.array.items[k];
                    bool match = false;
                    if (item != NULL && item->type == PX_STR) {
                        for (size_t c = 0; c < 3; c++) {
                            if (c4_str_eq(item->as.string, caps[c])) {
                                match = true;
                                break;
                            }
                        }
                    }
                    if (!match) {
                        ok = false;
                        break;
                    }
                }
                if (!c4_unique_str_array(arr)) {
                    ok = false;
                }
            }
            if (!ok) {
                c4_invalid(b, "mcpServers.capabilities");
            }
        }
    }
}

void px_c4_schema_check(PxArena *arena, const PxValue *root,
        PxConfig04DiagBuilder *b) {
    (void)arena;
    static const char *const root_keys[] = {
        "apiVersion", "contractVersion", "agent", "extensions", "mcpServers"
    };
    static const char *const root_req[] = {
        "apiVersion", "contractVersion", "agent"
    };
    static const char *const agent_keys[] = {
        "model", "governance", "tools", "limits", "requirements"
    };
    static const char *const agent_req[] = {"model", "governance"};
    static const char *const gov_keys[] = {"policy", "toolScope"};
    if (!px_c4_is_obj(root) || !c4_only(root, root_keys, 5)
            || !c4_has_all(root, root_req, 3)) {
        c4_invalid(b, "config");
        return;
    }
    if (!c4_str_eq(px_c4_str_at(root, "apiVersion"), "praxo.config/v1")) {
        c4_invalid(b, "apiVersion");
    }
    if (!c4_semver(px_c4_str_at(root, "contractVersion"))) {
        c4_invalid(b, "contractVersion");
    }
    const PxValue *agent = px_c4_obj_get(root, "agent");
    if (!px_c4_is_obj(agent) || !c4_only(agent, agent_keys, 5)
            || !c4_has_all(agent, agent_req, 2)) {
        c4_invalid(b, "agent");
        return;
    }
    schema_model(b, px_c4_obj_get(agent, "model"));
    const PxValue *gov = px_c4_obj_get(agent, "governance");
    if (!px_c4_is_obj(gov) || !c4_only(gov, gov_keys, 2)
            || !px_c4_has_key(gov, "toolScope")) {
        c4_invalid(b, "agent.governance");
    } else {
        if (px_c4_has_key(gov, "policy")) {
            schema_policy(b, px_c4_obj_get(gov, "policy"));
        }
        schema_scope(b, px_c4_obj_get(gov, "toolScope"));
    }
    if (px_c4_has_key(agent, "tools")) {
        schema_tools(b, px_c4_obj_get(agent, "tools"));
    }
    if (px_c4_has_key(agent, "limits")) {
        const PxValue *limits = px_c4_obj_get(agent, "limits");
        static const char *const lkeys[] = {"maxSteps"};
        if (!px_c4_is_obj(limits) || !c4_only(limits, lkeys, 1)) {
            c4_invalid(b, "agent.limits");
        } else if (px_c4_has_key(limits, "maxSteps")) {
            long long steps = 0;
            if (!px_c4_int_range(px_c4_obj_get(limits, "maxSteps"), 1,
                    2147483647LL, &steps)) {
                c4_invalid(b, "agent.limits.maxSteps");
            }
        }
    }
    if (px_c4_has_key(agent, "requirements")) {
        const PxValue *req = px_c4_obj_get(agent, "requirements");
        bool ok = px_c4_is_arr(req);
        if (ok) {
            for (size_t i = 0; i < req->as.array.len; i++) {
                const PxValue *item = req->as.array.items[i];
                if (item == NULL || item->type != PX_STR
                        || !c4_req_pattern(item->as.string)) {
                    ok = false;
                    break;
                }
            }
            if (!c4_unique_str_array(req)) {
                ok = false;
            }
        }
        if (!ok) {
            c4_invalid(b, "agent.requirements");
        }
    }
    if (px_c4_has_key(root, "extensions")) {
        schema_extensions(b, px_c4_obj_get(root, "extensions"));
    }
    if (px_c4_has_key(root, "mcpServers")) {
        schema_servers(b, px_c4_obj_get(root, "mcpServers"));
    }
}
