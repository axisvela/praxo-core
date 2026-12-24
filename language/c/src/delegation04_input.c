#include "delegation04_internal.h"
#include "json_strict.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

static bool d4_is_integer(const PxValue *value, long long *out) {
    if (value == NULL || value->type != PX_NUM) {
        return false;
    }
    double number = value->as.number;
    if (!isfinite(number) || number < 0
            || number > (double)PRAXO_DELEG04_MAX_INTEGER
            || floor(number) != number) {
        return false;
    }
    *out = (long long)number;
    return true;
}

static bool d4_no_float_tokens(const char *text, size_t len) {
    bool in_string = false;
    bool escaped = false;
    for (size_t i = 0; i < len; i++) {
        char ch = text[i];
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
            continue;
        }
        if (ch == '-' || (ch >= '0' && ch <= '9')) {
            size_t j = i;
            bool fractional = false;
            while (j < len) {
                char token = text[j];
                if (token == '.' || token == 'e' || token == 'E') {
                    fractional = true;
                } else if (!((token >= '0' && token <= '9')
                        || token == '+' || token == '-')) {
                    break;
                }
                j++;
            }
            if (fractional) {
                return false;
            }
            i = j - 1;
        }
    }
    return true;
}

static char *d4_copy_text(const char *text, size_t len) {
    char *copy = malloc(len + 1);
    if (copy == NULL) {
        return NULL;
    }
    if (len > 0 && text != NULL) {
        memcpy(copy, text, len);
    }
    copy[len] = '\0';
    return copy;
}

void px_deleg04_root_config_init(PxDeleg04RootConfig *config) {
    if (config == NULL) {
        return;
    }
    memset(config, 0, sizeof(*config));
    config->max_steps = 8;
}

int px_d4_unit_index(const char *unit) {
    if (unit == NULL) {
        return -1;
    }
    if (strcmp(unit, "childRuns") == 0 || strcmp(unit, "child") == 0) {
        return 0;
    }
    if (strcmp(unit, "modelCalls") == 0 || strcmp(unit, "model.generate") == 0
            || strcmp(unit, "model") == 0) {
        return 1;
    }
    if (strcmp(unit, "toolCalls") == 0 || strcmp(unit, "tool.invoke") == 0
            || strcmp(unit, "tool") == 0) {
        return 2;
    }
    return -1;
}

const char *px_d4_unit_name(int idx) {
    if (idx == 0) {
        return "childRuns";
    }
    if (idx == 1) {
        return "modelCalls";
    }
    if (idx == 2) {
        return "toolCalls";
    }
    return "";
}

bool px_d4_str_in(const char *const *list, size_t count, const char *value) {
    if (value == NULL || list == NULL) {
        return false;
    }
    for (size_t i = 0; i < count; i++) {
        if (list[i] != NULL && strcmp(list[i], value) == 0) {
            return true;
        }
    }
    return false;
}

PxValue *px_d4_clone_value(PxArena *arena, const PxValue *value) {
    if (value == NULL) {
        return px_null(arena);
    }
    switch (value->type) {
    case PX_NULL:
        return px_null(arena);
    case PX_BOOL:
        return px_bool(arena, value->as.boolean);
    case PX_NUM:
        return px_num(arena, value->as.number);
    case PX_STR:
        return px_str(arena, value->as.string == NULL ? "" : value->as.string);
    case PX_ARR: {
        PxValue *out = px_arr(arena);
        for (size_t i = 0; i < value->as.array.len; i++) {
            px_arr_push(arena, out, px_d4_clone_value(arena,
                value->as.array.items[i]));
        }
        return out;
    }
    case PX_OBJ: {
        PxValue *out = px_obj(arena);
        for (size_t i = 0; i < value->as.object.len; i++) {
            px_obj_set(arena, out, value->as.object.pairs[i].key,
                px_d4_clone_value(arena, value->as.object.pairs[i].value));
        }
        return out;
    }
    }
    return px_null(arena);
}

