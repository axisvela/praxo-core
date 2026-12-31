#include "correlation_internal.h"

#include <ctype.h>
#include <string.h>

static bool tracestate_key_valid(const char *key, size_t len) {
    if (len == 0) {
        return false;
    }
    if (key[0] >= 'a' && key[0] <= 'z' && len <= 256) {
        bool ok = true;
        for (size_t index = 1; index < len && ok; index++) {
            char ch = key[index];
            if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
                    ch == '_' || ch == '*' || ch == '/' || ch == ':' ||
                    ch == '-')) {
                ok = false;
            }
        }
        if (ok) {
            return true;
        }
    }
    size_t at = 0;
    while (at < len && key[at] != '@') {
        at += 1;
    }
    if (at == 0 || at + 1 >= len || at == len) {
        return false;
    }
    char first = key[0];
    if (!((first >= 'a' && first <= 'z') ||
            (first >= '0' && first <= '9'))) {
        return false;
    }
    for (size_t index = 1; index < at; index++) {
        char ch = key[index];
        if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
                ch == '_' || ch == '-')) {
            return false;
        }
    }
    size_t second_len = len - at - 1;
    if (second_len < 1 || second_len > 256) {
        return false;
    }
    char lead = key[at + 1];
    if (lead < 'a' || lead > 'z') {
        return false;
    }
    for (size_t index = at + 2; index < len; index++) {
        char ch = key[index];
        if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
                ch == '_' || ch == '*' || ch == '-')) {
            return false;
        }
    }
    return true;
}

static bool tracestate_value_valid(const char *value, size_t len) {
    if (len == 0 || value[0] == ' ' || value[len - 1] == ' ') {
        return false;
    }
    for (size_t index = 0; index < len; index++) {
        unsigned char ch = (unsigned char)value[index];
        if (!((ch >= 0x20 && ch <= 0x2b) ||
                (ch >= 0x2d && ch <= 0x3c) ||
                (ch >= 0x3e && ch <= 0x7e))) {
            return false;
        }
    }
    return true;
}

static char *arena_substr(PxArena *arena, const char *start, size_t len) {
    char *out = px_arena_alloc(arena, len + 1);
    if (out == NULL) {
        return NULL;
    }
    if (len > 0) {
        memcpy(out, start, len);
    }
    out[len] = '\0';
    return out;
}

