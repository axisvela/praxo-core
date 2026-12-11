#include "portable_config.h"

#include "json_strict.h"

#include <ctype.h>
#include <stdint.h>
#include <string.h>

static void report_set(PxPortableReport *report, const char *code,
        const char *path) {
    if (report != NULL) {
        report->code = code;
        report->path = path;
    }
}

static bool is_object(const PxValue *value) {
    return value != NULL && value->type == PX_OBJ;
}

static bool is_array(const PxValue *value) {
    return value != NULL && value->type == PX_ARR;
}

static const PxValue *object_get(const PxValue *object, const char *key) {
    if (!is_object(object)) {
        return NULL;
    }
    return px_obj_get(object, key);
}

static const char *string_get(const PxValue *object, const char *key) {
    const PxValue *value = object_get(object, key);
    if (value == NULL || value->type != PX_STR) {
        return NULL;
    }
    return value->as.string;
}

static bool only_keys(const PxValue *object, const char *const *keys,
        size_t count) {
    if (!is_object(object)) {
        return false;
    }
    for (size_t index = 0; index < object->as.object.len; index++) {
        bool found = false;
        for (size_t key = 0; key < count; key++) {
            if (strcmp(object->as.object.pairs[index].key, keys[key]) == 0) {
                found = true;
                break;
            }
        }
        if (!found) {
            return false;
        }
    }
    return true;
}

static bool utf8_valid(const char *text) {
    const unsigned char *input = (const unsigned char *)text;
    while (*input != 0) {
        unsigned char first = *input;
        int extra;
        unsigned int code;
        if (first < 0x80) {
            input++;
            continue;
        }
        if ((first & 0xE0) == 0xC0) {
            extra = 1;
            code = first & 0x1F;
        } else if ((first & 0xF0) == 0xE0) {
            extra = 2;
            code = first & 0x0F;
        } else if ((first & 0xF8) == 0xF0) {
            extra = 3;
            code = first & 0x07;
        } else {
            return false;
        }
        input++;
        for (int index = 0; index < extra; index++) {
            if ((*input & 0xC0) != 0x80) {
                return false;
            }
            code = (code << 6) | (*input & 0x3F);
            input++;
        }
        if (extra == 1 && code < 0x80) {
            return false;
        }
        if (extra == 2 && (code < 0x800
            || (code >= 0xD800 && code <= 0xDFFF))) {
            return false;
        }
        if (extra == 3 && (code < 0x10000 || code > 0x10FFFF)) {
            return false;
        }
    }
    return true;
}

static bool utf8_value(const PxValue *value) {
    if (value == NULL) {
        return true;
    }
    if (value->type == PX_STR) {
        return utf8_valid(value->as.string);
    }
    if (value->type == PX_ARR) {
        for (size_t index = 0; index < value->as.array.len; index++) {
            if (!utf8_value(value->as.array.items[index])) {
                return false;
            }
        }
    }
    if (value->type == PX_OBJ) {
        for (size_t index = 0; index < value->as.object.len; index++) {
            const PxPair *pair = &value->as.object.pairs[index];
            if (!utf8_valid(pair->key) || !utf8_value(pair->value)) {
                return false;
            }
        }
    }
    return true;
}

static bool duplicate_keys(const PxValue *value) {
    if (value == NULL) {
        return false;
    }
    if (value->type == PX_OBJ) {
        for (size_t index = 0; index < value->as.object.len; index++) {
            for (size_t prior = 0; prior < index; prior++) {
                if (strcmp(value->as.object.pairs[index].key,
                        value->as.object.pairs[prior].key) == 0) {
                    return true;
                }
            }
            if (duplicate_keys(value->as.object.pairs[index].value)) {
                return true;
            }
        }
    }
    if (value->type == PX_ARR) {
        for (size_t index = 0; index < value->as.array.len; index++) {
            if (duplicate_keys(value->as.array.items[index])) {
                return true;
            }
        }
    }
    return false;
}

static bool token_text(const char *text) {
    if (text == NULL || text[0] == '\0') {
        return false;
    }
    size_t size = strlen(text);
    return !isspace((unsigned char)text[0])
        && !isspace((unsigned char)text[size - 1]);
}

