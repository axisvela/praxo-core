#include "correlation_internal.h"

#include <string.h>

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
bool px_correlation_map_harmovela_envelope(PxArena *arena,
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
    const char *envelope_id = pxc_require_text(record, "id");
    if (envelope_id == NULL || pxc_require_text(record, "source") == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *event_payload = px_obj(arena);
    px_obj_set(arena, event_payload, "id", px_str(arena, envelope_id));
    PxValue *event_ref = NULL;
    if (!px_correlation_map_ref(arena, "harmovela", "event", event_payload,
            false, &event_ref, error)) {
        return false;
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "eventRef", event_ref);
    PxValue *links = px_arr(arena);
    px_obj_set(arena, result, "causalLinks", links);
    if (px_obj_get(record, "correlation_id") != NULL) {
        const char *correlation_id = pxc_require_text(record,
            "correlation_id");
        if (correlation_id == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *correlation = px_obj(arena);
        px_obj_set(arena, correlation, "source",
            px_str(arena, "harmovela"));
        px_obj_set(arena, correlation, "type",
            px_str(arena, "correlation"));
        px_obj_set(arena, correlation, "id",
            px_str(arena, correlation_id));
        px_obj_set(arena, correlation, "verified", px_bool(arena, false));
        px_obj_set(arena, result, "correlationRef", correlation);
    }
    if (px_obj_get(record, "causation_id") != NULL) {
        const char *causation_id = pxc_require_text(record, "causation_id");
        if (causation_id == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *link = px_obj(arena);
        px_obj_set(arena, link, "type", px_str(arena, "triggered-by"));
        PxValue *target = px_obj(arena);
        px_obj_set(arena, target, "source", px_str(arena, "harmovela"));
        px_obj_set(arena, target, "type", px_str(arena, "event"));
        px_obj_set(arena, target, "id", px_str(arena, causation_id));
        px_obj_set(arena, target, "verified", px_bool(arena, false));
        px_obj_set(arena, link, "target", target);
        px_arr_push(arena, links, link);
    }
    const char *optional[] = {
        "target", "topic", "session_id", "conversation_id", "task_id",
        "parent_task_id",
    };
    for (size_t index = 0; index < 6; index++) {
        if (px_obj_get(record, optional[index]) == NULL) {
            continue;
        }
        const char *text = pxc_require_text(record, optional[index]);
        if (text == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, optional[index], px_str(arena, text));
    }
    if (px_obj_get(record, "delivery") != NULL) {
        PxValue *delivery = px_obj_get(record, "delivery");
        if (delivery->type != PX_OBJ) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *mode = px_obj_get(delivery, "mode");
        static const char *const modes[] = {
            "best_effort", "at_least_once", "replayable",
        };
        if (mode != NULL && (mode->type != PX_STR ||
                !string_in(mode->as.string, modes, 3))) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *sequence = px_obj_get(delivery, "sequence");
        if (sequence != NULL) {
            double number = 0;
            if (!pxc_int_value(sequence, &number) || number < 0) {
                return pxc_fail(error, PXC_INVALID);
            }
        }
        if (px_obj_get(delivery, "cursor") != NULL &&
                pxc_require_text(delivery, "cursor") == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *ack = px_obj_get(delivery, "ack");
        if (ack != NULL && ack->type != PX_BOOL) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    if (px_obj_get(record, "source_trust") != NULL) {
        PxValue *trust = px_obj_get(record, "source_trust");
        static const char *const trusts[] = {
            "verified", "attested", "unverified", "signed",
        };
        if (trust->type != PX_STR ||
                !string_in(trust->as.string, trusts, 4)) {
            return pxc_fail(error, PXC_INVALID);
        }
        px_obj_set(arena, result, "sourceTrust",
            px_str(arena, trust->as.string));
    }
    if (px_obj_get(record, "evidence_chain") != NULL) {
        PxValue *chain = px_obj_get(record, "evidence_chain");
        if (chain->type != PX_ARR) {
            return pxc_fail(error, PXC_INVALID);
        }
        PxValue *normalized = px_arr(arena);
        for (size_t index = 0; index < chain->as.array.len; index++) {
            PxValue *item = chain->as.array.items[index];
            if (item == NULL || item->type != PX_OBJ) {
                return pxc_fail(error, PXC_INVALID);
            }
            const char *source = pxc_require_text(item, "source");
            const char *id = pxc_require_text(item, "id");
            if (source == NULL || id == NULL) {
                return pxc_fail(error, PXC_INVALID);
            }
            PxValue *entry = px_obj(arena);
            px_obj_set(arena, entry, "source", px_str(arena, source));
            px_obj_set(arena, entry, "id", px_str(arena, id));
            px_arr_push(arena, normalized, entry);
        }
        px_obj_set(arena, result, "evidenceChain", normalized);
    }
    if (out != NULL) {
        *out = result;
    }
    return true;
}

static bool exit_code_zero(const PxValue *record) {
    const PxValue *value = pxc_compat_get(record, "exitCode", "exit_code");
    if (value == NULL) {
        return false;
    }
    if (value->type == PX_NUM) {
        return value->as.number == 0;
    }
    if (value->type == PX_BOOL) {
        return !value->as.boolean;
    }
    return false;
}

bool px_correlation_map_kelivela_record(PxArena *arena,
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
    if (kind == NULL || (strcmp(kind, "sandbox") != 0 &&
            strcmp(kind, "operation") != 0)) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *id = pxc_require_text(record, "id");
    if (id == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *payload = px_obj(arena);
    px_obj_set(arena, payload, "id", px_str(arena, id));
    PxValue *ref = NULL;
    if (!px_correlation_map_ref(arena, "kelivela", kind, payload, false,
            &ref, error)) {
        return false;
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "ref", ref);
    if (strcmp(kind, "operation") != 0) {
        if (out != NULL) {
            *out = result;
        }
        return true;
    }
    PxValue *state_value = px_obj_get(record, "state");
    const char *state = NULL;
    if (state_value != NULL && state_value->type != PX_NULL) {
        static const char *const states[] = {
            "queued", "running", "cancel_requested", "outcome_unknown",
            "succeeded", "failed", "canceled",
        };
        if (state_value->type != PX_STR ||
                !string_in(state_value->as.string, states, 7)) {
            return pxc_fail(error, PXC_INVALID);
        }
        state = state_value->as.string;
        px_obj_set(arena, result, "state", px_str(arena, state));
    }
    const PxValue *stop_value = pxc_compat_get(record, "stopEvidence",
        "stop_evidence");
    const char *stop_evidence = NULL;
    if (stop_value != NULL && stop_value->type != PX_NULL) {
        if (stop_value->type != PX_STR || stop_value->as.string[0] == '\0') {
            return pxc_fail(error, PXC_INVALID);
        }
        stop_evidence = stop_value->as.string;
        px_obj_set(arena, result, "stopEvidence",
            px_str(arena, stop_evidence));
    }
    const PxValue *effect_value = pxc_compat_get(record, "effectCertainty",
        "effect_certainty");
    const char *effect = NULL;
    if (effect_value != NULL && effect_value->type != PX_NULL) {
        static const char *const effects[] = {
            "not-started", "proven-no-effect", "committed", "unknown",
        };
        if (effect_value->type != PX_STR ||
                !string_in(effect_value->as.string, effects, 4)) {
            return pxc_fail(error, PXC_INVALID);
        }
        effect = effect_value->as.string;
        px_obj_set(arena, result, "effectCertainty", px_str(arena, effect));
    }
    if (state != NULL || stop_evidence != NULL || effect != NULL) {
        if (px_obj_get(result, "effectCertainty") == NULL) {
            const char *computed = "unknown";
            if (state != NULL && strcmp(state, "queued") == 0) {
                computed = "not-started";
            } else if (state != NULL && strcmp(state, "canceled") == 0 &&
                    stop_evidence != NULL &&
                    strcmp(stop_evidence, "not_started") == 0) {
                computed = "not-started";
            } else if (state != NULL &&
                    strcmp(state, "outcome_unknown") == 0) {
                computed = "unknown";
            } else if (state != NULL && strcmp(state, "succeeded") == 0 &&
                    exit_code_zero(record)) {
                computed = "committed";
            }
            px_obj_set(arena, result, "effectCertainty",
                px_str(arena, computed));
        }
        const char *certainty = pxc_get_string(result, "effectCertainty");
        if (state != NULL && strcmp(state, "outcome_unknown") == 0) {
            if (certainty == NULL || strcmp(certainty, "unknown") != 0) {
                return pxc_fail(error, PXC_INVALID);
            }
            px_obj_set(arena, result, "outcomeUnknown", px_bool(arena, true));
            px_obj_set(arena, result, "retryAuthorized",
                px_bool(arena, false));
        }
        if (certainty != NULL && strcmp(certainty, "unknown") == 0) {
            px_obj_set(arena, result, "retryAuthorized",
                px_bool(arena, false));
        }
    }
    if (out != NULL) {
        *out = result;
    }
    return true;
}
