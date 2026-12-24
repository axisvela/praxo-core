#ifndef PRAXO_DELEG04_INTERNAL_H
#define PRAXO_DELEG04_INTERNAL_H

#include "praxo_delegation04.h"
#include "sync04.h"

#include <stdatomic.h>
#include <string.h>

typedef struct {
    PxDeleg04PolicyFn fn;
    void *ctx;
} PxDeleg04PolicyEntry;

struct PxDeleg04Node {
    PxDeleg04Manager *manager;
    PxDeleg04Node *parent;
    PxDeleg04Node *next;
    char *node_id;
    int depth;
    atomic_bool cancelled;
    PxArena arena;
    const char **tools;
    size_t tool_count;
    const char **delegable;
    size_t delegable_count;
    const char **ceiling;
    size_t ceiling_count;
    const char **denied;
    size_t denied_count;
    bool policy_error;
    int max_steps;
    PxDeleg04PolicyEntry *policies;
    size_t policy_count;
};

typedef struct PxDeleg04Task PxDeleg04Task;
struct PxDeleg04Task {
    int status_state;
    bool done;
    PxDeleg04Node *node;
    PxDeleg04TaskInfo info;
    PxDeleg04Task *next;
    char *prompt;
    PxArena arena;
};

struct PxDeleg04Call {
    PxArena arena;
    PxDeleg04Node *node;
    int unit_idx;
    char *tool_name;
    PxValue *args;
    int state;
    bool pending_linked;
    bool all_linked;
    PxDeleg04Call *next_pending;
    PxDeleg04Call *next_all;
};

struct PxDeleg04Manager {
    PxSyncMutex mu;
    PxSyncCond cv;
    PxDeleg04Limits limits;
    bool closed;
    int capacity;
    int queue_head;
    int queue_tail;
    int queue_count;
    PxDeleg04Task **queue;

    int workers_requested;
    PxSyncThread *threads;
    int workers_started;
    int workers_exited;
    bool threads_joined;

    PxDeleg04Node *root;
    PxDeleg04Node *nodes;
    PxDeleg04Task *tasks;
    PxDeleg04Call *all_calls;
    PxDeleg04Call *pending_calls;
    char **used_keys;
    size_t used_keys_len;
    size_t used_keys_cap;
    unsigned long sequence;

    long long limits_arr[3];
    long long used[3];
    long long reserved[3];
    long long effects;

    PxValue *(*generate)(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx);
    void *model_ctx;
    PxValue *(*invoke)(PxArena *arena, const char *name, PxValue *arguments,
        void *ctx);
    void *tool_ctx;
    PxDeleg04PolicyFn root_policy;
    void *root_policy_ctx;
    void (*before_claim)(void *ctx);
    void *claim_ctx;
};

bool px_d4_owns_node_locked(const PxDeleg04Manager *m, const PxDeleg04Node *node);
void px_d4_sweep_cancelled_tasks_locked(PxDeleg04Manager *m);
PxValue *px_d4_clone_value(PxArena *arena, const PxValue *value);
int px_d4_unit_index(const char *unit);
const char *px_d4_unit_name(int idx);
bool px_d4_str_in(const char *const *list, size_t count, const char *value);

bool px_d4_parse_launch(PxArena *arena, const char *text, const char **prompt,
    const char ***tools, size_t *tool_count, const char **error);
void px_d4_call_unlink_locked(PxDeleg04Manager *m, PxDeleg04Call *call);
void px_d4_release_canceled_locked(PxDeleg04Manager *m);
const char *px_d4_consume_model(PxDeleg04Node *node);
const char *px_d4_consume_tool(PxDeleg04Node *node, const char *name,
    PxValue *arguments);
PxDeleg04Node *px_d4_node_create(PxDeleg04Manager *m, PxDeleg04Node *parent,
    const char *id, const PxDeleg04RootConfig *config,
    const char *const *tools, size_t tool_count,
    const char *const *delegable, size_t delegable_count,
    const char *const *ceiling, size_t ceiling_count,
    const char *const *denied, size_t denied_count,
    PxDeleg04PolicyFn additional_policy, void *additional_policy_ctx);
void px_d4_cancel_subtree_locked(PxDeleg04Manager *m, PxDeleg04Node *node);

#endif
