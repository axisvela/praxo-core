#include "jsonschema.h"

#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "pattern.h"

static void add_error(
    PxArena *arena, PxValue *errors, const char *path, const char *message) {
    PxValue *error = px_obj(arena);
    px_obj_set(arena, error, "path", px_str(arena, path));
    px_obj_set(arena, error, "message", px_str(arena, message));
    px_arr_push(arena, errors, error);
}

static size_t utf8_length(const char *text) {
    size_t length = 0;
    for (const unsigned char *cursor = (const unsigned char *)text;
         *cursor != '\0';
         cursor++) {
        if ((*cursor & 0xC0) != 0x80) {
            length++;
        }
    }
    return length;
}

static bool enum_contains(PxValue *values, PxValue *data) {
    if (values == NULL || values->type != PX_ARR
            || values->as.array.len == 0) {
        return true;
    }
    for (size_t index = 0; index < values->as.array.len; index++) {
        if (px_equals(values->as.array.items[index], data)) {
            return true;
        }
    }
    return false;
}

static void check_enum(PxArena *arena, PxValue *schema, PxValue *data,
        const char *path, PxValue *errors) {
    if (!enum_contains(px_obj_get(schema, "enum"), data)) {
        add_error(arena, errors, path, "enum");
    }
}

static void px_schema_visit(
    PxArena *arena,
    PxValue *schema,
    PxValue *data,
    const char *path,
    PxValue *errors) {
    if (schema == NULL || schema->type != PX_OBJ) {
        return;
    }
    const char *type = px_get_str(schema, "type");
    if (data == NULL || data->type == PX_NULL) {
        if (type != NULL) {
            add_error(arena, errors, path, "null");
        } else {
            check_enum(arena, schema, data, path, errors);
        }
        return;
    }
    if (type == NULL) {
        check_enum(arena, schema, data, path, errors);
        return;
    }
    if (strcmp(type, "object") == 0) {
        if (data->type != PX_OBJ) {
            add_error(arena, errors, path, "expected object");
            return;
        }
        PxValue *required = px_obj_get(schema, "required");
        if (required != NULL && required->type == PX_ARR) {
            for (size_t index = 0; index < required->as.array.len; index++) {
                PxValue *item = required->as.array.items[index];
                if (item == NULL || item->type != PX_STR
                        || item->as.string == NULL) {
                    add_error(arena, errors, path, "required");
                    continue;
                }
                const char *name = item->as.string;
                if (px_obj_get(data, name) == NULL) {
                    size_t size = strlen(path) + strlen(name) + 2;
                    char *child = px_arena_alloc(arena, size);
                    if (child != NULL) {
                        snprintf(child, size, "%s.%s", path, name);
                        add_error(arena, errors, child, "required");
                    }
                }
            }
        }
        PxValue *properties = px_obj_get(schema, "properties");
        if (properties != NULL && properties->type == PX_OBJ) {
            for (size_t index = 0; index < properties->as.object.len; index++) {
                PxPair *pair = &properties->as.object.pairs[index];
                PxValue *value = px_obj_get(data, pair->key);
                if (value != NULL) {
                    size_t size = strlen(path) + strlen(pair->key) + 2;
                    char *child = px_arena_alloc(arena, size);
                    snprintf(child, size, "%s.%s", path, pair->key);
                    px_schema_visit(
                        arena, pair->value, value, child, errors);
                }
            }
        }
        check_enum(arena, schema, data, path, errors);
        return;
    }
    if (strcmp(type, "array") == 0) {
        if (data->type != PX_ARR) {
            add_error(arena, errors, path, "expected array");
            return;
        }
        PxValue *items = px_obj_get(schema, "items");
        if (items != NULL) {
            for (size_t index = 0; index < data->as.array.len; index++) {
                char child[256];
                snprintf(child, sizeof(child), "%s[%zu]", path, index);
                px_schema_visit(
                    arena, items, data->as.array.items[index], child, errors);
            }
        }
        check_enum(arena, schema, data, path, errors);
        return;
    }
    if (strcmp(type, "string") == 0) {
        if (data->type != PX_STR) {
            add_error(arena, errors, path, "expected string");
            return;
        }
        size_t length = utf8_length(data->as.string);
        double min = px_get_num(schema, "minLength", 0);
        double max = px_get_num(schema, "maxLength", 0);
        const char *pattern = px_get_str(schema, "pattern");
        bool ok = true;
        if (min > 0 && (double)length < min) {
            ok = false;
        }
        if (max > 0 && (double)length > max) {
            ok = false;
        }
        if (pattern != NULL && !px_pattern_match(pattern, data->as.string)) {
            ok = false;
        }
        if (!enum_contains(px_obj_get(schema, "enum"), data)) {
            ok = false;
        }
        if (!ok) {
            add_error(arena, errors, path, "string constraint");
        }
        return;
    }
    if (strcmp(type, "number") == 0 || strcmp(type, "integer") == 0) {
        if (data->type != PX_NUM) {
            add_error(arena, errors, path, "expected number");
            return;
        }
        if (strcmp(type, "integer") == 0
                && floor(data->as.number) != data->as.number) {
            add_error(arena, errors, path, "expected integer");
            return;
        }
        double minimum = px_get_num(schema, "minimum", 0);
        double maximum = px_get_num(schema, "maximum", 0);
        bool ok = !(minimum != 0 && data->as.number < minimum)
               && !(maximum != 0 && data->as.number > maximum)
               && enum_contains(px_obj_get(schema, "enum"), data);
        if (!ok) {
            add_error(arena, errors, path, "number constraint");
        }
        return;
    }
    if (strcmp(type, "boolean") == 0) {
        if (data->type != PX_BOOL) {
            add_error(arena, errors, path, "expected boolean");
        } else if (!enum_contains(px_obj_get(schema, "enum"), data)) {
            add_error(arena, errors, path, "enum");
        }
    }
}

