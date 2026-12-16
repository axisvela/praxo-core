#include "praxo.h"

#include <ctype.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define PX_GROW_MIN 4
#define PX_PARSE_MAX_DEPTH 256
#define PX_PARSE_MAX_NODES 1000000
#define PX_PARSE_MAX_WORK 8000000

typedef struct {
    PxArena *arena;
    const char *text;
    size_t index;
    size_t depth;
    size_t nodes;
    size_t work;
    bool strict;
} Parser;

static bool parser_charge(Parser *parser, size_t units) {
    if (units > PX_PARSE_MAX_WORK - parser->work) {
        return false;
    }
    parser->work += units;
    return true;
}

static bool parser_node(Parser *parser) {
    if (parser->nodes >= PX_PARSE_MAX_NODES) {
        return false;
    }
    parser->nodes += 1;
    return true;
}

// grow_storage allocates a geometric-capacity block with the capacity stored in
// a size_t header immediately before the returned data. Only json.c sets the
// items/pairs pointers, so the header convention stays private to this file.
static void *grow_storage(PxArena *arena, void *old_data, size_t used,
                          size_t new_cap, size_t element_size) {
    if (new_cap == 0 || element_size == 0) {
        return NULL;
    }
    if (new_cap > (SIZE_MAX - sizeof(size_t)) / element_size) {
        return NULL;
    }
    unsigned char *block =
        px_arena_alloc(arena, sizeof(size_t) + new_cap * element_size);
    if (block == NULL) {
        return NULL;
    }
    *(size_t *)block = new_cap;
    void *data = block + sizeof(size_t);
    if (old_data != NULL && used > 0) {
        memcpy(data, old_data, used * element_size);
    }
    return data;
}

static size_t storage_capacity(const void *data) {
    if (data == NULL) {
        return 0;
    }
    return ((const size_t *)data)[-1];
}

static bool array_push(Parser *parser, PxValue *array, PxValue *item) {
    if (array == NULL || array->type != PX_ARR) {
        return false;
    }
    if (!parser_charge(parser, 1)) {
        return false;
    }
    size_t len = array->as.array.len;
    size_t cap = storage_capacity(array->as.array.items);
    if (len >= cap) {
        size_t next = cap == 0 ? PX_GROW_MIN : cap * 2;
        if (next <= cap) {
            return false;
        }
        void *items = grow_storage(parser->arena, array->as.array.items, len,
                                   next, sizeof(PxValue *));
        if (items == NULL) {
            return false;
        }
        array->as.array.items = items;
    }
    array->as.array.items[len] = item;
    array->as.array.len = len + 1;
    return true;
}

static bool object_set(Parser *parser, PxValue *object, const char *key,
                       PxValue *value) {
    if (object == NULL || object->type != PX_OBJ || key == NULL) {
        return false;
    }
    for (size_t index = 0; index < object->as.object.len; index++) {
        if (!parser_charge(parser, 1)) {
            return false;
        }
        if (strcmp(object->as.object.pairs[index].key, key) == 0) {
            if (parser->strict) {
                return false;
            }
            object->as.object.pairs[index].value = value;
            return true;
        }
    }
    if (!parser_charge(parser, 1)) {
        return false;
    }
    size_t len = object->as.object.len;
    size_t cap = storage_capacity(object->as.object.pairs);
    if (len >= cap) {
        size_t next = cap == 0 ? PX_GROW_MIN : cap * 2;
        if (next <= cap) {
            return false;
        }
        void *pairs = grow_storage(parser->arena, object->as.object.pairs, len,
                                   next, sizeof(PxPair));
        if (pairs == NULL) {
            return false;
        }
        object->as.object.pairs = pairs;
    }
    char *copy = px_arena_strdup(parser->arena, key);
    if (copy == NULL) {
        return false;
    }
    object->as.object.pairs[len].key = copy;
    object->as.object.pairs[len].value = value;
    object->as.object.len = len + 1;
    return true;
}

static int hex_digit(char ch) {
    if (ch >= '0' && ch <= '9') {
        return ch - '0';
    }
    if (ch >= 'a' && ch <= 'f') {
        return ch - 'a' + 10;
    }
    if (ch >= 'A' && ch <= 'F') {
        return ch - 'A' + 10;
    }
    return -1;
}

static size_t utf8_encode(char *out, unsigned int code) {
    if (code <= 0x7F) {
        out[0] = (char)code;
        return 1;
    }
    if (code <= 0x7FF) {
        out[0] = (char)(0xC0 | (code >> 6));
        out[1] = (char)(0x80 | (code & 0x3F));
        return 2;
    }
    if (code <= 0xFFFF) {
        out[0] = (char)(0xE0 | (code >> 12));
        out[1] = (char)(0x80 | ((code >> 6) & 0x3F));
        out[2] = (char)(0x80 | (code & 0x3F));
        return 3;
    }
    out[0] = (char)(0xF0 | (code >> 18));
    out[1] = (char)(0x80 | ((code >> 12) & 0x3F));
    out[2] = (char)(0x80 | ((code >> 6) & 0x3F));
    out[3] = (char)(0x80 | (code & 0x3F));
    return 4;
}

