#include "delegation04_internal.h"

#include <stdlib.h>

static char *d4_strdup(const char *text) {
    const char *src = text == NULL ? "" : text;
    size_t len = strlen(src);
    char *copy = malloc(len + 1);
    if (copy != NULL) {
        memcpy(copy, src, len + 1);
    }
    return copy;
}

void px_d4_call_unlink_locked(PxDeleg04Manager *m, PxDeleg04Call *call) {
    if (m == NULL || call == NULL) {
        return;
    }
    if (call->pending_linked) {
        PxDeleg04Call **link = &m->pending_calls;
        while (*link != NULL) {
            if (*link == call) {
                *link = call->next_pending;
                break;
            }
            link = &(*link)->next_pending;
        }
        call->pending_linked = false;
    }
    if (call->all_linked) {
        PxDeleg04Call **link = &m->all_calls;
        while (*link != NULL) {
            if (*link == call) {
                *link = call->next_all;
                break;
            }
            link = &(*link)->next_all;
        }
        call->all_linked = false;
    }
}

void px_d4_release_canceled_locked(PxDeleg04Manager *m) {
    for (PxDeleg04Call *call = m->all_calls; call != NULL; call = call->next_all) {
        if (call->state == 0 && call->pending_linked && call->node != NULL
                && px_deleg04_node_is_cancelled(call->node)) {
            m->reserved[call->unit_idx] -= 1;
            call->state = 2;
            px_d4_call_unlink_locked(m, call);
        }
    }
}

static bool d4_key_used(const PxDeleg04Manager *m, const char *key) {
    for (size_t i = 0; i < m->used_keys_len; i++) {
        if (m->used_keys[i] != NULL && strcmp(m->used_keys[i], key) == 0) {
            return true;
        }
    }
    return false;
}

static bool d4_key_add(PxDeleg04Manager *m, const char *key) {
    if (m->used_keys_len == m->used_keys_cap) {
        size_t next = m->used_keys_cap == 0 ? 8 : m->used_keys_cap * 2;
        char **items = realloc(m->used_keys, next * sizeof(*items));
        if (items == NULL) {
            return false;
        }
        m->used_keys = items;
        m->used_keys_cap = next;
    }
    char *copy = d4_strdup(key);
    if (copy == NULL) {
        return false;
    }
    m->used_keys[m->used_keys_len++] = copy;
    return true;
}

const char *d4_authorize_or_cancelled(PxDeleg04Node *node, int unit_idx,
        const char *tool_name, PxValue *arguments) {
    if (node == NULL) {
        return "parent-denied";
    }
    return px_deleg04_node_authorize(node, px_d4_unit_name(unit_idx),
        tool_name, arguments);
}

PxDeleg04Call *px_deleg04_node_reserve(PxDeleg04Node *node, const char *unit,
        const char *tool_name, PxValue *arguments, const char *reservation_key,
        const char **out_error) {
    if (out_error != NULL) {
        *out_error = NULL;
    }
    if (node == NULL || node->manager == NULL) {
        if (out_error != NULL) {
            *out_error = "parent-denied";
        }
        return NULL;
    }
    int unit_idx = px_d4_unit_index(unit);
    if (unit_idx != 1 && unit_idx != 2) {
        if (out_error != NULL) {
            *out_error = unit_idx < 0 ? "unit-denied" : "input-denied";
        }
        return NULL;
    }
    const char *denied = d4_authorize_or_cancelled(node, unit_idx,
        tool_name, arguments);
    if (denied != NULL) {
        if (out_error != NULL) {
            *out_error = denied;
        }
        return NULL;
    }
    PxDeleg04Manager *m = node->manager;
    px_sync04_lock(&m->mu);
    if (reservation_key != NULL && reservation_key[0] != '\0'
            && d4_key_used(m, reservation_key)) {
        px_sync04_unlock(&m->mu);
        if (out_error != NULL) {
            *out_error = "reservation-denied";
        }
        return NULL;
    }
    if (m->used[unit_idx] + m->reserved[unit_idx] >= m->limits_arr[unit_idx]) {
        px_sync04_unlock(&m->mu);
        if (out_error != NULL) {
            *out_error = "budget-denied";
        }
        return NULL;
    }
    PxDeleg04Call *call = calloc(1, sizeof(*call));
    if (call == NULL) {
        px_sync04_unlock(&m->mu);
        if (out_error != NULL) {
            *out_error = "budget-denied";
        }
        return NULL;
    }
    px_arena_init(&call->arena);
    call->node = node;
    call->unit_idx = unit_idx;
    call->state = 0;
    call->pending_linked = true;
    call->all_linked = true;
    call->tool_name = tool_name == NULL ? NULL
        : px_arena_strdup(&call->arena, tool_name);
    call->args = arguments == NULL ? NULL
        : px_d4_clone_value(&call->arena, arguments);
    call->next_pending = m->pending_calls;
    m->pending_calls = call;
    call->next_all = m->all_calls;
    m->all_calls = call;
    m->reserved[unit_idx] += 1;
    if (reservation_key != NULL && reservation_key[0] != '\0') {
        if (!d4_key_add(m, reservation_key)) {
            m->reserved[unit_idx] -= 1;
            px_d4_call_unlink_locked(m, call);
            px_sync04_unlock(&m->mu);
            px_arena_free(&call->arena);
            free(call);
            if (out_error != NULL) {
                *out_error = "reservation-denied";
            }
            return NULL;
        }
    }
    px_sync04_unlock(&m->mu);
    return call;
}

