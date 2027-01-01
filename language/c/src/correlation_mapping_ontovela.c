#include "correlation_internal.h"

#include <string.h>

static bool world_kind(const char *kind) {
    static const char *const kinds[] = {
        "observed", "reported", "derived", "inferred", "predicted",
        "simulated",
    };
    for (size_t index = 0; index < 6; index++) {
        if (strcmp(kind, kinds[index]) == 0) {
            return true;
        }
    }
    return false;
}

static bool real_basis_kind(const char *kind) {
    return strcmp(kind, "observed") == 0 ||
        strcmp(kind, "reported") == 0 || strcmp(kind, "derived") == 0;
}

static bool validate_observed(PxArena *arena, const PxValue *record,
        const char **error) {
    const PxValue *verified = pxc_compat_get(record, "sourceVerified",
        "source_verified");
    if (verified == NULL || verified->type != PX_BOOL ||
            !verified->as.boolean) {
        return pxc_fail(error, PXC_INVALID);
    }
    const PxValue *source_class = pxc_compat_get(record, "sourceClass",
        "source_class");
    if (source_class == NULL || source_class->type != PX_STR ||
            strcmp(source_class->as.string, "independent-observer") != 0) {
        return pxc_fail(error, PXC_INVALID);
    }
    const PxValue *evidence = pxc_compat_get(record, "evidenceRef",
        "evidence_ref");
    if (evidence == NULL || evidence->type != PX_OBJ ||
            evidence->as.object.len == 0) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *validated = NULL;
    return pxc_validate_ref(arena, evidence, NULL, 0, false, &validated,
        error);
}

static bool optional_timestamp(PxArena *arena, const PxValue *record,
        const char *snake, const char *camel, const char *out_key,
        PxValue *result, const char **error) {
    const char *found_key = NULL;
    const PxValue *value = NULL;
    if (!pxc_snake_camel(record, snake, camel, &found_key, &value, error)) {
        return false;
    }
    if (value == NULL || value->type == PX_NULL) {
        return true;
    }
    if (value->type != PX_STR) {
        return pxc_fail(error, PXC_INVALID);
    }
    px_obj_set(arena, result, out_key, px_str(arena, value->as.string));
    return true;
}

