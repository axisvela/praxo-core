#ifndef PRAXO_CORRELATION_INTERNAL_H
#define PRAXO_CORRELATION_INTERNAL_H

#include "praxo_correlation.h"

#include <stdbool.h>
#include <stddef.h>

#define PXC_INVALID PRAXO_CORRELATION_INVALID
#define PXC_CONFLICT PRAXO_CORRELATION_CONFLICT
#define PXC_MAX_SNAPSHOT_BYTES ((size_t)4096)
#define PXC_MAX_ENVELOPE_BYTES ((size_t)4096)
#define PXC_MAX_DOMAIN_REFS ((size_t)32)
#define PXC_MAX_CAUSAL_LINKS ((size_t)16)
#define PXC_MAX_ENVELOPE_DOMAIN_REFS ((size_t)8)
#define PXC_MAX_ENVELOPE_LINKS ((size_t)8)

static inline bool pxc_fail(const char **error, const char *code) {
    if (error != NULL) {
        *error = code;
    }
    return false;
}

static inline bool pxc_ok(const PxValue *value) {
    return value != NULL;
}

const char *pxc_get_string(const PxValue *object, const char *key);
const char *pxc_require_text(const PxValue *record, const char *key);
bool pxc_has_control(const char *text);
size_t pxc_utf8_len(const char *text);
bool pxc_trimmed(const char *text);
bool pxc_valid_id_cstr(const char *text);
const char *pxc_valid_id_value(const PxValue *value);
const char *pxc_valid_session_value(const PxValue *value);
bool pxc_source_valid(const char *text);
bool pxc_ref_type_valid(const char *text);
bool pxc_type_allowed(const char *text, const char *const *types, size_t count);
bool pxc_edge_types(const char *type, const char *const **types, size_t *count);
bool pxc_int_value(const PxValue *value, double *out);
bool pxc_py_truthy(const PxValue *value);
const PxValue *pxc_compat_get(const PxValue *record, const char *primary,
    const char *fallback);
bool pxc_snake_camel(const PxValue *record, const char *snake,
    const char *camel, const char **found_key, const PxValue **value,
    const char **error);
char *pxc_canonical_json(PxArena *arena, const PxValue *value);
size_t pxc_byte_len(const PxValue *value);
PxValue *pxc_clone(PxArena *arena, const PxValue *value);

bool pxc_validate_ref(PxArena *arena, const PxValue *value,
    const char *const *allowed_types, size_t allowed_count, bool untrusted,
    PxValue **out, const char **error);
bool pxc_validate_link(PxArena *arena, const PxValue *value, bool untrusted,
    PxValue **out, const char **error);
bool pxc_validate_snapshot(PxArena *arena, const PxValue *value,
    bool untrusted, PxValue **out, const char **error);
bool pxc_same_ref_key(const PxValue *left, const PxValue *right);
bool pxc_same_link_key(const PxValue *left, const PxValue *right);
PxValue *pxc_project_ref(PxArena *arena, const PxValue *ref);
PxValue *pxc_copy_ref_verified(PxArena *arena, const PxValue *ref,
    bool verified);

typedef struct {
    char trace_id[33];
    char span_id[17];
    char flags[3];
    bool sampled;
} PxcTraceParent;

bool pxc_parse_traceparent(const char *value, PxcTraceParent *out,
    const char **error);
bool pxc_build_traceparent(const char *trace_id, const char *span_id,
    const char *flags, char out[56], const char **error);

#endif
