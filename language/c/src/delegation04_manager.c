#include "delegation04_internal.h"

#include <stdio.h>
#include <stdlib.h>

static bool d4_owns_node(const PxDeleg04Manager *m, const PxDeleg04Node *node) {
    for (const PxDeleg04Node *item = m->nodes; item != NULL; item = item->next) {
        if (item == node) {
            return true;
        }
    }
    return false;
}

static void d4_task_finish(PxDeleg04Manager *m, PxDeleg04Task *task,
        const char *status, const char *output, const char *error) {
    if (task == NULL || task->done) {
        return;
    }
    task->done = true;
    task->status_state = 3;
    task->info.status = status;
    task->info.output = px_arena_strdup(&task->arena,
        output == NULL ? "" : output);
    task->info.error = px_arena_strdup(&task->arena,
        error == NULL ? "" : error);
    (void)m;
}

void px_d4_sweep_cancelled_tasks_locked(PxDeleg04Manager *m) {
    if (m == NULL) {
        return;
    }
    bool changed = false;
    for (PxDeleg04Task *task = m->tasks; task != NULL; task = task->next) {
        if (!task->done && task->status_state == 0 && task->node != NULL
                && px_deleg04_node_is_cancelled(task->node)) {
            d4_task_finish(m, task, "canceled", "", "");
            changed = true;
        }
    }
    int kept = 0;
    for (int i = 0; i < m->queue_count; i++) {
        int idx = (m->queue_head + i) % m->capacity;
        PxDeleg04Task *task = m->queue[idx];
        if (task == NULL) {
            changed = true;
            continue;
        }
        if (task->done || task->status_state != 0
                || px_deleg04_node_is_cancelled(task->node)) {
            if (!task->done && task->status_state == 0
                    && task->node != NULL
                    && px_deleg04_node_is_cancelled(task->node)) {
                d4_task_finish(m, task, "canceled", "", "");
            }
            changed = true;
            continue;
        }
        m->queue[kept] = task;
        kept++;
    }
    if (changed || kept != m->queue_count) {
        m->queue_head = 0;
        m->queue_tail = kept % m->capacity;
        m->queue_count = kept;
        px_sync04_broadcast(&m->cv);
    }
}

static bool d4_scope_valid(const PxDeleg04Node *parent,
        const char *const *tools, size_t count) {
    if (count > 0 && tools == NULL) {
        return false;
    }
    for (size_t i = 0; i < count; i++) {
        const char *name = tools[i];
        if (name == NULL || !px_d4_str_in(parent->delegable,
                parent->delegable_count, name)
                || !px_d4_str_in(parent->ceiling, parent->ceiling_count, name)
                || !px_d4_str_in(parent->tools, parent->tool_count, name)) {
            return false;
        }
    }
    return true;
}

static PX_SYNC04_THREAD_RET d4_worker(void *raw) {
    PxDeleg04Manager *m = raw;
    for (;;) {
        px_sync04_lock(&m->mu);
        while (m->queue_count == 0 && !m->closed) {
            px_sync04_wait(&m->cv, &m->mu);
        }
        if (m->closed && m->queue_count == 0) {
            px_sync04_unlock(&m->mu);
            break;
        }
        PxDeleg04Task *task = m->queue[m->queue_head];
        m->queue_head = (m->queue_head + 1) % m->capacity;
        m->queue_count -= 1;
        px_sync04_unlock(&m->mu);
        if (m->before_claim != NULL) {
            m->before_claim(m->claim_ctx);
        }
        px_sync04_lock(&m->mu);
        if (task->done || m->closed
                || px_deleg04_node_is_cancelled(task->node)) {
            d4_task_finish(m, task, "canceled", "", "");
            px_sync04_broadcast(&m->cv);
            px_sync04_unlock(&m->mu);
            continue;
        }
        task->status_state = 1;
        task->info.status = "running";
        px_sync04_unlock(&m->mu);

        PxArena arena;
        px_arena_init(&arena);
        PxAgentResult result;
        memset(&result, 0, sizeof(result));
        const char *error = px_deleg04_node_run(task->node, &arena,
            task->prompt, &result);

        px_sync04_lock(&m->mu);
        if (!task->done) {
            bool canceled = m->closed
                || px_deleg04_node_is_cancelled(task->node)
                || (error != NULL && (strcmp(error, "AGENT_CANCELLED") == 0
                    || strcmp(error, "cancelled") == 0));
            if (canceled) {
                d4_task_finish(m, task, "canceled", "", "");
            } else if (error == NULL) {
                d4_task_finish(m, task, "completed",
                    result.output == NULL ? "" : result.output, "");
            } else {
                d4_task_finish(m, task, "failed", "", error);
            }
        }
        px_sync04_broadcast(&m->cv);
        px_sync04_unlock(&m->mu);
        px_arena_free(&arena);
    }
    px_sync04_lock(&m->mu);
    m->workers_exited += 1;
    px_sync04_broadcast(&m->cv);
    px_sync04_unlock(&m->mu);
    PX_SYNC04_THREAD_EXIT();
}

