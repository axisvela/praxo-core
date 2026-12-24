#include "praxo_delegation04.h"
#include "sync04.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    PxSyncMutex mu;
    PxSyncCond cv;
    bool open;
} D4Gate;

static void gate_wait(D4Gate *gate) {
    px_sync04_lock(&gate->mu);
    while (!gate->open) {
        px_sync04_wait(&gate->cv, &gate->mu);
    }
    px_sync04_unlock(&gate->mu);
}

static void gate_release(D4Gate *gate) {
    px_sync04_lock(&gate->mu);
    gate->open = true;
    px_sync04_broadcast(&gate->cv);
    px_sync04_unlock(&gate->mu);
}

static void gate_callback(void *ctx) {
    gate_wait(ctx);
}

static char *repo_file(const char *relative) {
    char *root = px_repo_root();
    assert(root != NULL);
    size_t n = strlen(root) + strlen(relative) + 2;
    char *path = malloc(n);
    snprintf(path, n, "%s/%s", root, relative);
    free(root);
    char *text = px_read_file(path);
    free(path);
    assert(text != NULL);
    return text;
}

static PxValue *trace_model(PxArena *arena, PxValue *messages, PxValue *tools,
        void *ctx) {
    (void)messages;
    (void)tools;
    (void)ctx;
    PxValue *response = px_obj(arena);
    px_obj_set(arena, response, "content", px_str(arena, "done"));
    return response;
}

static PxValue *trace_invoke(PxArena *arena, const char *name,
        PxValue *arguments, void *ctx) {
    (void)name;
    (void)arguments;
    int *effects = ctx;
    (*effects)++;
    return px_str(arena, "done");
}

typedef struct {
    char id[32];
    PxDeleg04Node *node;
} TraceHandle;

typedef struct {
    char key[32];
    PxDeleg04Call *call;
} TraceReservation;

static PxDeleg04Node *find_handle(TraceHandle *handles, size_t count,
        const char *id) {
    if (id == NULL) {
        return NULL;
    }
    for (size_t i = 0; i < count; i++) {
        if (strcmp(handles[i].id, id) == 0) {
            return handles[i].node;
        }
    }
    return NULL;
}

static void store_handle(TraceHandle *handles, size_t *count, const char *id,
        PxDeleg04Node *node) {
    if (node == NULL) {
        return;
    }
    for (size_t i = 0; i < *count; i++) {
        if (strcmp(handles[i].id, id) == 0) {
            handles[i].node = node;
            return;
        }
    }
    snprintf(handles[*count].id, sizeof(handles[*count].id), "%s", id);
    handles[*count].node = node;
    (*count)++;
}

static PxDeleg04Call *find_call(TraceReservation *items, size_t count,
        const char *key) {
    for (size_t i = 0; i < count; i++) {
        if (strcmp(items[i].key, key) == 0) {
            return items[i].call;
        }
    }
    return NULL;
}

static void store_call(TraceReservation *items, size_t *count, const char *key,
        PxDeleg04Call *call) {
    snprintf(items[*count].key, sizeof(items[*count].key), "%s", key);
    items[*count].call = call;
    (*count)++;
}