static bool ident_segment(const char *text, size_t length) {
    if (length == 0) {
        return false;
    }
    for (size_t index = 0; index < length; index++) {
        unsigned char ch = (unsigned char)text[index];
        if (!isalnum(ch) && ch != '_') {
            return false;
        }
    }
    return true;
}

static bool id_text(const char *text) {
    if (text == NULL) {
        return false;
    }
    size_t length = strlen(text);
    size_t version = SIZE_MAX;
    for (size_t index = 0; index + 2 < length; index++) {
        if (text[index] == '.' && text[index + 1] == 'v'
            && isdigit((unsigned char)text[index + 2])) {
            version = index;
        }
    }
    if (version == SIZE_MAX || version == 0) {
        return false;
    }
    if (memchr(text, '.', version) == NULL) {
        return false;
    }
    for (size_t index = version + 2; index < length; index++) {
        if (!isdigit((unsigned char)text[index])) {
            return false;
        }
    }
    size_t start = 0;
    for (size_t index = 0; index <= version; index++) {
        if (index == version || text[index] == '.') {
            if (!ident_segment(text + start, index - start)) {
                return false;
            }
            start = index + 1;
        }
    }
    return true;
}

static bool model_text(const char *text) {
    if (text == NULL || !isalnum((unsigned char)text[0])) {
        return false;
    }
    for (size_t index = 1; text[index] != '\0'; index++) {
        unsigned char ch = (unsigned char)text[index];
        if (!isalnum(ch) && ch != '.' && ch != '_' && ch != ':'
            && ch != '/' && ch != '-') {
            return false;
        }
    }
    return true;
}

static bool tool_text(const char *text) {
    if (text == NULL || text[0] == '\0') {
        return false;
    }
    for (size_t index = 0; text[index] != '\0'; index++) {
        unsigned char ch = (unsigned char)text[index];
        if (!isalnum(ch) && ch != '_' && ch != '.' && ch != ':'
            && ch != '-') {
            return false;
        }
    }
    return true;
}

static bool enum_text(const char *text, const char *const *values,
        size_t count) {
    if (text == NULL) {
        return false;
    }
    for (size_t index = 0; index < count; index++) {
        if (strcmp(text, values[index]) == 0) {
            return true;
        }
    }
    return false;
}

static bool optional_string(const PxValue *object, const char *key) {
    const PxValue *value = object_get(object, key);
    return value == NULL || value->type == PX_STR;
}

static bool optional_object(const PxValue *object, const char *key) {
    const PxValue *value = object_get(object, key);
    return value == NULL || value->type == PX_OBJ;
}

static bool schema_fail(PxPortableReport *report, const char *path) {
    report_set(report, "INVALID_SCHEMA", path);
    return false;
}

static bool schema_app(const PxValue *root, PxPortableReport *report) {
    static const char *const keys[] = {"name", "description"};
    const PxValue *app = object_get(root, "app");
    if (!is_object(app) || !only_keys(app, keys, 2)) {
        return schema_fail(report, "app");
    }
    const char *name = string_get(app, "name");
    if (!token_text(name)) {
        return schema_fail(report, "app.name");
    }
    if (!optional_string(app, "description")) {
        return schema_fail(report, "app.description");
    }
    return true;
}

static bool schema_model(const PxValue *root, PxPortableReport *report) {
    static const char *const keys[] = {"id", "params"};
    const PxValue *model = object_get(root, "model");
    if (!is_object(model) || !only_keys(model, keys, 2)) {
        return schema_fail(report, "model");
    }
    if (!model_text(string_get(model, "id"))) {
        return schema_fail(report, "model.id");
    }
    const PxValue *params = object_get(model, "params");
    if (params != NULL) {
        if (!is_object(params)) {
            return schema_fail(report, "model.params");
        }
        for (size_t index = 0; index < params->as.object.len; index++) {
            PxType type = params->as.object.pairs[index].value->type;
            if (type != PX_NUM && type != PX_BOOL && type != PX_STR) {
                return schema_fail(report, "model.params");
            }
        }
    }
    return true;
}

