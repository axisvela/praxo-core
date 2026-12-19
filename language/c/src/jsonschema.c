#include "jsonschema.h"

#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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

typedef struct {
    unsigned int ranges[32][2];
    int range_count;
    int negate;
} CPatternClass;

enum {
    CTOK_CHAR,
    CTOK_ANY,
    CTOK_CLASS,
    CTOK_START,
    CTOK_END
};

typedef struct {
    int kind;
    unsigned int cp;
    CPatternClass cls;
    int min;
    int max;
} CPatternToken;

static unsigned int decode_utf8(const unsigned char *text, size_t *index) {
    unsigned char first = text[*index];
    if (first < 0x80) {
        (*index)++;
        return first;
    }
    unsigned int cp = 0;
    size_t extra = 0;
    if ((first & 0xE0) == 0xC0) {
        cp = first & 0x1F;
        extra = 1;
    } else if ((first & 0xF0) == 0xE0) {
        cp = first & 0x0F;
        extra = 2;
    } else if ((first & 0xF8) == 0xF0) {
        cp = first & 0x07;
        extra = 3;
    } else {
        (*index)++;
        return 0xFFFD;
    }
    (*index)++;
    for (size_t step = 0; step < extra; step++) {
        if ((text[*index] & 0xC0) != 0x80) {
            return 0xFFFD;
        }
        cp = (cp << 6) | (text[*index] & 0x3F);
        (*index)++;
    }
    return cp;
}

static bool is_word_cp(unsigned int cp) {
    return (cp >= 'a' && cp <= 'z') || (cp >= 'A' && cp <= 'Z')
        || (cp >= '0' && cp <= '9') || cp == '_';
}

static bool is_space_cp(unsigned int cp) {
    return cp == ' ' || cp == '\t' || cp == '\n' || cp == '\r'
        || cp == '\f' || cp == '\v';
}

static bool add_class_range(CPatternClass *cls, unsigned int low,
        unsigned int high) {
    if (cls->range_count >= 32 || low > high) {
        return false;
    }
    cls->ranges[cls->range_count][0] = low;
    cls->ranges[cls->range_count][1] = high;
    cls->range_count++;
    return true;
}

static bool add_shorthand(CPatternClass *cls, unsigned int cp) {
    bool negate = cp == 'D' || cp == 'W' || cp == 'S';
    unsigned int lower = (unsigned int)tolower((int)cp);
    if (lower != 'd' && lower != 'w' && lower != 's') {
        return false;
    }
    if (negate) {
        cls->negate = !cls->negate;
    }
    if (lower == 'd') {
        return add_class_range(cls, '0', '9');
    }
    if (lower == 'w') {
        return add_class_range(cls, 'a', 'z')
            && add_class_range(cls, 'A', 'Z')
            && add_class_range(cls, '0', '9')
            && add_class_range(cls, '_', '_');
    }
    return add_class_range(cls, ' ', ' ') || true
        ? add_class_range(cls, '\t', '\r')
        : false;
}

static bool parse_escape(const unsigned int *pattern, size_t length,
        size_t *index, CPatternClass *cls, unsigned int *literal) {
    if (*index >= length) {
        return false;
    }
    unsigned int escaped = pattern[*index];
    (*index)++;
    if (escaped == 'd' || escaped == 'w' || escaped == 's'
            || escaped == 'D' || escaped == 'W' || escaped == 'S') {
        cls->range_count = 0;
        cls->negate = 0;
        return add_shorthand(cls, escaped);
    }
    if (escaped == 'n') *literal = '\n';
    else if (escaped == 'r') *literal = '\r';
    else if (escaped == 't') *literal = '\t';
    else if (escaped == 'f') *literal = '\f';
    else if (escaped == 'x') {
        if (*index + 1 >= length) return false;
        unsigned int value = 0;
        for (int digit = 0; digit < 2; digit++) {
            unsigned int c = pattern[*index];
            (*index)++;
            if (c >= '0' && c <= '9') value = (value << 4) | (c - '0');
            else if (c >= 'a' && c <= 'f') value = (value << 4) | (c - 'a' + 10);
            else if (c >= 'A' && c <= 'F') value = (value << 4) | (c - 'A' + 10);
            else return false;
        }
        *literal = value;
    } else if (escaped >= '1' && escaped <= '9') {
        return false;
    } else {
        *literal = escaped;
    }
    return true;
}