static bool parse_tracestate(PxArena *arena, const char *value,
        PxValue **out_members, const char **error) {
    if (value == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *text = value;
    if (pxc_has_control(text) || strlen(text) > 512) {
        return pxc_fail(error, PXC_INVALID);
    }
    bool blank = true;
    for (const char *cursor = text; *cursor != '\0'; cursor++) {
        if (!isspace((unsigned char)*cursor)) {
            blank = false;
            break;
        }
    }
    if (blank) {
        return pxc_fail(error, PXC_INVALID);
    }
    size_t members = 1;
    for (const char *cursor = text; *cursor != '\0'; cursor++) {
        if (*cursor == ',') {
            members += 1;
        }
    }
    if (members > 32) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *array = px_arr(arena);
    const char *cursor = text;
    while (true) {
        const char *comma = strchr(cursor, ',');
        size_t seg_len = comma == NULL ? strlen(cursor) :
            (size_t)(comma - cursor);
        const char *start = cursor;
        const char *end = cursor + seg_len;
        while (start < end && isspace((unsigned char)*start)) {
            start += 1;
        }
        while (end > start && isspace((unsigned char)end[-1])) {
            end -= 1;
        }
        const char *eq = NULL;
        for (const char *scan = start; scan < end; scan++) {
            if (*scan == '=') {
                eq = scan;
                break;
            }
        }
        if (eq == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        size_t key_len = (size_t)(eq - start);
        if (!tracestate_key_valid(start, key_len)) {
            return pxc_fail(error, PXC_INVALID);
        }
        char *key = arena_substr(arena, start, key_len);
        if (key == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        for (size_t index = 0; index < array->as.array.len; index++) {
            if (strcmp(px_get_str(array->as.array.items[index], "key"),
                    key) == 0) {
                return pxc_fail(error, PXC_INVALID);
            }
        }
        const char *val_start = eq + 1;
        size_t val_len = (size_t)(end - val_start);
        if (!tracestate_value_valid(val_start, val_len)) {
            return pxc_fail(error, PXC_INVALID);
        }
        char *val = arena_substr(arena, val_start, val_len);
        if (val == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *member = px_obj(arena);
        px_obj_set(arena, member, "key", px_str(arena, key));
        px_obj_set(arena, member, "value", px_str(arena, val));
        px_arr_push(arena, array, member);
        if (comma == NULL) {
            break;
        }
        cursor = comma + 1;
    }
    if (out_members != NULL) {
        *out_members = array;
    }
    return true;
}

bool px_correlation_validate_tracestate(PxArena *arena, const PxValue *value,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (value == NULL || value->type == PX_NULL) {
        if (out != NULL) {
            *out = px_arr(arena);
        }
        return true;
    }
    if (value->type != PX_STR) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *members = NULL;
    if (!parse_tracestate(arena, value->as.string, &members, error)) {
        return false;
    }
    if (out != NULL) {
        *out = members;
    }
    return true;
}

static char *normalize_tracestate(PxArena *arena, const PxValue *members) {
    size_t total = 0;
    for (size_t index = 0; index < members->as.array.len; index++) {
        PxValue *item = members->as.array.items[index];
        total += strlen(px_get_str(item, "key")) + 1 +
            strlen(px_get_str(item, "value"));
        if (index > 0) {
            total += 1;
        }
    }
    char *out = px_arena_alloc(arena, total + 1);
    if (out == NULL) {
        return NULL;
    }
    size_t pos = 0;
    for (size_t index = 0; index < members->as.array.len; index++) {
        if (index > 0) {
            out[pos++] = ',';
        }
        PxValue *item = members->as.array.items[index];
        const char *key = px_get_str(item, "key");
        const char *value = px_get_str(item, "value");
        size_t key_len = strlen(key);
        memcpy(out + pos, key, key_len);
        pos += key_len;
        out[pos++] = '=';
        size_t val_len = strlen(value);
        memcpy(out + pos, value, val_len);
        pos += val_len;
    }
    out[pos] = '\0';
    return out;
}

bool px_correlation_encode_observation(PxArena *arena, const PxValue *input,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (input == NULL || input->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    char trace_buf[33];
    char span_buf[17];
    char flags_buf[3];
    PxValue *tp_value = px_obj_get(input, "traceparent");
    if (tp_value != NULL && tp_value->type != PX_NULL) {
        if (tp_value->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *tid = px_obj_get(input, "trace_id");
        PxValue *sid = px_obj_get(input, "span_id");
        if ((tid != NULL && tid->type != PX_NULL) ||
                (sid != NULL && sid->type != PX_NULL)) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxcTraceParent parsed;
        if (!pxc_parse_traceparent(tp_value->as.string, &parsed, error)) {
            return false;
        }
        memcpy(trace_buf, parsed.trace_id, 33);
        memcpy(span_buf, parsed.span_id, 17);
        memcpy(flags_buf, parsed.flags, 3);
    } else {
        PxValue *tid = px_obj_get(input, "trace_id");
        PxValue *sid = px_obj_get(input, "span_id");
        if (tid == NULL || tid->type != PX_STR || sid == NULL ||
                sid->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *flags = px_obj_get(input, "flags");
        if (flags != NULL && flags->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
        const char *flags_text = flags == NULL ? "01" : flags->as.string;
        if (strlen(tid->as.string) != 32 || strlen(sid->as.string) != 16 ||
                strlen(flags_text) != 2) {
            return pxc_fail(error, PXC_INVALID);
        }
        memcpy(trace_buf, tid->as.string, 33);
        memcpy(span_buf, sid->as.string, 17);
        memcpy(flags_buf, flags_text, 3);
    }
    char traceparent[56];
    if (!pxc_build_traceparent(trace_buf, span_buf, flags_buf, traceparent,
            error)) {
        return false;
    }
    PxValue *headers = px_obj(arena);
    px_obj_set(arena, headers, "traceparent", px_str(arena, traceparent));
    PxValue *state_value = px_obj_get(input, "tracestate");
    if (state_value != NULL && state_value->type != PX_NULL) {
        if (state_value->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *members = NULL;
        if (!parse_tracestate(arena, state_value->as.string, &members,
                error)) {
            return false;
        }
        if (members->as.array.len > 0) {
            char *normalized = normalize_tracestate(arena, members);
            px_obj_set(arena, headers, "tracestate", px_str(arena, normalized));
        }
    }
    if (out != NULL) {
        *out = headers;
    }
    return true;
}

static bool key_ci_equals(const char *key, const char *lower) {
    size_t index = 0;
    for (; key[index] != '\0' && lower[index] != '\0'; index++) {
        if (tolower((unsigned char)key[index]) != lower[index]) {
            return false;
        }
    }
    return key[index] == '\0' && lower[index] == '\0';
}

bool px_correlation_decode_observation(PxArena *arena,
        const PxValue *headers, PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (headers == NULL || headers->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    const PxValue *traceparent = NULL;
    const PxValue *tracestate = NULL;
    for (size_t index = 0; index < headers->as.object.len; index++) {
        PxPair *pair = &headers->as.object.pairs[index];
        if (pair->value == NULL || pair->value->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
        if (pxc_has_control(pair->value->as.string)) {
            return pxc_fail(error, PXC_INVALID);
        }
        if (key_ci_equals(pair->key, "traceparent")) {
            traceparent = pair->value;
        } else if (key_ci_equals(pair->key, "tracestate")) {
            tracestate = pair->value;
        }
    }
    if (traceparent == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxcTraceParent parsed;
    if (!pxc_parse_traceparent(traceparent->as.string, &parsed, error)) {
        return false;
    }
    PxValue *members = NULL;
    if (tracestate != NULL && !parse_tracestate(arena, tracestate->as.string,
            &members, error)) {
        return false;
    }
    char *normalized = NULL;
    if (members != NULL && members->as.array.len > 0) {
        normalized = normalize_tracestate(arena, members);
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "traceId", px_str(arena, parsed.trace_id));
    px_obj_set(arena, result, "spanId", px_str(arena, parsed.span_id));
    px_obj_set(arena, result, "flags", px_str(arena, parsed.flags));
    px_obj_set(arena, result, "sampled", px_bool(arena, parsed.sampled));
    px_obj_set(arena, result, "tracestate",
        normalized == NULL ? px_null(arena) : px_str(arena, normalized));
    if (out != NULL) {
        *out = result;
    }
    return true;
}