static bool schema_tools(const PxValue *root, PxPortableReport *report) {
    static const char *const keys[] = {
        "name", "description", "inputSchema", "approval"
    };
    const PxValue *tools = object_get(root, "tools");
    if (tools == NULL) {
        return true;
    }
    if (!is_array(tools)) {
        return schema_fail(report, "tools");
    }
    for (size_t index = 0; index < tools->as.array.len; index++) {
        const PxValue *tool = tools->as.array.items[index];
        if (!is_object(tool) || !only_keys(tool, keys, 4)) {
            return schema_fail(report, "tools");
        }
        if (!tool_text(string_get(tool, "name"))) {
            return schema_fail(report, "tools[].name");
        }
        if (!optional_string(tool, "description")) {
            return schema_fail(report, "tools[].description");
        }
        const PxValue *schema = object_get(tool, "inputSchema");
        if (schema != NULL && schema->type != PX_OBJ && schema->type != PX_ARR
            && schema->type != PX_BOOL) {
            return schema_fail(report, "tools[].inputSchema");
        }
        if (!optional_object(tool, "approval")) {
            return schema_fail(report, "tools[].approval");
        }
    }
    return true;
}

static bool schema_mcp(const PxValue *root, PxPortableReport *report) {
    static const char *const entry_keys[] = {"ref", "transport"};
    static const char *const transports[] = {"stdio", "http", "sse"};
    const PxValue *servers = object_get(root, "mcp_servers");
    if (servers == NULL) {
        return true;
    }
    if (!is_object(servers)) {
        return schema_fail(report, "mcp_servers");
    }
    for (size_t index = 0; index < servers->as.object.len; index++) {
        const PxValue *entry = servers->as.object.pairs[index].value;
        if (!is_object(entry) || !only_keys(entry, entry_keys, 2)) {
            return schema_fail(report, "mcp_servers");
        }
        if (!token_text(string_get(entry, "ref"))) {
            return schema_fail(report, "mcp_servers[].ref");
        }
        const char *transport = string_get(entry, "transport");
        if (transport != NULL && !enum_text(transport, transports, 3)) {
            return schema_fail(report, "mcp_servers[].transport");
        }
    }
    return true;
}

static bool schema_policy(const PxValue *root, PxPortableReport *report) {
    static const char *const keys[] = {"file"};
    const PxValue *policy = object_get(root, "policy");
    if (policy == NULL) {
        return true;
    }
    if (!is_object(policy) || !only_keys(policy, keys, 1)) {
        return schema_fail(report, "policy");
    }
    if (!optional_string(policy, "file")) {
        return schema_fail(report, "policy.file");
    }
    return true;
}

static bool schema_observability(const PxValue *root,
        PxPortableReport *report) {
    static const char *const keys[] = {"log_level"};
    static const char *const levels[] = {"debug", "info", "warn", "error"};
    const PxValue *observability = object_get(root, "observability");
    if (observability == NULL) {
        return true;
    }
    if (!is_object(observability)
        || !only_keys(observability, keys, 1)) {
        return schema_fail(report, "observability");
    }
    const char *level = string_get(observability, "log_level");
    if (level != NULL && !enum_text(level, levels, 4)) {
        return schema_fail(report, "observability.log_level");
    }
    return true;
}

static bool schema_profile(const PxValue *root, PxPortableReport *report) {
    static const char *const keys[] = {"mode", "effort"};
    static const char *const modes[] = {"neutral", "react", "reflexion"};
    static const char *const efforts[] = {"low", "medium", "high"};
    const PxValue *profile = object_get(root, "profile");
    if (profile == NULL) {
        return true;
    }
    if (!is_object(profile) || !only_keys(profile, keys, 2)) {
        return schema_fail(report, "profile");
    }
    const char *mode = string_get(profile, "mode");
    if (mode != NULL && !enum_text(mode, modes, 3)) {
        return schema_fail(report, "profile.mode");
    }
    const char *effort = string_get(profile, "effort");
    if (effort != NULL && !enum_text(effort, efforts, 3)) {
        return schema_fail(report, "profile.effort");
    }
    return true;
}

