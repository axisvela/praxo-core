#include "praxo_delegation04.h"
#include "sync04.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    PxSyncMutex mu;
    PxSyncCond cv;
    bool claimed;
    bool open;
} D4AgentGate;

static void gate_callback(void *ctx) {
    D4AgentGate *gate = ctx;
    px_sync04_lock(&gate->mu);
    gate->claimed = true;
    px_sync04_broadcast(&gate->cv);
    while (!gate->open) {
        px_sync04_wait(&gate->cv, &gate->mu);
    }
    px_sync04_unlock(&gate->mu);
}

static void gate_init(D4AgentGate *gate) {
    memset(gate, 0, sizeof(*gate));
    assert(px_sync04_mutex_init(&gate->mu));
    assert(px_sync04_cond_init(&gate->cv));
}

static void gate_destroy(D4AgentGate *gate) {
    px_sync04_cond_destroy(&gate->cv);
    px_sync04_mutex_destroy(&gate->mu);
}

static void gate_wait_claimed(D4AgentGate *gate) {
    px_sync04_lock(&gate->mu);
    while (!gate->claimed) {
        px_sync04_wait(&gate->cv, &gate->mu);
    }
    px_sync04_unlock(&gate->mu);
}

static void gate_open(D4AgentGate *gate) {
    px_sync04_lock(&gate->mu);
    gate->open = true;
    px_sync04_broadcast(&gate->cv);
    px_sync04_unlock(&gate->mu);
}

typedef struct {
    PxDeleg04Manager *manager;
    PxDeleg04Node *cancel_node;
    PxDeleg04Node *parent_node;
    bool cancel_on_first;
    bool cancel_on_second;
    bool tool_model;
    bool fail_model;
    bool fail_tool;
    int model_calls;
    int tool_calls;
    int effects;
} D4AgentState;

static PxValue *agent_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)tools;
    D4AgentState *state = ctx;
    state->model_calls++;
    if (state->cancel_on_first && state->cancel_node != NULL) {
        px_deleg04_manager_cancel(state->manager, state->cancel_node);
    }
    if (state->cancel_on_second && state->model_calls == 2
            && state->parent_node != NULL) {
        px_deleg04_manager_cancel(state->manager, state->parent_node);
    }
    if (state->fail_model) {
        return NULL;
    }
    PxValue *response = px_obj(arena);
    bool last_tool = false;
    if (messages != NULL && messages->type == PX_ARR
            && messages->as.array.len > 0) {
        PxValue *last = messages->as.array.items[messages->as.array.len - 1];
        const char *role = last != NULL && last->type == PX_OBJ
            ? px_get_str(last, "role") : NULL;
        last_tool = role != NULL && strcmp(role, "tool") == 0;
    }
    if (state->tool_model && !last_tool) {
        PxValue *calls = px_arr(arena);
        PxValue *call = px_obj(arena);
        px_obj_set(arena, call, "id", px_str(arena, "c1"));
        px_obj_set(arena, call, "name", px_str(arena, "read"));
        px_obj_set(arena, call, "arguments", px_obj(arena));
        px_arr_push(arena, calls, call);
        px_obj_set(arena, response, "content", px_str(arena, ""));
        px_obj_set(arena, response, "toolCalls", calls);
    } else {
        px_obj_set(arena, response, "content", px_str(arena, "done"));
    }
    return response;
}

static PxValue *agent_tool(PxArena *arena, const char *name, PxValue *arguments,
        void *ctx) {
    (void)name;
    (void)arguments;
    D4AgentState *state = ctx;
    state->tool_calls++;
    state->effects++;
    if (state->fail_tool) {
        return NULL;
    }
    return px_str(arena, "ok");
}

typedef struct {
    D4AgentGate gate;
    int calls;
} D4BlockingState;

static PxValue *blocking_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    D4BlockingState *state = ctx;
    state->calls++;
    gate_callback(&state->gate);
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "late output"));
    return response;
}