const char *px_deleg04_call_dispatch(PxDeleg04Call *call) {
    if (call == NULL || call->node == NULL || call->node->manager == NULL) {
        return "reservation-denied";
    }
    PxDeleg04Manager *m = call->node->manager;
    px_sync04_lock(&m->mu);
    if (call->state != 0) {
        px_sync04_unlock(&m->mu);
        return "reservation-denied";
    }
    if (px_deleg04_node_is_cancelled(call->node)) {
        m->reserved[call->unit_idx] -= 1;
        call->state = 2;
        px_d4_call_unlink_locked(m, call);
        px_sync04_unlock(&m->mu);
        return "cancelled";
    }
    px_sync04_unlock(&m->mu);
    const char *denied = d4_authorize_or_cancelled(call->node,
        call->unit_idx, call->tool_name, call->args);
    px_sync04_lock(&m->mu);
    if (call->state != 0) {
        px_sync04_unlock(&m->mu);
        return "reservation-denied";
    }
    if (px_deleg04_node_is_cancelled(call->node)) {
        m->reserved[call->unit_idx] -= 1;
        call->state = 2;
        px_d4_call_unlink_locked(m, call);
        px_sync04_unlock(&m->mu);
        return "cancelled";
    }
    if (denied != NULL) {
        m->reserved[call->unit_idx] -= 1;
        call->state = 2;
        px_d4_call_unlink_locked(m, call);
        px_sync04_unlock(&m->mu);
        return denied;
    }
    m->reserved[call->unit_idx] -= 1;
    m->used[call->unit_idx] += 1;
    call->state = 1;
    px_d4_call_unlink_locked(m, call);
    if (call->unit_idx == 2) {
        m->effects += 1;
    }
    PxValue *(*invoke)(PxArena *, const char *, PxValue *, void *) = m->invoke;
    void *tool_ctx = m->tool_ctx;
    px_sync04_unlock(&m->mu);
    if (call->unit_idx == 2 && invoke != NULL && call->tool_name != NULL) {
        PxArena arena;
        px_arena_init(&arena);
        PxValue *arguments = call->args == NULL ? px_obj(&arena)
            : px_d4_clone_value(&arena, call->args);
        invoke(&arena, call->tool_name, arguments, tool_ctx);
        px_arena_free(&arena);
    }
    return NULL;
}

const char *px_deleg04_call_release(PxDeleg04Call *call) {
    if (call == NULL || call->node == NULL || call->node->manager == NULL) {
        return "reservation-denied";
    }
    PxDeleg04Manager *m = call->node->manager;
    px_sync04_lock(&m->mu);
    if (call->state != 0) {
        px_sync04_unlock(&m->mu);
        return "reservation-denied";
    }
    m->reserved[call->unit_idx] -= 1;
    call->state = 2;
    px_d4_call_unlink_locked(m, call);
    px_sync04_unlock(&m->mu);
    return NULL;
}

void px_deleg04_call_free(PxDeleg04Call *call) {
    if (call == NULL) {
        return;
    }
    if (call->node != NULL && call->node->manager != NULL) {
        PxDeleg04Manager *m = call->node->manager;
        px_sync04_lock(&m->mu);
        if (call->state == 0 && call->pending_linked) {
            m->reserved[call->unit_idx] -= 1;
            call->state = 2;
        }
        px_d4_call_unlink_locked(m, call);
        px_sync04_unlock(&m->mu);
    }
    px_arena_free(&call->arena);
    free(call);
}

const char *px_d4_consume_model(PxDeleg04Node *node) {
    if (node == NULL || node->manager == NULL) {
        return "parent-denied";
    }
    PxDeleg04Manager *m = node->manager;
    px_sync04_lock(&m->mu);
    if (px_deleg04_node_is_cancelled(node)) {
        px_sync04_unlock(&m->mu);
        return "cancelled";
    }
    if (m->used[1] + m->reserved[1] >= m->limits_arr[1]) {
        px_sync04_unlock(&m->mu);
        return "budget-denied";
    }
    m->used[1] += 1;
    px_sync04_unlock(&m->mu);
    return NULL;
}

const char *px_d4_consume_tool(PxDeleg04Node *node, const char *name,
        PxValue *arguments) {
    const char *denied = d4_authorize_or_cancelled(node, 2, name, arguments);
    if (denied != NULL) {
        return denied;
    }
    PxDeleg04Manager *m = node->manager;
    px_sync04_lock(&m->mu);
    if (px_deleg04_node_is_cancelled(node)) {
        px_sync04_unlock(&m->mu);
        return "cancelled";
    }
    if (m->used[2] + m->reserved[2] >= m->limits_arr[2]) {
        px_sync04_unlock(&m->mu);
        return "budget-denied";
    }
    m->used[2] += 1;
    m->effects += 1;
    px_sync04_unlock(&m->mu);
    return NULL;
}
