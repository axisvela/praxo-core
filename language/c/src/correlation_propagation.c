#include "correlation_internal.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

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

bool pxc_parse_traceparent(const char *value, PxcTraceParent *out,
        const char **error) {
    if (value == NULL || strlen(value) > 55) {
        return pxc_fail(error, PXC_INVALID);
    }
    size_t len = strlen(value);
    if (len != 55 || value[0] != '0' || value[1] != '0' ||
            value[2] != '-' || value[35] != '-' || value[52] != '-') {
        return pxc_fail(error, PXC_INVALID);
    }
    for (size_t index = 3; index < 35; index++) {
        if (!lower_hex(value[index])) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    for (size_t index = 36; index < 52; index++) {
        if (!lower_hex(value[index])) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    for (size_t index = 53; index < 55; index++) {
        if (!lower_hex(value[index])) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    if (all_zero(value + 3, 32) || all_zero(value + 36, 16)) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (out != NULL) {
        memcpy(out->trace_id, value + 3, 32);
        out->trace_id[32] = '\0';
        memcpy(out->span_id, value + 36, 16);
        out->span_id[16] = '\0';
        memcpy(out->flags, value + 53, 2);
        out->flags[2] = '\0';
        int high = value[53] <= '9' ? value[53] - '0' :
            value[53] - 'a' + 10;
        int low = value[54] <= '9' ? value[54] - '0' :
            value[54] - 'a' + 10;
        out->sampled = ((high * 16 + low) & 1) == 1;
    }
    return true;
}

static bool exact_lower_hex(const char *text, size_t len, bool nonzero) {
    if (text == NULL || strlen(text) != len) {
        return false;
    }
    for (size_t index = 0; index < len; index++) {
        if (!lower_hex(text[index])) {
            return false;
        }
    }
    if (nonzero && all_zero(text, len)) {
        return false;
    }
    return true;
}

bool pxc_build_traceparent(const char *trace_id, const char *span_id,
        const char *flags, char out[56], const char **error) {
    if (!exact_lower_hex(trace_id, 32, true) ||
            !exact_lower_hex(span_id, 16, true) ||
            !exact_lower_hex(flags, 2, false)) {
        return pxc_fail(error, PXC_INVALID);
    }
    memcpy(out, "00-", 3);
    memcpy(out + 3, trace_id, 32);
    out[35] = '-';
    memcpy(out + 36, span_id, 16);
    out[52] = '-';
    memcpy(out + 53, flags, 2);
    out[55] = '\0';
    PxcTraceParent parsed;
    return pxc_parse_traceparent(out, &parsed, error);
}

bool px_correlation_validate_traceparent(PxArena *arena, const PxValue *value,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (value == NULL || value->type != PX_STR) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxcTraceParent parsed;
    if (!pxc_parse_traceparent(value->as.string, &parsed, error)) {
        return false;
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "version", px_str(arena, "00"));
    px_obj_set(arena, result, "traceId", px_str(arena, parsed.trace_id));
    px_obj_set(arena, result, "spanId", px_str(arena, parsed.span_id));
    px_obj_set(arena, result, "flags", px_str(arena, parsed.flags));
    px_obj_set(arena, result, "sampled", px_bool(arena, parsed.sampled));
    if (out != NULL) {
        *out = result;
    }
    return true;
}

bool px_correlation_format_traceparent(PxArena *arena, const char *trace_id,
        const char *span_id, const char *flags, PxValue **out,
        const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (flags == NULL) {
        flags = "01";
    }
    char value[56];
    if (!pxc_build_traceparent(trace_id, span_id, flags, value, error)) {
        return false;
    }
    if (out != NULL) {
        *out = px_str(arena, value);
    }
    return true;
}
