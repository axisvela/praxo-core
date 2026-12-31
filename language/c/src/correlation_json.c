#include "correlation_internal.h"

#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} PxcBuffer;

static void buffer_append_bytes(PxcBuffer *buffer, const char *text,
        size_t size) {
    if (buffer->len + size + 1 > buffer->cap) {
        size_t cap = buffer->cap == 0 ? 256 : buffer->cap;
        while (cap < buffer->len + size + 1) {
            cap *= 2;
        }
        char *data = realloc(buffer->data, cap);
        if (data == NULL) {
            return;
        }
        buffer->data = data;
        buffer->cap = cap;
    }
    if (size > 0) {
        memcpy(buffer->data + buffer->len, text, size);
    }
    buffer->len += size;
    buffer->data[buffer->len] = '\0';
}

static void buffer_append_text(PxcBuffer *buffer, const char *text) {
    buffer_append_bytes(buffer, text, strlen(text));
}

static void canonical_string(PxcBuffer *buffer, const char *text) {
    buffer_append_text(buffer, "\"");
    if (text != NULL) {
        for (const unsigned char *cursor = (const unsigned char *)text;
                *cursor != '\0'; cursor++) {
            unsigned char ch = *cursor;
            char escape[8];
            switch (ch) {
                case '"': buffer_append_text(buffer, "\\\""); break;
                case '\\': buffer_append_text(buffer, "\\\\"); break;
                case '\b': buffer_append_text(buffer, "\\b"); break;
                case '\f': buffer_append_text(buffer, "\\f"); break;
                case '\n': buffer_append_text(buffer, "\\n"); break;
                case '\r': buffer_append_text(buffer, "\\r"); break;
                case '\t': buffer_append_text(buffer, "\\t"); break;
                default:
                    if (ch < 0x20) {
                        snprintf(escape, sizeof(escape), "\\u%04x", ch);
                        buffer_append_text(buffer, escape);
                    } else {
                        char raw = (char)ch;
                        buffer_append_bytes(buffer, &raw, 1);
                    }
                    break;
            }
        }
    }
    buffer_append_text(buffer, "\"");
}

static int compare_pairs(const void *left, const void *right) {
    const PxPair *const *a = left;
    const PxPair *const *b = right;
    return strcmp((*a)->key, (*b)->key);
}

static void canonical_value(PxcBuffer *buffer, const PxValue *value) {
    if (value == NULL) {
        buffer_append_text(buffer, "null");
        return;
    }
    switch (value->type) {
        case PX_NULL:
            buffer_append_text(buffer, "null");
            break;
        case PX_BOOL:
            buffer_append_text(buffer, value->as.boolean ? "true" : "false");
            break;
        case PX_NUM: {
            char text[64];
            double number = value->as.number;
            if (isfinite(number) && floor(number) == number &&
                    fabs(number) < 1e15) {
                snprintf(text, sizeof(text), "%.0f", number);
            } else {
                snprintf(text, sizeof(text), "%.17g", number);
            }
            buffer_append_text(buffer, text);
            break;
        }
        case PX_STR:
            canonical_string(buffer, value->as.string);
            break;
        case PX_ARR:
            buffer_append_text(buffer, "[");
            for (size_t index = 0; index < value->as.array.len; index++) {
                if (index > 0) {
                    buffer_append_text(buffer, ",");
                }
                canonical_value(buffer, value->as.array.items[index]);
            }
            buffer_append_text(buffer, "]");
            break;
        case PX_OBJ: {
            size_t len = value->as.object.len;
            const PxPair **order = len == 0 ? NULL :
                malloc(sizeof(const PxPair *) * len);
            if (order == NULL && len > 0) {
                buffer_append_text(buffer, "{}");
                break;
            }
            for (size_t index = 0; index < len; index++) {
                order[index] = &value->as.object.pairs[index];
            }
            qsort(order, len, sizeof(const PxPair *), compare_pairs);
            buffer_append_text(buffer, "{");
            for (size_t index = 0; index < len; index++) {
                if (index > 0) {
                    buffer_append_text(buffer, ",");
                }
                canonical_string(buffer, order[index]->key);
                buffer_append_text(buffer, ":");
                canonical_value(buffer, order[index]->value);
            }
            buffer_append_text(buffer, "}");
            free(order);
            break;
        }
    }
}

