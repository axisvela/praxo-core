#ifndef PRAXO_CONFIG04_H
#define PRAXO_CONFIG04_H

#include <stdbool.h>
#include <stddef.h>

#include "praxo.h"
#include "praxo_core.h"

#ifdef __cplusplus
extern "C" {
#endif

#define PRAXO_CONFIG04_CONTRACT_VERSION "0.4.0"
#define PRAXO_CONFIG04_MAX_INPUT_BYTES ((size_t)1 << 20)

typedef struct {
    const char *stage;
    const char *code;
    const char *path;
} PxConfig04Diagnostic;

typedef struct {
    PxConfig04Diagnostic *items;
    size_t len;
} PxConfig04Diagnostics;

typedef struct {
    const char *base_url;
    const char *credential_env;
    int timeout_ms;
} PxConfig04ModelHints;

typedef struct {
    PxValue *(*generate)(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx);
    void *ctx;
} PxConfig04Model;

typedef struct {
    const char *name;
    PxValue *(*invoke)(PxArena *arena, PxValue *arguments, void *ctx);
    void *ctx;
} PxConfig04Tool;

typedef struct {
    const char *(*authorize)(const char *kind, const char *session_id,
        const char *tool_name, PxValue *arguments, void *ctx);
    void *ctx;
} PxConfig04Policy;

typedef struct {
    const char *id;
    const char *binding;
    const char *const *capabilities;
    size_t capability_count;
    bool owned;
} PxConfig04MCPBinding;

typedef enum {
    PX_CONFIG04_MCP_FOUND = 0,
    PX_CONFIG04_MCP_ABSENT = 1,
    PX_CONFIG04_MCP_ERROR = 2
} PxConfig04McpLookup;

typedef struct {
    const char *id;
    const char *version;
    const char *digest;
} PxConfig04ExtensionPlan;

typedef struct {
    void *ctx;
    bool (*model)(const char *adapter, const char *model,
        const PxConfig04ModelHints *hints, PxConfig04Model *out, void *ctx);
    bool (*tool)(const char *name, const char *binding,
        PxConfig04Tool *out, void *ctx);
    bool (*policy)(const char *binding, PxConfig04Policy *out, void *ctx);
    const char *const *capabilities;
    size_t capability_count;
    PxConfig04McpLookup (*mcp_server)(const char *id, const char *binding,
        PxConfig04MCPBinding *out, void *ctx);
    void *(*open_transport)(const char *id, const char *binding, void *ctx);
    bool (*close_transport)(void *transport, void *ctx);
    bool (*extension_supported)(const char *id, void *ctx);
    bool (*extension_plan)(const char *id, const PxValue *config,
        PxConfig04ExtensionPlan *out, void *ctx);
    bool (*extension_verify)(const PxConfig04ExtensionPlan *plan, void *ctx);
    void *(*extension_install)(const PxConfig04ExtensionPlan *plan, void *ctx);
    bool (*extension_activate)(const PxConfig04ExtensionPlan *plan,
        void *installed, void *ctx);
    bool (*extension_cleanup)(const PxConfig04ExtensionPlan *plan,
        void *installed, void *ctx);
} PxConfig04Host;

typedef struct {
    bool host_allow_no_policy;
    int max_steps_ceiling;
    int open_timeout_ms;
    int cleanup_timeout_ms;
} PxConfig04LoadOptions;

typedef struct {
    const char *revision;
    const char *const *mcp_servers;
    size_t mcp_server_count;
    const char *const *skipped_mcp_servers;
    size_t skipped_mcp_server_count;
    const char *const *extensions;
    size_t extension_count;
    const char *const *skipped_extensions;
    size_t skipped_extension_count;
} PxConfig04Report;

typedef struct PxConfig04Assembly PxConfig04Assembly;

void px_config04_load_options_init(PxConfig04LoadOptions *options);

bool px_config04_load_document(PxArena *arena, const char *data, size_t len,
    PxValue **out, const char **parse_code);

bool px_config04_validate_n(PxArena *arena, const char *data, size_t len,
    bool host_allow_no_policy, PxConfig04Diagnostics *diagnostics);

bool px_config04_validate(PxArena *arena, const char *text,
    bool host_allow_no_policy, PxConfig04Diagnostics *diagnostics);

PxConfig04Assembly *px_config04_assemble_n(const char *data, size_t len,
    const PxConfig04Host *host, const PxConfig04LoadOptions *options,
    PxArena *diag_arena, PxConfig04Diagnostics *diagnostics);

PxConfig04Assembly *px_config04_assemble(const char *text,
    const PxConfig04Host *host, const PxConfig04LoadOptions *options,
    PxArena *diag_arena, PxConfig04Diagnostics *diagnostics);

const char *px_config04_assembly_run(PxConfig04Assembly *assembly,
    PxArena *arena, const char *session_id, const char *prompt,
    PxAgentResult *result);

const PxAgentOptions *px_config04_assembly_options(
    const PxConfig04Assembly *assembly);

void px_config04_assembly_report(const PxConfig04Assembly *assembly,
    PxConfig04Report *out);

bool px_config04_assembly_release(PxConfig04Assembly *assembly,
    PxConfig04Diagnostics *diagnostics);

void px_config04_assembly_free(PxConfig04Assembly *assembly);

#ifdef __cplusplus
}
#endif

#endif
