#include "praxo_core.h"
#include "jsonschema.h"

#include <ctype.h>
#include <stdint.h>
#include <string.h>

static bool pii_char(char ch) {
    return isalnum((unsigned char)ch) || strchr("._%+-", ch) != NULL;
}

static bool pii_redact_pass(const char *text, size_t size, char *output,
        size_t capacity, size_t *written_out) {
    size_t written = 0;
    size_t cursor = 0;
    while (cursor < size) {
        size_t at = cursor;
        while (at < size && text[at] != '@') {
            at++;
        }
        if (at >= size) {
            size_t count = size - cursor;
            if (written > capacity || count > capacity - written) {
                return false;
            }
            if (output != NULL) {
                memcpy(output + written, text + cursor, count);
            }
            written += count;
            break;
        }
        size_t first = at;
        while (first > cursor && pii_char(text[first - 1])) {
            first--;
        }
        size_t last = at + 1;
        while (last < size && (isalnum((unsigned char)text[last])
                || text[last] == '.' || text[last] == '-')) {
            last++;
        }
        size_t last_dot = 0;
        for (size_t index = at + 1; index < last; index++) {
            if (text[index] == '.') {
                last_dot = index;
            }
        }
        size_t suffix = last_dot + 1;
        while (suffix < last && isalpha((unsigned char)text[suffix])) {
            suffix++;
        }
        if (first < at && last_dot > at + 1 && suffix - last_dot - 1 >= 2) {
            size_t prefix = first - cursor;
            if (prefix > SIZE_MAX - written) {
                return false;
            }
            size_t after_prefix = written + prefix;
            if (after_prefix > capacity || 16 > capacity - after_prefix) {
                return false;
            }
            if (output != NULL) {
                memcpy(output + written, text + cursor, prefix);
                memcpy(output + after_prefix, "[REDACTED:email]", 16);
            }
            written = after_prefix + 16;
            cursor = suffix;
        } else {
            if (written >= capacity) {
                return false;
            }
            if (output != NULL) {
                output[written] = text[cursor];
            }
            written++;
            cursor++;
        }
    }
    *written_out = written;
    return true;
}

char *px_pii_redact(PxArena *arena, const char *text) {
    if (arena == NULL) {
        return NULL;
    }
    if (text == NULL) {
        text = "";
    }
    size_t size = strlen(text);
    size_t needed = 0;
    if (!pii_redact_pass(text, size, NULL, SIZE_MAX, &needed)
            || needed == SIZE_MAX) {
        return NULL;
    }
    char *output = px_arena_alloc(arena, needed + 1);
    if (output == NULL) {
        return NULL;
    }
    size_t written = 0;
    if (!pii_redact_pass(text, size, output, needed + 1, &written)) {
        return NULL;
    }
    output[written] = '\0';
    return output;
}

PxValue *px_redact_value(PxArena *arena, PxValue *value) {
    if (value == NULL) {
        return NULL;
    }
    switch (value->type) {
    case PX_STR:
        return px_str(arena, px_pii_redact(arena, value->as.string));
    case PX_ARR: {
        PxValue *array = px_arr(arena);
        for (size_t index = 0; index < value->as.array.len; index++) {
            px_arr_push(arena, array, px_redact_value(arena, value->as.array.items[index]));
        }
        return array;
    }
    case PX_OBJ: {
        PxValue *object = px_obj(arena);
        for (size_t index = 0; index < value->as.object.len; index++) {
            PxPair *pair = &value->as.object.pairs[index];
            px_obj_set(arena, object, pair->key, px_redact_value(arena, pair->value));
        }
        return object;
    }
    default:
        return value;
    }
}

#define PX_PII_REDACTION_MAX_DEPTH 32
#define PX_PII_REDACTION_MAX_NODES 4096
#define PX_PII_REDACTION_MAX_STRING_BYTES (1u << 20)

static PxValue *redact_event_walk(PxArena *arena, PxValue *value, int depth,
        size_t *nodes, const char **error) {
    if (depth > PX_PII_REDACTION_MAX_DEPTH) {
        *error = "POLICY_ERROR";
        return NULL;
    }
    if (depth > 0) {
        (*nodes)++;
        if (*nodes > PX_PII_REDACTION_MAX_NODES) {
            *error = "POLICY_ERROR";
            return NULL;
        }
    }
    switch (value->type) {
    case PX_STR:
        if (strlen(value->as.string) > PX_PII_REDACTION_MAX_STRING_BYTES) {
            *error = "POLICY_ERROR";
            return NULL;
        }
        return px_str(arena, px_pii_redact(arena, value->as.string));
    case PX_ARR: {
        PxValue *array = px_arr(arena);
        for (size_t index = 0; index < value->as.array.len; index++) {
            PxValue *item = redact_event_walk(arena,
                value->as.array.items[index], depth + 1, nodes, error);
            if (item == NULL) {
                return NULL;
            }
            px_arr_push(arena, array, item);
        }
        return array;
    }
    case PX_OBJ: {
        PxValue *object = px_obj(arena);
        for (size_t index = 0; index < value->as.object.len; index++) {
            PxPair *pair = &value->as.object.pairs[index];
            PxValue *item = redact_event_walk(arena, pair->value, depth + 1,
                nodes, error);
            if (item == NULL) {
                return NULL;
            }
            px_obj_set(arena, object, pair->key, item);
        }
        return object;
    }
    default:
        return value;
    }
}