static void parser_ws(Parser *parser) {
    while (parser->text[parser->index] != '\0' &&
           isspace((unsigned char)parser->text[parser->index])) {
        parser->index += 1;
    }
}

static PxValue *parser_value(Parser *parser);

static PxValue *parser_string(Parser *parser) {
    if (parser->text[parser->index] != '"') {
        return NULL;
    }
    if (!parser_node(parser)) {
        return NULL;
    }
    size_t start = parser->index + 1;
    size_t scan = start;
    // First pass: find the closing quote and validate escapes without reading
    // past the NUL terminator.
    while (parser->text[scan] != '\0') {
        unsigned char ch = (unsigned char)parser->text[scan];
        if (ch == '"') {
            break;
        }
        if (ch < 0x20) {
            return NULL;
        }
        if (ch != '\\') {
            scan += 1;
            continue;
        }
        char escape = parser->text[scan + 1];
        if (escape == '\0') {
            return NULL;
        }
        if (escape == 'u') {
            for (size_t offset = 2; offset < 6; offset++) {
                if (hex_digit(parser->text[scan + offset]) < 0) {
                    return NULL;
                }
            }
            scan += 6;
            continue;
        }
        switch (escape) {
            case '"':
            case '\\':
            case '/':
            case 'b':
            case 'f':
            case 'n':
            case 'r':
            case 't':
                scan += 2;
                break;
            default:
                return NULL;
        }
    }
    if (parser->text[scan] != '"') {
        return NULL;
    }
    size_t span = scan - start;
    PxValue *value = px_arena_alloc(parser->arena, sizeof(PxValue));
    if (value == NULL) {
        return NULL;
    }
    memset(value, 0, sizeof(PxValue));
    value->type = PX_STR;
    char *out = px_arena_alloc(parser->arena, span + 1);
    if (out == NULL) {
        return NULL;
    }
    // Second pass: decode into space that is bounded by the literal span. Every
    // escape is equal to or shorter than its source, so span + 1 always fits.
    size_t len = 0;
    size_t cursor = start;
    while (cursor < scan) {
        char ch = parser->text[cursor++];
        if (ch != '\\') {
            out[len++] = ch;
            continue;
        }
        char escape = parser->text[cursor++];
        switch (escape) {
            case '"':
            case '\\':
            case '/':
                out[len++] = escape;
                break;
            case 'b':
                out[len++] = '\b';
                break;
            case 'f':
                out[len++] = '\f';
                break;
            case 'n':
                out[len++] = '\n';
                break;
            case 'r':
                out[len++] = '\r';
                break;
            case 't':
                out[len++] = '\t';
                break;
            case 'u': {
                unsigned int code = 0;
                for (size_t offset = 0; offset < 4; offset++) {
                    code = (code << 4) |
                           (unsigned int)hex_digit(parser->text[cursor + offset]);
                }
                cursor += 4;
                if (code >= 0xD800 && code <= 0xDBFF) {
                    bool paired = false;
                    if (cursor + 6 <= scan && parser->text[cursor] == '\\' &&
                        parser->text[cursor + 1] == 'u') {
                        unsigned int low = 0;
                        bool valid = true;
                        for (size_t offset = 0; offset < 4; offset++) {
                            int digit = hex_digit(parser->text[cursor + 2 + offset]);
                            if (digit < 0) {
                                valid = false;
                                break;
                            }
                            low = (low << 4) | (unsigned int)digit;
                        }
                        if (valid && low >= 0xDC00 && low <= 0xDFFF) {
                            code = 0x10000 + ((code - 0xD800) << 10) +
                                   (low - 0xDC00);
                            cursor += 6;
                            paired = true;
                        }
                    }
                    if (!paired) {
                        code = 0xFFFD;
                    }
                } else if (code >= 0xDC00 && code <= 0xDFFF) {
                    code = 0xFFFD;
                }
                if (code == 0) {
                    return NULL;
                }
                len += utf8_encode(out + len, code);
                break;
            }
            default:
                return NULL;
        }
    }
    out[len] = '\0';
    value->as.string = out;
    parser->index = scan + 1;
    return value;
}

