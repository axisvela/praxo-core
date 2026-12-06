#include "praxo_execution.h"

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
