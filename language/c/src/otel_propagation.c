#include "praxo_otel_lifecycle.h"

#include <ctype.h>
#include <stdio.h>
#include <string.h>

static bool prop_fail(const char **error, const char *code) {
    if (error != NULL) {
        *error = code;
    }
    return false;
}

static bool lower_hex(char ch) {
    return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f');
}

static bool all_zero(const char *text, size_t len) {
    for (size_t index = 0; index < len; index++) {
        if (text[index] != '0') {
            return false;
        }
    }
    return true;
}

static bool has_control(const char *text) {
    const unsigned char *cursor = (const unsigned char *)text;
    while (*cursor != '\0') {
        if (*cursor < 32 || *cursor == 127) {
            return true;
        }
        cursor++;
    }
    return false;
}

bool px_otel_traceparent_parse(const char *value, PxOtelTraceContext *out,
        const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (value == NULL) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    size_t len = strlen(value);
    if (len != 55 || value[2] != '-' || value[35] != '-'
            || value[52] != '-' || value[0] != '0' || value[1] != '0') {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    for (size_t index = 3; index < 35; index++) {
        if (!lower_hex(value[index])) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
    }
    for (size_t index = 36; index < 52; index++) {
        if (!lower_hex(value[index])) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
    }
    for (size_t index = 53; index < 55; index++) {
        if (!lower_hex(value[index])) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
    }
    if (all_zero(value + 3, 32) || all_zero(value + 36, 16)) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    if (out != NULL) {
        memset(out, 0, sizeof(*out));
        memcpy(out->trace_id, value + 3, 32);
        out->trace_id[32] = '\0';
        memcpy(out->span_id, value + 36, 16);
        out->span_id[16] = '\0';
        memcpy(out->flags, value + 53, 2);
        out->flags[2] = '\0';
        int high = value[53] <= '9' ? value[53] - '0' : value[53] - 'a' + 10;
        int low = value[54] <= '9' ? value[54] - '0' : value[54] - 'a' + 10;
        out->sampled = ((high * 16 + low) & 1) == 1;
        out->valid = true;
    }
    return true;
}

bool px_otel_traceparent_format(const char *trace_id, const char *span_id,
        const char *flags, char *out, size_t out_size, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (trace_id == NULL || strlen(trace_id) != 32
            || all_zero(trace_id, 32)) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    for (size_t index = 0; index < 32; index++) {
        if (!lower_hex(trace_id[index])) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
    }
    if (span_id == NULL || strlen(span_id) != 16
            || all_zero(span_id, 16)) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    for (size_t index = 0; index < 16; index++) {
        if (!lower_hex(span_id[index])) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
    }
    if (flags == NULL || flags[0] == '\0') {
        flags = "01";
    }
    if (strlen(flags) != 2 || !lower_hex(flags[0])
            || !lower_hex(flags[1])) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    if (out == NULL || out_size < 56) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    snprintf(out, out_size, "00-%s-%s-%s", trace_id, span_id, flags);
    return true;
}

static bool tracestate_key_valid(const char *key, size_t len) {
    if (len == 0) {
        return false;
    }
    if (key[0] >= 'a' && key[0] <= 'z' && len <= 256) {
        for (size_t index = 1; index < len; index++) {
            char ch = key[index];
            if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
                    || ch == '_' || ch == '*' || ch == '/' || ch == ':'
                    || ch == '-')) {
                return false;
            }
        }
        return true;
    }
    size_t at = 0;
    while (at < len && key[at] != '@') {
        at++;
    }
    if (at == 0 || at + 1 >= len || at == len) {
        return false;
    }
    char first = key[0];
    if (!((first >= 'a' && first <= 'z')
            || (first >= '0' && first <= '9'))) {
        return false;
    }
    for (size_t index = 1; index < at; index++) {
        char ch = key[index];
        if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
                || ch == '_' || ch == '-')) {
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
        if (!((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
                || ch == '_' || ch == '*' || ch == '-')) {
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
        if (!((ch >= 0x20 && ch <= 0x2b)
                || (ch >= 0x2d && ch <= 0x3c)
                || (ch >= 0x3e && ch <= 0x7e))) {
            return false;
        }
    }
    return true;
}

bool px_otel_tracestate_parse(const char *value, char *out,
        size_t out_size, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (out != NULL && out_size > 0) {
        out[0] = '\0';
    }
    if (value == NULL || value[0] == '\0' || has_control(value)) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    size_t len = strlen(value);
    if (len > 512) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    bool blank = true;
    for (size_t index = 0; index < len; index++) {
        if (value[index] != ' ') {
            blank = false;
            break;
        }
    }
    if (blank) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    size_t members = 1;
    for (size_t index = 0; index < len; index++) {
        if (value[index] == ',') {
            members++;
        }
    }
    if (members > 32) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    char normalized[513];
    size_t used = 0;
    const char *cursor = value;
    while (true) {
        const char *comma = strchr(cursor, ',');
        size_t seg_len = comma == NULL ? strlen(cursor)
            : (size_t)(comma - cursor);
        const char *start = cursor;
        const char *end = cursor + seg_len;
        while (start < end && *start == ' ') {
            start++;
        }
        while (end > start && end[-1] == ' ') {
            end--;
        }
        const char *eq = NULL;
        for (const char *scan = start; scan < end; scan++) {
            if (*scan == '=') {
                eq = scan;
                break;
            }
        }
        if (eq == NULL) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
        size_t key_len = (size_t)(eq - start);
        if (!tracestate_key_valid(start, key_len)) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
        for (size_t index = 0; index < used; index++) {
            const char *prior = normalized + index;
            if (index == 0 || normalized[index - 1] == ',') {
                if (strlen(prior) >= key_len
                        && strncmp(prior, start, key_len) == 0
                        && (prior[key_len] == '=' || prior[key_len] == ',')) {
                    return prop_fail(error,
                        PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
                }
            }
        }
        const char *val_start = eq + 1;
        size_t val_len = (size_t)(end - val_start);
        if (!tracestate_value_valid(val_start, val_len)) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
        if (used > 0) {
            if (used + 1 >= sizeof(normalized)) {
                return prop_fail(error,
                    PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
            }
            normalized[used++] = ',';
        }
        if (used + key_len + 1 + val_len >= sizeof(normalized)) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
        memcpy(normalized + used, start, key_len);
        used += key_len;
        normalized[used++] = '=';
        memcpy(normalized + used, val_start, val_len);
        used += val_len;
        if (comma == NULL) {
            break;
        }
        cursor = comma + 1;
    }
    normalized[used] = '\0';
    if (out != NULL) {
        if (out_size <= used) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
        memcpy(out, normalized, used + 1);
    }
    return true;
}

bool px_otel_w3c_inject(const PxOtelTraceContext *context,
        char *traceparent, size_t traceparent_size,
        char *tracestate, size_t tracestate_size, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (traceparent != NULL && traceparent_size > 0) {
        traceparent[0] = '\0';
    }
    if (tracestate != NULL && tracestate_size > 0) {
        tracestate[0] = '\0';
    }
    if (context == NULL || !context->valid) {
        return true;
    }
    if (!px_otel_traceparent_format(context->trace_id, context->span_id,
            context->flags, traceparent, traceparent_size, error)) {
        return false;
    }
    if (context->tracestate[0] != '\0') {
        if (!px_otel_tracestate_parse(context->tracestate, tracestate,
                tracestate_size, error)) {
            return false;
        }
    }
    return true;
}

static bool name_equals(const char *name, const char *expected) {
    if (name == NULL) {
        return false;
    }
    size_t index = 0;
    for (; name[index] != '\0' && expected[index] != '\0'; index++) {
        char ch = name[index];
        if (ch >= 'A' && ch <= 'Z') {
            ch = (char)(ch + ('a' - 'A'));
        }
        if (ch != expected[index]) {
            return false;
        }
    }
    return name[index] == '\0' && expected[index] == '\0';
}

bool px_otel_w3c_extract(const PxOtelHeader *headers, size_t count,
        PxOtelTraceContext *out, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    if (out != NULL) {
        memset(out, 0, sizeof(*out));
    }
    if (headers == NULL && count > 0) {
        return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
    }
    const char *traceparent = NULL;
    const char *tracestate = NULL;
    for (size_t index = 0; index < count; index++) {
        const char *name = headers[index].name;
        const char *value = headers[index].value;
        if (name == NULL || value == NULL || has_control(value)) {
            return prop_fail(error, PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR);
        }
        if (name_equals(name, "traceparent")) {
            traceparent = value;
        } else if (name_equals(name, "tracestate")) {
            tracestate = value;
        }
    }
    char normalized[513];
    normalized[0] = '\0';
    if (tracestate != NULL) {
        if (!px_otel_tracestate_parse(tracestate, normalized,
                sizeof(normalized), error)) {
            return false;
        }
    }
    if (traceparent == NULL) {
        return true;
    }
    PxOtelTraceContext parsed;
    if (!px_otel_traceparent_parse(traceparent, &parsed, error)) {
        return false;
    }
    if (normalized[0] != '\0') {
        memcpy(parsed.tracestate, normalized, strlen(normalized) + 1);
    }
    if (out != NULL) {
        *out = parsed;
    }
    return true;
}
