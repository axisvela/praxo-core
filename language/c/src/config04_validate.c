#include "config04_internal.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>

static int c4_stage_order(const char *stage) {
    if (stage == NULL) {
        return 9;
    }
    if (strcmp(stage, "parse") == 0) {
        return 0;
    }
    if (strcmp(stage, "schema") == 0) {
        return 1;
    }
    if (strcmp(stage, "semantics") == 0) {
        return 2;
    }
    return 9;
}

static int c4_diag_compare(const PxConfig04DiagEntry *a,
        const PxConfig04DiagEntry *b) {
    int sa = c4_stage_order(a->stage);
    int sb = c4_stage_order(b->stage);
    if (sa != sb) {
        return sa < sb ? -1 : 1;
    }
    size_t n = a->part_count < b->part_count ? a->part_count : b->part_count;
    for (size_t i = 0; i < n; i++) {
        const PxConfig04PathPart *pa = &a->parts[i];
        const PxConfig04PathPart *pb = &b->parts[i];
        if (pa->is_index && pb->is_index) {
            if (pa->index != pb->index) {
                return pa->index < pb->index ? -1 : 1;
            }
        } else if (!pa->is_index && !pb->is_index) {
            int c = strcmp(pa->key == NULL ? "" : pa->key,
                pb->key == NULL ? "" : pb->key);
            if (c != 0) {
                return c < 0 ? -1 : 1;
            }
        } else {
            return pa->is_index ? -1 : 1;
        }
    }
    if (a->part_count != b->part_count) {
        return a->part_count < b->part_count ? -1 : 1;
    }
    int cc = strcmp(a->code == NULL ? "" : a->code, b->code == NULL ? "" : b->code);
    return cc < 0 ? -1 : (cc > 0 ? 1 : 0);
}

void px_c4_diag_init(PxConfig04DiagBuilder *b, PxArena *arena) {
    b->arena = arena;
    b->items = NULL;
    b->len = 0;
    b->cap = 0;
    b->oom = false;
}

static char *c4_format_path(PxArena *arena,
        const PxConfig04PathPart *parts, size_t count) {
    if (arena == NULL) {
        return NULL;
    }
    size_t total = 1;
    for (size_t i = 0; i < count; i++) {
        if (parts[i].is_index) {
            total += 24;
        } else {
            total += strlen(parts[i].key == NULL ? "" : parts[i].key) + 2;
        }
    }
    char *buf = px_arena_alloc(arena, total);
    if (buf == NULL) {
        return NULL;
    }
    size_t used = 0;
    for (size_t i = 0; i < count; i++) {
        if (parts[i].is_index) {
            if (used > 0) {
                buf[used++] = '.';
            }
            int n = snprintf(buf + used, total - used, "%zu", parts[i].index);
            if (n > 0) {
                used += (size_t)n;
            }
        } else {
            const char *k = parts[i].key == NULL ? "" : parts[i].key;
            size_t kl = strlen(k);
            if (used > 0) {
                buf[used++] = '.';
            }
            memcpy(buf + used, k, kl);
            used += kl;
        }
    }
    buf[used] = '\0';
    return buf;
}

void px_c4_diag_push(PxConfig04DiagBuilder *b, const char *stage,
        const char *code, const PxConfig04PathPart *parts, size_t count) {
    if (b == NULL || b->oom || count > 8) {
        return;
    }
    if (b->len == b->cap) {
        size_t next = b->cap == 0 ? 16 : b->cap * 2;
        PxConfig04DiagEntry *items = px_arena_alloc(b->arena,
            next * sizeof(*items));
        if (items == NULL) {
            b->oom = true;
            return;
        }
        if (b->len > 0) {
            memcpy(items, b->items, b->len * sizeof(*items));
        }
        b->items = items;
        b->cap = next;
    }
    PxConfig04DiagEntry *e = &b->items[b->len++];
    memset(e, 0, sizeof(*e));
    e->stage = stage;
    e->code = code;
    e->part_count = count;
    for (size_t i = 0; i < count; i++) {
        e->parts[i] = parts[i];
    }
    e->path = c4_format_path(b->arena, parts, count);
}