static const char *run_trace_step(PxDeleg04Manager *manager,
        PxDeleg04Node *root, TraceHandle *handles, size_t *handle_count,
        TraceReservation *reservations, size_t *reservation_count,
        PxValue *step, PxArena *arena) {
    const char *op = px_get_str(step, "op");
    if (strcmp(op, "launch") == 0) {
        PxValue *payload = px_obj(arena);
        px_obj_set(arena, payload, "prompt", px_str(arena, "fixture"));
        PxValue *tools = px_obj_get(step, "tools");
        px_obj_set(arena, payload, "tools", tools == NULL ? px_arr(arena)
            : tools);
        const char *reset_names[] = {
            "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy",
        };
        for (size_t i = 0; i < sizeof(reset_names) / sizeof(reset_names[0]); i++) {
            PxValue *value = px_obj_get(step, reset_names[i]);
            if (value != NULL) {
                px_obj_set(arena, payload, reset_names[i], value);
            }
        }
        const char *parent_id = px_get_str(step, "parent");
        PxDeleg04Node *parent = find_handle(handles, *handle_count, parent_id);
        const char *error = NULL;
        PxDeleg04Node *node = NULL;
        PxValue *denied = px_obj_get(step, "deniedTools");
        if (denied != NULL && denied->type == PX_ARR) {
            const char *names[16];
            size_t count = denied->as.array.len < 16 ? denied->as.array.len : 16;
            for (size_t i = 0; i < count; i++) {
                names[i] = denied->as.array.items[i]->as.string;
            }
            const char *const *tool_list = NULL;
            size_t tool_count = 0;
            if (tools != NULL && tools->type == PX_ARR) {
                tool_list = (const char *const *)names;
                tool_count = 0;
                for (size_t i = 0; i < tools->as.array.len; i++) {
                    (void)i;
                }
            }
            char *payload_json = px_stringify(arena, payload);
            PxValue *parsed = px_parse(arena, payload_json);
            PxValue *tools_value = px_obj_get(parsed, "tools");
            const char *tool_names[16];
            size_t actual_tools = 0;
            if (tools_value != NULL && tools_value->type == PX_ARR) {
                actual_tools = tools_value->as.array.len < 16
                    ? tools_value->as.array.len : 16;
                for (size_t i = 0; i < actual_tools; i++) {
                    tool_names[i] = tools_value->as.array.items[i]->as.string;
                }
            }
            node = px_deleg04_manager_launch(manager, parent, NULL, "fixture",
                tool_names, actual_tools, names, count, NULL, NULL, &error);
        } else {
            char *payload_json = px_stringify(arena, payload);
            node = px_deleg04_manager_launch_json(manager, parent,
                payload_json, &error);
        }
        if (node == NULL) {
            return error == NULL ? "parent-denied" : error;
        }
        store_handle(handles, handle_count, px_get_str(step, "id"), node);
        return "admitted";
    }
    if (strcmp(op, "cancel") == 0) {
        PxDeleg04Node *node = find_handle(handles, *handle_count,
            px_get_str(step, "id"));
        if (node == NULL) {
            return "parent-denied";
        }
        const char *error = px_deleg04_manager_cancel(manager, node);
        return error == NULL ? "cancelled" : error;
    }
    if (strcmp(op, "reserve") == 0 || strcmp(op, "call") == 0) {
        const char *id = px_get_str(step, "id");
        PxDeleg04Node *node = strcmp(id, "root") == 0 ? root
            : find_handle(handles, *handle_count, id);
        if (node == NULL) {
            return "parent-denied";
        }
        const char *unit = px_get_str(step, "unit");
        const char *tool = px_get_str(step, "tool");
        const char *key = px_get_str(step, "reservation");
        const char *error = NULL;
        PxValue *arguments = px_obj(arena);
        PxDeleg04Call *call = px_deleg04_node_reserve(node, unit, tool,
            arguments, strcmp(op, "reserve") == 0 ? key : NULL, &error);
        if (call == NULL) {
            return error == NULL ? "reservation-denied" : error;
        }
        if (strcmp(op, "reserve") == 0) {
            store_call(reservations, reservation_count, key, call);
            return "reserved";
        }
        const char *dispatch_error = px_deleg04_call_dispatch(call);
        if (dispatch_error != NULL) {
            return dispatch_error;
        }
        return "dispatched";
    }
    if (strcmp(op, "dispatch") == 0) {
        const char *key = px_get_str(step, "reservation");
        PxDeleg04Call *call = find_call(reservations, *reservation_count, key);
        if (call == NULL) {
            return "reservation-denied";
        }
        const char *error = px_deleg04_call_dispatch(call);
        return error == NULL ? "dispatched" : error;
    }
    if (strcmp(op, "release") == 0) {
        const char *key = px_get_str(step, "reservation");
        PxDeleg04Call *call = find_call(reservations, *reservation_count, key);
        if (call == NULL) {
            return "reservation-denied";
        }
        const char *error = px_deleg04_call_release(call);
        return error == NULL ? "released" : error;
    }
    return "unknown";
}