static void config_init(PxDeleg04RootConfig *config,
        const char *const *tools, size_t tool_count, int child_runs,
        int model_calls, int tool_calls, int max_depth, D4AgentState *state) {
    px_deleg04_root_config_init(config);
    config->limits.child_runs = child_runs;
    config->limits.model_calls = model_calls;
    config->limits.tool_calls = tool_calls;
    config->limits.max_depth = max_depth;
    config->tools = tools;
    config->tool_count = tool_count;
    config->delegable = tools;
    config->delegable_count = tool_count;
    config->ceiling = tools;
    config->ceiling_count = tool_count;
    config->max_steps = 4;
    config->generate = agent_model;
    config->invoke = agent_tool;
    config->model_ctx = state;
    config->tool_ctx = state;
}

static PxDeleg04Node *launch_node(PxDeleg04Manager *manager,
        PxDeleg04Node *parent, const char *prompt, const char *const *tools,
        size_t tool_count, const char *expected_error,
        PxDeleg04PolicyFn policy, void *policy_ctx) {
    const char *error = NULL;
    PxDeleg04Node *node = px_deleg04_manager_launch(manager, parent, NULL,
        prompt, tools, tool_count, NULL, 0, policy, policy_ctx, &error);
    if (expected_error != NULL) {
        assert(node == NULL && error != NULL
            && strcmp(error, expected_error) == 0);
        return NULL;
    }
    assert(node != NULL && error == NULL);
    return node;
}

static PxDeleg04TaskInfo wait_task(PxDeleg04Manager *manager,
        PxDeleg04Node *node) {
    PxDeleg04TaskInfo info;
    memset(&info, 0, sizeof(info));
    const char *error = px_deleg04_manager_wait(manager, node, 5000, &info);
    assert(error == NULL);
    return info;
}

static const char *const READ_SCOPE[] = {"read"};
static const char *const WRITE_SCOPE[] = {"write"};

static void usage_is(PxDeleg04Node *root, long long child, long long model,
        long long tool) {
    long long c = 0, m = 0, t = 0, e = 0;
    assert(px_deleg04_node_usage(root, &c, &m, &t, &e));
    assert(c == child && m == model && t == tool);
}

static const char *failing_node_policy(const char *kind, const char *tool_name,
        PxValue *arguments, void *ctx) {
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return strcmp(kind, "tool.invoke") == 0 ? "POLICY_BOOM" : NULL;
}

static const char *failing_model_node_policy(const char *kind,
        const char *tool_name, PxValue *arguments, void *ctx) {
    (void)kind;
    (void)tool_name;
    (void)arguments;
    (void)ctx;
    return "POLICY_BOOM";
}

static void test_policy_error_classification(void) {
    D4AgentState state;
    memset(&state, 0, sizeof(state));
    state.tool_model = true;
    PxDeleg04RootConfig config;
    config_init(&config, READ_SCOPE, 1, 2, 4, 2, 2, &state);
    config.policy = failing_node_policy;
    PxDeleg04Manager *manager = NULL;
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    PxDeleg04Node *root = px_deleg04_manager_root(manager);
    PxArena arena;
    px_arena_init(&arena);
    PxValue *call_args = px_parse(&arena, "{}");
    assert(strcmp(px_deleg04_node_authorize(root, "tool.invoke", "read",
        call_args), "policy-error") == 0);
    PxDeleg04Node *child = launch_node(manager, root, "read", READ_SCOPE, 1,
        NULL, NULL, NULL);
    PxDeleg04TaskInfo info = wait_task(manager, child);
    assert(strcmp(info.status, "failed") == 0
        && strcmp(info.error, "policy-error") == 0
        && state.tool_calls == 0 && state.model_calls == 1);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);

    D4AgentState model_state;
    memset(&model_state, 0, sizeof(model_state));
    config_init(&config, READ_SCOPE, 1, 2, 4, 2, 2, &model_state);
    config.policy = failing_model_node_policy;
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    root = px_deleg04_manager_root(manager);
    child = launch_node(manager, root, "read", READ_SCOPE, 1, NULL, NULL, NULL);
    info = wait_task(manager, child);
    assert(strcmp(info.status, "failed") == 0
        && strcmp(info.error, "policy-error") == 0
        && model_state.tool_calls == 0 && model_state.model_calls == 0);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);
    px_arena_free(&arena);
}