bool px_deleg04_manager_create(PxDeleg04Manager **out,
        const PxDeleg04RootConfig *config, int workers, int capacity,
        void (*before_claim)(void *ctx), void *claim_ctx) {
    if (out == NULL) {
        return false;
    }
    *out = NULL;
    if (config == NULL || workers < 1 || workers > 1024
            || capacity < 1 || capacity > 65536) {
        return false;
    }
    const PxDeleg04Limits *limits = &config->limits;
    if (limits->child_runs < 0 || limits->model_calls < 0
            || limits->tool_calls < 0 || limits->max_depth < 0
            || limits->child_runs > PRAXO_DELEG04_MAX_INTEGER
            || limits->model_calls > PRAXO_DELEG04_MAX_INTEGER
            || limits->tool_calls > PRAXO_DELEG04_MAX_INTEGER
            || limits->max_depth > PRAXO_DELEG04_MAX_INTEGER) {
        return false;
    }
    for (size_t i = 0; i < config->delegable_count; i++) {
        const char *name = config->delegable != NULL ? config->delegable[i] : NULL;
        if (name == NULL || !px_d4_str_in(config->tools, config->tool_count, name)) {
            return false;
        }
    }
    PxDeleg04Manager *m = calloc(1, sizeof(*m));
    if (m == NULL) {
        return false;
    }
    memset(m, 0, sizeof(*m));
    if (!px_sync04_mutex_init(&m->mu)) {
        free(m);
        return false;
    }
    if (!px_sync04_cond_init(&m->cv)) {
        px_sync04_mutex_destroy(&m->mu);
        free(m);
        return false;
    }
    m->limits = *limits;
    m->limits_arr[0] = limits->child_runs;
    m->limits_arr[1] = limits->model_calls;
    m->limits_arr[2] = limits->tool_calls;
    m->capacity = capacity;
    m->generate = config->generate;
    m->model_ctx = config->model_ctx;
    m->invoke = config->invoke;
    m->tool_ctx = config->tool_ctx;
    m->root_policy = config->policy;
    m->root_policy_ctx = config->policy_ctx;
    m->before_claim = before_claim;
    m->claim_ctx = claim_ctx;
    m->queue = calloc((size_t)capacity, sizeof(*m->queue));
    m->threads = calloc((size_t)workers, sizeof(*m->threads));
    if (m->queue == NULL || m->threads == NULL) {
        px_sync04_cond_destroy(&m->cv);
        px_sync04_mutex_destroy(&m->mu);
        free(m->queue);
        free(m->threads);
        free(m);
        return false;
    }
    m->root = px_d4_node_create(m, NULL, "root", config,
        config->tools, config->tool_count,
        config->delegable, config->delegable_count,
        config->ceiling, config->ceiling_count,
        config->denied_tools, config->denied_tool_count,
        config->policy, config->policy_ctx);
    if (m->root == NULL) {
        px_sync04_cond_destroy(&m->cv);
        px_sync04_mutex_destroy(&m->mu);
        free(m->queue);
        free(m->threads);
        free(m);
        return false;
    }
    m->workers_requested = workers;
    for (int i = 0; i < workers; i++) {
        if (!px_sync04_thread_start(&m->threads[i], d4_worker, m)) {
            m->closed = true;
            px_sync04_broadcast(&m->cv);
            px_sync04_lock(&m->mu);
            m->closed = true;
            px_sync04_broadcast(&m->cv);
            px_sync04_unlock(&m->mu);
            for (int j = 0; j < i; j++) {
                px_sync04_thread_join(&m->threads[j]);
            }
            for (PxDeleg04Node *node = m->nodes; node != NULL;) {
                PxDeleg04Node *next = node->next;
                px_arena_free(&node->arena);
                free(node);
                node = next;
            }
            px_sync04_cond_destroy(&m->cv);
            px_sync04_mutex_destroy(&m->mu);
            free(m->queue);
            free(m->threads);
            free(m);
            return false;
        }
        m->workers_started += 1;
    }
    *out = m;
    return true;
}

PxDeleg04Node *px_deleg04_manager_root(PxDeleg04Manager *manager) {
    return manager == NULL ? NULL : manager->root;
}