static bool c4_seg_index(const char *seg, size_t len, size_t *out) {
    if (len == 0 || len > 18) {
        return false;
    }
    size_t value = 0;
    for (size_t i = 0; i < len; i++) {
        if (seg[i] < '0' || seg[i] > '9') {
            return false;
        }
        value = value * 10 + (size_t)(seg[i] - '0');
    }
    *out = value;
    return true;
}

void px_c4_diag_simple(PxConfig04DiagBuilder *b, const char *stage,
        const char *code, const char *dotted_path) {
    if (b == NULL || b->oom) {
        return;
    }
    PxConfig04PathPart parts[8];
    size_t count = 0;
    if (dotted_path != NULL && dotted_path[0] != '\0' && b->arena != NULL) {
        char *copy = px_arena_strdup(b->arena, dotted_path);
        if (copy == NULL) {
            b->oom = true;
            return;
        }
        char *cur = copy;
        while (cur != NULL && *cur != '\0' && count < 8) {
            char *dot = strchr(cur, '.');
            if (dot != NULL) {
                *dot = '\0';
            }
            size_t len = strlen(cur);
            size_t idx = 0;
            if (c4_seg_index(cur, len, &idx)) {
                parts[count].is_index = true;
                parts[count].index = idx;
                parts[count].key = NULL;
            } else {
                parts[count].is_index = false;
                parts[count].index = 0;
                parts[count].key = cur;
            }
            count++;
            cur = dot == NULL ? NULL : dot + 1;
        }
    }
    px_c4_diag_push(b, stage, code, parts, count);
}

void px_c4_diag_sort(PxConfig04DiagBuilder *b) {
    if (b == NULL) {
        return;
    }
    for (size_t i = 1; i < b->len; i++) {
        PxConfig04DiagEntry key = b->items[i];
        size_t j = i;
        while (j > 0 && c4_diag_compare(&b->items[j - 1], &key) > 0) {
            b->items[j] = b->items[j - 1];
            j--;
        }
        b->items[j] = key;
    }
}

bool px_c4_diag_publish(PxArena *target_arena, const PxConfig04DiagBuilder *b,
        PxConfig04Diagnostics *out) {
    if (out == NULL) {
        return true;
    }
    out->items = NULL;
    out->len = 0;
    if (b->len == 0) {
        return true;
    }
    if (target_arena == NULL) {
        return false;
    }
    PxConfig04Diagnostic *items = px_arena_alloc(target_arena,
        b->len * sizeof(*items));
    if (items == NULL) {
        return false;
    }
    for (size_t i = 0; i < b->len; i++) {
        items[i].stage = b->items[i].stage;
        items[i].code = b->items[i].code;
        items[i].path = b->items[i].path == NULL ? "" : b->items[i].path;
    }
    out->items = items;
    out->len = b->len;
    return true;
}

bool px_c4_diags_has(const PxConfig04Diagnostics *diags, const char *stage,
        const char *code) {
    if (diags == NULL) {
        return false;
    }
    for (size_t i = 0; i < diags->len; i++) {
        const char *s = diags->items[i].stage;
        const char *c = diags->items[i].code;
        if ((s == stage || (s != NULL && stage != NULL
                && strcmp(s, stage) == 0))
                && (c == code || (c != NULL && code != NULL
                && strcmp(c, code) == 0))) {
            return true;
        }
    }
    return false;
}

bool px_c4_is_obj(const PxValue *v) {
    return v != NULL && v->type == PX_OBJ;
}

bool px_c4_is_arr(const PxValue *v) {
    return v != NULL && v->type == PX_ARR;
}