static bool schema_extensions(const PxValue *root, PxPortableReport *report) {
    static const char *const keys[] = {"id", "required", "config"};
    const PxValue *extensions = object_get(root, "extensions");
    if (extensions == NULL) {
        return true;
    }
    if (!is_array(extensions)) {
        return schema_fail(report, "extensions");
    }
    for (size_t index = 0; index < extensions->as.array.len; index++) {
        const PxValue *extension = extensions->as.array.items[index];
        if (!is_object(extension) || !only_keys(extension, keys, 3)) {
            return schema_fail(report, "extensions");
        }
        if (!id_text(string_get(extension, "id"))) {
            return schema_fail(report, "extensions[].id");
        }
        const PxValue *required = object_get(extension, "required");
        if (required != NULL && required->type != PX_BOOL) {
            return schema_fail(report, "extensions[].required");
        }
    }
    return true;
}

static bool schema_root(const PxValue *root, PxPortableReport *report) {
    static const char *const keys[] = {
        "localId", "core_config_version", "app", "model", "tools", "policy",
        "mcp_servers", "observability", "extensions", "profile"
    };
    if (!is_object(root) || !only_keys(root, keys, 10)) {
        return schema_fail(report, "config");
    }
    if (!token_text(string_get(root, "localId"))) {
        return schema_fail(report, "localId");
    }
    const char *version = string_get(root, "core_config_version");
    if (version == NULL || strcmp(version, "1.0") != 0) {
        return schema_fail(report, "core_config_version");
    }
    if (!schema_app(root, report) || !schema_model(root, report)
        || !schema_tools(root, report) || !schema_mcp(root, report)
        || !schema_policy(root, report)
        || !schema_observability(root, report)
        || !schema_profile(root, report)
        || !schema_extensions(root, report)) {
        return false;
    }
    return true;
}

static bool semantics_tools(const PxValue *root, PxPortableReport *report) {
    const PxValue *tools = object_get(root, "tools");
    if (tools == NULL) {
        return true;
    }
    for (size_t index = 0; index < tools->as.array.len; index++) {
        const char *name = string_get(tools->as.array.items[index], "name");
        for (size_t prior = 0; prior < index; prior++) {
            const char *other =
                string_get(tools->as.array.items[prior], "name");
            if (other != NULL && strcmp(name, other) == 0) {
                report_set(report, "INVALID_SCHEMA", "tools[].name");
                return false;
            }
        }
    }
    return true;
}

static bool semantics_extensions(const PxValue *root,
        PxPortableExtensionKnown known, void *known_ctx,
        PxPortableReport *report) {
    const PxValue *extensions = object_get(root, "extensions");
    if (extensions == NULL) {
        return true;
    }
    for (size_t index = 0; index < extensions->as.array.len; index++) {
        const PxValue *extension = extensions->as.array.items[index];
        const char *id = string_get(extension, "id");
        for (size_t prior = 0; prior < index; prior++) {
            const char *other =
                string_get(extensions->as.array.items[prior], "id");
            if (other != NULL && strcmp(id, other) == 0) {
                report_set(report, "INVALID_SEMANTICS", "extensions[].id");
                return false;
            }
        }
        const PxValue *required = object_get(extension, "required");
        bool is_required = required == NULL || required->as.boolean;
        if (is_required && (known == NULL || !known(id, known_ctx))) {
            report_set(report, "INVALID_SEMANTICS", "extensions[].id");
            return false;
        }
    }
    return true;
}

static bool semantics_identity(const PxValue *root,
        PxPortableReport *report) {
    const char *local = string_get(root, "localId");
    const char *app = string_get(object_get(root, "app"), "name");
    if (app != NULL && local != NULL && strcmp(app, local) == 0) {
        report_set(report, "INVALID_SEMANTICS", "app.name");
        return false;
    }
    return true;
}