char *pxc_canonical_json(PxArena *arena, const PxValue *value) {
    PxcBuffer buffer = {NULL, 0, 0};
    canonical_value(&buffer, value);
    char *out = px_arena_strdup(arena, buffer.data == NULL ? "" : buffer.data);
    free(buffer.data);
    return out;
}

size_t pxc_byte_len(const PxValue *value) {
    if (value != NULL && value->type == PX_STR) {
        return strlen(value->as.string);
    }
    PxcBuffer buffer = {NULL, 0, 0};
    canonical_value(&buffer, value);
    size_t size = buffer.len;
    free(buffer.data);
    return size;
}

PxValue *pxc_clone(PxArena *arena, const PxValue *value) {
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
            return px_str(arena, value->as.string);
        case PX_ARR: {
            PxValue *array = px_arr(arena);
            for (size_t index = 0; index < value->as.array.len; index++) {
                px_arr_push(arena, array,
                    pxc_clone(arena, value->as.array.items[index]));
            }
            return array;
        }
        case PX_OBJ: {
            PxValue *object = px_obj(arena);
            for (size_t index = 0; index < value->as.object.len; index++) {
                px_obj_set(arena, object, value->as.object.pairs[index].key,
                    pxc_clone(arena, value->as.object.pairs[index].value));
            }
            return object;
        }
    }
    return px_null(arena);
}

const char *pxc_get_string(const PxValue *object, const char *key) {
    if (object == NULL || object->type != PX_OBJ) {
        return NULL;
    }
    PxValue *value = px_obj_get(object, key);
    if (value == NULL || value->type != PX_STR) {
        return NULL;
    }
    return value->as.string;
}

const char *pxc_require_text(const PxValue *record, const char *key) {
    const char *text = pxc_get_string(record, key);
    if (text == NULL || text[0] == '\0' || !pxc_trimmed(text) ||
            pxc_has_control(text)) {
        return NULL;
    }
    return text;
}

bool pxc_has_control(const char *text) {
    if (text == NULL) {
        return false;
    }
    for (const unsigned char *cursor = (const unsigned char *)text;
            *cursor != '\0'; cursor++) {
        if (*cursor < 32 || *cursor == 127) {
            return true;
        }
    }
    return false;
}

size_t pxc_utf8_len(const char *text) {
    size_t count = 0;
    if (text == NULL) {
        return 0;
    }
    for (const unsigned char *cursor = (const unsigned char *)text;
            *cursor != '\0'; cursor++) {
        if ((*cursor & 0xC0) != 0x80) {
            count += 1;
        }
    }
    return count;
}

bool pxc_trimmed(const char *text) {
    if (text == NULL || text[0] == '\0') {
        return false;
    }
    size_t len = strlen(text);
    if (isspace((unsigned char)text[0]) ||
            isspace((unsigned char)text[len - 1])) {
        return false;
    }
    return true;
}

static bool id_char(unsigned char ch) {
    return (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') ||
        (ch >= '0' && ch <= '9') || ch == '.' || ch == '_' || ch == ':' ||
        ch == '-';
}

bool pxc_valid_id_cstr(const char *text) {
    if (text == NULL || text[0] == '\0' || !pxc_trimmed(text) ||
            pxc_utf8_len(text) > 128 || pxc_has_control(text)) {
        return false;
    }
    for (const unsigned char *cursor = (const unsigned char *)text;
            *cursor != '\0'; cursor++) {
        if (!id_char(*cursor)) {
            return false;
        }
    }
    return true;
}

const char *pxc_valid_id_value(const PxValue *value) {
    if (value == NULL || value->type != PX_STR) {
        return NULL;
    }
    return pxc_valid_id_cstr(value->as.string) ? value->as.string : NULL;
}

const char *pxc_valid_session_value(const PxValue *value) {
    if (value == NULL || value->type != PX_STR) {
        return NULL;
    }
    const char *text = value->as.string;
    if (text[0] == '\0' || pxc_utf8_len(text) > 128 || !pxc_trimmed(text) ||
            pxc_has_control(text)) {
        return NULL;
    }
    return text;
}

bool pxc_source_valid(const char *text) {
    if (text == NULL) {
        return false;
    }
    size_t len = strlen(text);
    if (len < 1 || len > 64) {
        return false;
    }
    unsigned char first = (unsigned char)text[0];
    if (!((first >= 'a' && first <= 'z') ||
            (first >= '0' && first <= '9'))) {
        return false;
    }
    for (size_t index = 1; index < len; index++) {
        unsigned char ch = (unsigned char)text[index];
        if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
                ch == '.' || ch == '_' || ch == '-')) {
            return false;
        }
    }
    return true;
}