static void test_shared_budgets(void) {
    D4AgentState state;
    memset(&state, 0, sizeof(state));
    PxDeleg04RootConfig config;
    config_init(&config, READ_SCOPE, 1, 32, 1, 1, 2, &state);
    PxDeleg04Manager *manager = NULL;
    assert(px_deleg04_manager_create(&manager, &config, 8, 32, NULL, NULL));
    PxDeleg04Node *root = px_deleg04_manager_root(manager);
    PxDeleg04Node *handles[32];
    for (int i = 0; i < 32; i++) {
        handles[i] = launch_node(manager, root, "read", READ_SCOPE, 1, NULL,
            NULL, NULL);
    }
    int completed = 0, failed = 0;
    for (int i = 0; i < 32; i++) {
        PxDeleg04TaskInfo info = wait_task(manager, handles[i]);
        if (strcmp(info.status, "completed") == 0) completed++;
        if (strcmp(info.status, "failed") == 0) failed++;
    }
    assert(completed == 1 && failed == 31);
    assert(state.model_calls == 1 && state.tool_calls == 0);
    usage_is(root, 32, 1, 0);
    assert(px_deleg04_manager_close(manager, 3000));
    px_deleg04_manager_free(manager);

    D4AgentState tool_state;
    memset(&tool_state, 0, sizeof(tool_state));
    tool_state.tool_model = true;
    config_init(&config, READ_SCOPE, 1, 64, 128, 1, 1, &tool_state);
    assert(px_deleg04_manager_create(&manager, &config, 8, 64, NULL, NULL));
    root = px_deleg04_manager_root(manager);
    PxDeleg04Node *tool_handles[16];
    for (int i = 0; i < 16; i++) {
        tool_handles[i] = launch_node(manager, root, "read", READ_SCOPE, 1,
            NULL, NULL, NULL);
    }
    int completed_tool = 0;
    for (int i = 0; i < 16; i++) {
        PxDeleg04TaskInfo info = wait_task(manager, tool_handles[i]);
        if (strcmp(info.status, "completed") == 0) completed_tool++;
    }
    assert(completed_tool == 1 && tool_state.tool_calls == 1);
    usage_is(root, 16, 17, 1);
    assert(px_deleg04_manager_close(manager, 3000));
    px_deleg04_manager_free(manager);
}

typedef struct {
    PxSyncMutex mu;
    int admitted;
    int denied;
    PxDeleg04Node *first;
} AdmissionState;

static PX_SYNC04_THREAD_RET admission_thread(void *raw) {
    PxDeleg04Manager *manager = raw;
    (void)raw;
    return 0;
}

static PxDeleg04Manager *shared_manager = NULL;
static PxDeleg04Node *shared_root = NULL;
static AdmissionState shared_admission;

static PX_SYNC04_THREAD_RET admission_worker(void *raw) {
    (void)raw;
    const char *error = NULL;
    PxDeleg04Node *node = px_deleg04_manager_launch(shared_manager, shared_root,
        NULL, "run", NULL, 0, NULL, 0, NULL, NULL, &error);
    px_sync04_lock(&shared_admission.mu);
    if (node != NULL) {
        if (shared_admission.first == NULL) {
            shared_admission.first = node;
        }
        shared_admission.admitted++;
    } else if (error != NULL && strcmp(error, "budget-denied") == 0) {
        shared_admission.denied++;
    }
    px_sync04_unlock(&shared_admission.mu);
    return 0;
}