static bool d4_parse_limits_value(const PxValue *limits, PxDeleg04Limits *out) {
    if (limits == NULL || limits->type != PX_OBJ || limits->as.object.len != 4) {
        return false;
    }
    const PxValue *child = px_obj_get(limits, "childRuns");
    const PxValue *model = px_obj_get(limits, "modelCalls");
    const PxValue *tool = px_obj_get(limits, "toolCalls");
    const PxValue *depth = px_obj_get(limits, "maxDepth");
    long long values[4];
    if (!d4_is_integer(child, &values[0]) || !d4_is_integer(model, &values[1])
            || !d4_is_integer(tool, &values[2])
            || !d4_is_integer(depth, &values[3])) {
        return false;
    }
    out->child_runs = (int)values[0];
    out->model_calls = (int)values[1];
    out->tool_calls = (int)values[2];
    out->max_depth = (int)values[3];
    return true;
}

bool px_deleg04_limits_parse_json(const char *text, size_t len,
        PxDeleg04Limits *out) {
    if (text == NULL || out == NULL || len == 0
            || !d4_no_float_tokens(text, len)) {
        return false;
    }
    char *copy = d4_copy_text(text, len);
    if (copy == NULL) {
        return false;
    }
    PxArena arena;
    px_arena_init(&arena);
    PxValue *value = px_parse_strict(&arena, copy);
    free(copy);
    bool ok = value != NULL && value->type == PX_OBJ
        && value->as.object.len == 4
        && d4_parse_limits_value(value, out);
    px_arena_free(&arena);
    return ok;
}

static const char *d4_parse_string_list(PxArena *arena, const PxValue *value,
        const char *const **out, size_t *count, bool required) {
    if (value == NULL) {
        if (required) {
            return "input-denied";
        }
        *out = NULL;
        *count = 0;
        return NULL;
    }
    if (value->type != PX_ARR) {
        return "input-denied";
    }
    const char **items = px_arena_alloc(arena,
        (value->as.array.len == 0 ? 1 : value->as.array.len)
        * sizeof(*items));
    if (items == NULL) {
        return "input-denied";
    }
    for (size_t i = 0; i < value->as.array.len; i++) {
        PxValue *item = value->as.array.items[i];
        if (item == NULL || item->type != PX_STR) {
            return "input-denied";
        }
        items[i] = px_arena_strdup(arena, item->as.string);
    }
    *out = items;
    *count = value->as.array.len;
    return NULL;
}

bool px_deleg04_root_config_parse_json(PxArena *arena, const char *text,
        PxDeleg04RootConfig *out, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (arena == NULL || text == NULL || out == NULL) {
        if (error != NULL) {
            *error = "input-denied";
        }
        return false;
    }
    px_deleg04_root_config_init(out);
    size_t len = strlen(text);
    if (len == 0 || !d4_no_float_tokens(text, len)) {
        if (error != NULL) {
            *error = "input-denied";
        }
        return false;
    }
    PxValue *root = px_parse_strict(arena, text);
    if (root == NULL || root->type != PX_OBJ) {
        if (error != NULL) {
            *error = "input-denied";
        }
        return false;
    }
    const PxValue *limits = px_obj_get(root, "limits");
    const PxValue *depth = px_obj_get(root, "maxDepth");
    if (limits == NULL || limits->type != PX_OBJ || limits->as.object.len != 3) {
        if (error != NULL) {
            *error = "input-denied";
        }
        return false;
    }
    long long child, model, tool, max_depth;
    if (!d4_is_integer(px_obj_get(limits, "childRuns"), &child)
            || !d4_is_integer(px_obj_get(limits, "modelCalls"), &model)
            || !d4_is_integer(px_obj_get(limits, "toolCalls"), &tool)
            || !d4_is_integer(depth, &max_depth)) {
        if (error != NULL) {
            *error = "input-denied";
        }
        return false;
    }
    out->limits.child_runs = (int)child;
    out->limits.model_calls = (int)model;
    out->limits.tool_calls = (int)tool;
    out->limits.max_depth = (int)max_depth;
    const char *list_error = d4_parse_string_list(arena,
        px_obj_get(root, "tools"), &out->tools, &out->tool_count, true);
    if (list_error == NULL) {
        list_error = d4_parse_string_list(arena,
            px_obj_get(root, "delegable"), &out->delegable,
            &out->delegable_count, true);
    }
    if (list_error == NULL) {
        list_error = d4_parse_string_list(arena,
            px_obj_get(root, "ceiling"), &out->ceiling, &out->ceiling_count,
            true);
    }
    if (list_error == NULL) {
        list_error = d4_parse_string_list(arena,
            px_obj_get(root, "deniedTools"), &out->denied_tools,
            &out->denied_tool_count, false);
    }
    if (list_error != NULL) {
        if (error != NULL) {
            *error = list_error;
        }
        return false;
    }
    const PxValue *policy_error = px_obj_get(root, "policyError");
    if (policy_error != NULL) {
        if (policy_error->type != PX_BOOL) {
            if (error != NULL) {
                *error = "input-denied";
            }
            return false;
        }
        out->policy_error = policy_error->as.boolean;
    }
    out->max_steps = 8;
    return true;
}

