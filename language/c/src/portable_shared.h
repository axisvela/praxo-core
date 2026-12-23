#ifndef PRAXO_PORTABLE_SHARED_H
#define PRAXO_PORTABLE_SHARED_H

#include <stdbool.h>
#include <stddef.h>

#include "praxo.h"
#include "praxo_core.h"

#define PX_SHARED_CONFIG_API_VERSION "praxo.config/v1"
#define PX_SHARED_CONFIG_CONTRACT_VERSION "0.3.0"
#define PX_SHARED_CONFIG_DEFAULT_MAX_STEPS 8
#define PX_SHARED_CONFIG_MAX_INPUT_BYTES 1048576u
#define PX_SHARED_CONFIG_MAX_DEPTH 64u

typedef struct {
    const char *stage;
    const char *code;
    const char *path;
} PxSharedDiagnostic;

typedef struct {
    PxSharedDiagnostic *items;
    size_t len;
} PxSharedDiagnosticList;

typedef struct {
    PxValue *(*generate)(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx);
    void *ctx;
} PxSharedModelBinding;

typedef struct {
    const char *name;
    PxValue *(*invoke)(PxArena *arena, const char *name, PxValue *arguments,
        void *ctx);
    void *ctx;
} PxSharedToolBinding;

typedef struct {
    const char *(*authorize)(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx);
    void *ctx;
} PxSharedPolicyBinding;

typedef struct {
    const char *base_url;
    const char *credential_env;
    int timeout_ms;
} PxSharedModelHints;

typedef struct {
    const char *id;
    const char *version;
    const char *digest;
    const char *const *permissions;
    size_t permission_count;
} PxSharedExtensionPlan;

typedef struct {
    const char *id;
    const char *binding;
    const char *const *capabilities;
    size_t capability_count;
} PxSharedMCPServerBinding;

typedef struct {
    void *ctx;
    bool (*model)(const char *adapter, const char *model,
        PxSharedModelBinding *out, void *ctx);
    bool (*tool)(const char *name, const char *binding,
        PxSharedToolBinding *out, void *ctx);
    bool (*policy)(const char *binding, PxSharedPolicyBinding *out,
        void *ctx);
    bool (*capability)(const char *id, void *ctx);
    bool (*extension_supported)(const char *id, void *ctx);
    bool (*extension_resolve)(const char *id, const PxValue *config,
        void *ctx);
    bool (*model_with_hints)(const char *adapter, const char *model,
        const PxSharedModelHints *hints, PxSharedModelBinding *out,
        void *ctx);
    bool (*extension_plan)(const char *id, const PxValue *config,
        PxSharedExtensionPlan *out, void *ctx);
    bool (*extension_install)(const PxSharedExtensionPlan *plan, void *ctx);
    bool (*extension_activate)(const PxSharedExtensionPlan *plan, void *ctx);
    bool (*extension_cleanup)(const PxSharedExtensionPlan *plan, void *ctx);
    bool (*mcp_server)(const char *id, const char *binding,
        PxSharedMCPServerBinding *out, void *ctx);
} PxSharedBindings;

typedef struct {
    bool host_allow_no_policy;
    int max_steps_ceiling;
} PxSharedLoadOptions;

typedef struct {
    const char *const *extensions;
    size_t extension_count;
    const char *const *skipped_extensions;
    size_t skipped_extension_count;
    const char *const *mcp_servers;
    size_t mcp_server_count;
    const char *const *skipped_mcp_servers;
    size_t skipped_mcp_server_count;
} PxSharedAssemblyReport;

bool px_shared_config_validate(PxArena *arena, const char *text,
    bool host_allow_no_policy, PxSharedDiagnosticList *diagnostics);
bool px_shared_config_load(PxArena *arena, const char *text,
    const PxSharedBindings *bindings, const PxSharedLoadOptions *options,
    PxAgentOptions *out_options, PxSharedAssemblyReport *out_report,
    PxSharedDiagnosticList *diagnostics);

#endif
