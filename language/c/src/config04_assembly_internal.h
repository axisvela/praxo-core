#ifndef PRAXO_CONFIG04_ASSEMBLY_INTERNAL_H
#define PRAXO_CONFIG04_ASSEMBLY_INTERNAL_H

#include "config04_internal.h"
#include "config04_lifetime.h"

typedef struct {
    const char *id;
    const char *binding;
    const char *path;
    size_t path_index;
    bool owned;
} PxConfig04McpPlan;

typedef struct {
    const char *id;
    PxConfig04ExtensionPlan plan;
} PxConfig04ExtPlan;

typedef struct {
    PxConfig04McpPlan *mcp;
    size_t mcp_count;
    PxConfig04ExtPlan *ext;
    size_t ext_count;
} PxConfig04Plans;

struct PxConfig04Assembly {
    PxArena arena;
    PxConfig04Host host;
    PxConfig04Lifetime lifetime;
    bool lifetime_ready;
    PxConfig04Model model;
    PxConfig04Tool *tools;
    size_t tool_count;
    PxConfig04Policy policy;
    bool policy_enabled;
    const char *const *allowed;
    size_t allowed_count;
    size_t scope_count;
    int max_steps;
    PxAgentOptions options;

    char revision[65];
    const char **mcp_active;
    size_t mcp_active_count;
    const char **mcp_skipped;
    size_t mcp_skipped_count;
    const char **ext_active;
    size_t ext_active_count;
    const char **ext_skipped;
    size_t ext_skipped_count;
};

bool px_c4_preflight(PxConfig04Assembly *assembly, const PxValue *root,
    const PxConfig04LoadOptions *options, PxConfig04Plans *plans,
    PxConfig04DiagBuilder *diag);

void px_c4_assembly_bind_options(PxConfig04Assembly *assembly);

#endif