static bool parse_pattern(const char *raw, CPatternToken **out,
        size_t *out_count) {
    size_t raw_length = strlen(raw);
    size_t *offsets = malloc((raw_length + 1) * sizeof(size_t));
    unsigned int *pattern = malloc((raw_length + 1) * sizeof(unsigned int));
    if (offsets == NULL || pattern == NULL) {
        free(offsets);
        free(pattern);
        return false;
    }
    size_t length = 0;
    size_t byte_index = 0;
    while (byte_index < raw_length) {
        offsets[length] = byte_index;
        pattern[length] = decode_utf8((const unsigned char *)raw, &byte_index);
        length++;
    }
    CPatternToken *tokens = calloc(length + 1, sizeof(CPatternToken));
    if (tokens == NULL) {
        free(offsets);
        free(pattern);
        return false;
    }
    size_t count = 0;
    size_t index = 0;
    bool valid = true;
    while (index < length && valid) {
        CPatternToken token;
        memset(&token, 0, sizeof(token));
        token.min = 1;
        token.max = 1;
        unsigned int cp = pattern[index];
        bool atom = true;
        if (cp == '^') {
            token.kind = CTOK_START;
            atom = false;
            index++;
        } else if (cp == '$') {
            token.kind = CTOK_END;
            atom = false;
            index++;
        } else if (cp == '.') {
            token.kind = CTOK_ANY;
            index++;
        } else if (cp == '\\') {
            unsigned int literal = 0;
            CPatternClass cls;
            memset(&cls, 0, sizeof(cls));
            index++;
            if (!parse_escape(pattern, length, &index, &cls, &literal)) {
                valid = false;
                break;
            }
            if (cls.range_count > 0 || cls.negate) {
                token.kind = CTOK_CLASS;
                token.cls = cls;
            } else {
                token.kind = CTOK_CHAR;
                token.cp = literal;
            }
        } else if (cp == '[') {
            token.kind = CTOK_CLASS;
            index++;
            if (index < length && pattern[index] == '^') {
                token.cls.negate = 1;
                index++;
            }
            bool first = true;
            while (index < length
                    && (pattern[index] != ']' || first)) {
                first = false;
                unsigned int low = 0;
                CPatternClass cls;
                memset(&cls, 0, sizeof(cls));
                if (pattern[index] == '\\') {
                    index++;
                    if (!parse_escape(pattern, length, &index, &cls, &low)) {
                        valid = false;
                        break;
                    }
                    if (cls.range_count > 0 || cls.negate) {
                        for (int range = 0; range < cls.range_count; range++) {
                            if (!add_class_range(&token.cls,
                                    cls.ranges[range][0], cls.ranges[range][1])) {
                                valid = false;
                                break;
                            }
                        }
                        if (!valid) break;
                        continue;
                    }
                } else {
                    low = pattern[index++];
                }
                if (index + 1 < length && pattern[index] == '-'
                        && pattern[index + 1] != ']') {
                    unsigned int high = 0;
                    index++;
                    CPatternClass high_cls;
                    memset(&high_cls, 0, sizeof(high_cls));
                    if (pattern[index] == '\\') {
                        index++;
                        if (!parse_escape(pattern, length, &index,
                                &high_cls, &high)) {
                            valid = false;
                            break;
                        }
                        if (high_cls.range_count > 0 || high_cls.negate) {
                            valid = false;
                            break;
                        }
                    } else {
                        high = pattern[index++];
                    }
                    if (!add_class_range(&token.cls, low, high)) {
                        valid = false;
                        break;
                    }
                } else if (!add_class_range(&token.cls, low, low)) {
                    valid = false;
                    break;
                }
            }
            if (!valid) break;
            if (index >= length || pattern[index] != ']') {
                valid = false;
                break;
            }
            index++;
        } else if (cp == '(' || cp == ')' || cp == '|' || cp == '{'
                || cp == '}' || cp == '*' || cp == '+' || cp == '?') {
            valid = false;
            break;
        } else {
            token.kind = CTOK_CHAR;
            token.cp = cp;
            index++;
        }
        if (atom && index < length) {
            unsigned int quantifier = pattern[index];
            if (quantifier == '*' || quantifier == '+'
                    || quantifier == '?') {
                token.min = quantifier == '+' ? 1 : 0;
                token.max = quantifier == '?' ? 1 : 1000000;
                index++;
                if (index < length && pattern[index] == '?') index++;
            } else if (quantifier == '{') {
                size_t cursor = index + 1;
                int minimum = 0;
                int digits = 0;
                while (cursor < length && pattern[cursor] >= '0'
                        && pattern[cursor] <= '9') {
                    minimum = minimum * 10 + (int)(pattern[cursor] - '0');
                    cursor++;
                    digits++;
                    if (digits > 6) break;
                }
                if (digits == 0) {
                    valid = false;
                    break;
                }
                int maximum = minimum;
                if (cursor < length && pattern[cursor] == ',') {
                    cursor++;
                    if (cursor < length && pattern[cursor] == '}') {
                        maximum = 1000000;
                    } else {
                        maximum = 0;
                        digits = 0;
                        while (cursor < length && pattern[cursor] >= '0'
                                && pattern[cursor] <= '9') {
                            maximum = maximum * 10 + (int)(pattern[cursor] - '0');
                            cursor++;
                            digits++;
                            if (digits > 6) break;
                        }
                        if (digits == 0) {
                            valid = false;
                            break;
                        }
                    }
                }
                if (cursor >= length || pattern[cursor] != '}'
                        || maximum < minimum) {
                    valid = false;
                    break;
                }
                token.min = minimum;
                token.max = maximum;
                index = cursor + 1;
                if (index < length && pattern[index] == '?') index++;
            }
        }
        if (atom && index < length && (pattern[index] == '*'
                || pattern[index] == '+' || pattern[index] == '?')) {
            valid = false;
            break;
        }
        tokens[count++] = token;
    }
    free(offsets);
    free(pattern);
    if (!valid) {
        free(tokens);
        return false;
    }
    *out = tokens;
    *out_count = count;
    return true;
}

