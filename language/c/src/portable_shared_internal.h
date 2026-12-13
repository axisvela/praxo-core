#ifndef PRAXO_PORTABLE_SHARED_INTERNAL_H
#define PRAXO_PORTABLE_SHARED_INTERNAL_H

#include "portable_shared.h"

#include <ctype.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

typedef struct {
    PxArena *arena;
    PxSharedDiagnostic *items;
    size_t len;
    size_t cap;
} PxSharedDiagBuilder;

static inline void px_shared_diag_init(PxSharedDiagBuilder *builder,
        PxArena *arena) {
    builder->arena = arena;
    builder->items = NULL;
    builder->len = 0;
    builder->cap = 0;
}

static inline void px_shared_diag_add(PxSharedDiagBuilder *builder,
        const char *stage, const char *code, const char *path) {
    if (builder->len == builder->cap) {
        size_t next = builder->cap == 0 ? 8 : builder->cap * 2;
        PxSharedDiagnostic *items =
            px_arena_alloc(builder->arena, next * sizeof(*items));
        if (items == NULL) {
            return;
        }
        if (builder->len > 0) {
            memcpy(items, builder->items, builder->len * sizeof(*items));
        }
        builder->items = items;
        builder->cap = next;
    }
    builder->items[builder->len].stage = stage;
    builder->items[builder->len].code = code;
    builder->items[builder->len].path = path;
    builder->len += 1;
}

static inline void px_shared_diag_publish(PxSharedDiagBuilder *builder,
        PxSharedDiagnosticList *diagnostics) {
    if (diagnostics != NULL) {
        diagnostics->items = builder->items;
        diagnostics->len = builder->len;
    }
}

static inline bool px_shared_is_obj(const PxValue *value) {
    return value != NULL && value->type == PX_OBJ;
}

static inline bool px_shared_is_arr(const PxValue *value) {
    return value != NULL && value->type == PX_ARR;
}

static inline const PxValue *px_shared_obj_get(const PxValue *object,
        const char *key) {
    return px_shared_is_obj(object) ? px_obj_get(object, key) : NULL;
}

static inline const char *px_shared_text_at(const PxValue *object,
        const char *key) {
    const PxValue *value = px_shared_obj_get(object, key);
    return value != NULL && value->type == PX_STR ? value->as.string : NULL;
}

static inline bool px_shared_has_key(const PxValue *object, const char *key) {
    return px_shared_obj_get(object, key) != NULL;
}

static inline bool px_shared_nonempty(const char *text) {
    return text != NULL && text[0] != '\0';
}

