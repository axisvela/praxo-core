#include "config04_internal.h"

#include <math.h>
#include <stdlib.h>

#define C4_MAX_DEPTH 512
#define C4_MAX_MEMBERS 16384

typedef struct {
    PxArena *arena;
    const char *s;
    size_t len;
    size_t pos;
    int depth;
    const char *code;
} PxC4Parser;

static void c4_fail(PxC4Parser *p, const char *code) {
    if (p->code == NULL) {
        p->code = code;
    }
}

static void c4_ws(PxC4Parser *p) {
    while (p->pos < p->len) {
        char ch = p->s[p->pos];
        if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
            p->pos++;
        } else {
            break;
        }
    }
}

static int c4_hex(char ch) {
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

static bool c4_hex4(PxC4Parser *p, unsigned int *out) {
    if (p->len - p->pos < 4) {
        return false;
    }
    unsigned int code = 0;
    for (int i = 0; i < 4; i++) {
        int digit = c4_hex(p->s[p->pos + (size_t)i]);
        if (digit < 0) {
            return false;
        }
        code = (code << 4) | (unsigned int)digit;
    }
    p->pos += 4;
    *out = code;
    return true;
}

static size_t c4_encode_utf8(char *out, unsigned int code) {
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

static PxValue *c4_string(PxC4Parser *p) {
    if (p->pos >= p->len || p->s[p->pos] != '"') {
        c4_fail(p, "CONFIG_JSON_INVALID");
        return NULL;
    }
    p->pos++;
    size_t cap = p->len - p->pos + 1;
    char *buf = px_arena_alloc(p->arena, cap);
    if (buf == NULL) {
        c4_fail(p, "CONFIG_JSON_INVALID");
        return NULL;
    }
    size_t used = 0;
    while (p->pos < p->len) {
        unsigned char ch = (unsigned char)p->s[p->pos++];
        if (ch == '"') {
            buf[used] = '\0';
            PxValue *value = px_arena_alloc(p->arena, sizeof(*value));
            if (value == NULL) {
                c4_fail(p, "CONFIG_JSON_INVALID");
                return NULL;
            }
            memset(value, 0, sizeof(*value));
            value->type = PX_STR;
            value->as.string = buf;
            return value;
        }
        if (ch < 0x20) {
            c4_fail(p, "CONFIG_JSON_INVALID");
            return NULL;
        }
        if (ch != '\\') {
            buf[used++] = (char)ch;
            continue;
        }
        if (p->pos >= p->len) {
            c4_fail(p, "CONFIG_JSON_INVALID");
            return NULL;
        }
        char esc = p->s[p->pos++];
        switch (esc) {
            case '"': buf[used++] = '"'; break;
            case '\\': buf[used++] = '\\'; break;
            case '/': buf[used++] = '/'; break;
            case 'b': buf[used++] = '\b'; break;
            case 'f': buf[used++] = '\f'; break;
            case 'n': buf[used++] = '\n'; break;
            case 'r': buf[used++] = '\r'; break;
            case 't': buf[used++] = '\t'; break;
            case 'u': {
                unsigned int code = 0;
                if (!c4_hex4(p, &code)) {
                    c4_fail(p, "CONFIG_JSON_INVALID");
                    return NULL;
                }
                if (code >= 0xD800 && code <= 0xDBFF
                        && p->len - p->pos >= 6 && p->s[p->pos] == '\\'
                        && p->s[p->pos + 1] == 'u') {
                    size_t saved = p->pos;
                    p->pos += 2;
                    unsigned int low = 0;
                    if (c4_hex4(p, &low) && low >= 0xDC00 && low <= 0xDFFF) {
                        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
                    } else {
                        p->pos = saved;
                    }
                }
                if (code == 0 || (code >= 0xD800 && code <= 0xDFFF)) {
                    c4_fail(p, "CONFIG_JSON_INVALID");
                    return NULL;
                }
                used += c4_encode_utf8(buf + used, code);
                break;
            }
            default:
                c4_fail(p, "CONFIG_JSON_INVALID");
                return NULL;
        }
    }
    c4_fail(p, "CONFIG_JSON_INVALID");
    return NULL;
}

static PxValue *c4_number(PxC4Parser *p) {
    size_t start = p->pos;
    if (p->pos < p->len && p->s[p->pos] == '-') {
        p->pos++;
    }
    if (p->pos >= p->len || p->s[p->pos] < '0' || p->s[p->pos] > '9') {
        c4_fail(p, "CONFIG_JSON_INVALID");
        return NULL;
    }
    if (p->s[p->pos] == '0') {
        p->pos++;
    } else {
        while (p->pos < p->len && p->s[p->pos] >= '0' && p->s[p->pos] <= '9') {
            p->pos++;
        }
    }
    if (p->pos < p->len && p->s[p->pos] == '.') {
        p->pos++;
        if (p->pos >= p->len || p->s[p->pos] < '0' || p->s[p->pos] > '9') {
            c4_fail(p, "CONFIG_JSON_INVALID");
            return NULL;
        }
        while (p->pos < p->len && p->s[p->pos] >= '0' && p->s[p->pos] <= '9') {
            p->pos++;
        }
    }
    if (p->pos < p->len && (p->s[p->pos] == 'e' || p->s[p->pos] == 'E')) {
        p->pos++;
        if (p->pos < p->len && (p->s[p->pos] == '+' || p->s[p->pos] == '-')) {
            p->pos++;
        }
        if (p->pos >= p->len || p->s[p->pos] < '0' || p->s[p->pos] > '9') {
            c4_fail(p, "CONFIG_JSON_INVALID");
            return NULL;
        }
        while (p->pos < p->len && p->s[p->pos] >= '0' && p->s[p->pos] <= '9') {
            p->pos++;
        }
    }
    size_t n = p->pos - start;
    char local[512];
    char *buf = n < sizeof(local) ? local : px_arena_alloc(p->arena, n + 1);
    if (buf == NULL) {
        c4_fail(p, "CONFIG_JSON_INVALID");
        return NULL;
    }
    memcpy(buf, p->s + start, n);
    buf[n] = '\0';
    char *end = NULL;
    double number = strtod(buf, &end);
    if (end != buf + n || !isfinite(number)) {
        c4_fail(p, "CONFIG_JSON_INVALID");
        return NULL;
    }
    return px_num(p->arena, number);
}

static PxValue *c4_value(PxC4Parser *p);

static PxValue *c4_array_inner(PxC4Parser *p) {
    p->pos++;
    PxValue *arr = px_arr(p->arena);
    if (arr == NULL) {
        c4_fail(p, "CONFIG_JSON_INVALID");
        return NULL;
    }
    c4_ws(p);
    if (p->pos < p->len && p->s[p->pos] == ']') {
        p->pos++;
        return arr;
    }
    for (;;) {
        PxValue *item = c4_value(p);
        if (item == NULL) {
            return NULL;
        }
        px_arr_push(p->arena, arr, item);
        c4_ws(p);
        if (p->pos >= p->len) {
            c4_fail(p, "CONFIG_JSON_INVALID");
            return NULL;
        }
        char ch = p->s[p->pos++];
        if (ch == ']') {
            return arr;
        }
        if (ch != ',') {
            c4_fail(p, "CONFIG_JSON_INVALID");
            return NULL;
        }
    }
}

static PxValue *c4_array(PxC4Parser *p) {
    p->depth++;
    PxValue *result = c4_array_inner(p);
    p->depth--;
    return result;
}

static PxValue *c4_object_inner(PxC4Parser *p) {
    p->pos++;
    size_t count = 0;
    size_t cap = 8;
    PxPair *pairs = px_arena_alloc(p->arena, cap * sizeof(*pairs));
    if (pairs == NULL) {
        c4_fail(p, "CONFIG_JSON_INVALID");
        return NULL;
    }
    c4_ws(p);
    if (p->pos < p->len && p->s[p->pos] == '}') {
        p->pos++;
        return px_obj(p->arena);
    }
    for (;;) {
        c4_ws(p);
        PxValue *key = c4_string(p);
        if (key == NULL) {
            return NULL;
        }
        c4_ws(p);
        if (p->pos >= p->len || p->s[p->pos] != ':') {
            c4_fail(p, "CONFIG_JSON_INVALID");
            return NULL;
        }
        p->pos++;
        PxValue *value = c4_value(p);
        if (value == NULL) {
            return NULL;
        }
        if (count >= C4_MAX_MEMBERS) {
            c4_fail(p, "CONFIG_JSON_INVALID");
            return NULL;
        }
        if (count == cap) {
            cap *= 2;
            PxPair *next = px_arena_alloc(p->arena, cap * sizeof(*next));
            if (next == NULL) {
                c4_fail(p, "CONFIG_JSON_INVALID");
                return NULL;
            }
            memcpy(next, pairs, count * sizeof(*pairs));
            pairs = next;
        }
        pairs[count].key = key->as.string;
        pairs[count].value = value;
        count++;
        c4_ws(p);
        if (p->pos >= p->len) {
            c4_fail(p, "CONFIG_JSON_INVALID");
            return NULL;
        }
        char ch = p->s[p->pos++];
        if (ch == '}') {
            break;
        }
        if (ch != ',') {
            c4_fail(p, "CONFIG_JSON_INVALID");
            return NULL;
        }
    }
    for (size_t i = 0; i < count; i++) {
        for (size_t j = i + 1; j < count; j++) {
            if (strcmp(pairs[i].key, pairs[j].key) == 0) {
                c4_fail(p, "CONFIG_JSON_DUPLICATE_KEY");
                return NULL;
            }
        }
    }
    PxValue *obj = px_obj(p->arena);
    if (obj == NULL) {
        c4_fail(p, "CONFIG_JSON_INVALID");
        return NULL;
    }
    for (size_t i = 0; i < count; i++) {
        px_obj_set(p->arena, obj, pairs[i].key, pairs[i].value);
    }
    return obj;
}

static PxValue *c4_object(PxC4Parser *p) {
    p->depth++;
    PxValue *result = c4_object_inner(p);
    p->depth--;
    return result;
}

static PxValue *c4_value(PxC4Parser *p) {
    if (p->depth >= C4_MAX_DEPTH) {
        c4_fail(p, "CONFIG_JSON_INVALID");
        return NULL;
    }
    c4_ws(p);
    if (p->pos >= p->len) {
        c4_fail(p, "CONFIG_JSON_INVALID");
        return NULL;
    }
    char ch = p->s[p->pos];
    if (ch == '{') {
        return c4_object(p);
    }
    if (ch == '[') {
        return c4_array(p);
    }
    if (ch == '"') {
        return c4_string(p);
    }
    if (p->len - p->pos >= 4 && strncmp(p->s + p->pos, "true", 4) == 0) {
        p->pos += 4;
        return px_bool(p->arena, true);
    }
    if (p->len - p->pos >= 5 && strncmp(p->s + p->pos, "false", 5) == 0) {
        p->pos += 5;
        return px_bool(p->arena, false);
    }
    if (p->len - p->pos >= 4 && strncmp(p->s + p->pos, "null", 4) == 0) {
        p->pos += 4;
        return px_null(p->arena);
    }
    return c4_number(p);
}

bool px_c4_utf8_valid_n(const char *data, size_t len) {
    const unsigned char *u = (const unsigned char *)data;
    size_t i = 0;
    while (i < len) {
        unsigned char b0 = u[i];
        if (b0 < 0x80) {
            i++;
            continue;
        }
        size_t n;
        unsigned int code;
        unsigned int min;
        if (b0 >= 0xC2 && b0 <= 0xDF) {
            n = 2;
            code = b0 & 0x1F;
            min = 0x80;
        } else if (b0 >= 0xE0 && b0 <= 0xEF) {
            n = 3;
            code = b0 & 0x0F;
            min = 0x800;
        } else if (b0 >= 0xF0 && b0 <= 0xF4) {
            n = 4;
            code = b0 & 0x07;
            min = 0x10000;
        } else {
            return false;
        }
        if (len - i < n) {
            return false;
        }
        for (size_t k = 1; k < n; k++) {
            if ((u[i + k] & 0xC0) != 0x80) {
                return false;
            }
            code = (code << 6) | (u[i + k] & 0x3F);
        }
        if (code < min || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) {
            return false;
        }
        i += n;
    }
    return true;
}

PxValue *px_c4_parse_strict(PxArena *arena, const char *data, size_t len,
        const char **code) {
    if (code != NULL) {
        *code = NULL;
    }
    const char *err = NULL;
    if (arena == NULL || data == NULL) {
        err = "CONFIG_JSON_INVALID";
    } else if (len > PRAXO_CONFIG04_MAX_INPUT_BYTES) {
        err = "CONFIG_JSON_TOO_LARGE";
    } else if (memchr(data, '\0', len) != NULL) {
        err = "CONFIG_JSON_INVALID";
    } else if (!px_c4_utf8_valid_n(data, len)) {
        err = "CONFIG_JSON_INVALID_UTF8";
    }
    if (err != NULL) {
        if (code != NULL) {
            *code = err;
        }
        return NULL;
    }
    PxC4Parser parser = {arena, data, len, 0, 0, NULL};
    PxValue *root = c4_value(&parser);
    if (root != NULL) {
        c4_ws(&parser);
        if (parser.pos != parser.len) {
            root = NULL;
            parser.code = "CONFIG_JSON_TRAILING";
        }
    }
    if (root == NULL && code != NULL) {
        *code = parser.code != NULL ? parser.code : "CONFIG_JSON_INVALID";
    }
    return root;
}

bool px_config04_load_document(PxArena *arena, const char *data, size_t len,
        PxValue **out, const char **parse_code) {
    if (out != NULL) {
        *out = NULL;
    }
    const char *code = NULL;
    PxValue *root = px_c4_parse_strict(arena, data, len, &code);
    if (root == NULL) {
        if (parse_code != NULL) {
            *parse_code = code == NULL ? "CONFIG_JSON_INVALID" : code;
        }
        return false;
    }
    if (root->type != PX_OBJ) {
        if (parse_code != NULL) {
            *parse_code = "CONFIG_JSON_NOT_OBJECT";
        }
        return false;
    }
    if (out != NULL) {
        *out = root;
    }
    if (parse_code != NULL) {
        *parse_code = NULL;
    }
    return true;
}
