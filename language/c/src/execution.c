#include "praxo_candidate.h"
#include "portable_clock.h"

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

#if defined(_MSC_VER)
#define PX_THREAD_LOCAL __declspec(thread)
#else
#define PX_THREAD_LOCAL _Thread_local
#endif

typedef struct {
    bool active;
    bool owned;
    long long deadline_ns;
} DeadlineContext;

static PX_THREAD_LOCAL DeadlineContext deadline_context = {false, false, 0};

bool px_execution_deadline_enter(PxExecutionDeadlineScope *scope,
        long long timeout_ms) {
    if (scope == NULL || timeout_ms <= 0) {
        return false;
    }
    scope->active = deadline_context.active;
    scope->owned = deadline_context.owned;
    scope->deadline_ns = deadline_context.deadline_ns;
    long long next = px_now_ns() + timeout_ms * 1000000LL;
    if (deadline_context.active && deadline_context.deadline_ns < next) {
        next = deadline_context.deadline_ns;
    }
    deadline_context.active = true;
    deadline_context.owned = true;
    deadline_context.deadline_ns = next;
    return true;
}

void px_execution_deadline_leave(const PxExecutionDeadlineScope *scope) {
    if (scope == NULL) {
        return;
    }
    deadline_context.active = scope->active;
    deadline_context.owned = scope->owned;
    deadline_context.deadline_ns = scope->deadline_ns;
}

bool px_execution_deadline_active(void) {
    return deadline_context.active;
}

bool px_execution_deadline_expired(void) {
    return deadline_context.active
        && px_now_ns() >= deadline_context.deadline_ns;
}

bool px_execution_deadline_owned(void) {
    return deadline_context.active && deadline_context.owned;
}

bool px_execution_deadline_current_ms(long long *deadline_ms) {
    if (!deadline_context.active || deadline_ms == NULL) {
        return false;
    }
    *deadline_ms = deadline_context.deadline_ns / 1000000LL;
    return true;
}

bool px_execution_deadline_remaining_ms(long long *remaining_ms) {
    if (!deadline_context.active || remaining_ms == NULL) {
        return false;
    }
    long long diff = deadline_context.deadline_ns - px_now_ns();
    if (diff < 0) {
        diff = 0;
    }
    *remaining_ms = (diff + 999999LL) / 1000000LL;
    return true;
}

const char *px_outcome_record_validate(const PxOutcomeRecord *record) {
    if (record == NULL || record->run_id == NULL
            || record->run_id[0] == '\0') {
        return "AGENT_INVALID_OPTIONS";
    }
    if (!same(record->state, "succeeded") && !same(record->state, "failed")
            && !same(record->state, "cancelled")) {
        return "AGENT_INVALID_OPTIONS";
    }
    if (record->reason == NULL || record->reason[0] == '\0') {
        return "AGENT_INVALID_OPTIONS";
    }
    if (!same(record->effect_certainty, "committed")
            && !same(record->effect_certainty, "no-effect")
            && !same(record->effect_certainty, "unknown")) {
        return "AGENT_INVALID_OPTIONS";
    }
    if (record->retry_authorized
            && same(record->effect_certainty, "unknown")) {
        return "AGENT_INVALID_OPTIONS";
    }
    return NULL;
}

void px_execution_attach_secondary(PxArena *arena, PxAgentResult *result,
        const char *error) {
    if (arena == NULL || result == NULL || error == NULL) {
        return;
    }
    for (size_t index = 0; index < result->secondary_error_count; index++) {
        if (same(result->secondary_errors[index], error)) {
            return;
        }
    }
    size_t count = result->secondary_error_count;
    const char **items = px_arena_alloc(arena, sizeof(char *) * (count + 1));
    if (items == NULL) {
        return;
    }
    for (size_t index = 0; index < count; index++) {
        items[index] = result->secondary_errors[index];
    }
    items[count] = px_arena_strdup(arena, error);
    if (items[count] == NULL) {
        return;
    }
    result->secondary_errors = items;
    result->secondary_error_count = count + 1;
}

static char *copy_owned_string(const char *value) {
    const char *text = value == NULL ? "" : value;
    size_t length = strlen(text) + 1;
    char *copy = malloc(length);
    if (copy != NULL) {
        memcpy(copy, text, length);
    }
    return copy;
}

static void clear_owned_record(PxOutcomeRecord *record) {
    if (record == NULL) {
        return;
    }
    free((void *)record->run_id);
    free((void *)record->session_id);
    free((void *)record->state);
    free((void *)record->reason);
    free((void *)record->effect_certainty);
    record->run_id = NULL;
    record->session_id = NULL;
    record->state = NULL;
    record->reason = NULL;
    record->effect_certainty = NULL;
}