bool pxc_ref_type_valid(const char *text) {
    if (text == NULL) {
        return false;
    }
    size_t len = strlen(text);
    if (len < 1 || len > 64) {
        return false;
    }
    if (text[0] < 'a' || text[0] > 'z') {
        return false;
    }
    for (size_t index = 1; index < len; index++) {
        unsigned char ch = (unsigned char)text[index];
        if (!((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
                (ch >= '0' && ch <= '9'))) {
            return false;
        }
    }
    return true;
}

bool pxc_type_allowed(const char *text, const char *const *types,
        size_t count) {
    for (size_t index = 0; index < count; index++) {
        if (strcmp(text, types[index]) == 0) {
            return true;
        }
    }
    return false;
}

bool pxc_edge_types(const char *type, const char *const **types,
        size_t *count) {
    static const char *const triggered[] = {"event", "operation", "process"};
    static const char *const retry[] = {"run", "operation"};
    static const char *const resume[] = {"run", "checkpoint"};
    static const char *const compensates[] = {"effect", "operation"};
    static const char *const authorized[] = {"policyDecision"};
    static const char *const approved[] = {"approval"};
    static const char *const human[] = {"humanDecision"};
    static const char *const evaluated[] = {"policyEvaluation"};
    static const char *const observes[] = {"effect", "receipt", "assertion"};
    static const char *const links_run[] = {"run"};
    struct {
        const char *name;
        const char *const *values;
        size_t count;
    } edges[] = {
        {"triggered-by", triggered, 3},
        {"retry-of", retry, 2},
        {"resume-of", resume, 2},
        {"compensates", compensates, 2},
        {"authorized-by", authorized, 1},
        {"approved-by", approved, 1},
        {"human-decided-by", human, 1},
        {"evaluated-by", evaluated, 1},
        {"observes", observes, 3},
        {"links-run", links_run, 1},
    };
    for (size_t index = 0; index < sizeof(edges) / sizeof(edges[0]); index++) {
        if (strcmp(type, edges[index].name) == 0) {
            *types = edges[index].values;
            *count = edges[index].count;
            return true;
        }
    }
    return false;
}

bool pxc_int_value(const PxValue *value, double *out) {
    if (value == NULL || value->type != PX_NUM) {
        return false;
    }
    double number = value->as.number;
    if (!isfinite(number) || floor(number) != number) {
        return false;
    }
    if (out != NULL) {
        *out = number;
    }
    return true;
}

bool pxc_py_truthy(const PxValue *value) {
    if (value == NULL || value->type == PX_NULL) {
        return false;
    }
    switch (value->type) {
        case PX_NULL: return false;
        case PX_BOOL: return value->as.boolean;
        case PX_NUM: return value->as.number != 0.0;
        case PX_STR: return value->as.string[0] != '\0';
        case PX_ARR: return value->as.array.len > 0;
        case PX_OBJ: return value->as.object.len > 0;
    }
    return false;
}

const PxValue *pxc_compat_get(const PxValue *record, const char *primary,
        const char *fallback) {
    if (record == NULL || record->type != PX_OBJ) {
        return NULL;
    }
    PxValue *value = px_obj_get(record, primary);
    if (value != NULL) {
        return value;
    }
    return px_obj_get(record, fallback);
}

bool pxc_snake_camel(const PxValue *record, const char *snake,
        const char *camel, const char **found_key, const PxValue **value,
        const char **error) {
    PxValue *snake_value = px_obj_get(record, snake);
    PxValue *camel_value = px_obj_get(record, camel);
    if (snake_value != NULL && camel_value != NULL &&
            !px_equals(snake_value, camel_value)) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (snake_value != NULL) {
        *found_key = snake;
        *value = snake_value;
        return true;
    }
    if (camel_value != NULL) {
        *found_key = camel;
        *value = camel_value;
        return true;
    }
    *found_key = camel;
    *value = NULL;
    return true;
}