static void test_traces(void) {
    char *fixture_text = repo_file("spec/proposals/0.4.0/delegation.json");
    PxArena top;
    px_arena_init(&top);
    PxValue *fixture = px_parse(&top, fixture_text);
    free(fixture_text);
    assert(fixture != NULL);
    PxValue *cases = px_obj_get(fixture, "cases");
    assert(cases != NULL && cases->type == PX_ARR && cases->as.array.len == 17);
    for (size_t index = 0; index < cases->as.array.len; index++) {
        PxValue *item = cases->as.array.items[index];
        const char *id = px_get_str(item, "id");
        PxArena arena;
        px_arena_init(&arena);
        char *root_text = px_stringify(&arena, px_obj_get(fixture, "root"));
        PxValue *merged = px_parse(&arena, root_text);
        PxValue *overrides = px_obj_get(item, "root");
        if (overrides != NULL && overrides->type == PX_OBJ) {
            for (size_t p = 0; p < overrides->as.object.len; p++) {
                px_obj_set(&arena, merged,
                    overrides->as.object.pairs[p].key,
                    overrides->as.object.pairs[p].value);
            }
        }
        char *merged_text = px_stringify(&arena, merged);
        PxDeleg04RootConfig config;
        const char *error = NULL;
        if (!px_deleg04_root_config_parse_json(&arena, merged_text, &config,
                &error)) {
            fprintf(stderr, "root parse failed: %s error=%s\n", merged_text,
                error == NULL ? "(null)" : error);
            assert(false);
        }
        int effects = 0;
        config.generate = trace_model;
        config.invoke = trace_invoke;
        config.tool_ctx = &effects;
        D4Gate gate;
        memset(&gate, 0, sizeof(gate));
        assert(px_sync04_mutex_init(&gate.mu));
        assert(px_sync04_cond_init(&gate.cv));
        PxDeleg04Manager *manager = NULL;
        assert(px_deleg04_manager_create(&manager, &config, 1, 32,
            gate_callback, &gate));
        PxDeleg04Node *root = px_deleg04_manager_root(manager);
        TraceHandle handles[32];
        size_t handle_count = 0;
        store_handle(handles, &handle_count, "root", root);
        TraceReservation reservations[32];
        size_t reservation_count = 0;
        PxValue *steps = px_obj_get(item, "steps");
        assert(steps != NULL && steps->type == PX_ARR);
        for (size_t s = 0; s < steps->as.array.len; s++) {
            PxValue *step = steps->as.array.items[s];
            const char *outcome = run_trace_step(manager, root, handles,
                &handle_count, reservations, &reservation_count, step, &arena);
            const char *expected = px_get_str(step, "expect");
            if (strcmp(outcome, expected) != 0) {
                fprintf(stderr, "%s step %zu: got %s want %s\n", id, s,
                    outcome, expected);
                assert(false);
            }
        }
        long long child_runs = 0, model_calls = 0, tool_calls = 0, node_effects = 0;
        assert(px_deleg04_node_usage(root, &child_runs, &model_calls,
            &tool_calls, &node_effects));
        PxValue *expect = px_obj_get(item, "expect");
        PxValue *consumed = px_obj_get(expect, "consumed");
        assert(child_runs == (long long)px_get_num(consumed, "childRuns", -1));
        assert(model_calls == (long long)px_get_num(consumed, "modelCalls", -1));
        assert(tool_calls == (long long)px_get_num(consumed, "toolCalls", -1));
        assert(effects == (int)px_get_num(expect, "effects", -1));
        assert(node_effects == (long long)px_get_num(expect, "effects", -1));
        gate_release(&gate);
        assert(px_deleg04_manager_close(manager, 2000));
        px_deleg04_manager_free(manager);
        px_sync04_cond_destroy(&gate.cv);
        px_sync04_mutex_destroy(&gate.mu);
        px_arena_free(&arena);
    }
    px_arena_free(&top);
    puts("c delegation04 17 traces passed");
}