static const char *const D4_RESET_FIELDS[] = {
    "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent",
    "policy", "registry",
};

bool px_d4_parse_launch(PxArena *arena, const char *text, const char **prompt,
        const char ***tools, size_t *tool_count, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (arena == NULL || text == NULL || prompt == NULL || tools == NULL
            || tool_count == NULL) {
        if (error != NULL) {
            *error = "input-denied";
        }
        return false;
    }
    PxValue *root = px_parse_strict(arena, text);
    if (root == NULL || root->type != PX_OBJ) {
        if (error != NULL) {
            *error = "input-denied";
        }
        return false;
    }
    for (size_t i = 0; i < sizeof(D4_RESET_FIELDS) / sizeof(D4_RESET_FIELDS[0]); i++) {
        if (px_obj_get(root, D4_RESET_FIELDS[i]) != NULL) {
            if (error != NULL) {
                *error = "reset-denied";
            }
            return false;
        }
    }
    if (root->as.object.len != 2 || px_obj_get(root, "prompt") == NULL
            || px_obj_get(root, "tools") == NULL) {
        if (error != NULL) {
            *error = "input-denied";
        }
        return false;
    }
    const PxValue *prompt_value = px_obj_get(root, "prompt");
    const PxValue *tools_value = px_obj_get(root, "tools");
    if (prompt_value->type != PX_STR || tools_value->type != PX_ARR) {
        if (error != NULL) {
            *error = "input-denied";
        }
        return false;
    }
    const char **items = px_arena_alloc(arena,
        (tools_value->as.array.len == 0 ? 1 : tools_value->as.array.len)
        * sizeof(*items));
    if (items == NULL) {
        if (error != NULL) {
            *error = "input-denied";
        }
        return false;
    }
    for (size_t i = 0; i < tools_value->as.array.len; i++) {
        PxValue *item = tools_value->as.array.items[i];
        if (item == NULL || item->type != PX_STR) {
            if (error != NULL) {
                *error = "input-denied";
            }
            return false;
        }
        items[i] = px_arena_strdup(arena, item->as.string);
    }
    *prompt = px_arena_strdup(arena, prompt_value->as.string);
    *tools = items;
    *tool_count = tools_value->as.array.len;
    return true;
}

bool px_d4_owns_node_locked(const PxDeleg04Manager *m,
        const PxDeleg04Node *node) {
    if (m == NULL || node == NULL) {
        return false;
    }
    for (const PxDeleg04Node *item = m->nodes; item != NULL; item = item->next) {
        if (item == node) {
            return true;
        }
    }
    return false;
}

void px_d4_sweep_cancelled_tasks_locked(PxDeleg04Manager *m) {
    for (PxDeleg04Task *task = m->tasks; task != NULL; task = task->next) {
        if (!task->done && task->node != NULL
                && px_deleg04_node_is_cancelled(task->node)) {
            task->done = true;
            task->status_state = 3;
            task->info.status = "canceled";
            task->info.output = "";
            task->info.error = "";
            px_sync04_broadcast(&m->cv);
        }
    }
}