static void test_concurrent_admissions(void) {
    D4AgentState state;
    memset(&state, 0, sizeof(state));
    PxDeleg04RootConfig config;
    config_init(&config, NULL, 0, 32, 0, 0, 1, &state);
    PxDeleg04Manager *manager = NULL;
    assert(px_deleg04_manager_create(&manager, &config, 8, 64, NULL, NULL));
    PxDeleg04Node *root = px_deleg04_manager_root(manager);
    shared_manager = manager;
    shared_root = root;
    memset(&shared_admission, 0, sizeof(shared_admission));
    assert(px_sync04_mutex_init(&shared_admission.mu));
    PxSyncThread threads[64];
    for (int i = 0; i < 64; i++) {
        assert(px_sync04_thread_start(&threads[i], admission_worker, NULL));
    }
    for (int i = 0; i < 64; i++) {
        px_sync04_thread_join(&threads[i]);
    }
    assert(shared_admission.admitted == 32 && shared_admission.denied == 32);
    assert(shared_admission.first != NULL);
    launch_node(manager, shared_admission.first, "nested", NULL, 0,
        "depth-denied", NULL, NULL);
    usage_is(root, 32, 0, 0);
    assert(px_deleg04_manager_cancel(manager, shared_admission.first) == NULL);
    launch_node(manager, root, "after", NULL, 0, "budget-denied", NULL, NULL);
    usage_is(root, 32, 0, 0);
    assert(strcmp(px_deleg04_manager_cancel(manager, NULL), "parent-denied") == 0);
    assert(px_deleg04_manager_close(manager, 3000));
    px_deleg04_manager_free(manager);
    px_sync04_mutex_destroy(&shared_admission.mu);
    (void)admission_thread;
}

static void test_frozen_empty_policy_and_cancellation(void) {
    D4AgentState state;
    memset(&state, 0, sizeof(state));
    state.tool_model = true;
    PxDeleg04RootConfig config;
    config_init(&config, READ_SCOPE, 1, 4, 8, 4, 2, &state);
    PxDeleg04Manager *manager = NULL;
    assert(px_deleg04_manager_create(&manager, &config, 2, 8, NULL, NULL));
    PxDeleg04Node *root = px_deleg04_manager_root(manager);
    launch_node(manager, root, "write", WRITE_SCOPE, 1, "scope-denied", NULL, NULL);
    char scope_name[8] = "read";
    const char *mutable_scope[] = {scope_name};
    PxDeleg04Node *frozen = launch_node(manager, root, "read", mutable_scope,
        1, NULL, NULL, NULL);
    strcpy(scope_name, "xxxx");
    PxDeleg04TaskInfo info = wait_task(manager, frozen);
    assert(strcmp(info.status, "completed") == 0 && state.tool_calls == 1);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);

    D4AgentState empty_state;
    memset(&empty_state, 0, sizeof(empty_state));
    config_init(&config, READ_SCOPE, 1, 2, 2, 2, 2, &empty_state);
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    root = px_deleg04_manager_root(manager);
    PxDeleg04Node *empty = launch_node(manager, root, "read", NULL, 0, NULL,
        NULL, NULL);
    info = wait_task(manager, empty);
    assert(strcmp(info.status, "completed") == 0
        && strcmp(info.output, "done") == 0);
    assert(empty_state.tool_calls == 0);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);

    D4AgentState eager;
    memset(&eager, 0, sizeof(eager));
    eager.tool_model = true;
    config_init(&config, READ_SCOPE, 1, 2, 2, 2, 2, &eager);
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    root = px_deleg04_manager_root(manager);
    empty = launch_node(manager, root, "read", NULL, 0, NULL, NULL, NULL);
    info = wait_task(manager, empty);
    assert(strcmp(info.status, "failed") == 0 && eager.tool_calls == 0);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);

    D4AgentState policy_state;
    memset(&policy_state, 0, sizeof(policy_state));
    policy_state.tool_model = true;
    config_init(&config, READ_SCOPE, 1, 2, 8, 1, 2, &policy_state);
    const char *denied_tools[] = {"read"};
    config.denied_tools = denied_tools;
    config.denied_tool_count = 1;
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    root = px_deleg04_manager_root(manager);
    PxArena arena;
    px_arena_init(&arena);
    PxValue *call_args = px_parse(&arena, "{\"nested\":{\"value\":\"original\"}}");
    assert(strcmp(px_deleg04_node_authorize(root, "tool.invoke", "read",
        call_args), "policy-denied") == 0);
    assert(strcmp(px_deleg04_node_authorize(root, "tool.invoke", "other",
        call_args), "scope-denied") == 0);
    PxDeleg04Node *denied = launch_node(manager, root, "read", READ_SCOPE, 1,
        NULL, NULL, NULL);
    info = wait_task(manager, denied);
    assert(strcmp(info.status, "failed") == 0 && policy_state.tool_calls == 0);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);
    px_arena_free(&arena);

    D4AgentGate gate;
    gate_init(&gate);
    D4AgentState queued_state;
    memset(&queued_state, 0, sizeof(queued_state));
    config_init(&config, NULL, 0, 1, 1, 1, 1, &queued_state);
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, gate_callback,
        &gate));
    root = px_deleg04_manager_root(manager);
    PxDeleg04Node *queued = launch_node(manager, root, "run", NULL, 0, NULL,
        NULL, NULL);
    gate_wait_claimed(&gate);
    assert(px_deleg04_manager_cancel(manager, queued) == NULL);
    info = wait_task(manager, queued);
    assert(strcmp(info.status, "canceled") == 0);
    launch_node(manager, root, "again", NULL, 0, "budget-denied", NULL, NULL);
    gate_open(&gate);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);
    gate_destroy(&gate);
    assert(queued_state.model_calls == 0);
    assert(queued_state.tool_calls == 0);
}