static void test_strict_inputs(void) {
    PxDeleg04Limits limits;
    assert(px_deleg04_limits_parse_json(
        "{\"childRuns\":0,\"modelCalls\":1,\"toolCalls\":2,\"maxDepth\":3}",
        57, &limits));
    assert(limits.child_runs == 0 && limits.model_calls == 1
        && limits.tool_calls == 2 && limits.max_depth == 3);
    const char *bad_fields[] = {
        "{\"childRuns\":true,\"modelCalls\":1,\"toolCalls\":2,\"maxDepth\":3}",
        "{\"childRuns\":-1,\"modelCalls\":1,\"toolCalls\":2,\"maxDepth\":3}",
        "{\"childRuns\":0,\"modelCalls\":1.5,\"toolCalls\":2,\"maxDepth\":3}",
        "{\"childRuns\":0,\"modelCalls\":1.0,\"toolCalls\":2,\"maxDepth\":3}",
        "{\"childRuns\":0,\"modelCalls\":1e0,\"toolCalls\":2,\"maxDepth\":3}",
        "{\"childRuns\":0,\"modelCalls\":2147483648,\"toolCalls\":2,\"maxDepth\":3}",
        "{\"childRuns\":0,\"modelCalls\":\"1\",\"toolCalls\":2,\"maxDepth\":3}",
        "{\"childRuns\":0,\"modelCalls\":null,\"toolCalls\":2,\"maxDepth\":3}",
        "{\"childRuns\":0,\"modelCalls\":1,\"toolCalls\":2}",
        "{\"childRuns\":0,\"modelCalls\":1,\"toolCalls\":2,\"maxDepth\":3,\"x\":1}",
        "{\"childRuns\":0,\"childRuns\":0,\"modelCalls\":1,\"toolCalls\":2,\"maxDepth\":3}",
        "{\"childRuns\":0,\"modelCalls\":1,\"toolCalls\":2,\"maxDepth\":3} {}",
    };
    for (size_t i = 0; i < sizeof(bad_fields) / sizeof(bad_fields[0]); i++) {
        assert(!px_deleg04_limits_parse_json(bad_fields[i],
            strlen(bad_fields[i]), &limits));
    }

    PxArena arena;
    px_arena_init(&arena);
    const char *reset_fields[] = {
        "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent",
        "policy", "registry",
    };
    for (size_t i = 0; i < sizeof(reset_fields) / sizeof(reset_fields[0]); i++) {
        char payload[256];
        snprintf(payload, sizeof(payload),
            "{\"prompt\":\"x\",\"tools\":[],\"%s\":0}", reset_fields[i]);
        PxDeleg04RootConfig config;
        px_deleg04_root_config_init(&config);
        config.limits.child_runs = 1;
        config.limits.model_calls = 1;
        config.limits.tool_calls = 1;
        config.limits.max_depth = 1;
        PxDeleg04Manager *manager = NULL;
        assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
        const char *error = NULL;
        PxDeleg04Node *node = px_deleg04_manager_launch_json(manager,
            px_deleg04_manager_root(manager), payload, &error);
        assert(node == NULL && error != NULL
            && strcmp(error, "reset-denied") == 0);
        assert(px_deleg04_manager_close(manager, 1000));
        px_deleg04_manager_free(manager);
    }
    PxDeleg04Manager *manager = NULL;
    PxDeleg04RootConfig config;
    memset(&config, 0, sizeof(config));
    config.limits.child_runs = 1;
    config.limits.model_calls = 1;
    config.limits.tool_calls = 1;
    config.limits.max_depth = 1;
    assert(!px_deleg04_manager_create(&manager, &config, 0, 1, NULL, NULL));
    assert(!px_deleg04_manager_create(&manager, &config, 1025, 1, NULL, NULL));
    assert(!px_deleg04_manager_create(&manager, &config, 1, 65537, NULL, NULL));
    const char *bad_launch[] = {
        "{\"prompt\":\"x\",\"tools\":null}",
        "{\"prompt\":\"x\",\"tools\":[],\"extra\":1}",
        "[1,2]",
    };
    assert(px_deleg04_manager_create(&manager, &config, 1, 4, NULL, NULL));
    for (size_t i = 0; i < sizeof(bad_launch) / sizeof(bad_launch[0]); i++) {
        const char *error = NULL;
        assert(px_deleg04_manager_launch_json(manager,
            px_deleg04_manager_root(manager), bad_launch[i], &error) == NULL);
        assert(error != NULL && strcmp(error, "input-denied") == 0);
    }
    assert(px_deleg04_manager_close(manager, 1000));
    px_deleg04_manager_free(manager);
    px_arena_free(&arena);
    puts("c delegation04 strict inputs passed");
}

int main(void) {
    test_traces();
    test_strict_inputs();
    puts("c delegation04 core tests passed");
    return 0;
}