PxValue *px_redact_event_value(PxArena *arena, PxValue *value,
        const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (value == NULL) {
        return NULL;
    }
    size_t nodes = 1;
    const char *failure = NULL;
    PxValue *redacted = redact_event_walk(arena, value, 0, &nodes, &failure);
    if (failure != NULL) {
        if (error != NULL) {
            *error = failure;
        }
        return NULL;
    }
    return redacted;
}

PxValue *px_extract_json(PxArena *arena, const char *text) {
    if (text == NULL) {
        return NULL;
    }
    PxValue *direct = px_parse(arena, text);
    if (direct != NULL) {
        return direct;
    }
    const char *start = NULL;
    for (const char *cursor = text; *cursor != '\0'; cursor++) {
        if (*cursor == '{' || *cursor == '[') {
            start = cursor;
            break;
        }
    }
    return start == NULL ? NULL : px_parse(arena, start);
}

static bool valid_structured(PxArena *arena, PxValue *schema, const char *text) {
    PxValue *value = px_extract_json(arena, text);
    if (value == NULL) {
        return false;
    }
    PxValue *errors = px_arr(arena);
    px_schema_validate(arena, schema, value, "$", errors);
    return errors->as.array.len == 0;
}

static char *structured_attempt(PxArena *arena, const PxStructuredOutput *config,
        const char *text, int attempt) {
    if (valid_structured(arena, config->schema, text)) {
        return (char *)text;
    }
    if (attempt >= config->max_repairs || config->repairer == NULL) {
        return NULL;
    }
    char *repaired = config->repairer(arena, text, config->ctx);
    if (repaired == NULL || repaired[0] == '\0') {
        return NULL;
    }
    return structured_attempt(arena, config, repaired, attempt + 1);
}

char *px_apply_structured(PxArena *arena, const PxStructuredOutput *config,
        const char *text) {
    return structured_attempt(arena, config, text, 0);
}

void px_call_limit_init(PxCallLimit *limit, int model_limit, int tool_limit) {
    limit->model_limit = model_limit;
    limit->tool_limit = tool_limit;
    limit->models = 0;
    limit->tools = 0;
}

const char *px_call_limit_model(PxCallLimit *limit) {
    limit->models++;
    return limit->model_limit > 0 && limit->models > limit->model_limit
        ? "AGENT_MODEL_CALL_LIMIT" : NULL;
}

const char *px_call_limit_tool(PxCallLimit *limit) {
    limit->tools++;
    return limit->tool_limit > 0 && limit->tools > limit->tool_limit
        ? "AGENT_TOOL_CALL_LIMIT" : NULL;
}

static const char *STREAM_KINDS[] = {
    "values", "updates", "messages", "tasks", "debug", "checkpoint"
};

size_t px_stream_kinds(const char ***out) {
    *out = STREAM_KINDS;
    return sizeof(STREAM_KINDS) / sizeof(STREAM_KINDS[0]);
}

const char *px_fallback(const char *primary, const char *fallback,
        bool primary_failed) {
    return primary_failed ? fallback : primary;
}

size_t px_select_tools(PxArena *arena, const char **selection,
        size_t selection_count, const char **tools, size_t tool_count,
        const char ***out) {
    const char **selected = px_arena_alloc(arena, sizeof(char *) * (tool_count + 1));
    size_t count = 0;
    for (size_t index = 0; index < tool_count; index++) {
        if (px_check_tool_selected(selection, selection_count, tools[index]) == NULL) {
            selected[count++] = tools[index];
        }
    }
    *out = selected;
    return count;
}

const char *px_check_tool_selected(const char **selection,
        size_t selection_count, const char *name) {
    for (size_t index = 0; index < selection_count; index++) {
        if (selection[index] != NULL && name != NULL && strcmp(selection[index], name) == 0) {
            return NULL;
        }
    }
    return "AGENT_TOOL_NOT_SELECTED";
}