static void test_inflight_descendant_failed_and_capacity(void) {
    D4AgentState state;
    memset(&state, 0, sizeof(state));
    PxDeleg04RootConfig config;
    config_init(&config, NULL, 0, 3, 3, 1, 2, &state);
    PxDeleg04Manager *manager = NULL;
    assert(px_deleg04_manager_create(&manager, &config, 2, 8, NULL, NULL));
    state.manager = manager;
    state.cancel_on_first = true;
    PxDeleg04Node *root = px_deleg04_manager_root(manager);
    PxDeleg04Node *node = launch_node(manager, root, "hold", NULL, 0, NULL,
        NULL, NULL);
    state.cancel_node = node;
    PxDeleg04TaskInfo info = wait_task(manager, node);
    assert(strcmp(info.status, "canceled") == 0);
    usage_is(root, 1, 1, 0);
    assert(px_deleg04_manager_close(manager, 3000));
    px_deleg04_manager_free(manager);

    D4AgentState descendant;
    memset(&descendant, 0, sizeof(descendant));
    config_init(&config, NULL, 0, 3, 3, 1, 2, &descendant);
    assert(px_deleg04_manager_create(&manager, &config, 2, 8, NULL, NULL));
    descendant.manager = manager;
    descendant.cancel_on_second = true;
    root = px_deleg04_manager_root(manager);
    PxDeleg04Node *parent = launch_node(manager, root, "parent", NULL, 0,
        NULL, NULL, NULL);
    descendant.parent_node = parent;
    info = wait_task(manager, parent);
    assert(strcmp(info.status, "completed") == 0);
    PxDeleg04Node *child = launch_node(manager, parent, "child", NULL, 0,
        NULL, NULL, NULL);
    info = wait_task(manager, child);
    assert(strcmp(info.status, "canceled") == 0);
    usage_is(root, 2, 2, 0);
    assert(px_deleg04_manager_close(manager, 3000));
    px_deleg04_manager_free(manager);

    D4AgentState fail_model;
    memset(&fail_model, 0, sizeof(fail_model));
    fail_model.fail_model = true;
    config_init(&config, NULL, 0, 4, 1, 1, 1, &fail_model);
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    root = px_deleg04_manager_root(manager);
    node = launch_node(manager, root, "fail", NULL, 0, NULL, NULL, NULL);
    info = wait_task(manager, node);
    assert(strcmp(info.status, "failed") == 0);
    usage_is(root, 1, 1, 0);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);

    D4AgentState fail_tool;
    memset(&fail_tool, 0, sizeof(fail_tool));
    fail_tool.tool_model = true;
    fail_tool.fail_tool = true;
    config_init(&config, READ_SCOPE, 1, 4, 4, 1, 1, &fail_tool);
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    root = px_deleg04_manager_root(manager);
    node = launch_node(manager, root, "fail", READ_SCOPE, 1, NULL, NULL, NULL);
    info = wait_task(manager, node);
    assert(strcmp(info.status, "failed") == 0);
    assert(fail_tool.tool_calls == 1);
    usage_is(root, 1, 1, 1);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);

    D4AgentGate gate;
    gate_init(&gate);
    D4AgentState capacity;
    memset(&capacity, 0, sizeof(capacity));
    config_init(&config, NULL, 0, 3, 3, 3, 1, &capacity);
    assert(px_deleg04_manager_create(&manager, &config, 1, 1, gate_callback,
        &gate));
    root = px_deleg04_manager_root(manager);
    launch_node(manager, root, "first", NULL, 0, NULL, NULL, NULL);
    gate_wait_claimed(&gate);
    launch_node(manager, root, "second", NULL, 0, NULL, NULL, NULL);
    launch_node(manager, root, "third", NULL, 0, "queue-full", NULL, NULL);
    usage_is(root, 2, 0, 0);
    gate_open(&gate);
    assert(px_deleg04_manager_close(manager, 3000));
    px_deleg04_manager_free(manager);
    gate_destroy(&gate);
}