PxDeleg04Node *px_deleg04_manager_launch(PxDeleg04Manager *manager,
        PxDeleg04Node *parent, const char *id, const char *prompt,
        const char *const *tools, size_t tool_count,
        const char *const *denied_tools, size_t denied_tool_count,
        PxDeleg04PolicyFn additional_policy, void *additional_policy_ctx,
        const char **out_error) {
    if (out_error != NULL) {
        *out_error = NULL;
    }
    if (manager == NULL) {
        if (out_error != NULL) {
            *out_error = "parent-denied";
        }
        return NULL;
    }
    px_sync04_lock(&manager->mu);
    if (!d4_owns_node(manager, parent)) {
        px_sync04_unlock(&manager->mu);
        if (out_error != NULL) {
            *out_error = "parent-denied";
        }
        return NULL;
    }
    if (manager->closed) {
        px_sync04_unlock(&manager->mu);
        if (out_error != NULL) {
            *out_error = "cancelled";
        }
        return NULL;
    }
    if (manager->queue_count >= manager->capacity) {
        px_sync04_unlock(&manager->mu);
        if (out_error != NULL) {
            *out_error = "queue-full";
        }
        return NULL;
    }
    if (px_deleg04_node_is_cancelled(parent)) {
        px_sync04_unlock(&manager->mu);
        if (out_error != NULL) {
            *out_error = "cancelled";
        }
        return NULL;
    }
    if (parent->depth + 1 > manager->limits.max_depth) {
        px_sync04_unlock(&manager->mu);
        if (out_error != NULL) {
            *out_error = "depth-denied";
        }
        return NULL;
    }
    if (!d4_scope_valid(parent, tools, tool_count)) {
        px_sync04_unlock(&manager->mu);
        if (out_error != NULL) {
            *out_error = "scope-denied";
        }
        return NULL;
    }
    if (manager->used[0] + manager->reserved[0] >= manager->limits_arr[0]) {
        px_sync04_unlock(&manager->mu);
        if (out_error != NULL) {
            *out_error = "budget-denied";
        }
        return NULL;
    }
    char generated[64];
    if (id == NULL || id[0] == '\0') {
        manager->sequence += 1;
        snprintf(generated, sizeof(generated), "child-%lu",
            manager->sequence);
        id = generated;
    }
    const char *const *delegable = tools;
    size_t delegable_count = tool_count;
    PxDeleg04RootConfig dummy;
    memset(&dummy, 0, sizeof(dummy));
    PxDeleg04Node *node = px_d4_node_create(manager, parent, id, &dummy,
        tools, tool_count, delegable, delegable_count,
        parent->ceiling, parent->ceiling_count,
        denied_tools, denied_tool_count,
        additional_policy, additional_policy_ctx);
    if (node == NULL) {
        px_sync04_unlock(&manager->mu);
        if (out_error != NULL) {
            *out_error = "budget-denied";
        }
        return NULL;
    }
    node->denied = node->denied;
    manager->used[0] += 1;
    PxDeleg04Task *task = calloc(1, sizeof(*task));
    if (task == NULL) {
        px_sync04_unlock(&manager->mu);
        if (out_error != NULL) {
            *out_error = "budget-denied";
        }
        return NULL;
    }
    px_arena_init(&task->arena);
    task->node = node;
    task->done = false;
    task->status_state = 0;
    task->prompt = px_arena_strdup(&task->arena, prompt == NULL ? "" : prompt);
    task->info.id = px_arena_strdup(&task->arena, node->node_id);
    task->info.status = "queued";
    task->info.output = "";
    task->info.error = "";
    task->next = manager->tasks;
    manager->tasks = task;
    manager->queue[manager->queue_tail] = task;
    manager->queue_tail = (manager->queue_tail + 1) % manager->capacity;
    manager->queue_count += 1;
    px_sync04_broadcast(&manager->cv);
    px_sync04_unlock(&manager->mu);
    return node;
}

PxDeleg04Node *px_deleg04_manager_launch_json(PxDeleg04Manager *manager,
        PxDeleg04Node *parent, const char *json_text, const char **out_error) {
    if (out_error != NULL) {
        *out_error = NULL;
    }
    PxArena arena;
    px_arena_init(&arena);
    const char *prompt = NULL;
    const char **tools = NULL;
    size_t tool_count = 0;
    const char *error = NULL;
    bool ok = px_d4_parse_launch(&arena, json_text == NULL ? "" : json_text,
        &prompt, &tools, &tool_count, &error);
    PxDeleg04Node *node = NULL;
    if (ok) {
        node = px_deleg04_manager_launch(manager, parent, NULL, prompt,
            tools, tool_count, NULL, 0, NULL, NULL, out_error);
    } else if (out_error != NULL) {
        *out_error = error == NULL ? "input-denied" : error;
    }
    px_arena_free(&arena);
    return node;
}

