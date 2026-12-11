#ifndef PRAXO_PORTABLE_CONFIG_H
#define PRAXO_PORTABLE_CONFIG_H

#include "praxo.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    PX_PC_OK = 0,
    PX_PC_INVALID_JSON,
    PX_PC_INVALID_SCHEMA,
    PX_PC_INVALID_SEMANTICS,
    PX_PC_BINDING_UNRESOLVED
} PxPortableStatus;

typedef struct {
    const char *code;
    const char *path;
} PxPortableReport;

typedef bool (*PxPortableExtensionKnown)(const char *id, void *ctx);

typedef struct {
    PxValue *root;
    const char *local_id;
    const char *app_name;
    const char *app_description;
    const char *model_id;
    const char *log_level;
    const char *profile_mode;
    const char *profile_effort;
} PxPortableConfig;

typedef struct {
    void *ctx;
    PxValue *(*model_generate)(PxArena *arena, PxValue *messages,
        PxValue *tools, void *ctx);
    PxValue *(*tool_invoke)(const char *name, PxValue *arguments, void *ctx);
    bool (*policy)(const char *action, void *ctx);
} PxPortableBindings;

typedef struct {
    const char *kind;
    const char *name;
} PxPortableBindingSpec;

PxPortableStatus px_portable_config_validate(PxArena *arena, const char *text,
    PxPortableExtensionKnown known, void *known_ctx, PxPortableReport *report);
PxPortableStatus px_portable_config_load(PxArena *arena, const char *text,
    PxPortableExtensionKnown known, void *known_ctx, PxPortableConfig *out,
    PxPortableReport *report);
PxPortableStatus px_portable_config_bind(const PxPortableConfig *config,
    PxPortableBindings *out, const PxPortableBindingSpec *specs,
    size_t spec_count, PxPortableReport *report);
bool px_portable_config_allows_tool(const PxPortableConfig *config,
    const char *name);

#ifdef __cplusplus
}
#endif
#endif