static void test_cancel_lifecycle(void) {
    D4AgentState queued_state;
    memset(&queued_state, 0, sizeof(queued_state));
    PxDeleg04RootConfig config;
    config_init(&config, NULL, 0, 4, 4, 0, 1, &queued_state);
    D4AgentGate gate;
    gate_init(&gate);
    PxDeleg04Manager *manager = NULL;
    assert(px_deleg04_manager_create(&manager, &config, 1, 1,
        gate_callback, &gate));
    PxDeleg04Node *root = px_deleg04_manager_root(manager);
    PxDeleg04Node *first = launch_node(manager, root, "first", NULL, 0,
        NULL, NULL, NULL);
    gate_wait_claimed(&gate);
    PxDeleg04Node *second = launch_node(manager, root, "second", NULL, 0,
        NULL, NULL, NULL);
    launch_node(manager, root, "full", NULL, 0, "queue-full", NULL, NULL);
    assert(px_deleg04_manager_cancel(manager, second) == NULL);
    PxDeleg04TaskInfo info = wait_task(manager, second);
    assert(strcmp(info.status, "canceled") == 0);
    usage_is(root, 2, 0, 0);
    PxDeleg04Node *third = launch_node(manager, root, "third", NULL, 0,
        NULL, NULL, NULL);
    usage_is(root, 3, 0, 0);
    assert(px_deleg04_manager_cancel(manager, third) == NULL);
    info = wait_task(manager, third);
    assert(strcmp(info.status, "canceled") == 0);
    gate_open(&gate);
    info = wait_task(manager, first);
    assert(strcmp(info.status, "completed") == 0);
    assert(queued_state.model_calls == 1);
    usage_is(root, 3, 1, 0);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);
    gate_destroy(&gate);
}

