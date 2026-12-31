#include "correlation_internal.h"

#include <string.h>

bool px_correlation_start_run(PxArena *arena, const PxValue *parent,
        const char *run_id, const char *session_id, const PxValue *host,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (!pxc_valid_id_cstr(run_id)) {
        return pxc_fail(error, PXC_INVALID);
    }
    static const char *const host_keys[] = {
        "scopeRef", "correlationRef", "sessionRef", "processRef",
    };
    static const char *const host_types[] = {
        "scope", "correlation", "session", "process",
    };
    PxValue *host_refs[4] = {NULL, NULL, NULL, NULL};
    if (host != NULL && host->type != PX_NULL && pxc_py_truthy(host)) {
        if (host->type != PX_OBJ) {
            return pxc_fail(error, PXC_INVALID);
        }
        for (size_t index = 0; index < host->as.object.len; index++) {
            if (!pxc_type_allowed(host->as.object.pairs[index].key,
                    host_keys, 4)) {
                return pxc_fail(error, PXC_INVALID);
            }
        }
        for (size_t index = 0; index < 4; index++) {
            PxValue *item = px_obj_get(host, host_keys[index]);
            if (item == NULL) {
                continue;
            }
            const char *allowed[1] = {host_types[index]};
            if (!pxc_validate_ref(arena, item, allowed, 1, false,
                    &host_refs[index], error)) {
                return false;
            }
        }
    }
    PxValue *result = px_obj(arena);
    if (parent == NULL || parent->type == PX_NULL) {
        px_obj_set(arena, result, "runId", px_str(arena, run_id));
        px_obj_set(arena, result, "rootRunId", px_str(arena, run_id));
        if (session_id != NULL) {
            px_obj_set(arena, result, "sessionId", px_str(arena, session_id));
        }
    } else {
        PxValue *validated_parent = NULL;
        if (!pxc_validate_snapshot(arena, parent, false, &validated_parent, error)) {
            return false;
        }
        const char *parent_run = pxc_get_string(validated_parent, "runId");
        if (parent_run == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        if (strcmp(parent_run, run_id) == 0) {
            return pxc_fail(error, PXC_INVALID);
        }
        const char *parent_root = pxc_get_string(validated_parent, "rootRunId");
        px_obj_set(arena, result, "runId", px_str(arena, run_id));
        px_obj_set(arena, result, "rootRunId",
            px_str(arena, parent_root != NULL ? parent_root : parent_run));
        px_obj_set(arena, result, "parentRunId", px_str(arena, parent_run));
        const char *inherit_refs[] = {
            "scopeRef", "correlationRef", "processRef", "sessionRef",
        };
        for (size_t index = 0; index < 4; index++) {
            PxValue *item = px_obj_get(validated_parent, inherit_refs[index]);
            if (item != NULL) {
                px_obj_set(arena, result, inherit_refs[index], item);
            }
        }
        if (session_id != NULL) {
            px_obj_set(arena, result, "sessionId", px_str(arena, session_id));
        } else {
            PxValue *parent_session = px_obj_get(validated_parent,
                "sessionId");
            if (parent_session != NULL) {
                px_obj_set(arena, result, "sessionId", parent_session);
            }
        }
    }
    for (size_t index = 0; index < 4; index++) {
        if (host_refs[index] != NULL) {
            px_obj_set(arena, result, host_keys[index], host_refs[index]);
        }
    }
    return pxc_validate_snapshot(arena, result, false, out, error);
}

static PxValue *copy_without_key(PxArena *arena, const PxValue *object,
        const char *skip) {
    PxValue *result = px_obj(arena);
    for (size_t index = 0; index < object->as.object.len; index++) {
        if (strcmp(object->as.object.pairs[index].key, skip) == 0) {
            continue;
        }
        px_obj_set(arena, result, object->as.object.pairs[index].key,
            object->as.object.pairs[index].value);
    }
    return result;
}

bool px_correlation_start_action(PxArena *arena, const PxValue *snapshot,
        const char *action_id, PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    PxValue *validated = NULL;
    if (!pxc_validate_snapshot(arena, snapshot, false, &validated, error)) {
        return false;
    }
    if (!pxc_valid_id_cstr(action_id)) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *result = copy_without_key(arena, validated, "attemptId");
    px_obj_set(arena, result, "actionId", px_str(arena, action_id));
    return pxc_validate_snapshot(arena, result, false, out, error);
}

bool px_correlation_start_attempt(PxArena *arena, const PxValue *snapshot,
        const char *attempt_id, PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    PxValue *validated = NULL;
    if (!pxc_validate_snapshot(arena, snapshot, false, &validated, error)) {
        return false;
    }
    if (pxc_get_string(validated, "actionId") == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (!pxc_valid_id_cstr(attempt_id)) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *existing = pxc_get_string(validated, "attemptId");
    if (existing != NULL && strcmp(existing, attempt_id) == 0) {
        return pxc_fail(error, PXC_INVALID);
    }
    px_obj_set(arena, validated, "attemptId", px_str(arena, attempt_id));
    return pxc_validate_snapshot(arena, validated, false, out, error);
}

static bool certainty_valid(const char *certainty) {
    return certainty != NULL &&
        (strcmp(certainty, "not-started") == 0 ||
         strcmp(certainty, "proven-no-effect") == 0 ||
         strcmp(certainty, "committed") == 0 ||
         strcmp(certainty, "unknown") == 0);
}

bool px_correlation_authorize_retry(PxArena *arena, const PxValue *input,
        PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (input == NULL || input->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *certainty = pxc_get_string(input, "effectCertainty");
    if (!certainty_valid(certainty)) {
        return pxc_fail(error, PXC_INVALID);
    }
    static const char *const bool_keys[] = {
        "idempotent", "hasIdempotencyKey", "reconciled",
        "effectConfirmedAbsent",
    };
    bool values[4] = {false, false, false, false};
    for (size_t index = 0; index < 4; index++) {
        PxValue *item = px_obj_get(input, bool_keys[index]);
        if (item != NULL) {
            if (item->type != PX_BOOL) {
                return pxc_fail(error, PXC_INVALID);
            }
            values[index] = item->as.boolean;
        }
    }
    bool allow = false;
    const char *reason = "unknown-effect-no-idempotency";
    if (strcmp(certainty, "committed") == 0) {
        allow = false;
        reason = "committed-effect";
    } else if (strcmp(certainty, "not-started") == 0 ||
            strcmp(certainty, "proven-no-effect") == 0) {
        allow = true;
        reason = "no-effect-evidence";
    } else if (values[2] && values[3]) {
        allow = true;
        reason = "reconciled-absent";
    } else if (values[0] && values[1]) {
        allow = true;
        reason = "idempotency-key";
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "allowRetry", px_bool(arena, allow));
    px_obj_set(arena, result, "reason", px_str(arena, reason));
    if (out != NULL) {
        *out = result;
    }
    return true;
}