const PxValue *px_c4_obj_get(const PxValue *obj, const char *key) {
    return px_c4_is_obj(obj) ? px_obj_get(obj, key) : NULL;
}

const char *px_c4_str_at(const PxValue *obj, const char *key) {
    const PxValue *v = px_c4_obj_get(obj, key);
    return v != NULL && v->type == PX_STR ? v->as.string : NULL;
}

bool px_c4_has_key(const PxValue *obj, const char *key) {
    return px_c4_obj_get(obj, key) != NULL;
}

bool px_c4_only_keys(const PxValue *obj, const char *const *keys, size_t count) {
    if (!px_c4_is_obj(obj)) {
        return false;
    }
    for (size_t i = 0; i < obj->as.object.len; i++) {
        const char *key = obj->as.object.pairs[i].key;
        bool found = false;
        for (size_t k = 0; k < count; k++) {
            if (strcmp(key, keys[k]) == 0) {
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

bool px_c4_int_range(const PxValue *v, long long min, long long max,
        long long *out) {
    if (v == NULL || v->type != PX_NUM || !isfinite(v->as.number)) {
        return false;
    }
    double n = v->as.number;
    if (n < (double)min || n > (double)max) {
        return false;
    }
    long long converted = (long long)n;
    if ((double)converted != n) {
        return false;
    }
    if (out != NULL) {
        *out = converted;
    }
    return true;
}

bool px_c4_binding_safe(const char *text) {
    if (text == NULL || text[0] == '\0' || text[0] == '.') {
        return false;
    }
    if (strstr(text, "://") != NULL) {
        return false;
    }
    for (size_t i = 0; text[i] != '\0'; i++) {
        char ch = text[i];
        if (ch == '/' || ch == '\\' || ch == ' ' || ch == '\t' || ch == '\n') {
            return false;
        }
    }
    return true;
}

bool px_c4_host_supports(const PxConfig04Host *host, const char *capability) {
    if (host == NULL || capability == NULL) {
        return false;
    }
    for (size_t i = 0; i < host->capability_count; i++) {
        if (host->capabilities != NULL && host->capabilities[i] != NULL
                && strcmp(host->capabilities[i], capability) == 0) {
            return true;
        }
    }
    return false;
}

bool px_c4_validate_internal(PxArena *arena, const char *data, size_t len,
        bool host_allow_no_policy, PxValue **root_out, PxConfig04DiagBuilder *b) {
    px_c4_diag_init(b, arena);
    const char *parse_code = NULL;
    PxValue *root = NULL;
    if (arena == NULL || !px_config04_load_document(arena, data, len, &root,
            &parse_code)) {
        px_c4_diag_simple(b, "parse",
            parse_code == NULL ? "CONFIG_JSON_INVALID" : parse_code, "");
        return false;
    }
    px_c4_schema_check(arena, root, b);
    px_c4_semantics_check(arena, root, host_allow_no_policy, b);
    px_c4_diag_sort(b);
    if (root_out != NULL) {
        *root_out = root;
    }
    return b->len == 0 && !b->oom;
}

bool px_config04_validate_n(PxArena *arena, const char *data, size_t len,
        bool host_allow_no_policy, PxConfig04Diagnostics *diagnostics) {
    if (diagnostics != NULL) {
        diagnostics->items = NULL;
        diagnostics->len = 0;
    }
    if (arena == NULL) {
        return false;
    }
    PxConfig04DiagBuilder builder;
    bool ok = px_c4_validate_internal(arena, data, len, host_allow_no_policy,
        NULL, &builder);
    px_c4_diag_publish(arena, &builder, diagnostics);
    return ok && builder.len == 0;
}

bool px_config04_validate(PxArena *arena, const char *text,
        bool host_allow_no_policy, PxConfig04Diagnostics *diagnostics) {
    return px_config04_validate_n(arena, text, text == NULL ? 0 : strlen(text),
        host_allow_no_policy, diagnostics);
}
