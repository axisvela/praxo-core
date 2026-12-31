#include "correlation_internal.h"

#include <string.h>

static const PxValue *pick_or_chain(const PxValue *record,
        const char *const *keys, size_t count) {
    const PxValue *last = NULL;
    for (size_t index = 0; index < count; index++) {
        last = px_obj_get(record, keys[index]);
        if (last != NULL && pxc_py_truthy(last)) {
            return last;
        }
    }
    return last;
}

static bool string_in(const char *value, const char *const *items,
        size_t count) {
    if (value == NULL) {
        return false;
    }
    for (size_t index = 0; index < count; index++) {
        if (strcmp(value, items[index]) == 0) {
            return true;
        }
    }
    return false;
}

bool px_correlation_map_symbivela_record(PxArena *arena,
        const PxValue *record, PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (record == NULL || record->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *kind = pxc_get_string(record, "kind");
    PxValue *source_value = px_obj_get(record, "source_system");
    const char *source_system = NULL;
    if (source_value != NULL && source_value->type != PX_NULL) {
        if (source_value->type != PX_STR ||
                (strcmp(source_value->as.string, "aegivela") != 0 &&
                 strcmp(source_value->as.string, "symbivela") != 0)) {
            return pxc_fail(error, PXC_INVALID);
        }
        source_system = source_value->as.string;
    }
    if (kind != NULL && strcmp(kind, "approval") == 0) {
        const char *source = source_system != NULL ? source_system :
            "symbivela";
        const char *id_keys[] = {"approval_id", "id"};
        const PxValue *identifier = pick_or_chain(record, id_keys, 2);
        PxValue *identifier_value = identifier != NULL ?
            (PxValue *)identifier : px_null(arena);
        if (strcmp(source, "aegivela") == 0) {
            PxValue *source_ref = px_obj_get(record, "source_ref");
            if (source_ref != NULL && pxc_py_truthy(source_ref)) {
                identifier_value = source_ref;
            }
        } else if (px_obj_get(record, "source_ref") != NULL &&
                px_obj_get(record, "source_ref")->type != PX_NULL) {
            const char *source_ref = pxc_require_text(record, "source_ref");
            if (source_ref == NULL) {
                return pxc_fail(error, PXC_INVALID);
            }
            identifier_value = px_str(arena, source_ref);
        }
        PxValue *payload = px_obj(arena);
        px_obj_set(arena, payload, "id", identifier_value);
        if (px_obj_get(record, "version") != NULL) {
            const char *version = pxc_require_text(record, "version");
            if (version == NULL) {
                return pxc_fail(error, PXC_INVALID);
            }
            px_obj_set(arena, payload, "version", px_str(arena, version));
        }
        return px_correlation_map_ref(arena, source, "approval", payload,
            false, out, error);
    }
    if (kind != NULL && strcmp(kind, "humanDecision") == 0) {
        const char *id_keys[] = {"decision_id", "id"};
        const PxValue *identifier = pick_or_chain(record, id_keys, 2);
        PxValue *payload = px_obj(arena);
        px_obj_set(arena, payload, "id", identifier != NULL ?
            (PxValue *)identifier : px_null(arena));
        if (px_obj_get(record, "version") != NULL) {
            const char *version = pxc_require_text(record, "version");
            if (version == NULL) {
                return pxc_fail(error, PXC_INVALID);
            }
            px_obj_set(arena, payload, "version", px_str(arena, version));
        }
        PxValue *ref = NULL;
        if (!px_correlation_map_ref(arena, "symbivela", "humanDecision",
                payload, false, &ref, error)) {
            return false;
        }
        if (px_obj_get(record, "context_digest") != NULL) {
            const char *digest = pxc_require_text(record, "context_digest");
            if (digest == NULL) {
                return pxc_fail(error, PXC_INVALID);
            }
            PxValue *wrapped = px_obj(arena);
            px_obj_set(arena, wrapped, "ref", ref);
            px_obj_set(arena, wrapped, "contextDigest",
                px_str(arena, digest));
            if (out != NULL) {
                *out = wrapped;
            }
            return true;
        }
        if (out != NULL) {
            *out = ref;
        }
        return true;
    }
    return pxc_fail(error, PXC_INVALID);
}

bool px_correlation_map_rheovela_record(PxArena *arena,
        const PxValue *record, PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (record == NULL || record->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *kind = pxc_get_string(record, "kind");
    if (kind != NULL && (strcmp(kind, "process") == 0 ||
            strcmp(kind, "workItem") == 0 ||
            strcmp(kind, "work_item") == 0)) {
        const char *id_keys[] = {"stream_id", "work_item_id", "id"};
        const PxValue *identifier = pick_or_chain(record, id_keys, 3);
        PxValue *payload = px_obj(arena);
        px_obj_set(arena, payload, "id", identifier != NULL ?
            (PxValue *)identifier : px_null(arena));
        PxValue *ref = NULL;
        if (!px_correlation_map_ref(arena, "rheovela", "process", payload,
                false, &ref, error)) {
            return false;
        }
        if (px_obj_get(record, "wal_time") != NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        const PxValue *lamport = pxc_compat_get(record, "lamport",
            "lamport_clock");
        if (lamport != NULL && lamport->type != PX_NULL) {
            double number = 0;
            if (!pxc_int_value(lamport, &number) || number < 0) {
                return pxc_fail(error, PXC_INVALID);
            }
        }
        PxValue *lease = px_obj_get(record, "lease");
        if (lease != NULL && lease->type != PX_NULL) {
            if (lease->type != PX_OBJ) {
                return pxc_fail(error, PXC_INVALID);
            }
            const char *lease_keys[] = {"token", "fencingToken",
                "fencing_token"};
            for (size_t index = 0; index < 3; index++) {
                PxValue *item = px_obj_get(lease, lease_keys[index]);
                if (item != NULL && item->type != PX_STR) {
                    return pxc_fail(error, PXC_INVALID);
                }
            }
        }
        PxValue *result = px_obj(arena);
        px_obj_set(arena, result, "ref", ref);
        px_obj_set(arena, result, "orderingAuthority",
            px_str(arena, "rheovela"));
        if (strcmp(kind, "workItem") == 0 ||
                strcmp(kind, "work_item") == 0) {
            const char *work_id = px_obj_get(record, "work_item_id") != NULL ?
                pxc_require_text(record, "work_item_id") :
                pxc_require_text(record, "id");
            if (work_id == NULL) {
                return pxc_fail(error, PXC_INVALID);
            }
            px_obj_set(arena, result, "workItemId", px_str(arena, work_id));
        }
        if (out != NULL) {
            *out = result;
        }
        return true;
    }
    if (kind != NULL && strcmp(kind, "event") == 0) {
        const char *id = pxc_require_text(record, "id");
        if (id == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *payload = px_obj(arena);
        px_obj_set(arena, payload, "id", px_str(arena, id));
        PxValue *ref = NULL;
        if (!px_correlation_map_ref(arena, "rheovela", "event", payload,
                false, &ref, error)) {
            return false;
        }
        PxValue *result = px_obj(arena);
        px_obj_set(arena, result, "ref", ref);
        px_obj_set(arena, result, "orderingAuthority",
            px_str(arena, "rheovela"));
        if (px_obj_get(record, "stream_id") != NULL) {
            const char *stream = pxc_require_text(record, "stream_id");
            if (stream == NULL) {
                return pxc_fail(error, PXC_INVALID);
            }
            px_obj_set(arena, result, "streamId", px_str(arena, stream));
        }
        if (px_obj_get(record, "lamport_clock") != NULL ||
                px_obj_get(record, "lamport") != NULL) {
            const PxValue *lamport = pxc_compat_get(record, "lamport_clock",
                "lamport");
            double number = 0;
            if (!pxc_int_value(lamport, &number) || number < 0) {
                return pxc_fail(error, PXC_INVALID);
            }
            px_obj_set(arena, result, "lamportClock",
                px_num(arena, number));
        }
        if (px_obj_get(record, "wall_time") != NULL) {
            const char *wall = pxc_require_text(record, "wall_time");
            if (wall == NULL) {
                return pxc_fail(error, PXC_INVALID);
            }
            px_obj_set(arena, result, "wallTime", px_str(arena, wall));
        }
        if (out != NULL) {
            *out = result;
        }
        return true;
    }
    return pxc_fail(error, PXC_INVALID);
}

bool px_correlation_map_aegivela_record(PxArena *arena,
        const PxValue *record, PxValue **out, const char **error) {
    if (out != NULL) {
        *out = NULL;
    }
    if (error != NULL) {
        *error = NULL;
    }
    if (record == NULL || record->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *kind = pxc_require_text(record, "kind");
    static const char *const kinds[] = {
        "policyEvaluation", "policyDecision", "approval", "grant",
        "evidence",
    };
    if (!string_in(kind, kinds, 5)) {
        return pxc_fail(error, PXC_INVALID);
    }
    static const char *const conflict_pairs[][2] = {
        {"trace_id", "traceId"}, {"evaluation_id", "evaluationId"},
    };
    for (size_t index = 0; index < 2; index++) {
        PxValue *snake = px_obj_get(record, conflict_pairs[index][0]);
        PxValue *camel = px_obj_get(record, conflict_pairs[index][1]);
        if (snake != NULL && camel != NULL && !px_equals(snake, camel)) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    if (px_obj_get(record, "trace_id") != NULL &&
            pxc_require_text(record, "trace_id") == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (px_obj_get(record, "traceId") != NULL &&
            pxc_require_text(record, "traceId") == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    const PxValue *identifier = NULL;
    if (strcmp(kind, "policyEvaluation") == 0) {
        const char *keys[] = {"evaluationId", "evaluation_id", "id"};
        identifier = pick_or_chain(record, keys, 3);
    } else {
        const char *keys[] = {"decisionId", "id"};
        identifier = pick_or_chain(record, keys, 2);
    }
    PxValue *payload = px_obj(arena);
    px_obj_set(arena, payload, "id", identifier != NULL ?
        (PxValue *)identifier : px_null(arena));
    if (px_obj_get(record, "version") != NULL) {
        const char *version = pxc_require_text(record, "version");
        if (version == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, payload, "version", px_str(arena, version));
    }
    PxValue *ref = NULL;
    if (!px_correlation_map_ref(arena, "aegivela", kind, payload, false,
            &ref, error)) {
        return false;
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "ref", ref);
    const char *eval_keys[] = {
        "policyEvaluationId", "evaluationId", "evaluation_id",
    };
    const PxValue *evaluation_id = pick_or_chain(record, eval_keys, 3);
    if (strcmp(kind, "policyDecision") == 0 && evaluation_id != NULL &&
            evaluation_id->type != PX_NULL) {
        PxValue *eval_payload = px_obj(arena);
        px_obj_set(arena, eval_payload, "id", (PxValue *)evaluation_id);
        PxValue *eval_ref = NULL;
        if (!px_correlation_map_ref(arena, "aegivela", "policyEvaluation",
                eval_payload, false, &eval_ref, error)) {
            return false;
        }
        px_obj_set(arena, result, "evaluationRef", eval_ref);
    }
    if (out != NULL) {
        *out = result;
    }
    return true;
}

