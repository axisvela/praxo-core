#include "praxo_candidate.h"

#include <stdlib.h>
#include <string.h>

static bool same(const char *left, const char *right) {
    return left != NULL && right != NULL && strcmp(left, right) == 0;
}

static bool valid_state(const char *state) {
    return same(state, "succeeded") || same(state, "failed")
        || same(state, "cancelled");
}

static bool valid_certainty(const char *certainty) {
    return same(certainty, "committed") || same(certainty, "no-effect")
        || same(certainty, "unknown");
}

void px_execution_outcome_init(PxExecutionOutcome *outcome) {
    if (outcome == NULL) {
        return;
    }
    outcome->state = "failed";
    outcome->reason = NULL;
    outcome->effect_certainty = "unknown";
    outcome->retry_authorized = false;
}

bool px_execution_outcome(PxExecutionOutcome *outcome, const char *state,
        const char *reason, const char *effect_certainty, bool effect_verified,
        bool retry_safe) {
    if (outcome == NULL || !valid_state(state)
            || (effect_certainty != NULL && !valid_certainty(effect_certainty))) {
        return false;
    }
    const char *certainty = effect_certainty == NULL ? "unknown"
        : effect_certainty;
    outcome->state = state;
    outcome->reason = reason;
    outcome->effect_certainty = certainty;
    outcome->retry_authorized = effect_verified && retry_safe
        && !same(certainty, "unknown");
    return true;
}

bool px_metric_label_allowed(const char *label) {
    return same(label, "code") || same(label, "category")
        || same(label, "operation");
}

PxValue *px_metric_labels(PxArena *arena, const char *code,
        const char *category, const char *operation, const PxValue *extra,
        bool *ok) {
    if (ok != NULL) {
        *ok = false;
    }
    if (arena == NULL) {
        return NULL;
    }
    if (extra != NULL) {
        if (extra->type != PX_OBJ) {
            return NULL;
        }
        for (size_t index = 0; index < extra->as.object.len; index++) {
            if (!px_metric_label_allowed(extra->as.object.pairs[index].key)) {
                return NULL;
            }
        }
    }
    PxValue *labels = px_obj(arena);
    px_obj_set(arena, labels, "code", px_str(arena, code == NULL ? "" : code));
    px_obj_set(arena, labels, "category",
        px_str(arena, category == NULL ? "" : category));
    px_obj_set(arena, labels, "operation",
        px_str(arena, operation == NULL ? "" : operation));
    if (extra != NULL) {
        for (size_t index = 0; index < extra->as.object.len; index++) {
            px_obj_set(arena, labels, extra->as.object.pairs[index].key,
                extra->as.object.pairs[index].value);
        }
    }
    if (ok != NULL) {
        *ok = true;
    }
    return labels;
}

static PxValue *clone_tool_value(PxArena *arena, const PxValue *value) {
    if (value == NULL) {
        return NULL;
    }
    switch (value->type) {
        case PX_NULL:
            return px_null(arena);
        case PX_BOOL:
            return px_bool(arena, value->as.boolean);
        case PX_NUM:
            return px_num(arena, value->as.number);
        case PX_STR:
            return px_str(arena, value->as.string);
        case PX_ARR: {
            PxValue *out = px_arr(arena);
            if (out == NULL) {
                return NULL;
            }
            for (size_t index = 0; index < value->as.array.len; index++) {
                PxValue *item = clone_tool_value(arena,
                    value->as.array.items[index]);
                if (item == NULL) {
                    return NULL;
                }
                px_arr_push(arena, out, item);
            }
            return out->as.array.len == value->as.array.len ? out : NULL;
        }
        case PX_OBJ: {
            PxValue *out = px_obj(arena);
            if (out == NULL) {
                return NULL;
            }
            for (size_t index = 0; index < value->as.object.len; index++) {
                PxPair *pair = &value->as.object.pairs[index];
                PxValue *item = clone_tool_value(arena, pair->value);
                if (item == NULL) {
                    return NULL;
                }
                px_obj_set(arena, out, pair->key, item);
            }
            return out->as.object.len == value->as.object.len ? out : NULL;
        }
    }
    return NULL;
}

static int compare_tool_names(const void *left, const void *right) {
    const PxValue *a = *(const PxValue *const *)left;
    const PxValue *b = *(const PxValue *const *)right;
    const char *name_a = px_get_str(a, "name");
    const char *name_b = px_get_str(b, "name");
    return strcmp(name_a == NULL ? "" : name_a,
        name_b == NULL ? "" : name_b);
}

bool px_candidate_snapshot_tools(PxArena *arena, PxValue *tools,
        PxValue **out) {
    if (out == NULL) {
        return false;
    }
    *out = NULL;
    if (tools == NULL || tools->type != PX_ARR) {
        return true;
    }
    size_t count = tools->as.array.len;
    PxValue **items = px_arena_alloc(arena,
        sizeof(*items) * (count == 0 ? 1 : count));
    if (items == NULL) {
        return false;
    }
    size_t len = 0;
    for (size_t index = 0; index < count; index++) {
        PxValue *tool = tools->as.array.items[index];
        if (tool == NULL || tool->type != PX_OBJ) {
            continue;
        }
        const char *name = px_get_str(tool, "name");
        if (name == NULL) {
            continue;
        }
        PxValue *copy = clone_tool_value(arena, tool);
        if (copy == NULL) {
            return false;
        }
        size_t existing = len;
        for (size_t prior = 0; prior < len; prior++) {
            const char *other = px_get_str(items[prior], "name");
            if (other != NULL && strcmp(other, name) == 0) {
                existing = prior;
                break;
            }
        }
        if (existing < len) {
            items[existing] = copy;
        } else {
            items[len++] = copy;
        }
    }
    if (len > 1) {
        qsort(items, len, sizeof(*items), compare_tool_names);
    }
    PxValue *result = px_arr(arena);
    if (result == NULL) {
        return false;
    }
    result->as.array.items = items;
    result->as.array.len = len;
    *out = result;
    return true;
}