PxPortableStatus px_portable_config_validate(PxArena *arena, const char *text,
        PxPortableExtensionKnown known, void *known_ctx,
        PxPortableReport *report) {
    if (report != NULL) {
        report->code = NULL;
        report->path = NULL;
    }
    if (arena == NULL || text == NULL) {
        report_set(report, "INVALID_JSON", "config");
        return PX_PC_INVALID_JSON;
    }
    PxValue *root = px_parse_strict(arena, text);
    if (root == NULL) {
        report_set(report, "INVALID_JSON", "config");
        return PX_PC_INVALID_JSON;
    }
    if (duplicate_keys(root) || !utf8_value(root)) {
        report_set(report, "INVALID_JSON", "config");
        return PX_PC_INVALID_JSON;
    }
    if (!schema_root(root, report)) {
        return PX_PC_INVALID_SCHEMA;
    }
    if (!semantics_tools(root, report)) {
        return PX_PC_INVALID_SCHEMA;
    }
    if (!semantics_identity(root, report)
        || !semantics_extensions(root, known, known_ctx, report)) {
        return PX_PC_INVALID_SEMANTICS;
    }
    return PX_PC_OK;
}

PxPortableStatus px_portable_config_load(PxArena *arena, const char *text,
        PxPortableExtensionKnown known, void *known_ctx, PxPortableConfig *out,
        PxPortableReport *report) {
    if (out == NULL) {
        report_set(report, "INVALID_SCHEMA", "config");
        return PX_PC_INVALID_SCHEMA;
    }
    PxPortableStatus status =
        px_portable_config_validate(arena, text, known, known_ctx, report);
    if (status != PX_PC_OK) {
        return status;
    }
    PxValue *root = px_parse_strict(arena, text);
    if (root == NULL) {
        report_set(report, "INVALID_JSON", "config");
        return PX_PC_INVALID_JSON;
    }
    memset(out, 0, sizeof(*out));
    out->root = root;
    out->local_id = string_get(root, "localId");
    const PxValue *app = object_get(root, "app");
    out->app_name = string_get(app, "name");
    out->app_description = string_get(app, "description");
    out->model_id = string_get(object_get(root, "model"), "id");
    const PxValue *observability = object_get(root, "observability");
    out->log_level = string_get(observability, "log_level");
    const PxValue *profile = object_get(root, "profile");
    out->profile_mode = string_get(profile, "mode");
    out->profile_effort = string_get(profile, "effort");
    return PX_PC_OK;
}

bool px_portable_config_allows_tool(const PxPortableConfig *config,
        const char *name) {
    if (config == NULL || config->root == NULL || name == NULL) {
        return false;
    }
    const PxValue *tools = object_get(config->root, "tools");
    if (tools == NULL) {
        return false;
    }
    for (size_t index = 0; index < tools->as.array.len; index++) {
        const char *tool = string_get(tools->as.array.items[index], "name");
        if (tool != NULL && strcmp(tool, name) == 0) {
            return true;
        }
    }
    return false;
}

PxPortableStatus px_portable_config_bind(const PxPortableConfig *config,
        PxPortableBindings *out, const PxPortableBindingSpec *specs,
        size_t spec_count, PxPortableReport *report) {
    if (config == NULL || out == NULL) {
        report_set(report, "BINDING_UNRESOLVED", "bindings");
        return PX_PC_BINDING_UNRESOLVED;
    }
    for (size_t index = 0; index < spec_count; index++) {
        const PxPortableBindingSpec *spec = &specs[index];
        bool resolved = false;
        if (strcmp(spec->kind, "model") == 0) {
            resolved = out->model_generate != NULL
                && spec->name != NULL && config->model_id != NULL
                && strcmp(spec->name, config->model_id) == 0;
        } else if (strcmp(spec->kind, "tool") == 0) {
            resolved = out->tool_invoke != NULL
                && px_portable_config_allows_tool(config, spec->name);
        } else if (strcmp(spec->kind, "policy") == 0) {
            resolved = out->policy != NULL;
        }
        if (!resolved) {
            report_set(report, "BINDING_UNRESOLVED", spec->name);
            return PX_PC_BINDING_UNRESOLVED;
        }
    }
    return PX_PC_OK;
}