bool px_correlation_map_ontovela_assertion(PxArena *arena,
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
    PxValue *id_value = px_obj_get(record, "id");
    if (id_value == NULL || id_value->type != PX_STR) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *assertion_id = pxc_require_text(record, "id");
    if (assertion_id == NULL || pxc_require_text(record, "source") == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *state_key = NULL;
    const PxValue *state_value = NULL;
    if (!pxc_snake_camel(record, "state_kind", "stateKind", &state_key,
            &state_value, error)) {
        return false;
    }
    if (state_value == NULL || state_value->type != PX_STR) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *state_kind = pxc_require_text(record, state_key);
    if (!world_kind(state_kind)) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *basis_key = NULL;
    const PxValue *basis_value = NULL;
    if (!pxc_snake_camel(record, "basis_status", "basisStatus", &basis_key,
            &basis_value, error)) {
        return false;
    }
    const char *basis_status = "ready";
    if (basis_value != NULL && basis_value->type != PX_NULL) {
        if (basis_value->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
        basis_status = basis_value->as.string;
        static const char *const statuses[] = {
            "ready", "stale", "unknown", "conflicted",
        };
        bool known = false;
        for (size_t index = 0; index < 4; index++) {
            if (strcmp(basis_status, statuses[index]) == 0) {
                known = true;
            }
        }
        if (!known) {
            return pxc_fail(error, PXC_INVALID);
        }
    }
    if (strcmp(basis_status, "ready") == 0 &&
            !real_basis_kind(state_kind)) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (strcmp(state_kind, "observed") == 0) {
        if (!validate_observed(arena, record, error)) {
            return false;
        }
    }
    PxValue *payload = px_obj(arena);
    px_obj_set(arena, payload, "id", px_str(arena, assertion_id));
    PxValue *assertion_ref = NULL;
    if (!px_correlation_map_ref(arena, "ontovela", "assertion", payload,
            false, &assertion_ref, error)) {
        return false;
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "assertionRef", assertion_ref);
    px_obj_set(arena, result, "stateKind", px_str(arena, state_kind));
    px_obj_set(arena, result, "basisStatus", px_str(arena, basis_status));
    const char *evidence_key = NULL;
    const PxValue *evidence_value = NULL;
    if (!pxc_snake_camel(record, "evidence_ref", "evidenceRef", &evidence_key,
            &evidence_value, error)) {
        return false;
    }
    if (evidence_value != NULL && evidence_value->type != PX_NULL) {
        PxValue *evidence = NULL;
        if (!pxc_validate_ref(arena, evidence_value, NULL, 0, true,
                &evidence, error)) {
            return false;
        }
        px_obj_set(arena, result, "evidenceRef", evidence);
    }
    if (!optional_timestamp(arena, record, "event_time", "eventTime",
            "eventTime", result, error) ||
            !optional_timestamp(arena, record, "system_time", "systemTime",
            "systemTime", result, error) ||
            !optional_timestamp(arena, record, "as_of", "asOf", "asOf",
            result, error) ||
            !optional_timestamp(arena, record, "as_known", "asKnown",
            "asKnown", result, error)) {
        return false;
    }
    if (out != NULL) {
        *out = result;
    }
    return true;
}

bool px_correlation_map_ontovela_effect(PxArena *arena,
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
    const PxValue *effect_value = pxc_compat_get(record, "effectId",
        "effect_id");
    if (effect_value == NULL || effect_value->type != PX_STR) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *effect_key = px_obj_get(record, "effectId") != NULL ?
        "effectId" : "effect_id";
    const char *effect_id = pxc_require_text(record, effect_key);
    if (effect_id == NULL) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *state_key = NULL;
    const PxValue *state_value = NULL;
    if (!pxc_snake_camel(record, "state_kind", "stateKind", &state_key,
            &state_value, error)) {
        return false;
    }
    if (state_value == NULL || state_value->type != PX_STR) {
        return pxc_fail(error, PXC_INVALID);
    }
    const char *state_kind = pxc_require_text(record, state_key);
    if (!world_kind(state_kind)) {
        return pxc_fail(error, PXC_INVALID);
    }
    if (strcmp(state_kind, "observed") == 0) {
        if (!validate_observed(arena, record, error)) {
            return false;
        }
    }
    const char *evidence_key = NULL;
    const PxValue *evidence_value = NULL;
    if (!pxc_snake_camel(record, "evidence_ref", "evidenceRef", &evidence_key,
            &evidence_value, error)) {
        return false;
    }
    if (evidence_value == NULL || evidence_value->type != PX_OBJ) {
        return pxc_fail(error, PXC_INVALID);
    }
    PxValue *effect_payload = px_obj(arena);
    px_obj_set(arena, effect_payload, "id", px_str(arena, effect_id));
    PxValue *effect_ref = NULL;
    if (!px_correlation_map_ref(arena, "ontovela", "effect", effect_payload,
            false, &effect_ref, error)) {
        return false;
    }
    const char *assertion_keys[] = {"assertionId", "assertion_id"};
    const char *assertion_id = NULL;
    bool use_default = true;
    for (size_t index = 0; index < 2; index++) {
        PxValue *value = px_obj_get(record, assertion_keys[index]);
        if (value == NULL || !pxc_py_truthy(value)) {
            continue;
        }
        if (value->type != PX_STR) {
            return pxc_fail(error, PXC_INVALID);
        }
        assertion_id = value->as.string;
        use_default = false;
        break;
    }
    char *generated = NULL;
    if (use_default) {
        const char *prefix = "effect:";
        size_t total = strlen(prefix) + strlen(effect_id);
        generated = px_arena_alloc(arena, total + 1);
        if (generated == NULL) {
            return pxc_fail(error, PXC_INVALID);
        }
        memcpy(generated, prefix, strlen(prefix));
        memcpy(generated + strlen(prefix), effect_id, strlen(effect_id));
        generated[total] = '\0';
        assertion_id = generated;
    }
    PxValue *assertion_payload = px_obj(arena);
    px_obj_set(arena, assertion_payload, "id",
        px_str(arena, assertion_id));
    PxValue *assertion_ref = NULL;
    if (!px_correlation_map_ref(arena, "ontovela", "assertion",
            assertion_payload, false, &assertion_ref, error)) {
        return false;
    }
    PxValue *evidence = NULL;
    if (!pxc_validate_ref(arena, evidence_value, NULL, 0, true, &evidence,
            error)) {
        return false;
    }
    PxValue *result = px_obj(arena);
    px_obj_set(arena, result, "effectRef", effect_ref);
    px_obj_set(arena, result, "assertionRef", assertion_ref);
    px_obj_set(arena, result, "stateKind", px_str(arena, state_kind));
    px_obj_set(arena, result, "evidenceRef", evidence);
    if (!optional_timestamp(arena, record, "event_time", "eventTime",
            "eventTime", result, error) ||
            !optional_timestamp(arena, record, "system_time", "systemTime",
            "systemTime", result, error)) {
        return false;
    }
    if (out != NULL) {
        *out = result;
    }
    return true;
}
