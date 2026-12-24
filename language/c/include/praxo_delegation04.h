#ifndef PRAXO_DELEGATION04_H
#define PRAXO_DELEGATION04_H

#include <stdbool.h>
#include <stddef.h>

#include "praxo.h"
#include "praxo_core.h"

#ifdef __cplusplus
extern "C" {
#endif

#define PRAXO_DELEG04_CONTRACT_VERSION "0.4.0"
#define PRAXO_DELEG04_MAX_INTEGER 2147483647

typedef struct {
    int child_runs;
    int model_calls;
    int tool_calls;
    int max_depth;
} PxDeleg04Limits;

typedef const char *(*PxDeleg04PolicyFn)(const char *kind,
    const char *tool_name, PxValue *arguments, void *ctx);

typedef struct {
    PxDeleg04Limits limits;
    const char *const *tools;
    size_t tool_count;
    const char *const *delegable;
    size_t delegable_count;
    const char *const *ceiling;
    size_t ceiling_count;
    const char *const *denied_tools;
    size_t denied_tool_count;
    bool policy_error;
    int max_steps;
    PxValue *(*generate)(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx);
    void *model_ctx;
    PxValue *(*invoke)(PxArena *arena, const char *name, PxValue *arguments,
        void *ctx);
    void *tool_ctx;
    PxDeleg04PolicyFn policy;
    void *policy_ctx;
} PxDeleg04RootConfig;

typedef struct PxDeleg04Manager PxDeleg04Manager;
typedef struct PxDeleg04Node PxDeleg04Node;
typedef struct PxDeleg04Call PxDeleg04Call;

typedef struct {
    const char *id;
    const char *status;
    const char *output;
    const char *error;
} PxDeleg04TaskInfo;

void px_deleg04_root_config_init(PxDeleg04RootConfig *config);

bool px_deleg04_limits_parse_json(const char *text, size_t len,
    PxDeleg04Limits *out);

bool px_deleg04_root_config_parse_json(PxArena *arena, const char *text,
    PxDeleg04RootConfig *out, const char **error);

bool px_deleg04_manager_create(PxDeleg04Manager **out,
    const PxDeleg04RootConfig *config, int workers, int capacity,
    void (*before_claim)(void *ctx), void *claim_ctx);

bool px_deleg04_manager_close(PxDeleg04Manager *manager, int timeout_ms);
void px_deleg04_manager_free(PxDeleg04Manager *manager);
PxDeleg04Node *px_deleg04_manager_root(PxDeleg04Manager *manager);

PxDeleg04Node *px_deleg04_manager_launch(PxDeleg04Manager *manager,
    PxDeleg04Node *parent, const char *id, const char *prompt,
    const char *const *tools, size_t tool_count,
    const char *const *denied_tools, size_t denied_tool_count,
    PxDeleg04PolicyFn additional_policy, void *additional_policy_ctx,
    const char **out_error);

PxDeleg04Node *px_deleg04_manager_launch_json(PxDeleg04Manager *manager,
    PxDeleg04Node *parent, const char *json_text, const char **out_error);

const char *px_deleg04_manager_cancel(PxDeleg04Manager *manager,
    PxDeleg04Node *node);

const char *px_deleg04_manager_wait(PxDeleg04Manager *manager,
    PxDeleg04Node *node, int timeout_ms, PxDeleg04TaskInfo *out);

bool px_deleg04_node_is_cancelled(const PxDeleg04Node *node);
int px_deleg04_node_depth(const PxDeleg04Node *node);

const char *px_deleg04_node_authorize(PxDeleg04Node *node, const char *unit,
    const char *tool_name, PxValue *arguments);

const char *px_deleg04_node_cancel(PxDeleg04Node *node);

PxDeleg04Call *px_deleg04_node_reserve(PxDeleg04Node *node, const char *unit,
    const char *tool_name, PxValue *arguments, const char *reservation_key,
    const char **out_error);

const char *px_deleg04_call_dispatch(PxDeleg04Call *call);
const char *px_deleg04_call_release(PxDeleg04Call *call);
void px_deleg04_call_free(PxDeleg04Call *call);

const char *px_deleg04_node_run(PxDeleg04Node *node, PxArena *arena,
    const char *prompt, PxAgentResult *result);

bool px_deleg04_node_usage(const PxDeleg04Node *node, long long *child_runs,
    long long *model_calls, long long *tool_calls, long long *effects);

#ifdef __cplusplus
}
#endif

#endif