const char *px_deleg04_manager_cancel(PxDeleg04Manager *manager,
        PxDeleg04Node *node) {
    if (manager == NULL || node == NULL) {
        return "parent-denied";
    }
    px_sync04_lock(&manager->mu);
    if (!d4_owns_node(manager, node)) {
        px_sync04_unlock(&manager->mu);
        return "parent-denied";
    }
    px_d4_cancel_subtree_locked(manager, node);
    px_d4_release_canceled_locked(manager);
    px_d4_sweep_cancelled_tasks_locked(manager);
    px_sync04_unlock(&manager->mu);
    return NULL;
}

const char *px_deleg04_manager_wait(PxDeleg04Manager *manager,
        PxDeleg04Node *node, int timeout_ms, PxDeleg04TaskInfo *out) {
    if (manager == NULL || node == NULL) {
        return "parent-denied";
    }
    px_sync04_lock(&manager->mu);
    if (node == manager->root || !d4_owns_node(manager, node)) {
        px_sync04_unlock(&manager->mu);
        return "parent-denied";
    }
    PxDeleg04Task *task = NULL;
    for (PxDeleg04Task *item = manager->tasks; item != NULL; item = item->next) {
        if (item->node == node) {
            task = item;
            break;
        }
    }
    if (task == NULL) {
        px_sync04_unlock(&manager->mu);
        return "parent-denied";
    }
    long long deadline = timeout_ms > 0 ? px_sync04_now_ms() + timeout_ms : 0;
    while (!task->done) {
        if (deadline > 0) {
            long long remaining = deadline - px_sync04_now_ms();
            if (remaining <= 0) {
                px_sync04_unlock(&manager->mu);
                return "timeout";
            }
            px_sync04_wait_ms(&manager->cv, &manager->mu, remaining);
        } else {
            px_sync04_wait(&manager->cv, &manager->mu);
        }
    }
    if (out != NULL) {
        *out = task->info;
    }
    px_sync04_unlock(&manager->mu);
    return NULL;
}

bool px_deleg04_manager_close(PxDeleg04Manager *manager, int timeout_ms) {
    if (manager == NULL) {
        return false;
    }
    px_sync04_lock(&manager->mu);
    if (!manager->closed) {
        manager->closed = true;
        px_d4_cancel_subtree_locked(manager, manager->root);
        px_d4_release_canceled_locked(manager);
        px_d4_sweep_cancelled_tasks_locked(manager);
        px_sync04_broadcast(&manager->cv);
    }
    if (manager->threads_joined) {
        px_sync04_unlock(&manager->mu);
        return true;
    }
    long long deadline = timeout_ms > 0
        ? px_sync04_now_ms() + timeout_ms : 0;
    while (manager->workers_exited < manager->workers_started) {
        if (deadline > 0) {
            long long remaining = deadline - px_sync04_now_ms();
            if (remaining <= 0) {
                px_sync04_unlock(&manager->mu);
                return false;
            }
            px_sync04_wait_ms(&manager->cv, &manager->mu, remaining);
        } else {
            px_sync04_wait(&manager->cv, &manager->mu);
        }
    }
    px_sync04_unlock(&manager->mu);
    if (!manager->threads_joined) {
        for (int i = 0; i < manager->workers_started; i++) {
            px_sync04_thread_join(&manager->threads[i]);
        }
        manager->threads_joined = true;
    }
    return true;
}

void px_deleg04_manager_free(PxDeleg04Manager *manager) {
    if (manager == NULL) {
        return;
    }
    if (manager->workers_started > 0 && !manager->threads_joined) {
        px_deleg04_manager_close(manager, 0);
    }
    free(manager->threads);
    free(manager->queue);
    for (size_t i = 0; i < manager->used_keys_len; i++) {
        free(manager->used_keys[i]);
    }
    free(manager->used_keys);
    for (PxDeleg04Task *task = manager->tasks; task != NULL;) {
        PxDeleg04Task *next = task->next;
        px_arena_free(&task->arena);
        free(task);
        task = next;
    }
    for (PxDeleg04Node *node = manager->nodes; node != NULL;) {
        PxDeleg04Node *next = node->next;
        px_arena_free(&node->arena);
        free(node);
        node = next;
    }
    for (PxDeleg04Call *call = manager->all_calls; call != NULL;) {
        PxDeleg04Call *next = call->next_all;
        px_arena_free(&call->arena);
        free(call);
        call = next;
    }
    px_sync04_cond_destroy(&manager->cv);
    px_sync04_mutex_destroy(&manager->mu);
    free(manager);
}
