#ifndef PRAXO_CONFIG04_INTERNAL_H
#define PRAXO_CONFIG04_INTERNAL_H

#include "praxo_config04.h"

#include <string.h>

typedef struct {
    bool is_index;
    size_t index;
    const char *key;
} PxConfig04PathPart;

typedef struct {
    const char *stage;
    const char *code;
    PxConfig04PathPart parts[8];
    size_t part_count;
    const char *path;
} PxConfig04DiagEntry;

typedef struct {
    PxArena *arena;
    PxConfig04DiagEntry *items;
    size_t len;
    size_t cap;
    bool oom;
} PxConfig04DiagBuilder;

void px_c4_diag_init(PxConfig04DiagBuilder *b, PxArena *arena);
void px_c4_diag_push(PxConfig04DiagBuilder *b, const char *stage,
    const char *code, const PxConfig04PathPart *parts, size_t count);
void px_c4_diag_simple(PxConfig04DiagBuilder *b, const char *stage,
    const char *code, const char *dotted_path);
void px_c4_diag_sort(PxConfig04DiagBuilder *b);
bool px_c4_diag_publish(PxArena *target_arena, const PxConfig04DiagBuilder *b,
    PxConfig04Diagnostics *out);
bool px_c4_diags_has(const PxConfig04Diagnostics *diags, const char *stage,
    const char *code);

bool px_c4_is_obj(const PxValue *v);
bool px_c4_is_arr(const PxValue *v);
const PxValue *px_c4_obj_get(const PxValue *obj, const char *key);
const char *px_c4_str_at(const PxValue *obj, const char *key);
bool px_c4_has_key(const PxValue *obj, const char *key);
bool px_c4_only_keys(const PxValue *obj, const char *const *keys, size_t count);
bool px_c4_int_range(const PxValue *v, long long min, long long max,
    long long *out);
bool px_c4_utf8_valid_n(const char *data, size_t len);
bool px_c4_binding_safe(const char *text);
bool px_c4_host_supports(const PxConfig04Host *host, const char *capability);

PxValue *px_c4_parse_strict(PxArena *arena, const char *data, size_t len,
    const char **code);

void px_c4_schema_check(PxArena *arena, const PxValue *root,
    PxConfig04DiagBuilder *b);
void px_c4_semantics_check(PxArena *arena, const PxValue *root,
    bool host_allow_no_policy, PxConfig04DiagBuilder *b);

bool px_c4_validate_internal(PxArena *arena, const char *data, size_t len,
    bool host_allow_no_policy, PxValue **root_out, PxConfig04DiagBuilder *b);

void px_c4_sha256_hex(const unsigned char *data, size_t len, char out[65]);

typedef struct {
    PxConfig04Model model;
    PxConfig04Tool *tools;
    size_t tool_count;
    PxConfig04Policy policy;
    bool policy_enabled;
    const char *const *allowed;
    size_t allowed_count;
} PxConfig04RuntimeState;

PxValue *px_c4_runtime_generate(PxArena *arena, PxValue *messages,
    PxValue *tools, void *ctx);
PxValue *px_c4_runtime_invoke(PxArena *arena, const char *name,
    PxValue *arguments, void *ctx);
const char *px_c4_runtime_authorize(const char *kind, const char *session_id,
    const char *tool_name, PxValue *arguments, void *ctx);

#endif