static PxValue *parser_number(Parser *parser) {
    const char *text = parser->text;
    size_t start = parser->index;
    size_t pos = start;
    if (text[pos] == '-') {
        pos++;
    }
    if (text[pos] == '0') {
        pos++;
    } else if (text[pos] >= '1' && text[pos] <= '9') {
        pos++;
        while (text[pos] >= '0' && text[pos] <= '9') {
            pos++;
        }
    } else {
        return NULL;
    }
    if (text[pos] == '.') {
        pos++;
        if (text[pos] < '0' || text[pos] > '9') {
            return NULL;
        }
        while (text[pos] >= '0' && text[pos] <= '9') {
            pos++;
        }
    }
    if (text[pos] == 'e' || text[pos] == 'E') {
        pos++;
        if (text[pos] == '+' || text[pos] == '-') {
            pos++;
        }
        if (text[pos] < '0' || text[pos] > '9') {
            return NULL;
        }
        while (text[pos] >= '0' && text[pos] <= '9') {
            pos++;
        }
    }
    const char *start_pointer = text + start;
    char *end = NULL;
    double number = strtod(start_pointer, &end);
    if (end != text + pos || !isfinite(number)) {
        return NULL;
    }
    parser->index = pos;
    return px_num(parser->arena, number);
}

static PxValue *parser_array(Parser *parser) {
    if (parser->depth >= PX_PARSE_MAX_DEPTH) {
        return NULL;
    }
    parser->depth += 1;
    PxValue *result = NULL;
    parser->index += 1;
    PxValue *array = px_arr(parser->arena);
    if (array == NULL) {
        goto done;
    }
    parser_ws(parser);
    if (parser->text[parser->index] == ']') {
        parser->index += 1;
        result = array;
        goto done;
    }
    for (;;) {
        PxValue *value = parser_value(parser);
        if (value == NULL || !array_push(parser, array, value)) {
            goto done;
        }
        parser_ws(parser);
        if (parser->text[parser->index] == ',') {
            parser->index += 1;
            continue;
        }
        if (parser->text[parser->index] == ']') {
            parser->index += 1;
            result = array;
            goto done;
        }
        goto done;
    }
done:
    parser->depth -= 1;
    return result;
}

static PxValue *parser_object(Parser *parser) {
    if (parser->depth >= PX_PARSE_MAX_DEPTH) {
        return NULL;
    }
    parser->depth += 1;
    PxValue *result = NULL;
    parser->index += 1;
    PxValue *object = px_obj(parser->arena);
    if (object == NULL) {
        goto done;
    }
    parser_ws(parser);
    if (parser->text[parser->index] == '}') {
        parser->index += 1;
        result = object;
        goto done;
    }
    for (;;) {
        parser_ws(parser);
        PxValue *key = parser_string(parser);
        if (key == NULL) {
            goto done;
        }
        parser_ws(parser);
        if (parser->text[parser->index] != ':') {
            goto done;
        }
        parser->index += 1;
        PxValue *value = parser_value(parser);
        if (value == NULL ||
            !object_set(parser, object, key->as.string, value)) {
            goto done;
        }
        parser_ws(parser);
        if (parser->text[parser->index] == ',') {
            parser->index += 1;
            continue;
        }
        if (parser->text[parser->index] == '}') {
            parser->index += 1;
            result = object;
            goto done;
        }
        goto done;
    }
done:
    parser->depth -= 1;
    return result;
}

static PxValue *parser_value(Parser *parser) {
    parser_ws(parser);
    char ch = parser->text[parser->index];
    if (ch == '"') {
        return parser_string(parser);
    }
    if (!parser_node(parser)) {
        return NULL;
    }
    if (ch == '{') {
        return parser_object(parser);
    }
    if (ch == '[') {
        return parser_array(parser);
    }
    if (ch == 't' && strncmp(parser->text + parser->index, "true", 4) == 0) {
        parser->index += 4;
        return px_bool(parser->arena, true);
    }
    if (ch == 'f' && strncmp(parser->text + parser->index, "false", 5) == 0) {
        parser->index += 5;
        return px_bool(parser->arena, false);
    }
    if (ch == 'n' && strncmp(parser->text + parser->index, "null", 4) == 0) {
        parser->index += 4;
        return px_null(parser->arena);
    }
    return parser_number(parser);
}

static PxValue *parse_with(PxArena *arena, const char *text, bool strict) {
    if (text == NULL) {
        return NULL;
    }
    Parser parser = {arena, text, 0, 0, 0, 0, strict};
    PxValue *value = parser_value(&parser);
    if (value == NULL) {
        return NULL;
    }
    parser_ws(&parser);
    if (parser.text[parser.index] != '\0') {
        return NULL;
    }
    return value;
}

PxValue *px_parse(PxArena *arena, const char *text) {
    return parse_with(arena, text, false);
}

PxValue *px_parse_strict(PxArena *arena, const char *text) {
    return parse_with(arena, text, true);
}