static inline bool px_shared_only_keys(const PxValue *object,
        const char *const *keys, size_t count) {
    if (!px_shared_is_obj(object)) {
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

static inline bool px_shared_int_at(const PxValue *object, const char *key,
        long long *out) {
    const PxValue *value = px_shared_obj_get(object, key);
    if (value == NULL || value->type != PX_NUM) {
        return false;
    }
    double number = value->as.number;
    if (!isfinite(number) || number < -2147483648.0
            || number > 2147483647.0) {
        return false;
    }
    long long converted = (long long)number;
    if ((double)converted != number) {
        return false;
    }
    *out = converted;
    return true;
}

static inline bool px_shared_utf8_valid(const char *text) {
    const unsigned char *in = (const unsigned char *)text;
    while (*in != 0) {
        unsigned char first = *in;
        int extra;
        unsigned int code;
        if (first < 0x80) {
            in++;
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
        in++;
        for (int index = 0; index < extra; index++) {
            if ((*in & 0xC0) != 0x80) {
                return false;
            }
            code = (code << 6) | (*in & 0x3F);
            in++;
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

static inline bool px_shared_semver_text(const char *text) {
    if (text == NULL) {
        return false;
    }
    const char *cursor = text;
    int parts = 0;
    for (;;) {
        int digits = 0;
        while (*cursor >= '0' && *cursor <= '9') {
            cursor++;
            digits++;
        }
        if (digits == 0) {
            return false;
        }
        parts++;
        if (*cursor == '\0') {
            return parts == 3;
        }
        if (*cursor != '.') {
            return false;
        }
        cursor++;
    }
}

static inline bool px_shared_env_text(const char *text) {
    if (text == NULL || text[0] == '\0') {
        return false;
    }
    unsigned char first = (unsigned char)text[0];
    bool alpha = (first >= 'A' && first <= 'Z')
        || (first >= 'a' && first <= 'z');
    if (!alpha && first != '_') {
        return false;
    }
    for (size_t index = 1; text[index] != '\0'; index++) {
        unsigned char ch = (unsigned char)text[index];
        bool digit = ch >= '0' && ch <= '9';
        bool letter = (ch >= 'A' && ch <= 'Z')
            || (ch >= 'a' && ch <= 'z');
        if (!digit && !letter && ch != '_') {
            return false;
        }
    }
    return true;
}

static inline bool px_shared_requirement_text(const char *text) {
    if (text == NULL || text[0] == '\0') {
        return false;
    }
    for (size_t index = 0; text[index] != '\0'; index++) {
        unsigned char ch = (unsigned char)text[index];
        bool first = index == 0;
        if (!(ch >= 'a' && ch <= 'z') && !(ch >= '0' && ch <= '9')
                && !(!first && (ch == '.' || ch == '-'))) {
            return false;
        }
    }
    return true;
}

static inline bool px_shared_binding_text(const char *text) {
    if (text == NULL || text[0] == '\0' || text[0] == '.') {
        return false;
    }
    if (strstr(text, "://") != NULL) {
        return false;
    }
    for (size_t index = 0; text[index] != '\0'; index++) {
        char ch = text[index];
        if (ch == '/' || ch == '\\' || ch == ' ' || ch == '\t'
                || ch == '\n') {
            return false;
        }
    }
    return true;
}

static inline bool px_shared_extension_text(const char *text) {
    if (text == NULL) {
        return false;
    }
    const char *last = strrchr(text, '.');
    if (last == NULL || last[1] != 'v' || last[2] == '\0') {
        return false;
    }
    for (const char *cursor = last + 2; *cursor != '\0'; cursor++) {
        if (!isdigit((unsigned char)*cursor)) {
            return false;
        }
    }
    size_t segments = 0;
    const char *segment = text;
    for (const char *cursor = text; cursor <= last; cursor++) {
        if (cursor != last && *cursor != '.') {
            continue;
        }
        size_t length = (size_t)(cursor - segment);
        if (length == 0) {
            return false;
        }
        for (size_t index = 0; index < length; index++) {
            unsigned char ch = (unsigned char)segment[index];
            if (!(ch >= 'a' && ch <= 'z') && !(ch >= '0' && ch <= '9')
                    && ch != '-') {
                return false;
            }
            if (index == 0) {
                bool head = segments == 0
                    ? (ch >= 'a' && ch <= 'z')
                    : ((ch >= 'a' && ch <= 'z')
                        || (ch >= '0' && ch <= '9'));
                if (!head) {
                    return false;
                }
            }
        }
        segments++;
        segment = cursor + 1;
    }
    return segments >= 2;
}

static inline size_t px_shared_tree_depth(const PxValue *value) {
    if (value == NULL) {
        return 0;
    }
    size_t deepest = 0;
    if (value->type == PX_ARR) {
        for (size_t index = 0; index < value->as.array.len; index++) {
            size_t depth = px_shared_tree_depth(value->as.array.items[index]);
            if (depth > deepest) {
                deepest = depth;
            }
        }
        return 1 + deepest;
    }
    if (value->type == PX_OBJ) {
        for (size_t index = 0; index < value->as.object.len; index++) {
            size_t depth =
                px_shared_tree_depth(value->as.object.pairs[index].value);
            if (depth > deepest) {
                deepest = depth;
            }
        }
        return 1 + deepest;
    }
    return 0;
}

static inline bool px_shared_tree_nonfinite(const PxValue *value) {
    if (value == NULL) {
        return false;
    }
    if (value->type == PX_NUM) {
        return !isfinite(value->as.number);
    }
    if (value->type == PX_ARR) {
        for (size_t index = 0; index < value->as.array.len; index++) {
            if (px_shared_tree_nonfinite(value->as.array.items[index])) {
                return true;
            }
        }
    }
    if (value->type == PX_OBJ) {
        for (size_t index = 0; index < value->as.object.len; index++) {
            if (px_shared_tree_nonfinite(
                    value->as.object.pairs[index].value)) {
                return true;
            }
        }
    }
    return false;
}

static inline size_t px_shared_string_end(const char *text, size_t start) {
    size_t index = start + 1;
    while (text[index] != '\0') {
        if (text[index] == '\\') {
            if (text[index + 1] == '\0') {
                return SIZE_MAX;
            }
            index += 2;
        } else if (text[index] == '"') {
            return index + 1;
        } else {
            index++;
        }
    }
    return SIZE_MAX;
}

static inline bool px_shared_value_end(const char *text, size_t *out) {
    size_t index = 0;
    while (text[index] == ' ' || text[index] == '\t'
            || text[index] == '\n' || text[index] == '\r') {
        index++;
    }
    if (text[index] == '\0') {
        return false;
    }
    if (text[index] == '"') {
        size_t end = px_shared_string_end(text, index);
        if (end == SIZE_MAX) {
            return false;
        }
        *out = end;
        return true;
    }
    if (text[index] == '{' || text[index] == '[') {
        size_t depth = 0;
        size_t cursor = index;
        while (text[cursor] != '\0') {
            if (text[cursor] == '"') {
                size_t end = px_shared_string_end(text, cursor);
                if (end == SIZE_MAX) {
                    return false;
                }
                cursor = end;
                continue;
            }
            if (text[cursor] == '{' || text[cursor] == '[') {
                depth++;
            } else if (text[cursor] == '}' || text[cursor] == ']') {
                depth--;
                if (depth == 0) {
                    *out = cursor + 1;
                    return true;
                }
            }
            cursor++;
        }
        return false;
    }
    size_t cursor = index;
    while (text[cursor] != '\0' && text[cursor] != ' ' && text[cursor] != '\t'
            && text[cursor] != '\n' && text[cursor] != '\r'
            && text[cursor] != ',' && text[cursor] != ']'
            && text[cursor] != '}') {
        cursor++;
    }
    *out = cursor;
    return true;
}

static inline bool px_shared_has_trailing(const char *text) {
    size_t end = 0;
    if (!px_shared_value_end(text, &end)) {
        return false;
    }
    while (text[end] == ' ' || text[end] == '\t' || text[end] == '\n'
            || text[end] == '\r') {
        end++;
    }
    return text[end] != '\0';
}

bool px_shared_validate_document(PxArena *arena, const char *text,
    bool host_allow_no_policy, PxValue **root,
    PxSharedDiagnosticList *diagnostics);

#endif