static bool copy_owned_record(const PxOutcomeRecord *source,
        PxOutcomeRecord *target) {
    target->run_id = copy_owned_string(source->run_id);
    target->session_id = copy_owned_string(source->session_id);
    target->state = copy_owned_string(source->state);
    target->reason = copy_owned_string(source->reason);
    target->effect_certainty = copy_owned_string(source->effect_certainty);
    target->retry_authorized = source->retry_authorized;
    if (target->run_id == NULL || target->session_id == NULL
            || target->state == NULL || target->reason == NULL
            || target->effect_certainty == NULL) {
        clear_owned_record(target);
        return false;
    }
    return true;
}

void px_memory_outcome_ledger_init(PxMemoryOutcomeLedger *ledger) {
    if (ledger == NULL) {
        return;
    }
    ledger->records = NULL;
    ledger->count = 0;
    ledger->capacity = 0;
    ledger->ledger.ctx = ledger;
    ledger->ledger.record_outcome = px_memory_outcome_ledger_record;
}

void px_memory_outcome_ledger_free(PxMemoryOutcomeLedger *ledger) {
    if (ledger == NULL) {
        return;
    }
    for (size_t index = 0; index < ledger->count; index++) {
        clear_owned_record(&ledger->records[index]);
    }
    free(ledger->records);
    ledger->records = NULL;
    ledger->count = 0;
    ledger->capacity = 0;
}

const PxOutcomeLedger *px_memory_outcome_ledger_interface(
        PxMemoryOutcomeLedger *ledger) {
    return ledger == NULL ? NULL : &ledger->ledger;
}

bool px_memory_outcome_ledger_validate(const PxOutcomeRecord *record) {
    return px_outcome_record_validate(record) == NULL;
}

bool px_memory_outcome_ledger_record(void *ctx,
        const PxOutcomeRecord *record, const char **error) {
    if (error != NULL) {
        *error = NULL;
    }
    PxMemoryOutcomeLedger *ledger = ctx;
    if (ledger == NULL || record == NULL) {
        if (error != NULL) {
            *error = "AGENT_INVALID_OPTIONS";
        }
        return false;
    }
    const char *invalid = px_outcome_record_validate(record);
    if (invalid != NULL) {
        if (error != NULL) {
            *error = invalid;
        }
        return false;
    }
    PxOutcomeRecord copied;
    if (!copy_owned_record(record, &copied)) {
        if (error != NULL) {
            *error = "EXECUTION_INTERNAL";
        }
        return false;
    }
    for (size_t index = 0; index < ledger->count; index++) {
        if (same(ledger->records[index].run_id, record->run_id)) {
            clear_owned_record(&ledger->records[index]);
            ledger->records[index] = copied;
            return true;
        }
    }
    if (ledger->count == ledger->capacity) {
        size_t next = ledger->capacity == 0 ? 4 : ledger->capacity * 2;
        PxOutcomeRecord *grown = realloc(ledger->records,
            sizeof(PxOutcomeRecord) * next);
        if (grown == NULL) {
            clear_owned_record(&copied);
            if (error != NULL) {
                *error = "EXECUTION_INTERNAL";
            }
            return false;
        }
        ledger->records = grown;
        ledger->capacity = next;
    }
    ledger->records[ledger->count++] = copied;
    return true;
}

bool px_memory_outcome_ledger_load(const PxMemoryOutcomeLedger *ledger,
        const char *run_id, PxOutcomeRecord *out) {
    if (ledger == NULL || run_id == NULL || out == NULL) {
        return false;
    }
    for (size_t index = 0; index < ledger->count; index++) {
        if (same(ledger->records[index].run_id, run_id)) {
            *out = ledger->records[index];
            return true;
        }
    }
    return false;
}

size_t px_memory_outcome_ledger_count(const PxMemoryOutcomeLedger *ledger) {
    return ledger == NULL ? 0 : ledger->count;
}

size_t px_memory_outcome_ledger_all(const PxMemoryOutcomeLedger *ledger,
        const PxOutcomeRecord **out) {
    if (out != NULL) {
        *out = ledger == NULL ? NULL : ledger->records;
    }
    return ledger == NULL ? 0 : ledger->count;
}

bool px_memory_outcome_ledger_get(const PxMemoryOutcomeLedger *ledger,
        size_t index, PxOutcomeRecord *out) {
    if (ledger == NULL || out == NULL || index >= ledger->count) {
        return false;
    }
    *out = ledger->records[index];
    return true;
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
