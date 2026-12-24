#ifndef PRAXO_TEST_GOVERNANCE_V1_SUPPORT_H
#define PRAXO_TEST_GOVERNANCE_V1_SUPPORT_H

#include "praxo.h"
#include "praxo_core.h"

#include <assert.h>
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    PxArena *arena;
    PxValue *vector;
    PxValue *script;
    int step_index;
    PxValue *invocations;
    size_t invocation_count;
    PxValue *events;
    size_t event_count;
    PxValue *policy_names;
    size_t policy_count;
    PxValue *policy;
    const char *error_tool;
    PxValue *patch;
    PxValue *deep_patch;
    const char *rename;
    PxValue *interrupt_decision;
    PxValue *interrupt_arguments;
    PxValue *callback_patch;
} GovState;

static char *repo_file(const char *relative) {
    char *root = px_repo_root();
    assert(root != NULL);
    size_t n = strlen(root) + strlen(relative) + 2;
    char *path = malloc(n);
    snprintf(path, n, "%s/%s", root, relative);
    free(root);
    char *text = px_read_file(path);
    free(path);
    assert(text != NULL);
    return text;
}

static PxValue *gov_generate(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    GovState *state = ctx;
    if (state->step_index >= (int)state->script->as.array.len) {
        return NULL;
    }
    PxValue *step = state->script->as.array.items[state->step_index++];
    PxValue *response = px_obj(arena);
    const char *content = px_get_str(step, "content");
    px_obj_set(arena, response, "content",
        px_str(arena, content == NULL ? "" : content));
    PxValue *calls_node = px_obj_get(step, "toolCalls");
    if (calls_node != NULL && calls_node->type == PX_ARR) {
        PxValue *calls = px_arr(arena);
        for (size_t i = 0; i < calls_node->as.array.len; i++) {
            PxValue *source = calls_node->as.array.items[i];
            PxValue *call = px_obj(arena);
            px_obj_set(arena, call, "id",
                px_str(arena, px_get_str(source, "id")));
            px_obj_set(arena, call, "name",
                px_str(arena, px_get_str(source, "name")));
            PxValue *args = px_obj_get(source, "arguments");
            px_obj_set(arena, call, "arguments",
                args == NULL ? px_obj(arena) : args);
            px_arr_push(arena, calls, call);
        }
        px_obj_set(arena, response, "toolCalls", calls);
    }
    return response;
}

static PxValue *gov_invoke(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    GovState *state = ctx;
    PxValue *entry = px_obj(arena);
    px_obj_set(arena, entry, "name", px_str(arena, name));
    px_obj_set(arena, entry, "arguments", arguments);
    px_arr_push(arena, state->invocations, entry);
    state->invocation_count++;
    return px_str(arena, "done");
}

static void gov_emit(const char *kind, void *ctx) {
    GovState *state = ctx;
    px_arr_push(state->arena, state->events, px_str(state->arena, kind));
    state->event_count++;
}

static bool string_in_array(PxValue *array, const char *value) {
    if (array == NULL || array->type != PX_ARR || value == NULL) {
        return false;
    }
    for (size_t i = 0; i < array->as.array.len; i++) {
        PxValue *item = array->as.array.items[i];
        if (item != NULL && item->type == PX_STR
                && strcmp(item->as.string, value) == 0) {
            return true;
        }
    }
    return false;
}

static const PxValue *nested_path(PxValue *arguments, const char *path) {
    if (arguments == NULL || arguments->type != PX_OBJ || path == NULL) {
        return NULL;
    }
    const PxValue *current = arguments;
    const char *cursor = path;
    while (*cursor != '\0') {
        const char *dot = strchr(cursor, '.');
        size_t len = dot == NULL ? strlen(cursor) : (size_t)(dot - cursor);
        char key[128];
        assert(len < sizeof(key));
        memcpy(key, cursor, len);
        key[len] = '\0';
        if (current == NULL || current->type != PX_OBJ) {
            return NULL;
        }
        current = px_obj_get(current, key);
        if (current == NULL) {
            return NULL;
        }
        cursor = dot == NULL ? cursor + strlen(cursor) : dot + 1;
    }
    return current;
}

static bool value_allowed(PxValue *values, const PxValue *value) {
    if (values == NULL || values->type != PX_ARR || value == NULL) {
        return false;
    }
    for (size_t i = 0; i < values->as.array.len; i++) {
        PxValue *item = values->as.array.items[i];
        if (value->type == PX_STR && item != NULL && item->type == PX_STR
                && strcmp(item->as.string, value->as.string) == 0) {
            return true;
        }
    }
    return false;
}

static const char *gov_authorize(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)session_id;
    GovState *state = ctx;
    if (strcmp(kind, "model.generate") == 0) {
        return NULL;
    }
    if (strcmp(kind, "tool.invoke") != 0) {
        return "AGENT_POLICY_DENIED";
    }
    px_arr_push(state->arena, state->policy_names,
        px_str(state->arena, tool_name == NULL ? "" : tool_name));
    state->policy_count++;
    if (state->error_tool != NULL && tool_name != NULL
            && strcmp(tool_name, state->error_tool) == 0) {
        return "POLICY_ERROR";
    }
    if (state->policy != NULL
            && string_in_array(px_obj_get(state->policy, "denyTools"), tool_name)) {
        return "AGENT_POLICY_DENIED";
    }
    const char *nested = state->policy == NULL ? NULL
        : px_get_str(state->policy, "allowNestedPath");
    const char *argument = state->policy == NULL ? NULL
        : px_get_str(state->policy, "allowArgument");
    PxValue *values = state->policy == NULL ? NULL
        : px_obj_get(state->policy, "allowValues");
    const PxValue *actual = NULL;
    if (nested != NULL) {
        actual = nested_path(arguments, nested);
    } else if (argument != NULL && arguments != NULL
            && arguments->type == PX_OBJ) {
        actual = px_obj_get(arguments, argument);
    }
    if (nested != NULL || argument != NULL) {
        bool allowed = actual != NULL && value_allowed(values, actual);
        return allowed ? NULL : "AGENT_POLICY_DENIED";
    }
    return NULL;
}


#endif