static bool token_matches(const CPatternToken *token, unsigned int cp) {
    if (token->kind == CTOK_ANY) {
        return cp != '\n';
    }
    if (token->kind == CTOK_CHAR) {
        return cp == token->cp;
    }
    bool found = false;
    for (int range = 0; range < token->cls.range_count; range++) {
        if (cp >= token->cls.ranges[range][0]
                && cp <= token->cls.ranges[range][1]) {
            found = true;
            break;
        }
    }
    return token->cls.negate ? !found : found;
}

static bool match_tokens(const CPatternToken *tokens, size_t count,
        size_t token_index, const unsigned int *text, size_t text_length,
        size_t position) {
    if (token_index >= count) {
        return true;
    }
    const CPatternToken *token = &tokens[token_index];
    if (token->kind == CTOK_START) {
        return position == 0 && match_tokens(tokens, count,
            token_index + 1, text, text_length, position);
    }
    if (token->kind == CTOK_END) {
        return position == text_length && match_tokens(tokens, count,
            token_index + 1, text, text_length, position);
    }
    size_t available = 0;
    while (position + available < text_length && available < (size_t)token->max
            && token_matches(token, text[position + available])) {
        available++;
    }
    if ((int)available < token->min) {
        return false;
    }
    size_t start = available;
    for (size_t take = start + 1; take > 0; take--) {
        size_t amount = take - 1;
        if ((int)amount >= token->min
                && match_tokens(tokens, count, token_index + 1,
                    text, text_length, position + amount)) {
            return true;
        }
    }
    return false;
}

static bool pattern_match(const char *pattern, const char *text) {
    CPatternToken *tokens = NULL;
    size_t token_count = 0;
    if (!parse_pattern(pattern, &tokens, &token_count)) {
        return false;
    }
    size_t raw_length = strlen(text);
    unsigned int *codepoints = malloc((raw_length + 1) * sizeof(unsigned int));
    if (codepoints == NULL) {
        free(tokens);
        return false;
    }
    size_t text_length = 0;
    size_t byte_index = 0;
    while (byte_index < raw_length) {
        codepoints[text_length++] = decode_utf8(
            (const unsigned char *)text, &byte_index);
    }
    bool matched = false;
    if (token_count > 0) {
        size_t start_limit = tokens[0].kind == CTOK_START ? 0 : text_length;
        for (size_t start = 0; start <= start_limit && !matched; start++) {
            matched = match_tokens(tokens, token_count, 0,
                codepoints, text_length, start);
            if (tokens[0].kind == CTOK_START) break;
        }
    } else {
        matched = true;
    }
    free(codepoints);
    free(tokens);
    return matched;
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

void px_schema_validate(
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
                    px_schema_validate(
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
                px_schema_validate(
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
        if (pattern != NULL && !pattern_match(pattern, data->as.string)) {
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