static void test_running_cancel_and_close(void) {
    D4BlockingState blocking;
    memset(&blocking, 0, sizeof(blocking));
    gate_init(&blocking.gate);
    PxDeleg04RootConfig config;
    D4AgentState unused;
    memset(&unused, 0, sizeof(unused));
    config_init(&config, NULL, 0, 1, 1, 0, 1, &unused);
    config.generate = blocking_model;
    config.model_ctx = &blocking;
    PxDeleg04Manager *manager = NULL;
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    PxDeleg04Node *root = px_deleg04_manager_root(manager);
    PxDeleg04Node *node = launch_node(manager, root, "run", NULL, 0, NULL,
        NULL, NULL);
    gate_wait_claimed(&blocking.gate);
    assert(px_deleg04_manager_cancel(manager, node) == NULL);
    PxDeleg04TaskInfo info;
    memset(&info, 0, sizeof(info));
    assert(strcmp(px_deleg04_manager_wait(manager, node, 30, &info),
        "timeout") == 0);
    gate_open(&blocking.gate);
    info = wait_task(manager, node);
    assert(strcmp(info.status, "canceled") == 0);
    assert(info.output != NULL && strcmp(info.output, "") == 0);
    assert(info.error != NULL && strcmp(info.error, "") == 0);
    assert(blocking.calls == 1);
    usage_is(root, 1, 1, 0);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);
    gate_destroy(&blocking.gate);

    D4BlockingState close_blocking;
    memset(&close_blocking, 0, sizeof(close_blocking));
    gate_init(&close_blocking.gate);
    memset(&unused, 0, sizeof(unused));
    config_init(&config, NULL, 0, 2, 1, 0, 1, &unused);
    config.generate = blocking_model;
    config.model_ctx = &close_blocking;
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    root = px_deleg04_manager_root(manager);
    PxDeleg04Node *running = launch_node(manager, root, "running", NULL, 0,
        NULL, NULL, NULL);
    gate_wait_claimed(&close_blocking.gate);
    PxDeleg04Node *queued = launch_node(manager, root, "queued", NULL, 0,
        NULL, NULL, NULL);
    assert(!px_deleg04_manager_close(manager, 30));
    info = wait_task(manager, queued);
    assert(strcmp(info.status, "canceled") == 0);
    memset(&info, 0, sizeof(info));
    assert(strcmp(px_deleg04_manager_wait(manager, running, 30, &info),
        "timeout") == 0);
    usage_is(root, 2, 1, 0);
    gate_open(&close_blocking.gate);
    info = wait_task(manager, running);
    assert(strcmp(info.status, "canceled") == 0);
    assert(strcmp(info.output, "") == 0 && strcmp(info.error, "") == 0);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);
    gate_destroy(&close_blocking.gate);

    D4AgentState done_state;
    memset(&done_state, 0, sizeof(done_state));
    config_init(&config, NULL, 0, 2, 2, 0, 1, &done_state);
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    root = px_deleg04_manager_root(manager);
    PxDeleg04Node *done = launch_node(manager, root, "done", NULL, 0, NULL,
        NULL, NULL);
    info = wait_task(manager, done);
    assert(strcmp(info.status, "completed") == 0
        && strcmp(info.output, "done") == 0);
    assert(px_deleg04_manager_cancel(manager, done) == NULL);
    info = wait_task(manager, done);
    assert(strcmp(info.status, "completed") == 0
        && strcmp(info.output, "done") == 0 && strcmp(info.error, "") == 0);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);

    D4AgentState failed_state;
    memset(&failed_state, 0, sizeof(failed_state));
    failed_state.fail_model = true;
    config_init(&config, NULL, 0, 2, 1, 0, 1, &failed_state);
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    root = px_deleg04_manager_root(manager);
    PxDeleg04Node *failed = launch_node(manager, root, "failed", NULL, 0,
        NULL, NULL, NULL);
    info = wait_task(manager, failed);
    assert(strcmp(info.status, "failed") == 0);
    assert(px_deleg04_manager_cancel(manager, failed) == NULL);
    info = wait_task(manager, failed);
    assert(strcmp(info.status, "failed") == 0);
    assert(px_deleg04_manager_close(manager, 2000));
    px_deleg04_manager_free(manager);
}

int main(void) {
    test_policy_error_classification();
    test_shared_budgets();
    test_concurrent_admissions();
    test_frozen_empty_policy_and_cancellation();
    test_inflight_descendant_failed_and_capacity();
    test_cancel_lifecycle();
    test_running_cancel_and_close();
    puts("c delegation04 agent tests passed");
    return 0;
}