static const char *schema_shape_error(PxValue *schema, int depth) {
    if (schema == NULL || schema->type == PX_NULL) return NULL;
    if (depth > 64) return "schema nesting exceeds capacity";
    if (schema->type != PX_OBJ) return "schema must be an object";
    const char *strings[] = {"type", "pattern", "description"};
    for (size_t i = 0; i < 3; i++) {
        PxValue *value = px_obj_get(schema, strings[i]);
        if (value != NULL && value->type != PX_NULL && value->type != PX_STR) {
            return "invalid schema";
        }
    }
    PxValue *properties = px_obj_get(schema, "properties");
    if (properties != NULL && properties->type != PX_NULL) {
        if (properties->type != PX_OBJ) return "invalid schema properties";
        for (size_t i = 0; i < properties->as.object.len; i++) {
            PxValue *child = properties->as.object.pairs[i].value;
            if (child != NULL && child->type != PX_NULL && child->type != PX_OBJ) {
                return "invalid schema property";
            }
            const char *error = schema_shape_error(child, depth + 1);
            if (error != NULL) return error;
        }
    }
    PxValue *items = px_obj_get(schema, "items");
    if (items != NULL && items->type != PX_NULL) {
        if (items->type != PX_OBJ) return "invalid schema items";
        const char *error = schema_shape_error(items, depth + 1);
        if (error != NULL) return error;
    }
    PxValue *required = px_obj_get(schema, "required");
    if (required != NULL && required->type != PX_NULL) {
        if (required->type != PX_ARR) return "invalid schema required";
        for (size_t i = 0; i < required->as.array.len; i++) {
            PxValue *item = required->as.array.items[i];
            if (item == NULL || item->type != PX_STR) return "invalid schema required";
        }
    }
    PxValue *enum_values = px_obj_get(schema, "enum");
    if (enum_values != NULL && enum_values->type != PX_NULL
            && enum_values->type != PX_ARR) return "invalid schema enum";
    const char *lengths[] = {"minLength", "maxLength"};
    for (size_t i = 0; i < 2; i++) {
        PxValue *value = px_obj_get(schema, lengths[i]);
        if (value != NULL && value->type != PX_NULL) {
            if (value->type != PX_NUM || !isfinite(value->as.number)
                    || floor(value->as.number) != value->as.number) {
                return "invalid schema length";
            }
        }
    }
    const char *bounds[] = {"minimum", "maximum"};
    for (size_t i = 0; i < 2; i++) {
        PxValue *value = px_obj_get(schema, bounds[i]);
        if (value != NULL && value->type != PX_NULL) {
            if (value->type != PX_NUM || !isfinite(value->as.number)) {
                return "invalid schema bound";
            }
        }
    }
    return NULL;
}

void px_schema_validate(
    PxArena *arena,
    PxValue *schema,
    PxValue *data,
    const char *path,
    PxValue *errors) {
    const char *shape = schema_shape_error(schema, 0);
    if (shape != NULL) {
        add_error(arena, errors, path, shape);
        return;
    }
    px_schema_visit(arena, schema, data, path, errors);
}
